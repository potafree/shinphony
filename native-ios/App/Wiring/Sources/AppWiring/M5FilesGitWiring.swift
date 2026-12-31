import AppCore
import FilesUI
import Foundation
import GitUI
import Sessions
import ShinConnect
import ShinFiles
import ShinFilesSSH
import ShinGit
import ShinKit
import ShinModels
import ShinSSH
import ShinStore
import TerminalScreen

/// Lazily resolves a remote home directory and caches it once per backend instance, so a `~/` path does not
/// round-trip `realPath(".")` on every read.
final class SFTPResolvedHome: @unchecked Sendable {
    private let lock = NSLock()
    private var cached: String?
    private let resolve: @Sendable () async throws -> String

    init(resolve: @escaping @Sendable () async throws -> String) {
        self.resolve = resolve
    }

    func value() async throws -> String {
        if let cached = lock.withLock({ cached }) { return cached }
        let resolved = try await resolve()
        lock.withLock { cached = resolved }
        return resolved
    }
}

/// The Files workspace over a real SFTP subsystem: browse, rename, delete, upload/download and preview/edit.
public struct SFTPFileBackend<B: RemoteDirectoryBackend & TransferBackend>: FileBrowserBackend, FilePreviewBackend {
    public typealias Read = @Sendable (String, Int) async throws -> Data
    public typealias Write = @Sendable (Data, String) async throws -> Void
    public typealias Create = @Sendable (String) async throws -> Void
    public typealias Rename = @Sendable (RemoteEntry, String) async throws -> Void
    public typealias Delete = @Sendable (RemoteEntry) async throws -> Void
    public typealias CreateEntry = @Sendable (String, String) async throws -> RemoteEntry
    public typealias Stat = @Sendable (String) async throws -> RemoteEntry

    private let lister: DirectoryLister<B>
    private let transfer: FileTransfer<B>
    private let readImpl: Read
    private let writeImpl: Write
    private let createImpl: Create
    private let renameImpl: Rename
    private let deleteImpl: Delete
    private let createFileEntryImpl: CreateEntry?
    private let createDirectoryEntryImpl: CreateEntry?
    private let statImpl: Stat?
    private let home: SFTPResolvedHome

    public init(
        backend: B,
        read: @escaping Read,
        write: @escaping Write,
        create: @escaping Create,
        rename: @escaping Rename,
        delete: @escaping Delete,
        createFileEntry: CreateEntry? = nil,
        createDirectoryEntry: CreateEntry? = nil,
        stat: Stat? = nil
    ) {
        lister = DirectoryLister(backend: backend)
        transfer = FileTransfer(backend: backend)
        readImpl = read
        writeImpl = write
        createImpl = create
        renameImpl = rename
        deleteImpl = delete
        createFileEntryImpl = createFileEntry
        createDirectoryEntryImpl = createDirectoryEntry
        statImpl = stat
        home = SFTPResolvedHome { try await backend.realPath(".") }
    }

    public func list(_ path: String, includeHidden: Bool) async throws -> DirectoryListing {
        try await lister.load(path, includeHidden: includeHidden)
    }

    public func rename(_ entry: RemoteEntry, to newName: String) async throws {
        try await renameImpl(entry, newName)
    }

    public func delete(_ entry: RemoteEntry) async throws {
        try await deleteImpl(entry)
    }

    public func upload(local: URL, toDirectory: String, progress: @escaping @Sendable (Int64) -> Void) async throws {
        _ = try await transfer.upload(
            local: local, toDirectory: toDirectory,
            progress: { progress(Int64($0)) }, conflictPolicy: { _ in .replace })
    }

    public func download(remotePath: String, toLocal: URL, progress: @escaping @Sendable (Int64) -> Void) async throws -> URL {
        let outcome = try await transfer.download(
            remotePath: remotePath, toLocal: toLocal,
            progress: { progress(Int64($0)) }, conflictPolicy: { _ in .replace })
        switch outcome {
        case let .completed(destination), let .skipped(destination):
            return URL(fileURLWithPath: destination)
        }
    }

