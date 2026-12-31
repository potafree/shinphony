import Foundation
import ShinFiles
import ShinL10n

public protocol FileBrowserBackend: Sendable {
    func list(_ path: String, includeHidden: Bool) async throws -> DirectoryListing
    func rename(_ entry: RemoteEntry, to newName: String) async throws
    func delete(_ entry: RemoteEntry) async throws
    func upload(local: URL, toDirectory: String, progress: @escaping @Sendable (Int64) -> Void) async throws
    func download(remotePath: String, toLocal: URL, progress: @escaping @Sendable (Int64) -> Void) async throws -> URL
    func createFile(named name: String, inDirectory directory: String) async throws -> RemoteEntry
    func createDirectory(named name: String, inDirectory directory: String) async throws -> RemoteEntry
    /// #960: drop a cached transport (a dead SFTP channel after a roam or reconnect) so the next call checks the
    /// connection again. Retry calls it first.
    func reconnect() async
}

public extension FileBrowserBackend {
    func reconnect() async {}

    /// Backends that have no creation transport yet opt out explicitly.
    func createFile(named name: String, inDirectory directory: String) async throws -> RemoteEntry {
        throw RemoteEntryCreationError.unsupported
    }

    func createDirectory(named name: String, inDirectory directory: String) async throws -> RemoteEntry {
        throw RemoteEntryCreationError.unsupported
    }
}

/// What the New File / New Folder prompt is creating.
public enum EntryCreationKind: Sendable, Equatable {
    case file
    case directory

    public var title: String { self == .file ? L10n.Files.newFile : L10n.Files.newFolder }
}

public enum BrowserSort: Sendable, Equatable {
    case name
    case size
    case date
}

public enum BrowserTransferKind: Sendable, Equatable {
    case upload
    case download
}

public struct BrowserTransferProgress: Sendable, Equatable {
    public var kind: BrowserTransferKind
    public var name: String
    public var doneBytes: Int64
    public var totalBytes: Int64?

    public var fraction: Double? {
        guard let totalBytes, totalBytes > 0 else { return nil }
        return min(1, Double(doneBytes) / Double(totalBytes))
    }
}

public enum BrowserTransferState: Equatable, Sendable {
    case idle
    case active(BrowserTransferProgress)
    case completed(name: String)
    case cancelled
    case failed(message: String)
}

@MainActor
public final class FileBrowserModel {
    public enum State: Equatable, Sendable {
        case idle
        case loading
        case loaded
        case empty
        case failed(message: String)
    }

    public let backend: any FileBrowserBackend
    public var onChange: (() -> Void)?

    public private(set) var state: State = .idle
    public private(set) var currentPath: String
    public private(set) var sortKey: BrowserSort = .name
    public private(set) var sortAscending = true
    public private(set) var includeHidden: Bool
    public private(set) var pendingRename: RemoteEntry?
    public private(set) var pendingRenameError: String?
    public private(set) var pendingCreationKind: EntryCreationKind?
    public private(set) var pendingCreationError: String?
    public private(set) var lastCreatedEntry: RemoteEntry?
    public private(set) var pendingDelete: RemoteEntry?
    public private(set) var transferState: BrowserTransferState = .idle
    public private(set) var lastDownloadedURL: URL?
    public private(set) var searchQuery: String = ""
    /// A file the next listing should select (a terminal link's file, #958); cleared once shown or on other navigation.
    public private(set) var highlightedPath: String?

    private let startPath: String
    private var allEntries: [RemoteEntry] = []
    private var lastRequestedPath: String?
    private var generation = 0
    private var transferTask: Task<Void, Never>?

    public init(backend: any FileBrowserBackend, startPath: String = "~", includeHidden: Bool = false) {
        self.backend = backend
        self.startPath = startPath
        self.currentPath = startPath
        self.includeHidden = includeHidden
    }

    public var visibleEntries: [RemoteEntry] {
        let sorted = Self.sorted(allEntries, key: sortKey, ascending: sortAscending)
        guard !searchQuery.isEmpty else { return sorted }
        return sorted.filter { $0.name.localizedCaseInsensitiveContains(searchQuery) }
    }

    /// Filters the listing by file name (case-insensitive, trimmed). Empty clears the filter.
    public func setSearch(_ query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        searchQuery = trimmed
        onChange?()
    }

    public var ancestors: [String] {
        DirectoryPickerModel.ancestors(of: currentPath)
    }

    public func entry(named name: String) -> RemoteEntry? {
        allEntries.first { $0.name == name }
    }

    public func setSort(_ key: BrowserSort, ascending: Bool) {
        sortKey = key
        sortAscending = ascending
        onChange?()
    }

