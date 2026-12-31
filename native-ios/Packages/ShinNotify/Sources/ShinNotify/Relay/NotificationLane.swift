import Foundation

/// The relay lane a build talks to. The strings, credential keys and path prefixes are the Flutter build's
/// (`NotificationLane` in lib/src/task_notification_client.dart), so a phone keeps its pairing across the rewrite.
public enum NotificationLane: String, CaseIterable, Sendable {
    case sandbox
    case testflight
    case production

    /// The Info.plist key a build sets to choose its lane (the Flutter build's `SHINPHONY_NOTIFICATION_LANE`).
    public static let infoKey = "ShinNotificationLane"

    /// One of the three lane names; anything else fails closed.
    public init(buildValue: String) throws {
        guard let lane = NotificationLane(rawValue: buildValue) else { throw NotificationLaneError.unknown }
        self = lane
    }

    /// An explicit build value wins (unknown or not a string fails closed). Absent or empty: a debug build is
    /// `sandbox`, every other build `production`. TestFlight builds use the production APNs gateway and ship
    /// `production`, as the Flutter TF pipeline does; `testflight` is chosen only by the explicit value.
    public static func resolve(infoValue: Any?, isDebug: Bool) throws -> NotificationLane {
        switch infoValue {
        case nil:
            break
        case let text as String:
            if !text.isEmpty { return try NotificationLane(buildValue: text) }
        default:
            throw NotificationLaneError.unknown
        }
        return isDebug ? .sandbox : .production
    }

    /// The lane of the running build, from `bundle`'s Info.plist.
    public static func current(bundle: Bundle = .main) throws -> NotificationLane {
        #if DEBUG
        let debug = true
        #else
        let debug = false
        #endif
        return try resolve(infoValue: bundle.object(forInfoDictionaryKey: infoKey), isDebug: debug)
    }

    /// The `environment` the relay reports for a registration in this lane.
    public var apnsEnvironment: String { self == .sandbox ? "sandbox" : "production" }

    /// K4's keychain account for this lane.
    public var credentialKey: String { "shinphony.taskNotifications.\(rawValue).owner.v1" }

    /// The relay path prefix of this lane.
    public var pathPrefix: String { self == .sandbox ? "" : "/\(rawValue)" }
}

public enum NotificationLaneError: Error, Equatable, Sendable {
    case unknown
}