    public func credential() async throws -> String? { nil }

    public func readBytes(path: String, secret: String?) async throws -> Data {
        let resolved = try await resolvedPath(path)
        return try await readImpl(resolved, 16 << 20)
    }

    /// #958 F7: what is at `path` (`~` expanded, symlinks followed); a missing file is `FilePreviewError.notFound`.
    public func stat(path: String) async throws -> RemoteEntry {
        guard let statImpl else { throw FilePreviewError.statUnavailable }
        let resolved = try await resolvedPath(path)
        return try await statImpl(resolved)
    }

    public func writeText(path: String, content: String, secret: String?) async throws {
        let resolved = try await resolvedPath(path)
        try await writeImpl(Data(content.utf8), resolved)
    }

    public func createFile(path: String, secret: String?) async throws {
        let resolved = try await resolvedPath(path)
        try await createImpl(resolved)
    }

    /// `~/...` is expanded against the server's home before any single-file SFTP call.
    private func resolvedPath(_ path: String) async throws -> String {
        guard path == "~" || path.hasPrefix("~/") else { return path }
        return RemotePath.expandingHome(path, home: try await home.value())
    }

    public func createFile(named name: String, inDirectory directory: String) async throws -> RemoteEntry {
        guard let createFileEntryImpl else { throw RemoteEntryCreationError.unsupported }
        return try await createFileEntryImpl(name, try await resolvedPath(directory))
    }

    public func createDirectory(named name: String, inDirectory directory: String) async throws -> RemoteEntry {
        guard let createDirectoryEntryImpl else { throw RemoteEntryCreationError.unsupported }
        return try await createDirectoryEntryImpl(name, try await resolvedPath(directory))
    }

    public static func browserBackend(client: SFTPClient) -> ShinFilesBrowserBackend<SFTPRemoteBackend> {
        let remote = SFTPRemoteBackend(client: client)
        return ShinFilesBrowserBackend(
            backend: remote,
            rename: { entry, newName in
                try await client.rename(entry.path, to: RemotePath.sibling(entry.path, newName))
            },
            delete: { entry in
                if entry.isDirectory {
                    try await client.removeDirectory(entry.path)
                } else {
                    try await client.remove(entry.path)
                }
            })
    }

    public static func client(_ client: SFTPClient) -> SFTPFileBackend<SFTPRemoteBackend> {
        let remote = SFTPRemoteBackend(client: client)
        let creator = RemoteEntryCreator(backend: remote)
        return SFTPFileBackend<SFTPRemoteBackend>(
            backend: remote,
            read: { path, limit in try await client.read(path, limit: limit) },
            write: { data, path in try await client.write(data, to: path, replaceExisting: true) },
            create: { path in
                try await client.createExclusively(path, contents: AsyncThrowingStream { continuation in
                    continuation.finish()
                })
            },
            rename: { entry, newName in
                try await client.rename(entry.path, to: RemotePath.sibling(entry.path, newName))
            },
            delete: { entry in
                if entry.isDirectory {
                    try await client.removeDirectory(entry.path)
                } else {
                    try await client.remove(entry.path)
                }
            },
            createFileEntry: { name, directory in try await creator.createFile(named: name, in: directory) },
            createDirectoryEntry: { name, directory in try await creator.createDirectory(named: name, in: directory) },
            stat: { path in
                do {
                    let attributes = try await client.attributes(path, followSymlinks: true)
                    return M5FileStat.entry(path: path, attributes: attributes)
                } catch SFTPError.status(let code, _) where code == .noSuchFile {
                    throw FilePreviewError.notFound(path)
                }
            })
    }
}

