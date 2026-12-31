import Foundation
import Inventory
import ShinModels

/// The one line a host's session list shows when the tapped task is gone. Only a host answer earns it.
public let taskSessionGone = taskSessionGoneLine

/// Which branch of the decision chose a destination (trace step `decide`, H1). Codes match the Dart `TapReason`.
public enum TapReason: String, Sendable, Equatable, CaseIterable {
    case decideSession = "decide.session"
    case decideFrontRoute = "decide.front_route"
    case decideFrontLive = "decide.front_live"
    case decideFrontPane = "decide.front_pane"
    case decideListLive = "decide.list_live"
    case decideListPane = "decide.list_pane"
    case decideListPrivate = "decide.list_private"
    case decideSessionGone = "decide.session_gone"
    case decideUnreachable = "decide.unreachable"
    case decideDialog = "decide.dialog"
    case decideHostUnknown = "decide.host_unknown"
    case decideRowTree = "decide.row_tree"
    case decideRowList = "decide.row_list"
    case decideLink = "decide.link"
}

/// Why Home is the destination. Home always shows the reason inline; it is never a silent drop.
public enum HomeReason: Sendable, Equatable {
    /// The tap's host is no longer paired on this phone (D6): nothing moves.
    case hostRemoved
    /// A plaintext push from an old Hook names no route and no pane. Flutter asked in a dialog; native lands on
    /// Home and says so, and the user picks the host (native-ux, NR-40 open decision 1).
    case noRoute
    /// An Agents row names nothing this phone can open.
    case nothingToOpen
    /// A pairing link: Home hands it to onboarding (NR-62).
    case pairingLink(String)
    /// A Live Activity's tap link (NR-66): the app resolves the host's running activity and decides its tap.
    case activityLink(ActivityLink)
    /// A link this build does not know.
    case unsupportedLink
}

/// The host's session list, and what it is told.
public struct ServerListSpec: Sendable, Equatable {
    public var hostId: String
    /// Shown once above the list; only a host that answered "gone" produces one.
    public var note: String?
    /// The multiplexer to list first, when the tap named one.
    public var prefer: RemoteSessionManager?
    /// The host could not be asked: nothing here proves the pane is gone (D4); the row it came from stays.
    public var unreachable: Bool
    /// The pane the inventory names for the tap's agent session (D12): the list opens it by itself when listed.
    public var pick: TapPane?
    /// The project the tap names, to filter the list (session fallback).
    public var project: String?
    public var reason: TapReason

    public init(
        hostId: String, note: String? = nil, prefer: RemoteSessionManager? = nil, unreachable: Bool = false,
        pick: TapPane? = nil, project: String? = nil, reason: TapReason = .decideListLive
    ) {
        self.hostId = hostId
        self.note = note
        self.prefer = prefer
        self.unreachable = unreachable
        self.pick = pick
        self.project = project
        self.reason = reason
    }
}

/// Where a tap goes. The shell executes it and decides nothing.
public enum RouteDestination: Sendable, Equatable {
    /// Bring a tab the app already has to the front, and nothing else: no picker, no reconnect (D1, D13).
    case reuseTab(hostId: String, tabId: String, reason: TapReason)
    /// Attach to a session: the pane a route names, or a target picked from a list. The open path then reuses or
    /// creates exactly one tab (`TabBook`, D13).
    case attach(AttachSpec)
    /// The host's session list.
    case serverList(ServerListSpec)
    /// Home, with the reason shown inline.
    case home(HomeReason)

    public var kind: DestinationKind {
        switch self {
        case .reuseTab: return .reuseTab
        case .attach: return .attach
        case .serverList: return .serverList
        case .home: return .home
        }
    }

    public var tabId: String? {
        if case let .reuseTab(_, id, _) = self { return id }
        return nil
    }

    public var route: AgentRouteContext? {
        if case let .attach(spec) = self { return spec.route }
        return nil
    }

    public var attachTarget: RemoteSessionTarget? {
        if case let .attach(spec) = self { return spec.target }
        return nil
    }

    public var list: ServerListSpec? {
        if case let .serverList(spec) = self { return spec }
        return nil
    }

    public var note: String? { list?.note }
    public var prefer: RemoteSessionManager? { list?.prefer }
    public var unreachable: Bool { list?.unreachable ?? false }

    public var hostId: String? {
        switch self {
        case let .reuseTab(host, _, _): return host
        case let .attach(spec): return spec.hostId
        case let .serverList(spec): return spec.hostId
        case .home: return nil
        }
    }

    public var reason: TapReason {
        switch self {
        case let .reuseTab(_, _, reason): return reason
        case .attach: return .decideSession
        case let .serverList(spec): return spec.reason
        case let .home(why):
            switch why {
            case .hostRemoved: return .decideHostUnknown
            case .noRoute: return .decideDialog
            case .nothingToOpen: return .decideRowList
            case .pairingLink, .activityLink, .unsupportedLink: return .decideLink
            }
        }
    }
}

/// What to attach to. `route` is set when a tap's route named the pane (its event is replayed once, verified by the
/// Hook); a list pick names its target only.
public struct AttachSpec: Sendable, Equatable {
    public var hostId: String
    public var target: RemoteSessionTarget
    public var route: AgentRouteContext?

    public init(hostId: String, target: RemoteSessionTarget, route: AgentRouteContext? = nil) {
        self.hostId = hostId
        self.target = target
        self.route = route
    }

    public init(hostId: String, route: AgentRouteContext) {
        self.init(hostId: hostId, target: notificationTarget(for: route), route: route)
    }
}

public enum DestinationKind: Sendable, Equatable, CaseIterable {
    case reuseTab, attach, serverList, home
}

/// The pane an Agents row names for a tap that carries no route but names its agent session (D12).
public struct TapPane: Sendable, Equatable, Hashable {
    public var mux: String
    public var name: String

    public init(mux: String, name: String) {
        self.mux = mux
        self.name = name
    }

    public var manager: RemoteSessionManager {
        switch mux {
        case "hc": return .hc
        case "rex": return .rex
        default: return .tmux
        }
    }

    public var key: String { "\(mux):\(name)" }

    /// Whether the host's listed target is this pane.
    public func matches(_ target: RemoteSessionTarget?) -> Bool {
        guard let target else { return false }
        return target.manager.rawValue == mux && target.name == name
    }
}

/// A terminal tab the app already has on the tapped host, most recent first.
public struct OpenHostTab: Sendable, Equatable {
    public var tabId: String
    /// A closed tab has nothing to bring forward: the decision ignores it.
    public var connected: Bool
    public var isFront: Bool
    /// The tab already on the conversation this tap names (same event).
    public var isRoute: Bool
    /// The tab already on the pane the inventory names for the tap's agent session (D12).
    public var isPane: Bool
    /// The tab is on the pane the route names, whatever event opened it (D13).
    public var onRoutePane: Bool

    public init(
        tabId: String, connected: Bool = true, isFront: Bool = false, isRoute: Bool = false, isPane: Bool = false,
        onRoutePane: Bool = false
    ) {
        self.tabId = tabId
        self.connected = connected
        self.isFront = isFront
        self.isRoute = isRoute
        self.isPane = isPane
        self.onRoutePane = onRoutePane
    }
}

/// The multiplexer a route names, for the list to show first.
public func sessionManager(forMux mux: String?) -> RemoteSessionManager? {
    switch mux {
    case "hc": return .hc
    case "tmux": return .tmux
    case "rex": return .rex
    default: return nil
    }
}
