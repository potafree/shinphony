import Foundation
import Inventory

/// The opaque sealed route of a private push: `{v: 1, epk, n, ct}`, base64url fields within the sizes the envelope
/// can actually use. Only this phone can open it.
public struct RouteEnvelope: Equatable, Sendable {
    public let v: Int
    public let epk: String
    public let n: String
    public let ct: String

    public init(epk: String, n: String, ct: String) {
        v = 1
        self.epk = epk
        self.n = n
        self.ct = ct
    }

    public static func parse(_ value: Any?) -> RouteEnvelope? {
        guard let map = value as? [String: Any], isOne(map["v"]) else { return nil }
        func text(_ field: Any?, _ min: Int, _ max: Int) -> String? {
            guard let s = field as? String, s.utf8.count >= min, s.utf8.count <= max,
                  RoutePattern.matches(s, "[A-Za-z0-9_-]+") else { return nil }
            return s
        }
        guard let epk = text(map["epk"], 43, 43), let n = text(map["n"], 16, 16), let ct = text(map["ct"], 40, 1100)
        else { return nil }
        return RouteEnvelope(epk: epk, n: n, ct: ct)
    }
}

/// A tapped push (notification or Live Activity) as native hands it over. Push payloads are untrusted routing hints,
/// never commands: everything is bounded here, and anything malformed is dropped rather than partly trusted.
public struct PushTap: Equatable, Sendable {
    public var hostId: String
    public var eventId: String
    public var status: String
    /// The plaintext route the push carried, kept only when it names this event.
    public var context: AgentRouteContext?
    public var liveActivity: Bool
    /// The agent's project (its directory name), to find the session when the push names no pane.
    public var project: String?
    /// Private mode: the sealed pane route and the opaque host reference that names the pairing.
    public var route: RouteEnvelope?
    public var hostRef: String?
    /// Private notifications: the route the Notification Service Extension opened, as JSON text.
    public var contextJSON: String?
    public var agent: String?
    /// The hashed agent session (`details.session`).
    public var session: String?
    public var category: String?
    public var at: Date?

    public init(
        hostId: String, eventId: String, status: String, context: AgentRouteContext? = nil,
        liveActivity: Bool = false, project: String? = nil, route: RouteEnvelope? = nil, hostRef: String? = nil,
        contextJSON: String? = nil, agent: String? = nil, session: String? = nil, category: String? = nil,
        at: Date? = nil
    ) {
        self.hostId = hostId
        self.eventId = eventId
        self.status = status
        self.context = context
        self.liveActivity = liveActivity
        self.project = project
        self.route = route
        self.hostRef = hostRef
        self.contextJSON = contextJSON
        self.agent = agent
        self.session = session
        self.category = category
        self.at = at
    }

    /// Native's id for a Live Activity tap whose activity shows no event yet.
    public static let noEventId = "activity"

    /// True when this tap came through the private path. Such a tap never opens the last session.
    public var isPrivate: Bool { route != nil || contextJSON != nil || hostRef != nil }

    /// False for a Live Activity still showing the app's own "Following" content.
    public var hasEvent: Bool { eventId != Self.noEventId }

    public static func parse(_ value: Any?) -> PushTap? {
        guard let map = value as? [String: Any], let version = map["version"] as? Int, version == 1 || version == 2,
              let host = map["hostId"] as? String, let event = map["eventId"] as? String,
              RoutePattern.matches(host, "[A-Za-z0-9_-]{1,64}"), RoutePattern.matches(event, "[A-Za-z0-9_-]{1,64}"),
              let status = map["status"] as? String, ["completed", "failed", "attention"].contains(status)
        else { return nil }
        let task = AgentRouteContext.parsePlaintext(map["context"] as? [String: Any])
        let details = map["details"] as? [String: Any]
        var project: String?
        if let raw = details?["project"] as? String {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, raw.count <= 64, !RoutePattern.contains(raw, "[\\x00-\\x1f\\x7f/\\\\]") {
                project = trimmed
            }
        }
        var agent: String?
        if let raw = details?["agent"] as? String {
            let value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !value.isEmpty, value.count <= 32, !RoutePattern.contains(value, "[\\x00-\\x1f\\x7f/\\\\]") { agent = value }
        }
        var at: Date?
        if let ms = map["at"] as? Int, ms >= 1_577_836_800_000, ms < 4_102_444_800_000 {
            at = Date(timeIntervalSince1970: Double(ms) / 1000)
        }
        let hostRef = (map["hostRef"] as? String).flatMap { RoutePattern.matches($0, "[A-Za-z0-9_-]{22}") ? $0 : nil }
        let contextJSON = (map["contextJSON"] as? String).flatMap { !$0.isEmpty && $0.utf8.count <= 1200 ? $0 : nil }
        let category = (details?["category"] as? String).flatMap { RoutePattern.matches($0, "[a-z_]{1,32}") ? $0 : nil }
        return PushTap(
            hostId: host, eventId: event, status: status,
            context: task?.route == event ? task : nil,
            liveActivity: (map["source"] as? String) == "liveActivity",
            project: project,
            route: RouteEnvelope.parse(map["route"]),
            hostRef: hostRef,
            contextJSON: contextJSON,
            agent: agent,
            session: parseAgentSessionKey(details?["session"]),
            category: category,
            at: at
        )
    }
}

func isOne(_ value: Any?) -> Bool {
    if let int = value as? Int { return int == 1 }
    return false
}

enum RoutePattern {
    static func matches(_ value: String, _ pattern: String) -> Bool {
        value.range(of: "^(?:\(pattern))$", options: .regularExpression) != nil
    }

    static func contains(_ value: String, _ pattern: String) -> Bool {
        value.range(of: pattern, options: .regularExpression) != nil
    }
}