/// U17 root history and the Files→Git root handoff.
public enum M5RootHistory {
    /// The stored remote shell platform of a server ("Windows", "Linux", …), or nil when it was never detected.
    public static func serverPlatform(serverID: String, defaults: DefaultsStore) async -> String? {
        await ServerPlatformStore.read(serverID: serverID, defaults: defaults)
    }

    public static func load(defaults: DefaultsStore) async -> FilesRootHistory {
        await DefaultsDirectoryRecents(defaults: defaults).loadHistory()
    }

    public static func startPath(defaults: DefaultsStore, serverID: String, workspacePath: String? = nil) async -> String {
        let history = await load(defaults: defaults)
        if let root = history.mostRecentRoot(forServer: serverID) { return root }
        if let workspacePath, !workspacePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return workspacePath
        }
        return "~"
    }

    public static func record(defaults: DefaultsStore, serverID: String, path: String) async {
        let recents = DefaultsDirectoryRecents(defaults: defaults)
        var history = await recents.loadHistory()
        history = history.recording(serverId: serverID, rootPath: path)
        await recents.saveHistory(history)
    }

    public static func gitRoot(forFilesRoot root: String, isWindows: Bool) -> String {
        GitRootHandoff.fromDirectoryMenu(directory: root, isWindows: isWindows).gitRoot
    }
}

/// The NR-36 persistent shell channel over a `ByteChannel` (`/bin/sh` on the signed-in connection): framed commands
/// run serially and a broken channel is reopened by `PersistentCommandRunner` on the next command.
public final class ChainPersistentShellChannel: PersistentShellChannel, @unchecked Sendable {
    private let channel: any ByteChannel
    private let outbox: AsyncStream<Data>
    private let outboxContinuation: AsyncStream<Data>.Continuation
    private let lock = NSLock()
    private var dataHandler: (@Sendable (Data) -> Void)?
    private var stderrHandler: (@Sendable (Data) -> Void)?
    private var closeHandler: (@Sendable (SidebandChannelClose) -> Void)?
    private var tasks: [Task<Void, Never>] = []
    private var closed = false
    private var finished = false

    public init(channel: any ByteChannel) {
        self.channel = channel
        (outbox, outboxContinuation) = AsyncStream.makeStream(of: Data.self)
    }

    public func installHandlers(
        onData: @escaping @Sendable (Data) -> Void,
        onStderr: @escaping @Sendable (Data) -> Void,
        onClose: @escaping @Sendable (SidebandChannelClose) -> Void
    ) {
        lock.lock()
        dataHandler = onData
        stderrHandler = onStderr
        closeHandler = onClose
        guard tasks.isEmpty else { lock.unlock(); return }
        let channel = self.channel
        let outbox = self.outbox
        tasks.append(Task { [weak self] in
            do {
                for await chunk in outbox { try await channel.write(chunk) }
            } catch {
                self?.finish(.failed("\(error)"))
            }
        })
        tasks.append(Task { [weak self] in
            do {
                for try await chunk in channel.output { self?.deliverData(chunk) }
            } catch {
                self?.finish(.failed("\(error)"))
                return
            }
            self?.finish(.ended)
        })
        tasks.append(Task { [weak self] in
            do {
                for try await chunk in channel.errors { self?.deliverStderr(chunk) }
            } catch {
                self?.finish(.failed("\(error)"))
            }
        })
        tasks.append(Task { [weak self] in
            _ = await channel.exitStatus()
            self?.finish(.ended)
        })
        lock.unlock()
    }

    public func send(_ data: Data) throws {
        let allowed = lock.withLock { !closed }
        guard allowed else { throw SidebandError.closed }
        outboxContinuation.yield(data)
    }

    public func close() {
        let wasClosed: Bool = lock.withLock {
            if closed { return true }
            closed = true
            return false
        }
        guard !wasClosed else { return }
        outboxContinuation.finish()
        let active = lock.withLock { () -> [Task<Void, Never>] in
            let copy = tasks
            tasks = []
            return copy
        }
        active.forEach { $0.cancel() }
        let channel = self.channel
        Task { await channel.close() }
        finish(.ended)
    }

