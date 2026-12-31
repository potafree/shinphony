import Foundation
import Inventory
import ShinModels

/// Where a tapped push should go once its route is known (port of Dart `TaskTapPlan`).
public struct TapPlan: Sendable, Equatable {
    /// The terminal route to open, or nil when the host's list is shown.
    public var route: AgentRouteContext?
    /// Shown above the session list when the plan lists. Nil when the route opened.
    public var note: String?
    /// The multiplexer the lost task used, listed first.
    public var prefer: RemoteSessionManager?

    public static func open(_ route: AgentRouteContext) -> TapPlan { TapPlan(route: route, note: nil, prefer: nil) }

    public static func list(note: String? = taskSessionGone, prefer: RemoteSessionManager? = nil) -> TapPlan {
        TapPlan(route: nil, note: note, prefer: prefer)
    }

    public var listsSessions: Bool { route == nil }
}

/// Opens a sealed envelope with this phone's key. A failure of any kind is "no route", never "some other session".
public typealias RouteOpener = (_ hostId: String, _ envelope: RouteEnvelope, _ hostRef: String?) async throws
    -> [String: Any]?

/// The route an NSE-opened `contextJSON` names, or nil when it is not a readable route.
public func routeContext(fromJSON json: String) -> AgentRouteContext? {
    AgentRouteContext.fromRoute(decodedObject(json))
}

func decodedObject(_ json: String?) -> [String: Any]? {
    guard let json, let data = json.data(using: .utf8),
          let value = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return nil }
    return value as? [String: Any]
}

/// Resolve a tap into a plan, or nil when it carries no routing data at all (an old plaintext push).
public func planTap(_ tap: PushTap, openRoute: RouteOpener) async -> TapPlan? {
    if let plain = tap.context { return .open(plain) }
    var opened: [String: Any]?
    if let envelope = tap.route {
        opened = (try? await openRoute(tap.hostId, envelope, tap.hostRef)) ?? nil
    }
    let decoded = decodedObject(tap.contextJSON)
    let prefer = sessionManager(forMux: opened?["multiplexer"] as? String)
        ?? sessionManager(forMux: decoded?["multiplexer"] as? String)
    if let route = AgentRouteContext.fromRoute(opened ?? decoded) { return .open(route) }
    if tap.isPrivate { return .list(prefer: prefer) }
    return nil
}

/// The one decision behind a push tap, pure: no clock, no I/O, no cold-start input (a cold launch hands over the same
/// data as a warm one, D5).
///
/// - `sessionAlive` false: the host answered that the pane is not there. `unreachable`: the host could not be asked.
/// - `openTabs`: what the app already has on that host, most recent first.
/// - `pane`: the pane the inventory names for the tap's agent session (D12).
public func decideTap(
    _ tap: PushTap, plan: TapPlan?, sessionAlive: Bool = true, unreachable: Bool = false, hostKnown: Bool = true,
    openTabs: [OpenHostTab] = [], pane: TapPane? = nil
) -> RouteDestination {
    guard hostKnown else { return .home(.hostRemoved) }
    let host = tap.hostId
    let context = plan?.route ?? tap.context
    let open = openTabs.filter(\.connected)
    if context == nil, let pane {
        if let there = open.first(where: \.isPane) {
            return .reuseTab(hostId: host, tabId: there.tabId, reason: .decideFrontPane)
        }
        return .serverList(ServerListSpec(hostId: host, prefer: pane.manager, pick: pane, reason: .decideListPane))
    }
    if let context {
        if let onPane = open.first(where: \.onRoutePane) {
            return .reuseTab(hostId: host, tabId: onPane.tabId, reason: .decideFrontRoute)
        }
        if tap.liveActivity || tap.isPrivate, let route = open.first(where: \.isRoute) {
            return .reuseTab(hostId: host, tabId: route.tabId, reason: .decideFrontRoute)
        }
        if sessionAlive { return .attach(AttachSpec(hostId: host, route: context)) }
        return .serverList(ServerListSpec(
            hostId: host, note: unreachable ? nil : taskSessionGone, prefer: sessionManager(forMux: context.multiplexer),
            unreachable: unreachable, project: tap.project,
            reason: unreachable ? .decideUnreachable : .decideSessionGone
        ))
    }
    if tap.liveActivity {
        if let front = open.first(where: \.isFront) ?? open.first {
            return .reuseTab(hostId: host, tabId: front.tabId, reason: .decideFrontLive)
        }
        return .serverList(ServerListSpec(hostId: host, prefer: plan?.prefer, project: tap.project))
    }
    if tap.isPrivate {
        return .serverList(ServerListSpec(
            hostId: host, prefer: plan?.prefer, project: tap.project, reason: .decideListPrivate
        ))
    }
    return .home(.noRoute)
}

/// Whether `target` is the pane `route` names with this very event (and Hook binary, when the route names one).
public func tabMatchesRoute(_ target: RemoteSessionTarget, _ route: AgentRouteContext) -> Bool {
    guard target.manager.rawValue == route.multiplexer, !route.route.isEmpty,
          target.notificationEvent == route.route else { return false }
    if route.binary.isEmpty { return true }
    return target.notificationBinary == route.binary
}

/// Whether `target` is on the pane `route` names, whatever event opened it (D1, D13): hc by terminal address
/// (`window`), tmux by session, Rex by block. An old Hook's hc route names no address and never matches here.
public func tabOnRoutePane(_ target: RemoteSessionTarget, _ route: AgentRouteContext) -> Bool {
    guard target.manager.rawValue == route.multiplexer else { return false }
    switch route.multiplexer {
    case "hc": return !route.window.isEmpty && target.name == route.window
    case "tmux": return !route.session.isEmpty && target.name == route.session
    case "rex": return target.name == route.window
    default: return false
    }
}

/// The terminal target a resolved route names, exactly as the notification path builds it.
public func notificationTarget(for route: AgentRouteContext) -> RemoteSessionTarget {
    if route.multiplexer == "rex" {
        return RemoteSessionTarget(
            manager: .rex, name: route.window, notificationEvent: route.route, notificationBinary: route.binary,
            rexInstanceId: route.rexInstance, rexSessionId: route.rexSession,
            displayName: route.session.isEmpty ? nil : route.session
        )
    }
    let hc = route.multiplexer == "hc"
    let name: String
    if hc {
        // #913: a federated helper's route names `machine/tN`; the shared validator accepts it (and nothing else).
        name = RemoteSessionTarget.isValidHcAddress(route.window) ? route.window : "hc task"
    } else {
        name = route.session.isEmpty ? "Task session" : route.session
    }
    return RemoteSessionTarget(
        manager: hc ? .hc : .tmux, name: name, notificationEvent: route.route, notificationBinary: route.binary,
        displayName: route.session.isEmpty ? "Task session" : route.session
    )
}
