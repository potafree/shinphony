import Foundation

public enum ConflictChoice: Sendable {
    case replace
    case keepBoth
    case skip
}

public enum TransferOutcome: Equatable, Sendable {
    case completed(destination: String)
    case skipped(destination: String)
}

public protocol TransferBackend: Sendable {
    func remoteFileExists(_ path: String) async throws -> Bool
    func uploadChunks(to path: String, chunks: AsyncThrowingStream<Data, Error>, replaceExisting: Bool, progress: @escaping @Sendable (Int) -> Void) async throws
    func downloadChunks(from path: String) async throws -> AsyncThrowingStream<Data, Error>
}

public struct FileTransfer<B: TransferBackend>: Sendable {
    public let backend: B

    public init(backend: B) { self.backend = backend }

    public func upload(
        local: URL, toDirectory remoteDirectory: String, chunkSize: Int = 1 << 20,
        progress: @escaping @Sendable (Int) -> Void = { _ in },
        conflictPolicy: @escaping @Sendable (String) async -> ConflictChoice = { _ in .skip }
    ) async throws -> TransferOutcome {
        var destination = RemotePath.join(remoteDirectory, local.lastPathComponent)
        var replaceExisting = false
        if try await backend.remoteFileExists(destination) {
            switch await conflictPolicy(destination) {
            case .skip:
                return .skipped(destination: destination)
            case .replace:
                replaceExisting = true
            case .keepBoth:
                var number = 2
                while number < 10_000 {
                    let candidate = RemotePath.numberedSibling(destination, number)
                    if try await backend.remoteFileExists(candidate) == false {
                        destination = candidate
                        break
                    }
                    number += 1
                }
            }
        }
        let chunks = localFileChunks(local, chunkSize: chunkSize)
        try await backend.uploadChunks(to: destination, chunks: chunks, replaceExisting: replaceExisting, progress: progress)
        return .completed(destination: destination)
    }

    public func download(
        remotePath: String, toLocal local: URL, chunkSize: Int = 1 << 20,
        progress: @escaping @Sendable (Int) -> Void = { _ in },
        conflictPolicy: @escaping @Sendable (String) async -> ConflictChoice = { _ in .skip }
    ) async throws -> TransferOutcome {
        _ = chunkSize
        var destination = local
        if FileManager.default.fileExists(atPath: local.path) {
            switch await conflictPolicy(local.path) {
            case .skip:
                return .skipped(destination: local.path)
            case .replace:
                break
            case .keepBoth:
                var number = 2
                while number < 10_000 {
                    let candidatePath = RemotePath.numberedSibling(local.path, number)
                    if !FileManager.default.fileExists(atPath: candidatePath) {
                        destination = URL(fileURLWithPath: candidatePath)
                        break
                    }
                    number += 1
                }
            }
        }
        let chunks = try await backend.downloadChunks(from: remotePath)
        let temporaryPath = AtomicWriter.temporaryPath(for: destination.path)
        let temporary = URL(fileURLWithPath: temporaryPath)
        guard FileManager.default.createFile(atPath: temporaryPath, contents: nil) else {
            throw ShinFilesError.fileExists(temporaryPath)
        }
        let handle = try FileHandle(forWritingTo: temporary)
        var total = 0
        do {
            for try await chunk in chunks {
                try Task.checkCancellation()
                if !chunk.isEmpty {
                    try handle.write(contentsOf: chunk)
                    total += chunk.count
                    progress(total)
                }
            }
            try Task.checkCancellation()
            try handle.synchronize()
            try handle.close()
            guard rename(temporaryPath, destination.path) == 0 else {
                throw ShinFilesError.fileExists(destination.path)
            }
        } catch {
            try? handle.close()
            try? FileManager.default.removeItem(at: temporary)
            throw error
        }
        return .completed(destination: destination.path)
    }

    private func localFileChunks(_ url: URL, chunkSize: Int) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let handle = try FileHandle(forReadingFrom: url)
                    defer { try? handle.close() }
                    while true {
                        try Task.checkCancellation()
                        guard let data = try handle.read(upToCount: chunkSize), !data.isEmpty else { break }
                        continuation.yield(data)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