    private func deliverData(_ data: Data) {
        let handler = lock.withLock { dataHandler }
        handler?(data)
    }

    private func deliverStderr(_ data: Data) {
        let handler = lock.withLock { stderrHandler }
        handler?(data)
    }

    private func finish(_ close: SidebandChannelClose) {
        let handler: (@Sendable (SidebandChannelClose) -> Void)? = lock.withLock {
            if finished { return nil }
            finished = true
            return closeHandler
        }
        handler?(close)
    }
}

/// Git workspace wiring over `ShinGit.GitClient` on the persistent command runner (NR-36).
@MainActor public enum M5GitWiring {
    public static func model(service: any GitServicing, root: String) -> GitWorkspaceModel {
        GitWorkspaceModel(service: service, root: root, authorize: { true })
    }

    public static func runner(opener: @escaping PersistentCommandRunner.Opener) -> PersistentCommandRunner {
        PersistentCommandRunner(open: opener, defaultTimeout: 15)
    }
}

/// Where the active terminal workspace sends Files and Git.
public enum M5ToolDestination: Equatable, Sendable {
    case terminal
    case files(serverID: String, startPath: String)
    case git(serverID: String, root: String)
    case unavailable
}

/// The coordinator's route for the tool switch: the front session names the server; U17 names the root; a Windows
/// host keeps its path separators through the Files→Git handoff.
@MainActor public final class M5ToolCoordinator {
    private let frontSession: @MainActor () -> OpenSession?
    private let servers: @MainActor () -> [ServerProfile]
    private let defaults: DefaultsStore

    public init(
        frontSession: @escaping @MainActor () -> OpenSession?,
        servers: @escaping @MainActor () -> [ServerProfile],
        defaults: DefaultsStore
    ) {
        self.frontSession = frontSession
        self.servers = servers
        self.defaults = defaults
    }

    public func destination(for tool: TerminalTool) async -> M5ToolDestination {
        guard tool != .terminal else { return .terminal }
        guard let session = frontSession(),
              let server = servers().first(where: { $0.id == session.serverID }) else { return .unavailable }
        let history = await M5RootHistory.load(defaults: defaults)
        let workspace = server.workspacePath?.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = (workspace?.isEmpty == false ? workspace : nil)
        switch tool {
        case .terminal:
            return .terminal
        case .files:
            let start = history.mostRecentRoot(forServer: server.id) ?? fallback ?? "~"
            return .files(serverID: server.id, startPath: start)
        case .git:
            let filesRoot = history.mostRecentRoot(forServer: server.id) ?? fallback ?? "."
            let isWindows = await platform(for: server.id)?.caseInsensitiveCompare("Windows") == .orderedSame
            return .git(serverID: server.id, root: M5RootHistory.gitRoot(forFilesRoot: filesRoot, isWindows: isWindows))
        }
    }

    private func platform(for serverID: String) async -> String? {
        await M5RootHistory.serverPlatform(serverID: serverID, defaults: defaults)
    }
}

// MARK: - #958 stat and #960 self-healing SFTP

/// `SFTPAttributes` of a `stat` as the `RemoteEntry` the preview and the link router use.
public enum M5FileStat {
    public static func entry(path: String, attributes: SFTPAttributes) -> RemoteEntry {
        let kind: RemoteEntryKind
        switch attributes.type {
        case .directory: kind = .directory
        case .regular: kind = .file
        case .symlink: kind = .symlink
        case .other, nil: kind = .other
        }
        return RemoteEntry(
            name: RemotePath.fileName(path), path: path, kind: kind, size: attributes.size,
            modified: attributes.modified, permissions: attributes.permissions)
    }
}

