import Darwin
import Foundation

extension SSHSession {
    /// A session whose SSH transport runs inside `tunnel`, a channel of
    /// another session (SP-06 P4, ProxyJump). Typically `tunnel` comes from
    /// `openDirectTCPIP(host:port:)` on the jump host. `configuration.host`
    /// and `port` only label the session; `connect` skips TCP and goes
    /// straight to the SSH handshake, host-key check included.
    ///
    /// libssh2 talks to the tunnel through custom send/recv callbacks. The
    /// session owns the tunnel: closing the session closes the channel, and
    /// when the channel ends (the jump host went away) the session fails
    /// with `.disconnected` (kind `.network`), as a dropped socket would.
    public convenience init(configuration: SSHConfiguration, tunnel: SSHChannel) {
        self.init(core: SessionCore(config: configuration, tunnel: TunnelTransport(channel: tunnel)))
    }
}

/// The byte pipe between a nested session's libssh2 and its tunnel channel.
///
/// Inbound: a task reads the channel's stdout and appends each chunk on
/// the nested session's queue, then pumps; the recv callback drains that
/// buffer (EAGAIN when empty). Outbound: the send callback copies bytes
/// into an ordered stream that a task writes to the channel, so sending
/// never blocks libssh2. All state is used only on the session queue.
final class TunnelTransport: @unchecked Sendable {
    let channel: SSHChannel
    private var inbound = Data()
    private var readOffset = 0
    private var inboundEnded = false
    private var closed = false
    private var started = false
    private var placeholder: [Int32] = []
    private let outbound: AsyncStream<Data>
    private let outboundCont: AsyncStream<Data>.Continuation

    init(channel: SSHChannel) {
        self.channel = channel
        (outbound, outboundCont) = AsyncStream.makeStream(of: Data.self)
    }

    /// Starts both copy tasks; returns the placeholder fd for libssh2 (the
    /// read end of a pipe nobody writes: valid, non-blocking, never ready).
    func start(core: SessionCore) throws -> Int32 {
        core.assertOnQueue()
        precondition(!started, "tunnel started twice")
        started = true
        var fds: [Int32] = [-1, -1]
        guard Darwin.pipe(&fds) == 0 else {
            throw SSHError.connectFailed(errno: errno, message: "pipe: \(String(cString: strerror(errno)))")
        }
        _ = fcntl(fds[0], F_SETFL, fcntl(fds[0], F_GETFL) | O_NONBLOCK)
        placeholder = fds

        let ch = channel
        Task.detached { [self] in
            var failure: Error?
            do {
                for try await chunk in ch.stdout {
                    core.queue.async { self.deliver(chunk, core: core) }
                }
            } catch {
                failure = error
            }
            core.queue.async { self.inboundDidEnd(failure, core: core) }
        }
        let out = outbound
        Task.detached { [self] in
            do {
                for await chunk in out { try await ch.write(chunk) }
            } catch {
                core.queue.async { self.fail("tunnel write failed: \(error)", core: core) }
            }
            await ch.close()
        }
        return fds[0]
    }

    // MARK: - libssh2 callbacks (session queue)

    func recv(into buffer: UnsafeMutableRawPointer, length: Int) -> Int {
        let available = inbound.count - readOffset
        if available > 0 {
            let n = min(available, length)
            inbound.withUnsafeBytes { raw in
                buffer.copyMemory(from: raw.baseAddress! + readOffset, byteCount: n)
            }
            readOffset += n
            if readOffset == inbound.count {
                inbound.removeAll(keepingCapacity: true)
                readOffset = 0
            }
            return n
        }
        if closed || inboundEnded { return -Int(ECONNRESET) }
        return -Int(EAGAIN)
    }

    func send(_ buffer: UnsafeRawPointer, length: Int) -> Int {
        if closed { return -Int(ECONNRESET) }
        outboundCont.yield(Data(bytes: buffer, count: length))
        return length
    }

    // MARK: - Events (session queue)

    private func deliver(_ chunk: Data, core: SessionCore) {
        core.assertOnQueue()
        guard !closed else { return }
        if readOffset > 0 && readOffset >= inbound.count / 2 {
            inbound.removeSubrange(0..<readOffset)
            readOffset = 0
        }
        inbound.append(chunk)
        core.pump()
    }

    private func inboundDidEnd(_ error: Error?, core: SessionCore) {
        core.assertOnQueue()
        guard !closed else { return }
        inboundEnded = true
        // Let libssh2 take what is buffered (and see the end), then end the
        // session the way a closed socket would.
        core.pump()
        fail("jump channel ended: \(error.map { "\($0)" } ?? "end of stream")", core: core)
    }

    private func fail(_ message: String, core: SessionCore) {
        core.assertOnQueue()
        core.teardown(SSHError.disconnected(code: -13, message: message), graceful: false)
    }

    /// Ends the transport: further send/recv fail at once; queued outbound
    /// bytes (e.g. SSH_MSG_DISCONNECT) are still written, then the channel
    /// is closed. Idempotent.
    func close() {
        guard !closed else { return }
        closed = true
        outboundCont.finish()
        for fd in placeholder { Darwin.close(fd) }
        placeholder = []
        if !started {
            let ch = channel
            Task.detached { await ch.close() }
        }
    }
}
