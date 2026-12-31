import Foundation
import ShinConnect

/// A session's computer as the person saved it, for copy that names it (#740). The terminal page holds one; it
/// does not know `ShinConnect`.
public struct SessionPeer: Equatable, Sendable {
    public var host: String
    public var port: Int
    /// On a private network, a `.local` name or a tailnet.
    public var isLocal: Bool
    /// "iPhone" or "iPad".
    public var device: String

    public init(host: String, port: Int, isLocal: Bool, device: String) {
        self.host = host
        self.port = port
        self.isLocal = isLocal
        self.device = device
    }

    var connectPeer: ConnectPeer { ConnectPeer(host: host, port: port, isLocal: isLocal, device: device) }
}

extension OpenSession {
    /// While the connect retries after a round that could not reach the computer: "Can't find {host}. Retrying…".
    /// Nil before any round failed, for other causes, and when the session is not connecting.
    public func retryingLine(peer: SessionPeer?) -> String? {
        guard status == .connecting || status == .reconnecting, let peer, let retrying,
              let copy = ConnectFailureCopy.network(retrying, peer: peer.connectPeer)
        else { return nil }
        return "\(copy.status). \(ConnectFailureCopy.retrying)"
    }

    /// A failed connect that could not reach the computer: "Can't find {host}". Nil for every other failure.
    public func unreachableLine(peer: SessionPeer?) -> String? {
        guard status == .failed, let peer, case let .connect(cause)? = failure else { return nil }
        return ConnectFailureCopy.network(cause, peer: peer.connectPeer)?.status
    }
}
