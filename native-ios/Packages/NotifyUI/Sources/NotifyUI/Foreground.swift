import Foundation
import ShinRouting

#if canImport(UserNotifications)
import UserNotifications
#endif

/// The session the user is looking at right now, as far as a push can name
/// it: the host, plus any of the hashed agent session key, the route event,
/// or the pane key (`mux:name`) the push/context carries.
public struct ViewedSession: Sendable, Equatable {
    public var hostId: String
    public var sessionKey: String?
    public var routeEvent: String?
    public var paneKey: String?

    public init(hostId: String, sessionKey: String? = nil, routeEvent: String? = nil, paneKey: String? = nil) {
        self.hostId = hostId
        self.sessionKey = sessionKey
        self.routeEvent = routeEvent
        self.paneKey = paneKey
    }
}

/// Whether a foreground push shows a banner. Pure decision (NR-67):
/// the session being viewed shows none; every other session does.
public struct ForegroundPresentation: Sendable, Equatable {
    public var showsBanner: Bool

    public init(showsBanner: Bool) {
        self.showsBanner = showsBanner
    }

    public static let banner = ForegroundPresentation(showsBanner: true)
    public static let suppressed = ForegroundPresentation(showsBanner: false)
}

/// The pane key a tap's route names, when it names one.
private func tapPaneKey(_ tap: PushTap) -> String? {
    guard let route = tap.context else { return nil }
    let name: String
    switch route.multiplexer {
    case "hc", "rex": name = route.window
    default: name = route.session
    }
    guard !name.isEmpty else { return nil }
    return "\(route.multiplexer):\(name)"
}

/// Foreground presentation for a push: no banner for the session the user
/// is looking at, a banner for any other session. Identity is checked in
/// order — hashed session key, route event, pane — and a host mismatch or
/// nothing in common always banners: suppression needs proof it is the
/// viewed session, never a guess.
public func decideForegroundPresentation(tap: PushTap, viewed: ViewedSession?) -> ForegroundPresentation {
    guard let viewed, viewed.hostId == tap.hostId else { return .banner }
    if let sessionKey = viewed.sessionKey, let tapSession = tap.session {
        return sessionKey == tapSession ? .suppressed : .banner
    }
    if let routeEvent = viewed.routeEvent, let route = tap.context?.route, !route.isEmpty {
        return routeEvent == route ? .suppressed : .banner
    }
    if let paneKey = viewed.paneKey, let tapPane = tapPaneKey(tap) {
        return paneKey == tapPane ? .suppressed : .banner
    }
    return .banner
}

#if canImport(UserNotifications)
/// The `UNUserNotificationCenterDelegate` adapter (NR-99 installs it as the
/// center's delegate): foreground pushes go through
/// `decideForegroundPresentation`; a tap is handed to `onTap` parsed as a
/// `PushTap`, and scene routing stays with the app.
public final class ForegroundPresentationDelegate: NSObject, UNUserNotificationCenterDelegate {
    private let viewedSession: () -> ViewedSession?
    private let onTap: (PushTap) -> Void

    public init(
        viewedSession: @escaping () -> ViewedSession?,
        onTap: @escaping (PushTap) -> Void
    ) {
        self.viewedSession = viewedSession
        self.onTap = onTap
    }

    private func pushTap(from userInfo: [AnyHashable: Any]) -> PushTap? {
        var payload: [String: Any] = [:]
        for (key, value) in userInfo {
            if let key = key as? String { payload[key] = value }
        }
        return PushTap.parse(payload)
    }

    public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        guard let tap = pushTap(from: notification.request.content.userInfo) else {
            completionHandler([])
            return
        }
        let decision = decideForegroundPresentation(tap: tap, viewed: viewedSession())
        completionHandler(decision.showsBanner ? [.banner] : [])
    }

    public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        if let tap = pushTap(from: response.notification.request.content.userInfo) {
            onTap(tap)
        }
        completionHandler()
    }
}
#endif
