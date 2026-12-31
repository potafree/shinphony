import Darwin
import Foundation

extension SSHSession {
    /// Forwards `127.0.0.1:localPort` on this device to `remoteHost:remotePort` as seen from the
    /// server (`direct-tcpip`, RFC 4254 §7.2), e.g. a web preview of a dev server. Works the same on
    /// a nested session (`init(configuration:tunnel:)`, one jump host).
    ///
    /// - `localPort` 0 picks an ephemeral port (`LocalForward.localPort`). The listener binds
    ///   127.0.0.1 only.
    /// - `probe`: open and close one channel first; if that fails, nothing is listening and the
    ///   error is thrown.
    /// - `ownsSession`: the session exists only for this forward; closing the forward, or a failed
    ///   probe or bind, closes it.
    /// - `channelOpenTimeout`: a connection whose channel takes longer is dropped and reported
    ///   on `errors`; a channel that opens later is closed at once.
    ///
    /// When the session ends (closed, dropped, or its jump host gone) the forward closes as soon
    /// as the session or its socket reports it (no polling).
    public func openLocalForward(remoteHost: String = "127.0.0.1", remotePort: UInt16, localPort: UInt16 = 0,
                                 probe: Bool = false, ownsSession: Bool = false,
                                 channelOpenTimeout: Duration? = .seconds(10)) async throws -> LocalForward {
        let closeOwner: (@Sendable () async throws -> Void)? = ownsSession ? { @Sendable [self] in await self.close() } : nil
        do {
            if probe {
                let ch = try await openDirectTCPIP(host: remoteHost, port: remotePort)
                await ch.close()
            }
            let forward = try LocalForward(
                localPort: localPort,
                opener: { [self] onRemoteClose in
                    try await self.openDirectTCPIP(host: remoteHost, port: remotePort, options: ChannelOptions(
                        flow: LocalForward.flow, keepOpenAfterReadEnd: true, onRemoteClose: onRemoteClose))
                },
                channelOpenTimeout: channelOpenTimeout, closeOwner: closeOwner)
            forward.watchOwner { onEnd in self.watchUntilEnded(onEnd) }
            return forward
        } catch {
            if let closeOwner { try? await closeOwner() }
            throw error
        }
    }

    /// Calls `onEnd` once, on the session queue, when the session has ended: torn down (closed,
    /// cancelled, tunnel gone) or, for a direct connection, when the server closed the socket
    /// (then the session is torn down, as nothing else may be reading it). Event-driven: no timer
    /// runs. The returned function stops watching.
    func watchUntilEnded(_ onEnd: @escaping @Sendable (Error?) -> Void) -> @Sendable () -> Void {
        core.addEndObserver(onEnd)
    }
}

extension LocalForward {
    /// Remote → local buffering per connection: pause at 1 MiB, resume at 256 KiB.
    static let flow = ChannelFlow(high: 1 << 20, low: 256 << 10)
}
