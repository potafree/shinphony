import Foundation
import NotifyUI
import ShinRouting

/// A delivered notification's tap as the app keeps it (port of the Flutter AppDelegate mirror): string keys only,
/// the details the routing and the question panel read, and the delivered time as `at` (ms) when the push did not
/// name its own.
public struct NotificationTapPayload: @unchecked Sendable {
    public let tap: PushTap
    public let question: TaskQuestion?
    public let payload: [String: Any]

    public static func parse(_ userInfo: [AnyHashable: Any], deliveredAt: Date?) -> NotificationTapPayload? {
        var payload: [String: Any] = [:]
        for (key, value) in userInfo {
            if let key = key as? String { payload[key] = value }
        }
        // A real push carries its routing under `shinphony`, with a private push's `hostRef` / `contextJSON` beside
        // it (Flutter ios/Runner/AppDelegate.swift:543, 671; NR-99c). A flat payload (a queued tap) stays as it is.
        if let nested = payload["shinphony"] as? [String: Any] {
            var merged = nested
            for key in ["hostRef", "contextJSON", "at"] where merged[key] == nil {
                if let value = payload[key] { merged[key] = value }
            }
            payload = merged
        }
        if payload["at"] == nil, let deliveredAt {
            payload["at"] = Int((deliveredAt.timeIntervalSince1970 * 1000).rounded())
        }
        guard let tap = PushTap.parse(payload) else { return nil }
        return NotificationTapPayload(tap: tap, question: taskQuestion(fromPushPayload: payload), payload: payload)
    }
}