    public func load(_ path: String? = nil) async {
        let target = path ?? lastRequestedPath ?? (state == .idle || allEntries.isEmpty && currentPath == startPath ? startPath : currentPath)
        lastRequestedPath = target
        generation += 1
        let gen = generation
        state = .loading
        onChange?()
        do {
            let listing = try await backend.list(target, includeHidden: includeHidden)
            guard gen == generation else { return }
            allEntries = listing.entries
            currentPath = listing.path
            state = visibleEntries.isEmpty ? .empty : .loaded
        } catch {
            guard gen == generation else { return }
            state = .failed(message: L10n.Files.couldNotLoadFolder)
        }
        onChange?()
    }

    public func refresh() async {
        await load(currentPath)
    }

    /// Retry always checks the connection again first (#960): a frozen dead SFTP channel never fails forever.
    public func retry() async {
        await backend.reconnect()
        await load(lastRequestedPath ?? currentPath)
    }

    /// #958: shows `path` (a terminal link's directory) and selects `highlight` once the listing has it.
    public func navigate(to path: String, highlight: String? = nil) async {
        highlightedPath = highlight
        await load(path)
    }

    /// The view showed the highlighted row.
    public func clearHighlight() {
        highlightedPath = nil
    }

    public func open(_ entry: RemoteEntry) async {
        guard entry.isDirectory else { return }
        await load(entry.path)
    }

    public func goToAncestor(_ path: String) async {
        await load(path)
    }

    public func goUp() async {
        await load(RemotePath.parent(currentPath))
    }

    public func setIncludeHidden(_ value: Bool) async {
        includeHidden = value
        await load(currentPath)
    }

    // MARK: - Rename (confirmation required)

    public func requestRename(_ entry: RemoteEntry) {
        pendingRename = entry
        pendingRenameError = nil
        onChange?()
    }

    public func cancelRename() {
        pendingRename = nil
        pendingRenameError = nil
        onChange?()
    }

    public func confirmRename(to newName: String) async {
        guard let entry = pendingRename else { return }
        if let error = Self.validateNewName(newName, replacing: entry, in: allEntries) {
            pendingRenameError = error
            onChange?()
            return
        }
        if newName == entry.name {
            pendingRename = nil
            onChange?()
            return
        }
        do {
            try await backend.rename(entry, to: newName)
        } catch {
            pendingRenameError = String(describing: error)
            onChange?()
            return
        }
        pendingRename = nil
        pendingRenameError = nil
        await refresh()
    }

    public static func validateNewName(_ name: String, replacing entry: RemoteEntry, in entries: [RemoteEntry]) -> String? {
        if name.isEmpty { return L10n.Files.nameEmpty }
        if name == "." || name == ".." { return L10n.Files.nameNotAllowed }
        if name.contains("/") || name.contains("\\") { return L10n.Files.nameHasSeparator }
        if entries.contains(where: { $0.name == name && $0.path != entry.path }) {
            return L10n.Files.nameExists
        }
        return nil
    }

    // MARK: - New File / New Folder (validated, confirmation required)

    public func requestCreation(of kind: EntryCreationKind) {
        pendingCreationKind = kind
        pendingCreationError = nil
        onChange?()
    }

    public func cancelCreation() {
        pendingCreationKind = nil
        pendingCreationError = nil
        onChange?()
    }

    /// Validates the name, creates the entry in the current directory through the
    /// backend and refreshes the listing on success. On any failure the prompt
    /// stays open with `pendingCreationError` set and the directory untouched.
    public func confirmCreation(named name: String) async {
        guard let kind = pendingCreationKind else { return }
        do {
            try RemoteEntryName.validate(name)
        } catch let error as RemoteEntryNameError {
            pendingCreationError = error.message
            onChange?()
            return
        } catch {
            pendingCreationError = L10n.Files.thatNameNotAllowed
            onChange?()
            return
        }
        let directory = currentPath
        do {
            let entry: RemoteEntry
            switch kind {
            case .file:
                entry = try await backend.createFile(named: name, inDirectory: directory)
            case .directory:
                entry = try await backend.createDirectory(named: name, inDirectory: directory)
            }
            pendingCreationKind = nil
            pendingCreationError = nil
            lastCreatedEntry = entry
        } catch {
            pendingCreationError = Self.creationMessage(for: error)
            onChange?()
            return
        }
        await load(directory)
    }

    public static func creationMessage(for error: Error) -> String {
        if let error = error as? RemoteEntryCreationError { return error.message }
        if let error = error as? RemoteEntryNameError { return error.message }
        return L10n.Files.couldNotCreate
    }

    // MARK: - Delete (confirmation required, identified by name)

