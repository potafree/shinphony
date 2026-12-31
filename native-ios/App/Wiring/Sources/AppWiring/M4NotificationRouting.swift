import AppCore
import Foundation
import ShinModels
import ShinRouting

/// What the coordinator does with a tap's destination (NR-67 → NR-99): bring an open tab forward, open exactly one
/// session, show a host's list, or go Home with the reason.
public enum NotificationTapAction: Equatable, Sendable {
    case focus(sessionID: String)
    case open(serverID: String, target: RemoteSessionTarget)
    case serverList(ServerListSpec)
    case home(HomeReason)
}

public enum NotificationRouting {
    /// The registry's open sessions as the routing snapshot: tabs most recent first, the saved servers, the front tab.
    public static func snapshot(registry: RegistrySnapshot, servers: Set<String>, frontSessionID: String?) -> RoutingSnapshot {
        let tabs = SessionRouting.tabs(registry)
        let ordered = tabs.sorted { lhs, rhs in
            let l = registry.session(lhs.id)?.lastOpenedAt ?? .distantPast
            let r = registry.session(rhs.id)?.lastOpenedAt ?? .distantPast
            return l > r
        }
        return RoutingSnapshot(servers: servers, tabs: ordered, frontTabId: frontSessionID)
    }

    public static func action(for destination: RouteDestination) -> NotificationTapAction {
        switch destination {
        case let .reuseTab(_, tabId, _): return .focus(sessionID: tabId)
        case let .attach(spec): return .open(serverID: spec.hostId, target: spec.target)
        case let .serverList(spec): return .serverList(spec)
        case let .home(reason): return .home(reason)
        }
    }
}
