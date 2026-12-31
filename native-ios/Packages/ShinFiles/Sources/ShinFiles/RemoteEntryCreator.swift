import Foundation

/// Validates an entry name, joins it to a directory and forwards to a
/// `RemoteEntryCreationBackend`, mapping raw failures to `RemoteEntryCreationError`.
public struct RemoteEntryCreator<B: RemoteEntryCreationBackend>: Sendable {
    public let backend: B

    public init(backend: B) {
        self.backend = backend
    }

    public func createFile(named name: String, in directory: String) async throws -> RemoteEntry {
        try await create(named: name, in: directory, kind: .file)
    }

    public func createDirectory(named name: String, in directory: String) async throws -> RemoteEntry {
        try await create(named: name, in: directory, kind: .directory)
    }

    public func create(named name: String, in directory: String, kind: RemoteEntryKind) async throws -> RemoteEntry {
        do {
            try RemoteEntryName.validate(name)
        } catch let error as RemoteEntryNameError {
            throw RemoteEntryCreationError.invalidName(error)
        }
        let base = directory.isEmpty ? "/" : directory
        let path = RemotePath.join(base, name)
        do {
            if kind == .directory {
                try await backend.createDirectory(at: path)
            } else {
                try await backend.createFile(at: path)
            }
        } catch {
            if error is CancellationError { throw error }
            throw RemoteEntryCreationError.from(error, path: path)
        }
        return RemoteEntry(name: name, path: path, kind: kind)
    }
}