/// #960: which failures mean the SFTP channel (or the SSH connection under it) is dead, as opposed to an answer from
/// the server about one file (no such file, permission denied), which a new channel would only repeat.
public enum M5FilesTransport {
    /// SSH_FX_NO_CONNECTION / SSH_FX_CONNECTION_LOST.
    static let lostCodes: Set<UInt32> = [6, 7]

    public static func isDeadChannel(_ error: Error) -> Bool {
        switch error {
        case is CancellationError: return false
        case is SSHError: return true
        case let sftp as SFTPError:
            if case let .status(code, _) = sftp { return lostCodes.contains(code.rawValue) }
            return false
        case let posix as POSIXError:
            return [.ECONNRESET, .EPIPE, .ENOTCONN, .ETIMEDOUT, .ECONNABORTED, .ENETDOWN, .ENETRESET, .EHOSTUNREACH]
                .contains(posix.code)
        default:
            return false
        }
    }
}

/// #960: a lazily opened tool object (an SFTP client and its Files backends) that heals itself. A dead channel is
/// dropped and replaced once, opened `fresh` (the tool's pooled connection evicted and re-ensured with `.retry`);
/// `invalidate()` (Retry) makes the next call open a fresh one too. Concurrent calls share one open.
public actor M5SelfHealingTool<Tool: AnyObject & Sendable> {
    public typealias Open = @Sendable (_ fresh: Bool) async throws -> Tool

    private let openTool: Open
    private let isDead: @Sendable (Error) -> Bool
    private var cached: Tool?
    private var opening: Task<Tool, Error>?
    private var nextFresh = false
    public private(set) var opens = 0

    public init(isDead: @escaping @Sendable (Error) -> Bool = M5FilesTransport.isDeadChannel, open: @escaping Open) {
        self.openTool = open
        self.isDead = isDead
    }

    /// Runs `body` on the live tool; a dead channel is replaced and `body` runs once more on the new one.
    public nonisolated func run<T: Sendable>(_ body: @Sendable (Tool) async throws -> T) async throws -> T {
        let tool = try await current(fresh: false)
        do {
            return try await body(tool)
        } catch {
            guard isDead(error) else { throw error }
            await drop(tool)
            let replacement = try await current(fresh: true)
            return try await body(replacement)
        }
    }

    /// The transport under the cached tool was replaced (a lease dialled again): the next call opens a new tool
    /// on it, without evicting the new transport.
    public func forget() {
        cached = nil
    }

    /// Retry: forget the cached tool; the next call opens a new one `fresh` (the pooled connection is evicted and
    /// dialled again), so an explicit Retry never reuses a stale half-open connection.
    public func invalidate() {
        cached = nil
        nextFresh = true
    }

    private func drop(_ tool: Tool) {
        if cached === tool { cached = nil }
    }

    private func current(fresh: Bool) async throws -> Tool {
        if let cached { return cached }
        if let opening { return try await opening.value }
        let openTool = self.openTool
        let useFresh = fresh || nextFresh
        nextFresh = false
        let task = Task { try await openTool(useFresh) }
        opening = task
        opens += 1
        do {
            let tool = try await task.value
            opening = nil
            cached = tool
            return tool
        } catch {
            opening = nil
            throw error
        }
    }
}

/// The two Files seams over one SFTP client, rebuilt together when the client is replaced.
public final class M5FilesBundle: Sendable {
    public let browser: any FileBrowserBackend
    public let preview: any FilePreviewBackend

    public init(browser: any FileBrowserBackend, preview: any FilePreviewBackend) {
        self.browser = browser
        self.preview = preview
    }

    public static func sftp(_ client: SFTPClient) -> M5FilesBundle {
        M5FilesBundle(
            browser: SFTPFileBackend<SFTPRemoteBackend>.browserBackend(client: client),
            preview: SFTPFileBackend<SFTPRemoteBackend>.client(client))
    }
}