    public func requestDelete(_ entry: RemoteEntry) {
        pendingDelete = entry
        onChange?()
    }

    public func cancelDelete() {
        pendingDelete = nil
        onChange?()
    }

    public func confirmDelete() async {
        guard let entry = pendingDelete else { return }
        do {
            try await backend.delete(entry)
        } catch {
            state = .failed(message: String(describing: error))
            pendingDelete = nil
            onChange?()
            return
        }
        pendingDelete = nil
        await refresh()
    }

    // MARK: - Transfers (progress + cancel)

    public func cancelTransfer() {
        transferTask?.cancel()
    }

    public func startUpload(local: URL, total: Int64? = nil) async {
        let directory = currentPath
        let name = local.lastPathComponent
        transferState = .active(BrowserTransferProgress(kind: .upload, name: name, doneBytes: 0, totalBytes: total))
        onChange?()
        let backend = self.backend
        let task = Task { @MainActor [weak self] in
            do {
                guard let self else { return }
                let box = WeakBrowserModel(self)
                try await backend.upload(local: local, toDirectory: directory, progress: { done in
                    let model = box.value
                    Task { @MainActor in if let model { model.updateTransfer(doneBytes: done) } }
                })
                if Task.isCancelled {
                    self.transferState = .cancelled
                } else {
                    self.transferState = .completed(name: name)
                    self.onChange?()
                    if self.currentPath == directory { await self.refresh() }
                    return
                }
            } catch is CancellationError {
                self?.transferState = .cancelled
            } catch {
                self?.transferState = .failed(message: String(describing: error))
            }
            self?.onChange?()
        }
        transferTask = task
        await task.value
        transferTask = nil
    }

    public func startDownload(_ entry: RemoteEntry, toLocal: URL) async {
        let name = entry.name
        transferState = .active(BrowserTransferProgress(kind: .download, name: name, doneBytes: 0, totalBytes: entry.size.map(Int64.init)))
        onChange?()
        let backend = self.backend
        let task = Task { @MainActor [weak self] in
            do {
                guard let self else { return }
                let box = WeakBrowserModel(self)
                let result = try await backend.download(remotePath: entry.path, toLocal: toLocal, progress: { done in
                    let model = box.value
                    Task { @MainActor in if let model { model.updateTransfer(doneBytes: done) } }
                })
                if Task.isCancelled {
                    self.transferState = .cancelled
                } else {
                    self.lastDownloadedURL = result
                    self.transferState = .completed(name: name)
                }
            } catch is CancellationError {
                self?.transferState = .cancelled
            } catch {
                self?.transferState = .failed(message: String(describing: error))
            }
            self?.onChange?()
        }
        transferTask = task
        await task.value
        transferTask = nil
    }

    private func updateTransfer(doneBytes: Int64) {
        if case .active(var p) = transferState {
            p.doneBytes = doneBytes
            transferState = .active(p)
            onChange?()
        }
    }

    // MARK: - Sorting / icons / formatting

