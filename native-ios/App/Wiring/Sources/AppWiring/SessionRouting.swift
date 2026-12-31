import AppCore
import ShinModels
import ShinRouting

/// Home and capsule picks through `ShinRouting` (NR-40): a target an open session already shows comes forward and
/// is never attached a second time (D13).
public enum SessionRouting {
    /// The registry's open sessions as routing tabs, front first as the registry orders them.
    public static func tabs(_ snapshot: RegistrySnapshot) -> [RouteTab] {
        snapshot.sessions.filter { !$0.isPlaceholder }.map { session in
            let up: Bool
            switch session.status {
            case .connected, .connecting, .reconnecting: up = true
            default: up = false
            }
            return RouteTab(id: session.id, hostId: session.serverID, target: session.target, connected: up)
        }
    }

    public static func pick(serverID: String, target: RemoteSessionTarget, snapshot: RegistrySnapshot) -> HomeRoute {
        switch decideListPick(hostId: serverID, target: target, tabs: tabs(snapshot)) {
        case let .reuseTab(_, tabId, _): return .focus(sessionID: tabId)
        case let .attach(spec): return .open(serverID: spec.hostId, target: spec.target)
        case .serverList, .home: return .none
        }
    }
}
