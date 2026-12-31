import AppCore
import Inventory
import ServerUI
import ShinConnect
import ShinModels
import ShinPlatform

/// What Home shows of each computer's connect (#740): in flight, retrying after a cause, or failed with it.
public enum HomeConnectStates {
    /// - `connecting`: computers whose connect the person started and that has not ended.
    /// - `retrying`: by computer id, the cause of the last failed round of Home's connect (`retryingComputers`).
    /// - `failures`: by computer id, why the last connect or read failed (`HomeDiscoveryRead.failures`).
    public static func build(
        servers: [ServerProfile], connecting: Set<String>, retrying: [String: ConnectFailure],
        failures: [String: ConnectFailure], device: String
    ) -> [String: TreeConnectState] {
        var states: [String: TreeConnectState] = [:]
        for server in servers {
            if connecting.contains(server.id) {
                states[server.id] = .connecting(retrying[server.id].map { note($0, server: server, device: device) })
            } else if let failure = failures[server.id] {
                states[server.id] = .failed(note(failure, server: server, device: device))
            }
        }
        return states
    }

    /// The pool's retrying connects (`ConnectionPool.retryUpdates()`, by ensure id) that are Home's own.
    public static func retryingComputers(_ byEnsureID: [String: ConnectFailure]) -> [String: ConnectFailure] {
        var out: [String: ConnectFailure] = [:]
        for (id, failure) in byEnsureID {
            guard case let .service(serverID) = EnsureRole(poolKey: id) else { continue }
            out[serverID] = failure
        }
        return out
    }

    public static func peer(_ server: ServerProfile, device: String) -> ConnectPeer {
        ConnectPeer(
            host: server.host, port: server.port, isLocal: isLocalNetworkHost(server.host) || isTailnetHost(server.host),
            device: device)
    }

    /// The same computer for a terminal page's status line.
    public static func sessionPeer(_ server: ServerProfile, device: String) -> SessionPeer {
        let peer = peer(server, device: device)
        return SessionPeer(host: peer.host, port: peer.port, isLocal: peer.isLocal, device: peer.device)
    }

    /// Reaching the computer is about the network; anything else uses the failure page's own title and next step.
    static func note(_ failure: ConnectFailure, server: ServerProfile, device: String) -> TreeConnectNote {
        if let copy = ConnectFailureCopy.network(failure, peer: peer(server, device: device)) {
            return TreeConnectNote(status: copy.status, detail: copy.detail)
        }
        let model = ConnectionFailureModel(failure: failure)
        return TreeConnectNote(status: model.title, detail: model.nextStep)
    }

    /// A Tailscale name or address (100.64.0.0/10): reachable only while the VPN is up.
    static func isTailnetHost(_ host: String) -> Bool {
        let value = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.hasSuffix(".ts.net") || value.hasSuffix(".ts.net.") { return true }
        let parts = value.split(separator: ".", omittingEmptySubsequences: false).map { UInt8($0) }
        guard parts.count == 4, let first = parts[0], let second = parts[1], parts[2] != nil, parts[3] != nil else {
            return false
        }
        return first == 100 && (64 ... 127).contains(second)
    }
}