    public static func sorted(_ entries: [RemoteEntry], key: BrowserSort, ascending: Bool) -> [RemoteEntry] {
        entries.sorted { a, b in
            let aDir = a.isDirectory ? 0 : 1
            let bDir = b.isDirectory ? 0 : 1
            if aDir != bDir { return aDir < bDir }
            var order: ComparisonResult
            switch key {
            case .name:
                order = a.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale.current)
                    .compare(b.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale.current))
            case .size:
                order = (a.size ?? 0) < (b.size ?? 0) ? .orderedAscending : ((a.size ?? 0) > (b.size ?? 0) ? .orderedDescending : .orderedSame)
            case .date:
                order = (a.modified ?? .distantPast).compare(b.modified ?? .distantPast)
            }
            if order == .orderedSame { return a.name < b.name }
            return ascending ? order == .orderedAscending : order == .orderedDescending
        }
    }

    public static func iconSymbol(for entry: RemoteEntry) -> String {
        if entry.isDirectory { return "folder" }
        if entry.kind == .symlink { return "link" }
        return iconSymbol(forName: entry.name)
    }

    public static func iconSymbol(forName name: String) -> String {
        let ext = (name as NSString).pathExtension.lowercased()
        switch ext {
        case "jpg", "jpeg", "png", "gif", "heic", "webp", "tiff", "bmp":
            return "photo"
        case "mov", "mp4", "m4v", "mkv", "avi":
            return "film"
        case "mp3", "wav", "m4a", "aac", "flac", "ogg":
            return "music.note"
        case "zip", "gz", "tar", "bz2", "xz", "7z", "rar":
            return "archivebox"
        case "swift", "js", "ts", "py", "go", "rs", "c", "h", "cpp", "java", "rb", "sh", "html", "css", "json", "md", "txt", "rtf", "log", "yml", "yaml", "toml":
            return "doc.text"
        case "pdf":
            return "doc.richtext"
        default:
            return "doc"
        }
    }

    public static func formattedSize(_ bytes: UInt64) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        if bytes < 1024 * 1024 { return "\(bytes / 1024) KB" }
        if bytes < 1024 * 1024 * 1024 { return "\(bytes / (1024 * 1024)) MB" }
        let tenths = (bytes * 10) / (1024 * 1024 * 1024)
        return "\(tenths / 10).\(tenths % 10) GB"
    }

    public static func detailText(for entry: RemoteEntry) -> String {
        var parts: [String] = []
        if let size = entry.size { parts.append(formattedSize(size)) }
        if let modified = entry.modified {
            parts.append(formattedDate(modified))
        }
        return parts.joined(separator: "  ")
    }

    /// The row's tabular metadata: `size · modified` (empty for folders without either).
    public static func metadataText(for entry: RemoteEntry) -> String {
        var parts: [String] = []
        if let size = entry.size { parts.append(formattedSize(size)) }
        if let modified = entry.modified { parts.append(formattedDate(modified)) }
        return parts.joined(separator: " · ")
    }

    /// Row metadata with each unit kept together: non-breaking spaces inside `3 MB` and the date/time,
    /// non-breaking hyphens in the date, so a wrapped row breaks only at the ` · ` separator.
    public static func rowMetadataText(for entry: RemoteEntry) -> String {
        var parts: [String] = []
        if let size = entry.size {
            parts.append(formattedSize(size).replacingOccurrences(of: " ", with: "\u{00A0}"))
        }
        if let modified = entry.modified {
            parts.append(
                formattedDate(modified)
                    .replacingOccurrences(of: " ", with: "\u{00A0}")
                    .replacingOccurrences(of: "-", with: "\u{2011}"))
        }
        return parts.joined(separator: " · ")
    }

    private static func formattedDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }
}

/// Adapter over `ShinFiles` listing/transfer. Rename/delete have no
/// `ShinFiles` backend yet, so the integrator supplies SFTP closures.
public struct ShinFilesBrowserBackend<B: RemoteDirectoryBackend & TransferBackend & RemoteEntryCreationBackend>: FileBrowserBackend {
    public let lister: DirectoryLister<B>
    public let transfer: FileTransfer<B>
    public let renameImpl: @Sendable (RemoteEntry, String) async throws -> Void
    public let deleteImpl: @Sendable (RemoteEntry) async throws -> Void
    private let creator: RemoteEntryCreator<B>

    public init(backend: B, includeHidden: Bool = false,
                rename: @escaping @Sendable (RemoteEntry, String) async throws -> Void,
                delete: @escaping @Sendable (RemoteEntry) async throws -> Void) {
        self.lister = DirectoryLister(backend: backend)
        self.transfer = FileTransfer(backend: backend)
        self.renameImpl = rename
        self.deleteImpl = delete
        self.creator = RemoteEntryCreator(backend: backend)
    }

    public func list(_ path: String, includeHidden: Bool) async throws -> DirectoryListing {
        try await lister.load(path, includeHidden: includeHidden)
    }
    public func rename(_ entry: RemoteEntry, to newName: String) async throws { try await renameImpl(entry, newName) }
    public func delete(_ entry: RemoteEntry) async throws { try await deleteImpl(entry) }
    public func upload(local: URL, toDirectory: String, progress: @escaping @Sendable (Int64) -> Void) async throws {
        _ = try await transfer.upload(local: local, toDirectory: toDirectory, progress: { progress(Int64($0)) })
    }
    public func download(remotePath: String, toLocal: URL, progress: @escaping @Sendable (Int64) -> Void) async throws -> URL {
        let outcome = try await transfer.download(remotePath: remotePath, toLocal: toLocal, progress: { progress(Int64($0)) })
        switch outcome {
        case .completed(let destination): return URL(fileURLWithPath: destination)
        case .skipped(let destination): return URL(fileURLWithPath: destination)
        }
    }
    public func createFile(named name: String, inDirectory directory: String) async throws -> RemoteEntry {
        try await creator.createFile(named: name, in: directory)
    }
    public func createDirectory(named name: String, inDirectory directory: String) async throws -> RemoteEntry {
        try await creator.createDirectory(named: name, in: directory)
    }
}

private final class WeakBrowserModel: @unchecked Sendable {
    weak var value: FileBrowserModel?
    init(_ value: FileBrowserModel) { self.value = value }
}
