import CLibssh2
import Foundation

/// One session channel (shell or exec) of an `SSHSession`.
///
/// `stdout` and `stderr` are separate streams. Each ends on its own when the
/// peer's data for it is exhausted after EOF; stderr is never cut off just
/// because stdout ended (M67). With a PTY the server merges stderr into
/// stdout and `stderr` simply ends empty.
public final class SSHChannel: @unchecked Sendable {
    public let session: SSHSession
    let core: ChannelCore

    /// Bytes the remote side writes to stdout (or the PTY).
    public var stdout: AsyncThrowingStream<Data, Error> { core.stdout }
    /// Bytes the remote side writes to stderr (extended data type 1).
    public var stderr: AsyncThrowingStream<Data, Error> { core.stderr }

    init(session: SSHSession, core: ChannelCore) {
        self.session = session
        self.core = core
    }

    /// Writes all of `data` to the channel's stdin, waiting for the remote
    /// window as needed. Cancelling ends this write only (after the packet
    /// in flight, so part of `data` may have been sent); the session and its
    /// other channels stay open.
    public func write(_ data: Data) async throws {
        guard !data.isEmpty else { return }
        let sessionCore = session.core
        let ch = core
        let buffer = WriteBuffer(data)
        var offset = 0
        try await sessionCore.run(cancel: .op) { (token: CancelToken) throws -> Void? in
            guard let p = ch.ptr, ch.isOpen else { throw SSHError.closed }
            while offset < buffer.count {
                let n = libssh2_channel_write_ex(p, 0, buffer.base + offset, buffer.count - offset)
                if n > 0 {
                    offset += n
                    if token.cancelled && offset < buffer.count { throw CancellationError() }
                } else if n == Int(LIBSSH2_ERROR_EAGAIN) {
                    return nil
                } else {
                    throw sessionCore.lastError(phase: .channel, code: Int32(n))
                }
            }
            return ()
        }
    }

    /// Flow-limited channels (`ChannelOptions.flow`): the consumer has taken
    /// `count` bytes of `stdout`. A no-op on default channels.
    func acknowledge(_ count: Int) {
        let sessionCore = session.core
        let ch = core
        sessionCore.queue.async { ch.acknowledge(count, core: sessionCore) }
    }

    public func write(_ string: String) async throws {
        try await write(Data(string.utf8))
    }

    /// Sends `window-change` (RFC 4254 §6.7).
    public func resize(columns: Int, rows: Int) async throws {
        let sessionCore = session.core
        let ch = core
        try await sessionCore.run(cancel: .op) { () throws -> Void? in
            guard let p = ch.ptr, ch.isOpen else { throw SSHError.closed }
            let rc = libssh2_channel_request_pty_size_ex(p, Int32(columns), Int32(rows), 0, 0)
            return try sessionCore.check(rc, phase: .channel) ? () : nil
        }
    }

    /// Sends EOF on stdin; the remote side's reads then end.
    public func sendEOF() async throws {
        let sessionCore = session.core
        let ch = core
        try await sessionCore.run(cancel: .op) { () throws -> Void? in
            guard let p = ch.ptr, ch.isOpen else { throw SSHError.closed }
            return try sessionCore.check(libssh2_channel_send_eof(p), phase: .channel) ? () : nil
        }
    }

    /// Waits until the channel is closed (both streams ended and CLOSE
    /// exchanged) and returns the remote exit status (0 if none was sent).
    /// Cancelling throws `CancellationError` at once; the channel stays open.
    public func exitStatus() async throws -> Int32 {
        let sessionCore = session.core
        let ch = core
        let token = CancelToken()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                sessionCore.queue.async { ch.addExitWaiter(cont, token: token) }
            }
        } onCancel: {
            sessionCore.queue.async { ch.cancelExitWaiter(token) }
        }
    }

    /// Closes the channel now. Streams that have not ended finish normally.
    public func close() async {
        let sessionCore = session.core
        let ch = core
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            sessionCore.queue.async {
                if sessionCore.failure == nil {
                    ch.beginClose(core: sessionCore)
                    sessionCore.pump()
                }
                cont.resume()
            }
        }
        _ = try? await exitStatus()
    }
}

/// A stable copy of bytes to write (retries must pass the same address).
final class WriteBuffer: @unchecked Sendable {
    let base: UnsafeMutablePointer<CChar>
    let count: Int

    init(_ data: Data) {
        count = data.count
        base = .allocate(capacity: count)
        data.withUnsafeBytes { raw in
            base.withMemoryRebound(to: UInt8.self, capacity: count) { dst in
                _ = raw.copyBytes(to: UnsafeMutableBufferPointer(start: dst, count: count))
            }
        }
    }

    deinit {
        base.deallocate()
    }
}
