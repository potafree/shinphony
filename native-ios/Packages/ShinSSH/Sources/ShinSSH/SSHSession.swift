import CLibssh2
import Foundation

/// One SSH connection (libssh2 session) to one host.
///
/// All libssh2 calls for a session run on that session's own serial
/// `DispatchQueue`; the methods here are `async` and hop onto it. The socket
/// is non-blocking and readiness is driven by dispatch sources, so waiting
/// for the network never occupies a thread.
///
/// Cancelling a task that is waiting in a method of this session (connect,
/// authenticate, opening a channel) closes the whole session: libssh2 cannot
/// abandon a half-finished exchange and remain usable. The cancelled call
/// throws `CancellationError`; other pending calls throw it too. A channel's
/// `write`, `resize`, `sendEOF` and `exitStatus` are the exception: cancelling
/// one ends that call only.
public final class SSHSession: @unchecked Sendable {
    public let configuration: SSHConfiguration
    let core: SessionCore

    /// "libssh2 <version> (<crypto backend>)" of the linked library.
    public static var libraryVersion: String {
        _ = libssh2Ready
        let version = libssh2_version(0).map { String(cString: $0) } ?? "?"
        let backend = libssh2_crypto_engine() == libssh2_openssl ? "OpenSSL" : "other"
        return "libssh2 \(version) (\(backend))"
    }

    /// The host-key methods of the linked libssh2, in its own preference order.
    public static var supportedHostKeyAlgorithms: [String] {
        guard libssh2Ready, let session = libssh2_session_init_ex(nil, nil, nil, nil) else { return [] }
        defer { libssh2_session_free(session) }
        return SessionCore.hostKeyMethods(of: session)
    }

    public convenience init(configuration: SSHConfiguration) {
        self.init(core: SessionCore(config: configuration))
    }

    init(core: SessionCore) {
        self.configuration = core.config
        self.core = core
    }

    deinit {
        let core = self.core
        core.interruptPrompt()
        core.queue.async { core.teardown(SSHError.closed, graceful: true) }
    }

    /// TCP connect, SSH handshake, then host-key verification.
    ///
    /// `verifyHostKey` sees the server's key before any credential is sent;
    /// returning `false` closes the session and throws `.hostKeyRejected`.
    @discardableResult
    public func connect(verifyHostKey: @escaping @Sendable (SSHHostKey) async -> Bool) async throws -> SSHHostKey {
        let core = self.core
        try await core.run { () throws -> Void? in try core.stepTCPConnect() }
        try await core.run { () throws -> Void? in try core.stepHandshake() }
        let key: SSHHostKey = try await core.run { try core.hostKey() }
        let accepted = await verifyHostKey(key)
        if Task.isCancelled {
            await shutdown(CancellationError())
            throw CancellationError()
        }
        guard accepted else {
            await shutdown(SSHError.hostKeyRejected(key))
            throw SSHError.hostKeyRejected(key)
        }
        try await core.run { () throws -> Void? in core.finishConnect(); return () }
        return key
    }

    public var isAuthenticated: Bool {
        get async {
            let core = self.core
            return await withCheckedContinuation { cont in
                core.queue.async {
                    cont.resume(returning: core.session.map { libssh2_userauth_authenticated($0) != 0 } ?? false)
                }
            }
        }
    }

    /// Opens a session channel with an interactive shell, optionally on a PTY.
    public func openShell(pty: SSHPTYRequest? = SSHPTYRequest()) async throws -> SSHChannel {
        try await openChannel(pty: pty, request: "shell", message: nil)
    }

    /// Opens a session channel running `command`. Without a PTY, stdout and
    /// stderr arrive separately.
    public func exec(_ command: String, pty: SSHPTYRequest? = nil) async throws -> SSHChannel {
        try await openChannel(pty: pty, request: "exec", message: command)
    }

    /// Opens a session channel on the server's subsystem `name` (RFC 4254 §6.5), e.g. `sftp`, as a raw
    /// byte stream. An unknown subsystem throws `.channelFailed`.
    public func openSubsystem(_ name: String) async throws -> SSHChannel {
        try await openChannel(pty: nil, request: "subsystem", message: name)
    }

    private func openChannel(pty: SSHPTYRequest?, request: String, message: String?) async throws -> SSHChannel {
        let core = self.core
        let type = CString("session")
        let req = CString(request)
        let msg = message.map(CString.init)
        let term = pty.map { CString($0.term) }
        var phase = 0
        var channel: OpaquePointer?
        let chCore: ChannelCore = try await core.run(exclusive: true) {
            guard let s = core.session else { throw SSHError.closed }
            do {
                if phase == 0 {
                    guard let ch = libssh2_channel_open_ex(s, type.ptr, type.length32,
                                                           2 * 1024 * 1024, 32 * 1024, nil, 0) else {
                        if libssh2_session_last_errno(s) == LIBSSH2_ERROR_EAGAIN { return nil }
                        throw core.lastError(phase: .channel)
                    }
                    channel = ch
                    phase = 1
                }
                guard let ch = channel else { throw SSHError.closed }
                if phase == 1 {
                    if let pty, let term {
                        let rc = libssh2_channel_request_pty_ex(ch, term.ptr, term.length32, nil, 0,
                                                                Int32(pty.columns), Int32(pty.rows), 0, 0)
                        guard try core.check(rc, phase: .channel) else { return nil }
                    }
                    phase = 2
                }
                let rc = libssh2_channel_process_startup(ch, req.ptr, req.length32,
                                                         msg?.ptr, msg?.length32 ?? 0)
                guard try core.check(rc, phase: .channel) else { return nil }
                let c = ChannelCore(ptr: ch)
                core.register(c)
                return c
            } catch {
                if let ch = channel {
                    channel = nil
                    core.freeChannel(ch)
                }
                throw error
            }
        }
        return SSHChannel(session: self, core: chCore)
    }

    /// Sends SSH_MSG_DISCONNECT and frees the session. Open channels end
    /// with `SSHError.closed`.
    public func close() async {
        await shutdown(SSHError.closed, graceful: true)
    }

    private func shutdown(_ error: Error, graceful: Bool = false) async {
        let core = self.core
        core.interruptPrompt()
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            core.queue.async {
                core.teardown(error, graceful: graceful)
                cont.resume()
            }
        }
    }
}

/// A NUL-terminated copy of a string whose address stays fixed for the life
/// of the object (libssh2 non-blocking calls must be retried with the same
/// pointers).
final class CString: @unchecked Sendable {
    let ptr: UnsafeMutablePointer<CChar>
    let length: Int

    init(_ s: String) {
        let bytes = Array(s.utf8)
        length = bytes.count
        ptr = .allocate(capacity: bytes.count + 1)
        bytes.withUnsafeBufferPointer { b in
            for i in 0..<b.count { ptr[i] = CChar(bitPattern: b[i]) }
        }
        ptr[bytes.count] = 0
    }

    var length32: UInt32 { UInt32(length) }

    deinit {
        // Scrub: these may hold passwords or private keys.
        ptr.update(repeating: 0, count: length + 1)
        ptr.deallocate()
    }
}
