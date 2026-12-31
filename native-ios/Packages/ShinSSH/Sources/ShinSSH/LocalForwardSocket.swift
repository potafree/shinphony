import Darwin
import Foundation

/// A non-blocking TCP socket with async read and write (NR-25). All state
/// lives on `queue`; readiness comes from dispatch sources that are armed
/// only while a read or write waits, so an idle socket costs nothing.
final class LocalSocket: @unchecked Sendable {
    static let readChunk = 64 * 1024

    private let queue: DispatchQueue
    private let fd: Int32
    private let readSource: DispatchSourceRead
    private let writeSource: DispatchSourceWrite
    private var readArmed = false
    private var writeArmed = false
    private var closed = false
    private var readWaiter: CheckedContinuation<Data?, Error>?
    private var writeWaiter: CheckedContinuation<Void, Error>?
    private var pendingWrite: WriteBuffer?
    private var writeOffset = 0
    private let buffer = UnsafeMutableRawPointer.allocate(byteCount: LocalSocket.readChunk, alignment: 16)

    init(fd: Int32) {
        self.fd = fd
        queue = DispatchQueue(label: "net.potafree.shinssh.forward.conn")
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        readSource = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        writeSource = DispatchSource.makeWriteSource(fileDescriptor: fd, queue: queue)
        var pendingCancels = 2
        let closer = {
            pendingCancels -= 1
            if pendingCancels == 0 { Darwin.close(fd) }
        }
        readSource.setCancelHandler(handler: closer)
        writeSource.setCancelHandler(handler: closer)
        readSource.setEventHandler { [weak self] in self?.readReady() }
        writeSource.setEventHandler { [weak self] in self?.writeReady() }
    }

    deinit {
        buffer.deallocate()
    }

    /// The next bytes, or nil at the peer's end of file.
    func read() async throws -> Data? {
        try await withCheckedThrowingContinuation { cont in
            queue.async { self.tryRead(cont) }
        }
    }

    /// Writes all of `data`.
    func write(_ data: Data) async throws {
        guard !data.isEmpty else { return }
        let w = WriteBuffer(data)
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            queue.async {
                self.pendingWrite = w
                self.writeOffset = 0
                self.tryWrite(cont)
            }
        }
    }

    /// Whether the peer has finished or reset, judged without consuming anything: true when end
    /// of file is the next thing to read, or the socket failed.
    func peerGone() async -> Bool {
        await withCheckedContinuation { cont in
            queue.async {
                guard !self.closed else { return cont.resume(returning: true) }
                var byte: UInt8 = 0
                let n = Darwin.recv(self.fd, &byte, 1, MSG_PEEK | MSG_DONTWAIT)
                cont.resume(returning: n == 0 || (n < 0 && errno != EAGAIN && errno != EINTR))
            }
        }
    }

    /// Half-close: the peer reads end of file; reading here goes on.
    func shutdownWrite() {
        queue.async {
            guard !self.closed else { return }
            Darwin.shutdown(self.fd, SHUT_WR)
        }
    }

    /// Closes the socket; a waiting read or write fails. Idempotent.
    func close() {
        queue.async { self.closeOnQueue() }
    }

    private func closeOnQueue() {
        guard !closed else { return }
        closed = true
        let err = POSIXError(.ECONNABORTED)
        readWaiter?.resume(throwing: err)
        readWaiter = nil
        writeWaiter?.resume(throwing: err)
        writeWaiter = nil
        pendingWrite = nil
        // Sources must be resumed to deliver their cancel handlers (which close the fd).
        if !readArmed { readSource.resume() }
        if !writeArmed { writeSource.resume() }
        readArmed = true
        writeArmed = true
        readSource.cancel()
        writeSource.cancel()
    }

    private func tryRead(_ cont: CheckedContinuation<Data?, Error>) {
        if closed {
            cont.resume(throwing: POSIXError(.ECONNABORTED))
            return
        }
        let n = Darwin.recv(fd, buffer, LocalSocket.readChunk, 0)
        if n > 0 {
            cont.resume(returning: Data(bytes: buffer, count: n))
        } else if n == 0 {
            cont.resume(returning: nil)
        } else if errno == EAGAIN || errno == EINTR {
            readWaiter = cont
            if !readArmed {
                readArmed = true
                readSource.resume()
            }
        } else {
            cont.resume(throwing: POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO))
        }
    }

    private func readReady() {
        guard !closed else { return }
        if readArmed {
            readArmed = false
            readSource.suspend()
        }
        if let w = readWaiter {
            readWaiter = nil
            tryRead(w)
        }
    }

    private func tryWrite(_ cont: CheckedContinuation<Void, Error>) {
        guard !closed, let w = pendingWrite else {
            cont.resume(throwing: POSIXError(.ECONNABORTED))
            return
        }
        while writeOffset < w.count {
            let n = Darwin.send(fd, w.base + writeOffset, w.count - writeOffset, 0)
            if n > 0 {
                writeOffset += n
            } else if n < 0 && (errno == EAGAIN || errno == EINTR) {
                writeWaiter = cont
                if !writeArmed {
                    writeArmed = true
                    writeSource.resume()
                }
                return
            } else {
                pendingWrite = nil
                cont.resume(throwing: POSIXError(POSIXErrorCode(rawValue: errno) ?? .EPIPE))
                return
            }
        }
        pendingWrite = nil
        cont.resume()
    }

    private func writeReady() {
        guard !closed else { return }
        if writeArmed {
            writeArmed = false
            writeSource.suspend()
        }
        if let w = writeWaiter {
            writeWaiter = nil
            tryWrite(w)
        }
    }
}

