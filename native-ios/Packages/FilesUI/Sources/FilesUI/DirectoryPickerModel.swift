import Foundation
import ShinDesign
import ShinFiles
import ShinL10n
import ShinModels

public enum DirectoryPickerError: Error, Equatable, Sendable {
    case permissionDenied(String)
    case disconnected(String)
    case invalidResult(String)
}

public protocol DirectoryPickerRecentsStore: Sendable {
    func loadHistory() async -> FilesRootHistory
    func saveHistory(_ history: FilesRootHistory) async
}

public struct DirectoryPickerServer: Sendable {
    public let id: String
    public let list: @Sendable (_ path: String, _ includeHidden: Bool) async throws -> DirectoryListing
    public let realPath: @Sendable (_ path: String) async throws -> String

    public init(
        id: String,
        list: @escaping @Sendable (_ path: String, _ includeHidden: Bool) async throws -> DirectoryListing,
        realPath: @escaping @Sendable (_ path: String) async throws -> String
    ) {
        self.id = id
        self.list = list
        self.realPath = realPath
    }
}

public struct DirectoryPickerOptions: Sendable {
    public var showFiles: Bool
    public var includeHidden: Bool
    public var recentsStore: (any DirectoryPickerRecentsStore)?
    public var theme: ShinTheme

    public init(
        showFiles: Bool = false,
        includeHidden: Bool = false,
        recentsStore: (any DirectoryPickerRecentsStore)? = nil,
        theme: ShinTheme = .shinphonyDark
    ) {
        self.showFiles = showFiles
        self.includeHidden = includeHidden
        self.recentsStore = recentsStore
        self.theme = theme
    }
}

@MainActor
public final class DirectoryPickerModel {
    public enum State: Equatable, Sendable {
        case idle
        case loading
        case loaded
        case empty
        case failed(message: String, permissionDenied: Bool)
    }

    public static let maxVisibleRecents = 5

    public let server: DirectoryPickerServer
    public let showFiles: Bool

    public private(set) var currentPath = "/"
    public private(set) var state: State = .idle
    public private(set) var showsLoadingIndicator = false
    public private(set) var includeHidden: Bool
    public private(set) var recentsVisible: [String] = []
    public private(set) var hasLoadedOnce = false
    public private(set) var isAtStart = true

    public var filterPrefix = "" {
        didSet { onChange?() }
    }

    public var onChange: (() -> Void)?

    private var allEntries: [RemoteEntry] = []
    private var history = FilesRootHistory()
    private let recentsStore: (any DirectoryPickerRecentsStore)?
    private let sleep: @Sendable (Duration) async -> Void
    private let indicatorDelay: Duration
    private var generation = 0
    private var pendingPath: String?
    private var startPath: String?
    private var indicatorTask: Task<Void, Never>?

    public init(
        server: DirectoryPickerServer,
        options: DirectoryPickerOptions,
        sleep: @escaping @Sendable (Duration) async -> Void = { duration in
            try? await Task.sleep(for: duration)
        },
        indicatorDelay: Duration = .milliseconds(150)
    ) {
        self.server = server
        self.showFiles = options.showFiles
        self.includeHidden = options.includeHidden
        self.recentsStore = options.recentsStore
        self.sleep = sleep
        self.indicatorDelay = indicatorDelay
    }

    public var visibleEntries: [RemoteEntry] {
        var result = allEntries
        if !showFiles {
            result = result.filter { $0.kind == .directory || $0.kind == .symlink }
        }
        let prefix = filterPrefix.lowercased()
        if !prefix.isEmpty {
            result = result.filter { $0.name.lowercased().hasPrefix(prefix) }
        }
        return result
    }

    public var ancestors: [String] {
        Self.ancestors(of: currentPath)
    }

    public func isSelectable(_ entry: RemoteEntry) -> Bool {
        entry.kind == .directory || entry.kind == .symlink
    }

    public func loadRecents() async {
        if let recentsStore {
            history = await recentsStore.loadHistory()
            refreshRecents()
        }
        onChange?()
    }

    public func load(_ path: String) async {
        generation += 1
        let gen = generation
        pendingPath = path
        state = .loading
        showsLoadingIndicator = false
        scheduleIndicator(generation: gen)
        do {
            let listing = try await server.list(path, includeHidden)
            guard gen == generation else { return }
            indicatorTask?.cancel()
            showsLoadingIndicator = false
            allEntries = listing.entries
            currentPath = listing.path
            if startPath == nil { startPath = listing.path }
            isAtStart = listing.path == startPath
            hasLoadedOnce = true
            state = visibleEntries.isEmpty ? .empty : .loaded
        } catch {
            guard gen == generation else { return }
            indicatorTask?.cancel()
            showsLoadingIndicator = false
            let denied = Self.isPermissionDenied(error)
            state = .failed(message: denied ? L10n.Files.permissionDenied : L10n.Files.notConnected, permissionDenied: denied)
        }
        onChange?()
    }

    public func loadInitialIfNeeded(_ path: String) async {
        guard !hasLoadedOnce, generation == 0 else { return }
        await load(path)
    }

    public func open(_ entry: RemoteEntry) async {
        guard isSelectable(entry) else { return }
        await load(entry.path)
    }

    public func jumpToAncestor(_ path: String) async {
        await load(path)
    }

    public func retry() async {
        guard let pendingPath else { return }
        await load(pendingPath)
    }

    public func setIncludeHidden(_ value: Bool) async {
        includeHidden = value
        guard hasLoadedOnce else {
            onChange?()
            return
        }
        await load(currentPath)
    }

    public func choose() async throws -> String {
        let resolved = try await server.realPath(currentPath)
        guard Self.isValidChoice(resolved) else {
            throw DirectoryPickerError.invalidResult(resolved)
        }
        history = history.recording(serverId: server.id, rootPath: resolved)
        refreshRecents()
        if let recentsStore {
            await recentsStore.saveHistory(history)
        }
        onChange?()
        return resolved
    }

    public static func ancestors(of path: String) -> [String] {
        if path.isEmpty || path == "/" { return ["/"] }
        guard path.hasPrefix("/") else { return [path] }
        var result = ["/"]
        var current = ""
        for part in path.split(separator: "/", omittingEmptySubsequences: true) {
            current += "/" + part
            result.append(current)
        }
        return result
    }

    public static func isValidChoice(_ path: String) -> Bool {
        guard !path.isEmpty else { return false }
        if path.hasPrefix("/") {
            if path.contains("//") { return false }
            let parts = path.split(separator: "/", omittingEmptySubsequences: true)
            if parts.contains("..") || parts.contains("~") { return false }
            return true
        }
        let chars = Array(path)
        if chars.count >= 3 && chars[0].isLetter && chars[1] == ":" && (chars[2] == "/" || chars[2] == "\\") {
            return !path.contains("..")
        }
        return false
    }

    private func refreshRecents() {
        recentsVisible = Array(history.roots(forServer: server.id).prefix(Self.maxVisibleRecents))
    }

    private func scheduleIndicator(generation gen: Int) {
        indicatorTask?.cancel()
        let delay = indicatorDelay
        let sleep = self.sleep
        indicatorTask = Task { [weak self] in
            await sleep(delay)
            guard let self, self.generation == gen, self.state == .loading else { return }
            self.showsLoadingIndicator = true
            self.onChange?()
        }
    }

    private static func isPermissionDenied(_ error: Error) -> Bool {
        if case .permissionDenied = error as? DirectoryPickerError { return true }
        return false
    }
}
