import Foundation

public enum AtomicWriteBackendError: Error, Equatable, Sendable {
    case fsyncUnsupported
}

public struct AtomicStat: Sendable, Equatable {
    public var kind: RemoteEntryKind
    public var permissions: UInt32?

    public init(kind: RemoteEntryKind, permissions: UInt32? = nil) {
        self.kind = kind
        self.permissions = permissions
    }
}

public protocol AtomicWriteBackend: Sendable {
    associatedtype Handle: Sendable
    func statForAtomicWrite(_ path: String) async throws -> AtomicStat?
    func openExclusive(_ path: String, permissions: UInt32) async throws -> Handle
    func writeChunk(_ handle: Handle, _ data: Data) async throws
    func fsync(_ handle: Handle) async throws
    func closeHandle(_ handle: Handle) async throws
    func renameReplacing(_ from: String, _ to: String) async throws
    func renameNoReplace(_ from: String, _ to: String) async throws
    func removeFile(_ path: String) async throws
}

public enum AtomicWriter {
    public static func temporaryPath(for path: String) -> String {
        let name = RemotePath.fileName(path)
        let directory: String
        if RemotePath.isWindowsPath(path) {
            let chars = Array(path)
            if let sep = chars.lastIndex(where: { $0 == "/" || $0 == "\\" }) {
                directory = String(chars[...sep])
            } else {
                directory = ""
            }
        } else if let slash = path.lastIndex(of: "/") {
            directory = String(path[...slash])
        } else {
            directory = ""
        }
        var rng = SystemRandomNumberGenerator()
        let suffix = (0..<8).map { _ in String(format: "%02x", UInt8.random(in: 0...255, using: &rng)) }.joined()
        return "\(directory).\(name).shin-\(suffix).tmp"
    }

    public static func write<B: AtomicWriteBackend, S: AsyncSequence>(
        backend: B, path: String, chunks: S, replaceExisting: Bool = false, permissions: UInt32 = 0o644
    ) async throws where S.Element == Data {
        let stat = try await backend.statForAtomicWrite(path)
        if let stat {
            guard replaceExisting else { throw ShinFilesError.fileExists(path) }
            guard stat.kind == .file else { throw ShinFilesError.notRegularFile(path) }
        }
        let temporary = temporaryPath(for: path)
        let tempPermissions = stat?.permissions.map { $0 & 0o7777 } ?? permissions
        let handle = try await backend.openExclusive(temporary, permissions: tempPermissions)
        do {
            for try await chunk in chunks {
                try Task.checkCancellation()
                if !chunk.isEmpty {
                    try await backend.writeChunk(handle, chunk)
                }
            }
            try Task.checkCancellation()
            do {
                try await backend.fsync(handle)
            } catch AtomicWriteBackendError.fsyncUnsupported {}
            try await backend.closeHandle(handle)
            if stat != nil {
                try await backend.renameReplacing(temporary, path)
            } else {
                try await backend.renameNoReplace(temporary, path)
            }
        } catch {
            try? await backend.closeHandle(handle)
            try? await backend.removeFile(temporary)
            throw error
        }
    }
}