/// #960: the Files browser and preview over a self-healing SFTP client. Every call (list, stat, read, write, …) runs
/// on the live client; a dead channel after a roam, lock-screen wake or SSH reconnect is replaced instead of failing
/// every Retry forever. Mutations are not replayed on a new channel unless the failure was the channel itself.
///
/// PW-D2 (#979, D6): `hold` takes a scoped lease on the computer's `.transfer` transport for each call, so an
/// in-flight read or atomic save keeps its transport (also inside the background grace) and the transport closes after
/// its idle time once nothing runs. A lease that had to dial a new transport drops the cached client first.
public struct M5ReconnectingFileBackend: FileBrowserBackend, FilePreviewBackend {
    /// Starts one scoped lease; returns whether it reused the live transport and how to release it.
    public typealias Hold = @Sendable () async -> (reused: Bool, release: @Sendable () async -> Void)?

    public let tool: M5SelfHealingTool<M5FilesBundle>
    private let hold: Hold?

    public init(tool: M5SelfHealingTool<M5FilesBundle>, hold: Hold? = nil) {
        self.tool = tool
        self.hold = hold
    }

    private func run<T: Sendable>(_ body: @escaping @Sendable (M5FilesBundle) async throws -> T) async throws -> T {
        guard let hold else { return try await tool.run(body) }
        let lease = await hold()
        if lease?.reused == false { await tool.forget() }
        do {
            let value = try await tool.run(body)
            await lease?.release()
            return value
        } catch {
            await lease?.release()
            throw error
        }
    }

    public func reconnect() async {
        await tool.invalidate()
    }

    public func reconnectPreview() async {
        await tool.invalidate()
    }

    // MARK: FileBrowserBackend

    public func list(_ path: String, includeHidden: Bool) async throws -> DirectoryListing {
        try await run { try await $0.browser.list(path, includeHidden: includeHidden) }
    }

    public func rename(_ entry: RemoteEntry, to newName: String) async throws {
        try await run { try await $0.browser.rename(entry, to: newName) }
    }

    public func delete(_ entry: RemoteEntry) async throws {
        try await run { try await $0.browser.delete(entry) }
    }

    public func upload(local: URL, toDirectory: String, progress: @escaping @Sendable (Int64) -> Void) async throws {
        try await run { try await $0.browser.upload(local: local, toDirectory: toDirectory, progress: progress) }
    }

    public func download(remotePath: String, toLocal: URL, progress: @escaping @Sendable (Int64) -> Void) async throws -> URL {
        try await run { try await $0.browser.download(remotePath: remotePath, toLocal: toLocal, progress: progress) }
    }

    public func createFile(named name: String, inDirectory directory: String) async throws -> RemoteEntry {
        try await run { try await $0.browser.createFile(named: name, inDirectory: directory) }
    }

    public func createDirectory(named name: String, inDirectory directory: String) async throws -> RemoteEntry {
        try await run { try await $0.browser.createDirectory(named: name, inDirectory: directory) }
    }

    // MARK: FilePreviewBackend

    public func credential() async throws -> String? { nil }

    public func readBytes(path: String, secret: String?) async throws -> Data {
        try await run { try await $0.preview.readBytes(path: path, secret: secret) }
    }

    public func writeText(path: String, content: String, secret: String?) async throws {
        try await run { try await $0.preview.writeText(path: path, content: content, secret: secret) }
    }

    public func createFile(path: String, secret: String?) async throws {
        try await run { try await $0.preview.createFile(path: path, secret: secret) }
    }

    public func stat(path: String) async throws -> RemoteEntry {
        try await run { try await $0.preview.stat(path: path) }
    }
}

// MARK: - #958 terminal file links: tmux probe, stat-first routing

/// The tap-time tmux read of the active pane: `(pane_current_path, pane_current_command)`.
public enum M5TmuxForegroundProbe {
    public static func command(session: String) -> String {
        "\(TmuxProvider.pathPreamble)tmux display-message -p -t \(TmuxProvider.quote(session)) "
            + "'#{pane_current_path}\t#{pane_current_command}' 2>/dev/null"
    }

