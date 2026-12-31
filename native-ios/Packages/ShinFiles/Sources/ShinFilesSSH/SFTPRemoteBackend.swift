import Foundation
import ShinFiles
import ShinSSH

public final class SFTPRemoteBackend: RemoteDirectoryBackend, TransferBackend, @unchecked Sendable {
    public let client: SFTPClient

    public init(client: SFTPClient) {
        self.client = client
    }

    public func realPath(_ path: String) async throws -> String {
        try await client.realPath(path)
    }

    public func listRaw(_ path: String) async throws -> [RawDirectoryEntry] {
        try await client.list(path).map { entry in
            RawDirectoryEntry(
                name: entry.name,
                kind: Self.kind(entry.attributes.type),
                size: entry.attributes.size,
                modified: entry.attributes.modified,
                permissions: entry.attributes.permissions
            )
        }
    }

    public func remoteFileExists(_ path: String) async throws -> Bool {
        do {
            _ = try await client.attributes(path, followSymlinks: false)
            return true
        } catch SFTPError.status(let code, _) where code == .noSuchFile {
            return false
        }
    }

    public func uploadChunks(to path: String, chunks: AsyncThrowingStream<Data, Error>, replaceExisting: Bool, progress: @escaping @Sendable (Int) -> Void) async throws {
        try await client.write(path, contents: chunks, replaceExisting: replaceExisting, progress: progress)
    }

    public func downloadChunks(from path: String) async throws -> AsyncThrowingStream<Data, Error> {
        try await client.readChunks(path, chunk: 1 << 20)
    }

    private static func kind(_ type: SFTPFileType?) -> RemoteEntryKind {
        switch type {
        case .directory: return .directory
        case .regular: return .file
        case .symlink: return .symlink
        case .other, nil: return .other
        }
    }
}

extension SFTPError: RemoteEntryCreationErrorMapping {
    public var remoteEntryCreationFailure: RemoteEntryCreationFailureKind? {
        switch self {
        case .fileExists, .notRegularFile: return .alreadyExists
        case .status(.permissionDenied, _): return .permissionDenied
        default: return nil
        }
    }
}

// Creates new remote entries through the SFTP subsystem. `createFile` is the
// CREATE|EXCL atomic write (never truncates or replaces); `createDirectory` is
// mkdir and refuses a path that already exists.
extension SFTPRemoteBackend: RemoteEntryCreationBackend {
    public func createFile(at path: String) async throws {
        try await client.write(Data(), to: path, replaceExisting: false)
    }

    public func createDirectory(at path: String) async throws {
        if try await remoteFileExists(path) { throw SFTPError.fileExists(path: path) }
        try await client.makeDirectory(path)
    }
}

extension SSHSession {
    public func openSFTPRemoteBackend() async throws -> SFTPRemoteBackend {
        SFTPRemoteBackend(client: try await openSFTP())
    }
}
