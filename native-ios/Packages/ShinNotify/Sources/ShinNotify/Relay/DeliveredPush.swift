import Foundation
import ShinModels

/// The bounded routing hint the app keeps from a tapped notification (the Flutter AppDelegate's
/// `queueTaskPushTap`): known routing fields only, sizes capped, never notification content beyond the details
/// the answer sheet needs. Routing re-validates it (ShinRouting `PushTap.parse`).
public enum DeliveredPush {
    /// The hint from a notification's `userInfo` (`shinphony` plus the top-level `hostRef` / `contextJSON` of a
    /// private push), or nil when it is not a valid Shinphony push.
    public static func tapPayload(userInfo: [AnyHashable: Any], deliveredAt: Date? = nil) -> [String: JSONValue]? {
        guard var payload = userInfo["shinphony"] as? [String: Any] else { return nil }
        for key in ["hostRef", "contextJSON"] where payload[key] == nil {
            if let value = userInfo[key] as? String { payload[key] = value }
        }
        return tapPayload(payload, deliveredAt: deliveredAt)
    }

    /// The details fields kept, each with its UTF-8 byte limit.
    static let detailLimits: [(String, Int)] = [
        ("category", 32), ("agent", 32), ("title", 400), ("body", 1200), ("project", 64), ("session", 64),
    ]

    /// The hint from the `shinphony` dictionary itself.
    public static func tapPayload(_ payload: [String: Any], deliveredAt: Date? = nil) -> [String: JSONValue]? {
        guard let version = payload["version"] as? Int, version == 1 || version == 2,
              let host = payload["hostId"] as? String, let event = payload["eventId"] as? String,
              let status = payload["status"] as? String,
              matches(host, "[A-Za-z0-9_-]{1,64}"), matches(event, "[A-Za-z0-9_-]{1,64}"),
              ["completed", "failed", "attention"].contains(status)
        else { return nil }
        var tap: [String: JSONValue] = [
            "version": .int(1), "hostId": .string(host), "eventId": .string(event), "status": .string(status),
        ]
        if let deliveredAt, deliveredAt.timeIntervalSince1970 > 1_600_000_000 {
            tap["at"] = .int(Int(deliveredAt.timeIntervalSince1970 * 1000))
        }
        if let context = payload["context"] as? [String: Any],
           JSONSerialization.isValidJSONObject(context),
           let data = try? JSONSerialization.data(withJSONObject: context), data.count <= 3000,
           let value = try? JSONValue(parsingJSON: String(decoding: data, as: UTF8.self)) {
            tap["context"] = value
        }
        if let details = payload["details"] as? [String: Any] {
            var kept: [String: JSONValue] = [:]
            for (key, limit) in detailLimits {
                if let value = details[key] as? String, value.utf8.count <= limit { kept[key] = .string(value) }
            }
            if !kept.isEmpty { tap["details"] = .object(kept) }
        }
        if let hostRef = payload["hostRef"] as? String, matches(hostRef, "[A-Za-z0-9_-]{22}") {
            tap["hostRef"] = .string(hostRef)
        }
        if let route = payload["route"] as? [String: Any], let envelope = boundedRoute(route) {
            tap["route"] = envelope
        }
        if let opened = payload["contextJSON"] as? String, opened.utf8.count <= 1200 {
            tap["contextJSON"] = .string(opened)
        }
        return tap
    }

    /// A sealed route envelope `{v: 1, epk, n, ct}` within the sizes it can use; anything else is dropped.
    static func boundedRoute(_ route: [String: Any]) -> JSONValue? {
        guard let v = route["v"] as? Int, v == 1,
              let epk = route["epk"] as? String, let n = route["n"] as? String, let ct = route["ct"] as? String,
              matches(epk, "[A-Za-z0-9_-]{43}"), matches(n, "[A-Za-z0-9_-]{16}"), matches(ct, "[A-Za-z0-9_-]{40,1100}")
        else { return nil }
        return .object(["v": .int(1), "epk": .string(epk), "n": .string(n), "ct": .string(ct)])
    }

    static func matches(_ value: String, _ pattern: String) -> Bool {
        value.range(of: "\\A(?:\(pattern))\\z", options: .regularExpression) != nil
    }
}

/// The cold-start slot: the app delegate parks a tap before the app is ready; it is drained exactly once.
public actor PendingPushTap {
    private var pending: [String: JSONValue]?

    public init() {}
    /// Keeps a valid hint, replacing an older one. False (nothing kept) for an invalid payload.
    @discardableResult
    public func put(userInfo: [AnyHashable: Any], deliveredAt: Date? = nil) -> Bool {
        guard let tap = DeliveredPush.tapPayload(userInfo: userInfo, deliveredAt: deliveredAt) else { return false }
        pending = tap
        return true
    }

    public func take() -> [String: JSONValue]? {
        defer { pending = nil }
        return pending
    }
}
