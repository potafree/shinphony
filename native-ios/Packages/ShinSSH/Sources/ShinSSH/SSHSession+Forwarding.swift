import CLibssh2
import Foundation

extension SSHSession {
    /// Opens a `direct-streamlocal@openssh.com` channel to the Unix socket
    /// at `path` on the server (SP-06 P3; Rex listens on one). The channel's
    /// `stdout` carries the socket's bytes, `write` sends to it; `stderr`
    /// ends empty. A missing socket throws `.channelFailed`.
    public func openStreamLocal(path: String) async throws -> SSHChannel {
        let p = CString(path)
        let shost = CString("127.0.0.1")
        return try await openForwardChannel { s in
            libssh2_channel_direct_streamlocal_ex(s, p.ptr, shost.ptr, 0)
        }
    }

    /// Opens a `direct-tcpip` channel (RFC 4254 §7.2): the server connects
    /// to `host:port` from its side. Used as the transport of a nested
    /// session (`SSHSession(configuration:tunnel:)`, ProxyJump).
    public func openDirectTCPIP(host: String, port: UInt16) async throws -> SSHChannel {
        try await openDirectTCPIP(host: host, port: port, options: ChannelOptions())
    }

    /// `openDirectTCPIP` with opt-in channel behaviour (flow limit, half-close; NR-25).
    func openDirectTCPIP(host: String, port: UInt16, options: ChannelOptions) async throws -> SSHChannel {
        let h = CString(host)
        let shost = CString("127.0.0.1")
        return try await openForwardChannel(options: options) { s in
            libssh2_channel_direct_tcpip_ex(s, h.ptr, Int32(port), shost.ptr, 0)
        }
    }

    private func openForwardChannel(options: ChannelOptions = ChannelOptions(),
                                    _ open: @escaping (OpaquePointer) -> OpaquePointer?) async throws -> SSHChannel {
        let core = self.core
        // Exclusive: it waits for CHANNEL_OPEN_CONFIRMATION (reply rule).
        let chCore: ChannelCore = try await core.run(exclusive: true) {
            guard let s = core.session else { throw SSHError.closed }
            guard let ch = open(s) else {
                if libssh2_session_last_errno(s) == LIBSSH2_ERROR_EAGAIN { return nil }
                throw core.lastError(phase: .channel)
            }
            let c = ChannelCore(ptr: ch, options: options)
            core.register(c)
            return c
        }
        return SSHChannel(session: self, core: chCore)
    }
}