/// The listening socket of a `LocalForward`: 127.0.0.1 only.
final class LocalListener: @unchecked Sendable {
    let port: UInt16
    private let fd: Int32
    private let queue = DispatchQueue(label: "net.potafree.shinssh.forward.listener")
    private let source: DispatchSourceRead
    private var cancelled = false
    private var closeWaiters: [CheckedContinuation<Void, Never>] = []
    private var fdClosed = false

    /// Binds 127.0.0.1:`port` (0 = ephemeral) and calls `onAccept` with each
    /// accepted descriptor, on the listener's queue.
    init(port: UInt16, onAccept: @escaping @Sendable (Int32) -> Void) throws {
        let fd = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        guard fd >= 0 else { throw LocalForwardError.bindFailed(errno: errno, message: String(cString: strerror(errno))) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = in_addr_t(INADDR_LOOPBACK).bigEndian
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let ok = withUnsafeMutablePointer(to: &addr) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                bind(fd, sa, len) == 0 && listen(fd, 64) == 0 && getsockname(fd, sa, &len) == 0
            }
        }
        guard ok else {
            let e = errno
            Darwin.close(fd)
            throw LocalForwardError.bindFailed(errno: e, message: String(cString: strerror(e)))
        }
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        self.fd = fd
        self.port = UInt16(bigEndian: addr.sin_port)
        source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler {
            while true {
                let c = accept(fd, nil, nil)
                if c < 0 { return }
                onAccept(c)
            }
        }
        source.setCancelHandler { [weak self] in
            Darwin.close(fd)
            self?.didClose()
        }
        source.resume()
    }

    deinit {
        if !cancelled { source.cancel() }
    }

    /// Stops listening; returns once the port is released (new connects are refused).
    func close() async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            queue.async {
                if self.fdClosed {
                    cont.resume()
                    return
                }
                self.closeWaiters.append(cont)
                if !self.cancelled {
                    self.cancelled = true
                    self.source.cancel()
                }
            }
        }
    }

    private func didClose() {
        fdClosed = true
        let w = closeWaiters
        closeWaiters = []
        for c in w { c.resume() }
    }
}