    public static func parse(_ output: String) -> TerminalForegroundSnapshot? {
        guard let line = output.split(whereSeparator: \.isNewline).first(where: { $0.contains("\t") }) else { return nil }
        let parts = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        let cwd = parts[0].trimmingCharacters(in: .whitespaces)
        let program = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : ""
        guard !cwd.isEmpty || !program.isEmpty else { return nil }
        return TerminalForegroundSnapshot(cwd: cwd.isEmpty ? nil : cwd, program: program.isEmpty ? nil : program)
    }
}

/// A file link as the app routes it (mapped from `TerminalFileLinkRequest`).
public struct M5FileLinkRequest: Equatable, Sendable {
    public enum Intent: Equatable, Sendable {
        case open
        case showInFiles
    }

    /// The path as printed, anchor stripped.
    public var printed: String
    public var lineRange: TerminalPathLineRange?
    public var isDirectoryHint: Bool
    public var intent: Intent

    public init(printed: String, lineRange: TerminalPathLineRange?, isDirectoryHint: Bool, intent: Intent) {
        self.printed = printed
        self.lineRange = lineRange
        self.isDirectoryHint = isDirectoryHint
        self.intent = intent
    }

    /// Relative without `./` / `../` (git prints repo-root-relative paths): the ones whose parents are tried too.
    public var isBareRelative: Bool {
        let path = printed.replacingOccurrences(of: "\\", with: "/")
        if path.hasPrefix("/") || path == "~" || path.hasPrefix("~/") || path.hasPrefix("./") || path.hasPrefix("../") {
            return false
        }
        let chars = Array(path)
        return !(chars.count >= 2 && chars[0].isLetter && chars[1] == ":")
    }

    public var lineTarget: FilePreviewLineTarget? {
        lineRange.map { FilePreviewLineTarget(start: $0.start, end: $0.end) }
    }
}

/// Where a tap-time file link goes, decided before any sheet is shown (F7: `stat` first).
public enum M5FileLinkOutcome: Equatable, Sendable {
    /// The session is on another machine now (ssh, a container, a changed OSC 7 host): Copy / Browse only.
    case remoteJump(printed: String)
    /// A federated terminal whose machine is not a saved computer: say so; nothing is read from the hub.
    case unpaired(machine: String, hubServerID: String, printed: String)
    /// Show `path` in Files (selecting `highlight` when set); no preview sheet.
    case directory(serverID: String, path: String, highlight: String?)
    /// Preview this stat'ed file (its size decides Too Large before any byte is read).
    case file(serverID: String, entry: RemoteEntry, lineTarget: FilePreviewLineTarget?)
    /// Nothing at the path or at up to 3 parents: read-only Not Found naming the resolved path.
    case notFound(serverID: String, path: String)
    /// `stat` failed for another reason (permission, connection).
    case failed(serverID: String, path: String, message: String)
}

/// #958 F7: resolves a tapped file link to an outcome with `stat` before anything is presented. Every tap (and
/// `cancel()`, on page close) starts a new generation; an answer that arrives for an older one returns nil, so a late
/// `stat` never switches tools or presents a phantom sheet.
@MainActor
public final class M5TerminalLinkFlow {
    public typealias Stat = @Sendable (_ serverID: String, _ path: String) async throws -> RemoteEntry
    public typealias Context = @MainActor () async -> (cwd: TerminalCwdResolution, routing: FederatedServerResolution)

    /// Parents tried for a bare relative path that is not found (git diff paths from a nested `cwd`).
    public static let maxParentRetries = 3

    public private(set) var generation: UInt64 = 0

    public init() {}

    /// Supersedes every answer still on its way.
    public func cancel() {
        generation &+= 1
    }

