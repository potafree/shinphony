import CLibssh2
import Darwin
import Foundation

struct LocalFileChunks: AsyncSequence {
    typealias Element = Data
    let url: URL
    let chunk: Int

    struct AsyncIterator: AsyncIteratorProtocol {
        let url: URL
        let chunk: Int
        var handle: FileHandle?
        var done = false

        mutating func next() async throws -> Data? {
            if done { return nil }
            if handle == nil { handle = try FileHandle(forReadingFrom: url) }
            guard let data = try handle?.read(upToCount: chunk), !data.isEmpty else {
                done = true
                try handle?.close()
                handle = nil
                return nil
            }
            return data
        }
    }

    func makeAsyncIterator() -> AsyncIterator { AsyncIterator(url: url, chunk: chunk) }
}

extension SFTPClient {
    /// Uploads a local file with the atomic write of `write(_:contents:replaceExisting:)`.
    /// `progress` receives the bytes acknowledged by the server so far.
    public func upload(from local: URL, to path: String, replaceExisting: Bool = false,
                       permissions: UInt32 = 0o644, progress: (@Sendable (Int) -> Void)? = nil) async throws {
        try await write(path, contents: LocalFileChunks(url: local, chunk: SFTPClient.transferBlock),
                        replaceExisting: replaceExisting, permissions: permissions, progress: progress)
    }

    /// Downloads into a temporary sibling of `local` (mode 0600), fsyncs it and renames it over
    /// `local`; on failure or cancellation the temporary file is removed and `local` is untouched.
    public func download(_ path: String, to local: URL, progress: (@Sendable (Int) -> Void)? = nil) async throws {
        let file = try await openFile(path, flags: LIBSSH2_FXF_READ, mode: 0, type: LIBSSH2_SFTP_OPENFILE)
        let temporary = SFTPSafeWrite.temporaryPath(for: local.path)
        let fd = Darwin.open(temporary, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else {
            let e = errno
            try? await close(file)
            throw CocoaError.error(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: temporary,
                                                               NSUnderlyingErrorKey: POSIXError(POSIXErrorCode(rawValue: e) ?? .EIO)])
        }
        var fdOpen = true
        do {
            let buffer = ByteBuffer(count: SFTPClient.readBlock)
            var total = 0
            while true {
                try Task.checkCancellation()
                let n = try await readBlock(file, into: buffer)
                if n == 0 { break }
                try Self.writeAll(fd, buffer.base, n, path: temporary)
                total += n
                progress?(total)
            }
            try await close(file)
            guard Darwin.fsync(fd) == 0 else { throw Self.posix(errno, temporary) }
            fdOpen = false
            guard Darwin.close(fd) == 0 else { throw Self.posix(errno, temporary) }
            guard Darwin.rename(temporary, local.path) == 0 else { throw Self.posix(errno, local.path) }
        } catch {
            if fdOpen { Darwin.close(fd) }
            Darwin.unlink(temporary)
            try? await close(file)
            throw error
        }
    }

    private static func writeAll(_ fd: Int32, _ base: UnsafeMutableRawPointer, _ count: Int, path: String) throws {
        var off = 0
        while off < count {
            let w = Darwin.write(fd, base + off, count - off)
            if w < 0 {
                if errno == EINTR { continue }
                throw posix(errno, path)
            }
            off += w
        }
    }

    private static func posix(_ code: Int32, _ path: String) -> Error {
        CocoaError.error(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: path,
                                                     NSUnderlyingErrorKey: POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)])
    }
}

extension SFTPClient {
    /// Opens eagerly, then reads only on demand. Use one iterator per stream.
    public func readChunks(_ path: String, chunk: Int) async throws -> AsyncThrowingStream<Data, Error> {
        guard chunk > 0 else { throw POSIXError(.EINVAL) }
        try Task.checkCancellation()
        let file = try await openFile(path, flags: LIBSSH2_FXF_READ, mode: 0, type: LIBSSH2_SFTP_OPENFILE)
        let cursor = DownloadCursor(client: self, file: file, chunk: chunk)
        return AsyncThrowingStream(unfolding: { try await cursor.next() })
    }
}

private actor DownloadCursor {
    let client: SFTPClient
    let file: SFTPFileRef
    let chunk: Int
    let buffer: ByteBuffer
    private var finished = false
    private var reading = false

    init(client: SFTPClient, file: SFTPFileRef, chunk: Int) {
        self.client = client
        self.file = file
        self.chunk = chunk
        // libssh2 sizes its read-ahead from the request, independently of the output chunk.
        buffer = ByteBuffer(count: min(chunk, 64 << 10))
    }

    deinit {
        // A consumer may drop the stream before EOF.
        if !finished { Task { [client, file] in try? await client.close(file) } }
    }

    func next() async throws -> Data? {
        guard !finished else { return nil }
        guard !reading else { throw POSIXError(.EBUSY) }
        reading = true
        defer { reading = false }
        var data = Data(capacity: chunk)
        do {
            while data.count < chunk {
                try Task.checkCancellation()
                let n = try await client.readBlock(file, into: buffer, limit: chunk - data.count)
                try Task.checkCancellation()
                if n == 0 {
                    finished = true
                    try await client.close(file)
                    break
                }
                data.append(buffer.base.assumingMemoryBound(to: UInt8.self), count: n)
            }
            return data.isEmpty ? nil : data
        } catch {
            if !finished {
                finished = true
                try? await client.close(file)
            }
            throw error
        }
    }
}
