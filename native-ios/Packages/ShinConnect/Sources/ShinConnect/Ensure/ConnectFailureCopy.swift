import Foundation

/// The computer a connect was for, as the person saved it.
public struct ConnectPeer: Equatable, Sendable {
    public var host: String
    public var port: Int
    /// On a private network, a `.local` name or a tailnet: reaching it depends on being on that network or VPN.
    public var isLocal: Bool
    /// "iPhone" or "iPad", for copy that names this device.
    public var device: String

    public init(host: String, port: Int, isLocal: Bool, device: String) {
        self.host = host
        self.port = port
        self.isLocal = isLocal
        self.device = device
    }
}

/// Two short lines for a connect that could not reach the computer (#740): which computer, and what to check.
/// Home and the terminal's status line use the same words.
public struct ConnectFailureCopy: Equatable, Sendable {
    public var status: String
    public var detail: String

    public static let retrying = "Retrying…"

    public init(status: String, detail: String) {
        self.status = status
        self.detail = detail
    }

    /// Nil for causes that are not about reaching the computer, and for a jump host's failure (the saved address is
    /// not the one that failed): those keep their own copy.
    public static func network(_ failure: ConnectFailure, peer: ConnectPeer) -> ConnectFailureCopy? {
        guard !failure.isJump else { return nil }
        let network = "Are you on its network or VPN?"
        switch failure.cause {
        case .dns:
            return ConnectFailureCopy(status: "Can't find \(peer.host)", detail: network)
        case .unreachable, .timeout:
            return ConnectFailureCopy(
                status: "Can't reach \(peer.host)",
                detail: peer.isLocal ? network : "Check this \(peer.device)'s connection.")
        case .refused:
            return ConnectFailureCopy(
                status: "\(peer.host) refused the connection", detail: "Is SSH running on port \(peer.port)?")
        default:
            return nil
        }
    }
}
