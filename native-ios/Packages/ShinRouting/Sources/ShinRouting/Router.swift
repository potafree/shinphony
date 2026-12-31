import Foundation
import Inventory
import ShinModels

/// One open tab in the routing snapshot.
public struct RouteTab: Sendable, Equatable {
    public var id: String
    public var hostId: String
    public var target: RemoteSessionTarget?
    /// Connected, or reconnecting (on its way up). A restored tab whose shell is gone is not.
    public var connected: Bool

    public init(id: String, hostId: String, target: RemoteSessionTarget?, connected: Bool) {
        self.id = id
        self.hostId = hostId
        self.target = target
        self.connected = connected
    }
}

/// What the decision reads: open tabs (most recent first), known servers, the front tab, and the inventory's panes for
/// agent sessions (D12). Lock state lives in `PendingTapGate`: the decision runs only once the app is ready.
public struct RoutingSnapshot: Sendable, Equatable {
    public var servers: Set<String>
    public var tabs: [RouteTab]
    public var frontTabId: String?
    /// Agent session key -> the pane the inventory places it in.
    public var panes: [String: TapPane]

    public init(servers: Set<String>, tabs: [RouteTab] = [], frontTabId: String? = nil, panes: [String: TapPane] = [:]) {
        self.servers = servers
        self.tabs = tabs
        self.frontTabId = frontTabId
        self.panes = panes
    }

    /// The host's tabs as the decision sees them.
    public func openTabs(host: String, route: AgentRouteContext?, pane: TapPane? = nil) -> [OpenHostTab] {
        var result: [OpenHostTab] = []
        for tab in tabs where tab.hostId == host {
            let target = tab.target
            result.append(OpenHostTab(
                tabId: tab.id, connected: tab.connected, isFront: tab.id == frontTabId,
                isRoute: route != nil && target != nil && tabMatchesRoute(target!, route!),
                isPane: pane?.matches(target) ?? false,
                onRoutePane: route != nil && target != nil && tabOnRoutePane(target!, route!)
            ))
        }
        return result
    }
}

/// The one routing decision over a snapshot: a push tap (notification, Live Activity, task push, Rex route).
/// `sessionAlive` / `unreachable` are the host's answer when the open path asked it (`openTappedSession`).
public func decide(
    _ tap: PushTap, plan: TapPlan?, in snapshot: RoutingSnapshot, sessionAlive: Bool = true, unreachable: Bool = false
) -> RouteDestination {
    let route = plan?.route ?? tap.context
    let pane = route == nil ? tap.session.flatMap { snapshot.panes[$0] } : nil
    return decideTap(
        tap, plan: plan, sessionAlive: sessionAlive, unreachable: unreachable,
        hostKnown: snapshot.servers.contains(tap.hostId),
        openTabs: snapshot.openTabs(host: tap.hostId, route: route, pane: pane), pane: pane
    )
}

/// What opening an Agents row (or the needs-you capsule, which opens its row) does.
public struct RowOpen: Sendable, Equatable {
    public var destination: RouteDestination
    /// The tap the row stands for when it carries a route: it goes through the same open path as a push (R29).
    public var tap: PushTap?
    /// The row came from the tree: the tree's own open path opens it.
    public var opensTree: Bool
    /// B1/B5: the user went to look and the app could not open the conversation, so the row has done its job.
    public var marksGone: Bool
    /// Opening means read, whatever the row's state.
    public var marksRead: Bool
}

/// The decision behind opening one Agents row. A row with a route is a tap; a tree row opens through the tree; a
/// pushed row with no route lists the host; a coarse row with neither opens nothing, never a new empty shell.
public func decideRowOpen(
    row: AgentConversation, hostId: String, hostKnown: Bool, treeTarget: RemoteSessionTarget? = nil, tabs: [RouteTab] = [],
    frontTabId: String? = nil
) -> RowOpen {
    guard hostKnown else {
        return RowOpen(destination: .home(.hostRemoved), tap: nil, opensTree: false, marksGone: false, marksRead: true)
    }
    guard let route = row.route else {
        if let treeTarget {
            return RowOpen(destination: decideListPick(hostId: hostId, target: treeTarget, tabs: tabs), tap: nil,
                           opensTree: true, marksGone: false, marksRead: true)
        }
        if row.stateSource == .hook {
            let list = ServerListSpec(hostId: hostId, prefer: sessionManager(forMux: row.mux), reason: .decideRowList)
            return RowOpen(destination: .serverList(list), tap: nil, opensTree: false, marksGone: true, marksRead: true)
        }
        return RowOpen(destination: .home(.nothingToOpen), tap: nil, opensTree: false, marksGone: false,
                       marksRead: true)
    }
    let status: String
    switch row.state {
    case .question, .approval: status = "attention"
    case .failed: status = "failed"
    default: status = "completed"
    }
    let tap = PushTap(hostId: hostId, eventId: route.route, status: status, context: route)
    let snapshot = RoutingSnapshot(servers: [hostId], tabs: tabs, frontTabId: frontTabId)
    let destination = decide(tap, plan: .open(route), in: snapshot)
    return RowOpen(destination: destination, tap: tap, opensTree: false,
                   marksGone: destination.kind == .serverList && !destination.unreachable, marksRead: true)
}

/// A session picked from a host's list: the tab already on it comes forward (never a second attach, D13), else
/// attach. "On it" is the same identity, or the same pane (tmux session, hc address, Rex block) when one side has no
/// verified identity: a notification tab on tmux `s0` is the tab for a pick of `s0`.
public func decideListPick(hostId: String, target: RemoteSessionTarget, tabs: [RouteTab]) -> RouteDestination {
    if let open = tabs.first(where: { $0.hostId == hostId && samePane($0.target, target) }) {
        return .reuseTab(hostId: hostId, tabId: open.id, reason: .decideFrontRoute)
    }
    return .attach(AttachSpec(hostId: hostId, target: target))
}

/// Whether two targets are one pane (D13).
public func samePane(_ a: RemoteSessionTarget?, _ b: RemoteSessionTarget) -> Bool {
    guard let a else { return false }
    if a.sameIdentity(b) { return true }
    guard let left = TabBook.paneKey(a), left == TabBook.paneKey(b) else { return false }
    if a.manager == .hc, a.hasHcIdentity, b.hasHcIdentity { return HcResolve.sameTerminal(a, b) }
    return true
}

/// A deep link. The app's links are pairing links (onboarding) and the Live Activity's tap link, which the app turns
/// into that activity's tap; nothing routes a session by URL alone. An unknown link lands on Home with its reason.
public func decideLink(_ url: URL) -> RouteDestination {
    let text = url.absoluteString
    if text.hasPrefix("shinphony://ssh-pair#"), text.utf8.count <= 4096 { return .home(.pairingLink(text)) }
    if let activity = ActivityLink.parse(url) { return .home(.activityLink(activity)) }
    return .home(.unsupportedLink)
}
