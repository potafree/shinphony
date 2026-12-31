import Foundation
import Inventory

enum PresencePattern {
    static func matches(_ value: String, _ pattern: String) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: "^(?:\(pattern))$") else { return false }
        let range = NSRange(value.startIndex..., in: value)
        return regex.firstMatch(in: value, range: range) != nil
    }
}

/// One delivered Shinphony notification, as native read it (B10).
public struct DeliveredNotice: Equatable, Sendable {
    public var id: String
    public var date: Date
    public var hostId: String
    public var eventId: String
    public var status: String
    public var category: String?
    public var session: String?

    public init(id: String, date: Date, hostId: String, eventId: String, status: String, category: String? = nil, session: String? = nil) {
        self.id = id; self.date = date; self.hostId = hostId; self.eventId = eventId
        self.status = status; self.category = category; self.session = session
    }

    public var needsYou: Bool { pushNeedsYou(category: category, status: status) }

    /// Reads one entry of native `deliveredFacts`; nil when malformed.
    public static func parse(_ value: Any?) -> DeliveredNotice? {
        guard let map = value as? [String: Any] else { return nil }
        guard let id = map["id"] as? String, !id.isEmpty, id.count <= 256 else { return nil }
        let millis: Int
        switch map["date"] {
        case let int as Int: millis = int
        case let number as NSNumber: millis = number.intValue
        default: return nil
        }
        guard millis > 0 else { return nil }
        guard let host = map["hostId"] as? String, PresencePattern.matches(host, "[A-Za-z0-9_-]{1,64}") else { return nil }
        guard let event = map["eventId"] as? String, PresencePattern.matches(event, "[A-Za-z0-9_-]{1,64}") else { return nil }
        guard let status = map["status"] as? String, ["completed", "failed", "attention"].contains(status) else { return nil }
        let category = (map["category"] as? String).flatMap { PresencePattern.matches($0, "[a-z_]{1,32}") ? $0 : nil }
        return DeliveredNotice(
            id: id, date: Date(timeIntervalSince1970: Double(millis) / 1000),
            hostId: host, eventId: event, status: status, category: category,
            session: parseAgentSessionKey(map["session"]) ?? agentSessionKeyOf(map["agent"], map["thread"])
        )
    }
}

/// Whether a push asks for the user: its category when named, else the status word.
public func pushNeedsYou(category: String?, status: String) -> Bool {
    switch category {
    case "question", "approval_required", "approval", "attention", "needs_attention":
        return true
    case "task_started", "task_complete", "error", "session_started", "session_ended":
        return false
    default:
        return status == "attention"
    }
}

/// What the app knows about one agent session at one moment.
public struct SessionNews: Equatable, Sendable {
    public var hostId: String
    public var session: String
    public var at: Date
    public var needsYou: Bool
    public init(hostId: String, session: String, at: Date, needsYou: Bool) {
        self.hostId = hostId; self.session = session; self.at = at; self.needsYou = needsYou
    }
}

/// News from rows whose state is a fact: named session, known state from hooks
/// or herdr status (a coarse multiplexer guess is no fact), and a `since`.
public func newsFromRows(hostId: String, rows: [AgentConversation]) -> [SessionNews] {
    rows.compactMap { row in
        guard let session = row.agentSession, let since = row.since, row.state != .unknown else { return nil }
        let trusted = row.stateSource == .hook || (row.stateSource == .mux && row.isHerdr)
        guard trusted else { return nil }
        return SessionNews(hostId: hostId, session: session, at: since, needsYou: row.needsYou)
    }
}

/// News from session_ended pushes: an ended session no longer asks.
public func newsFromEnded(hostId: String, ended: [String: Date]) -> [SessionNews] {
    ended.map { SessionNews(hostId: hostId, session: $0.key, at: $0.value, needsYou: false) }
}

/// What a Live Activity fact carries for the sweep: routing ids, status,
/// category and the activity's own time. Blind (no session) is no fact.
public struct LiveActivityFact: Equatable, Sendable {
    public var hostId: String
    public var eventId: String
    public var status: String
    public var category: String?
    public var at: Date?

