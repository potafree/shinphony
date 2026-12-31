import Foundation
import ShinFiles
import ShinSSH
import ShinStore

private final class M5AttachmentQualityBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: AttachmentQuality
    private var pending: [UUID: Task<Void, Never>] = [:]

    init(_ value: AttachmentQuality) {
        self.value = value
    }

    var current: AttachmentQuality {
        lock.withLock { value }
    }

    var rawValue: String {
        current == .original ? "original" : "smaller"
    }

    func write(_ raw: String, defaults: DefaultsStore, receipt: MigrationReceipt) {
        let next: AttachmentQuality = raw == "original" ? .original : .smaller
        lock.withLock { value = next }
        let id = UUID()
        let task = Task {
            try? await defaults.write(raw, to: DefaultsKeys.attachmentQuality, receipt: receipt)
            self.lock.withLock { _ = self.pending.removeValue(forKey: id) }
        }
        lock.withLock { pending[id] = task }
    }

    func flush() async {
        let tasks = lock.withLock { Array(pending.values) }
        for task in tasks { await task.value }
    }
}

/// U18 remembered upload size, read and written through ShinStore's `shinphony.attachmentQuality.v1` key.
@MainActor public final class M5AttachmentQualityStore {
    private let box: M5AttachmentQualityBox
    private let defaults: DefaultsStore
    private let receipt: MigrationReceipt

    private init(value: AttachmentQuality, defaults: DefaultsStore, receipt: MigrationReceipt) {
        box = M5AttachmentQualityBox(value)
        self.defaults = defaults
        self.receipt = receipt
    }

    public var quality: AttachmentQuality { box.current }

    public static func load(defaults: DefaultsStore, receipt: MigrationReceipt) async -> M5AttachmentQualityStore {
        let stored = await defaults.read(DefaultsKeys.attachmentQuality).value
        return M5AttachmentQualityStore(
            value: stored == "original" ? .original : .smaller, defaults: defaults, receipt: receipt)
    }

    public func store() -> AttachmentQualityStore {
        let box = self.box
        let defaults = defaults
        let receipt = receipt
        return AttachmentQualityStore(
            read: { box.rawValue },
            write: { raw in box.write(raw, defaults: defaults, receipt: receipt) })
    }

    public func flush() async {
        await box.flush()
    }
}

/// NR-52a's upload backend over the signed-in SFTP client: atomic writes and batch cleanup.
public struct SFTPAttachmentBackend: AttachmentUploadBackend {
    public typealias Write = @Sendable (String, AsyncThrowingStream<Data, Error>, @escaping @Sendable (Int) -> Void) async throws -> Void
    public typealias Remove = @Sendable ([String]) async throws -> [String]
    private let writeImpl: Write
    private let removeImpl: Remove
    private let home: SFTPResolvedHome?

    public init(
        write: @escaping Write,
        remove: @escaping Remove,
        resolveHome: (@Sendable () async throws -> String)? = nil
    ) {
        writeImpl = write
        removeImpl = remove
        home = resolveHome.map { SFTPResolvedHome(resolve: $0) }
    }

    public func write(remotePath: String, chunks: AsyncThrowingStream<Data, Error>, progress: @escaping @Sendable (Int) -> Void) async throws {
        try await writeImpl(try await resolvedPath(remotePath), chunks, progress)
    }

    public func remove(remotePaths: [String]) async throws -> [String] {
        var resolved: [String] = []
        resolved.reserveCapacity(remotePaths.count)
        for path in remotePaths { resolved.append(try await resolvedPath(path)) }
        return try await removeImpl(resolved)
    }

    /// `~/...` is expanded against the server's home before any single-file SFTP call; the home is
    /// resolved lazily and cached once per backend. Absolute (and relative) paths never ask for it.
    private func resolvedPath(_ path: String) async throws -> String {
        guard let home, path == "~" || path.hasPrefix("~/") else { return path }
        return RemotePath.expandingHome(path, home: try await home.value())
    }

    public static func client(_ client: SFTPClient) -> SFTPAttachmentBackend {
        SFTPAttachmentBackend(
            write: { path, chunks, progress in
                try await client.write(path, contents: chunks, replaceExisting: true, progress: progress)
            },
            remove: { paths in
                var leftover: [String] = []
                for path in paths {
                    do { try await client.remove(path) } catch { leftover.append(path) }
                }
                return leftover
            },
            resolveHome: { try await client.realPath(".") })
    }
}