    public func resolve(_ request: M5FileLinkRequest, context: Context, stat: Stat) async -> M5FileLinkOutcome? {
        generation &+= 1
        let gen = generation
        let (cwd, routing) = await context()
        guard gen == generation else { return nil }
        let serverID: String
        switch routing {
        case let .local(id), let .peer(id, _):
            serverID = id
        case let .unpaired(machine, hub), let .needsCoreIdRead(machine, hub, _):
            return .unpaired(machine: machine, hubServerID: hub, printed: request.printed)
        }
        let candidates: [String]
        switch Self.candidates(for: request, cwd: cwd) {
        case .none:
            return .remoteJump(printed: request.printed)
        case let .some(paths):
            candidates = paths
        }
        guard let primary = candidates.first else { return .remoteJump(printed: request.printed) }
        if request.isDirectoryHint {
            return .directory(serverID: serverID, path: primary, highlight: nil)
        }
        var missing: String?
        for path in candidates {
            do {
                let found = try await stat(serverID, path)
                guard gen == generation else { return nil }
                if found.isDirectory {
                    return .directory(serverID: serverID, path: found.path, highlight: nil)
                }
                if request.intent == .showInFiles {
                    return .directory(serverID: serverID, path: RemotePath.parent(found.path), highlight: found.path)
                }
                return .file(serverID: serverID, entry: found, lineTarget: request.lineTarget)
            } catch FilePreviewError.notFound(let resolved) {
                guard gen == generation else { return nil }
                if missing == nil { missing = resolved }
                continue
            } catch {
                guard gen == generation else { return nil }
                return .failed(serverID: serverID, path: path, message: error.localizedDescription)
            }
        }
        return .notFound(serverID: serverID, path: missing ?? primary)
    }

    /// The resolved path, then (bare relative paths only) the same path under up to 3 parents of `cwd`; nil for a
    /// remote jump.
    public static func candidates(for request: M5FileLinkRequest, cwd: TerminalCwdResolution) -> [String]? {
        guard case let .resolved(resolved) = TerminalPathResolver.resolve(request.printed, cwd: cwd) else { return nil }
        var paths = [resolved.path]
        guard request.isBareRelative, case let .directory(directory, _) = cwd else { return paths }
        let raw = TerminalPathResolver.splitAnchor(request.printed).path
        var parent = TerminalPathResolver.join(directory, onto: "/")
        for _ in 0 ..< maxParentRetries {
            guard parent != "~", parent != "/" else { break }
            let up = RemotePath.parent(parent)
            guard up != parent else { break }
            parent = up
            let candidate = TerminalPathResolver.join(raw, onto: parent)
            if !paths.contains(candidate) { paths.append(candidate) }
        }
        return paths
    }
}

/// A folder for a Files tool that is not mounted yet, and the file to select there.
public struct M5FilesTarget: Equatable, Sendable {
    public var path: String
    public var highlight: String?

    public init(path: String, highlight: String?) {
        self.path = path
        self.highlight = highlight
    }
}

/// #958: the per-session Files state links use: the folder the Files tool last showed (a tap-time `cwd` fallback),
/// a pending link target, and the one link generation. `cleanup(sessionID:)` runs with `cleanupM5Overlays`.
@MainActor
public final class M5SessionFilesState {
    public private(set) var roots: [String: String] = [:]
    public private(set) var pending: [String: M5FilesTarget] = [:]
    public let linkFlow = M5TerminalLinkFlow()

    public init() {}

    public func root(for sessionID: String) -> String? { roots[sessionID] }

    public func setRoot(_ path: String, for sessionID: String) { roots[sessionID] = path }

    public func setPending(_ target: M5FilesTarget, for sessionID: String) { pending[sessionID] = target }

    public func takePending(for sessionID: String) -> M5FilesTarget? { pending.removeValue(forKey: sessionID) }

    /// The page closed: its root and pending target go, and a link still resolving presents nothing.
    public func cleanup(sessionID: String) {
        roots.removeValue(forKey: sessionID)
        pending.removeValue(forKey: sessionID)
        linkFlow.cancel()
    }
}