    public init(hostId: String, eventId: String, status: String, category: String?, at: Date?) {
        self.hostId = hostId; self.eventId = eventId; self.status = status; self.category = category; self.at = at
    }

    public static func parse(_ value: Any?) -> LiveActivityFact? {
        guard let map = value as? [String: Any],
              let host = map["hostId"] as? String, PresencePattern.matches(host, "[A-Za-z0-9_-]{1,64}"),
              let event = map["eventId"] as? String, PresencePattern.matches(event, "[A-Za-z0-9_-]{1,64}"),
              let status = map["status"] as? String, ["completed", "failed", "attention"].contains(status)
        else { return nil }
        var category = map["category"] as? String
        if category == nil, let details = map["details"] as? [String: Any] { category = details["category"] as? String }
        let millis: Int?
        switch map["at"] {
        case let int as Int: millis = int
        case let number as NSNumber: millis = number.intValue
        default: millis = nil
        }
        return LiveActivityFact(
            hostId: host, eventId: event, status: status, category: category,
            at: millis.map { Date(timeIntervalSince1970: Double($0) / 1000) }
        )
    }
}

/// News from a Live Activity the app sees now. A blind activity is no fact.
public func newsFromActivity(_ activity: LiveActivityFact, session: String?) -> SessionNews? {
    guard let session, let at = activity.at else { return nil }
    return SessionNews(hostId: activity.hostId, session: session, at: at, needsYou: pushNeedsYou(category: activity.category, status: activity.status))
}

public struct SessionRef: Hashable, Sendable {
    public var hostId: String
    public var session: String
    public init(hostId: String, session: String) { self.hostId = hostId; self.session = session }
}

public struct SessionLatest: Equatable, Sendable {
    public var at: Date
    public var asks: Bool
    public init(at: Date, asks: Bool) { self.at = at; self.asks = asks }
}

/// Per session, the newest fact overall. A tie between asking and not asking
/// counts as asking (keep). Only the newest fact decides: fact times come from
/// mixed clocks, so no cross-clock date comparison may remove a banner while
/// the session asks.
public func latestBySession(_ news: [SessionNews]) -> [SessionRef: SessionLatest] {
    var out: [SessionRef: SessionLatest] = [:]
    for item in news {
        let key = SessionRef(hostId: item.hostId, session: item.session)
        if let known = out[key] {
            if item.at > known.at || (item.at == known.at && item.needsYou) {
                out[key] = SessionLatest(at: item.at, asks: item.needsYou)
            }
        } else {
            out[key] = SessionLatest(at: item.at, asks: item.needsYou)
        }
    }
    return out
}

public enum DeliveredVerdict: Sendable, Equatable, CaseIterable {
    case cleared, keptNotNeedsYou, keptNoSession, keptUnknown, keptNewer, keptStillAsks
}

public struct DeliveredClearPlan: Sendable {
    public var verdicts: [(DeliveredNotice, DeliveredVerdict)]
    public init(_ verdicts: [(DeliveredNotice, DeliveredVerdict)]) { self.verdicts = verdicts }
    public var remove: [DeliveredNotice] {
        verdicts.filter { $0.1 == .cleared }.map(\.0)
    }
    public func count(_ verdict: DeliveredVerdict) -> Int {
        verdicts.filter { $0.1 == verdict }.count
    }
}

/// The pure B10 decision: removed only when the notice asks, names its
/// session, the newest fact says it does not ask, and it is strictly older.
public func planDeliveredClear(delivered: [DeliveredNotice], latest: [SessionRef: SessionLatest]) -> DeliveredClearPlan {
    DeliveredClearPlan(delivered.map { notice in
        (notice, verdict(notice, latest))
    })
}

private func verdict(_ notice: DeliveredNotice, _ latest: [SessionRef: SessionLatest]) -> DeliveredVerdict {
    if !notice.needsYou { return .keptNotNeedsYou }
    guard let session = notice.session else { return .keptNoSession }
    guard let newest = latest[SessionRef(hostId: notice.hostId, session: session)] else { return .keptUnknown }
    if newest.asks { return .keptStillAsks }
    return notice.date < newest.at ? .cleared : .keptNewer
}
