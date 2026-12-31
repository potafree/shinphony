import Foundation

/// How a connected session notices a dead path (PW-D1, #979).
///
/// - `keepaliveSeconds`: libssh2 `keepalive@libssh2.org` interval; 0 turns it (and its timer) off.
/// - `tcpDropSeconds`: `TCP_RXT_CONNDROPTIME`, how long unacknowledged data may wait before the kernel drops the
///   connection; 0 keeps the system default. Direct sockets only.
/// - `tcpKeepaliveIdleSeconds`: OS keepalive idle time; nil derives twice `keepaliveSeconds` (0 = off), so SSH and
///   TCP keepalives never run as two competing timers.
public struct SSHLivenessPolicy: Sendable, Equatable {
    public var keepaliveSeconds: Int
    public var tcpDropSeconds: Int
    public var tcpKeepaliveIdleSeconds: Int?

    public init(keepaliveSeconds: Int, tcpDropSeconds: Int, tcpKeepaliveIdleSeconds: Int? = nil) {
        self.keepaliveSeconds = keepaliveSeconds
        self.tcpDropSeconds = tcpDropSeconds
        self.tcpKeepaliveIdleSeconds = tcpKeepaliveIdleSeconds
    }

    public var effectiveTCPKeepaliveIdleSeconds: Int {
        tcpKeepaliveIdleSeconds ?? (keepaliveSeconds > 0 ? keepaliveSeconds * 2 : 0)
    }
}

extension SSHSession {
    /// Applies `policy` to the connected session. A session not yet connected, or already ended, ignores it
    /// (`SSHConfiguration.liveness` sets it for connect).
    public func setLiveness(_ policy: SSHLivenessPolicy) async {
        let core = self.core
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            core.queue.async {
                core.applyLiveness(policy)
                cont.resume()
            }
        }
    }

    /// Sends one keepalive packet now (at most ~2 s late when one just went out), e.g. after a network path
    /// change. Throws when the session has ended or the transport fails; a transport failure ends the session.
    public func sendKeepaliveProbe() async throws {
        let core = self.core
        var waiting = false
        let _: Bool = try await core.run(cancel: .ignore) { () throws -> Bool? in
            if waiting { return nil }
            let sent = try core.stepKeepaliveProbe { [weak core] in
                waiting = false
                core?.pump()
            }
            if sent == nil { waiting = true }
            return sent
        }
    }
}
