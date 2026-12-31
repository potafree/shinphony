import Foundation
import ShinModels
@testable import ShinRouting

/// Shared payloads of the Dart tap tests (task_tap_decision_test, task_push_route_test, notification_open_test).
enum TapFixtures {
    static let epk = "AQIDBAUGBwgJCgsMDQ4PEBESExQVFhcYGRobHB0eHyA"
    static let nonce = "AQIDBAUGBwgJCgsM"
    static let ct = "AQIDBAUGBwgJCgsMDQ4PEBESExQVFhcYGRobHB0eHyAhIiMkJSYnKCkqKywtLi8"
    static let hostRef = "B2Eb2Eb2Eb2Eb2Eb2Eb2E0"
    static var envelope: [String: Any] { ["v": 1, "epk": epk, "n": nonce, "ct": ct] }
    static let binaryA = String(repeating: "a", count: 64)
    static let binaryB = String(repeating: "b", count: 64)

    /// The route an envelope opens to, as the Hook seals it.
    static var tappedRoute: [String: Any] {
        [
            "version": 1, "agent": "codex", "thread": "thread", "title": "Refactor the picker",
            "multiplexer": "hc", "session": "t1jv", "window": "0", "route": "route_event", "binary": binaryA,
        ]
    }

    /// A plaintext notification's own context (the old payload shape).
    static var plainContext: [String: Any] {
        [
            "version": 1, "agent": "codex", "thread": "thread", "title": "Refactor the picker",
            "multiplexer": "tmux", "session": "flare", "route": "route_event", "binary": binaryB,
        ]
    }

    static func tap(
        liveActivity: Bool = false, eventId: String = "route_event", status: String = "attention",
        route: [String: Any]? = nil, hostRef: String? = nil, contextJSON: String? = nil,
        context: [String: Any]? = nil, details: [String: Any]? = nil, hostId: String = "host"
    ) -> [String: Any] {
        var value: [String: Any] = [
            "version": liveActivity ? 2 : 1, "hostId": hostId, "eventId": eventId, "status": status,
        ]
        if liveActivity { value["source"] = "liveActivity" }
        if let route { value["route"] = route }
        if let hostRef { value["hostRef"] = hostRef }
        if let contextJSON { value["contextJSON"] = contextJSON }
        if let context { value["context"] = context }
        if let details { value["details"] = details }
        return value
    }

    /// What TaskActivityManager.tap builds for the activity the app started itself.
    static var localWaiting: [String: Any] { tap(liveActivity: true, eventId: "activity") }
    /// The relay's push-to-start event: a hostRef, an event id, and no route.
    static var autoStarted: [String: Any] { tap(liveActivity: true, eventId: "start_0123456789ab", hostRef: hostRef) }
    static var relayActivity: [String: Any] { tap(liveActivity: true, route: envelope, hostRef: hostRef) }
    static var privateNotification: [String: Any] {
        tap(
            hostRef: hostRef,
            contextJSON: "{\"version\":1,\"agent\":\"codex\",\"thread\":\"thread\",\"title\":\"Refactor\","
                + "\"multiplexer\":\"hc\",\"session\":\"t1jv\",\"window\":\"0\",\"route\":\"route_event\","
                + "\"binary\":\"\(binaryA)\"}"
        )
    }
    static var plainNotification: [String: Any] { tap(context: plainContext) }
    static var plainNotificationNoContext: [String: Any] { tap(details: ["project": "Shinphony"]) }

    static func opener(_ result: [String: Any]?) -> RouteOpener {
        { _, _, _ in result }
    }
}

enum FixturePaths {
    static var repoRoot: URL {
        var url = URL(fileURLWithPath: #filePath)
        while url.pathComponents.count > 1 {
            url.deleteLastPathComponent()
            if FileManager.default.fileExists(atPath: url.appendingPathComponent("fixtures/task_tap").path) {
                return url
            }
        }
        return url
    }

    static func json(_ relative: String) -> [String: Any] {
        let data = try! Data(contentsOf: repoRoot.appendingPathComponent(relative))
        return try! JSONSerialization.jsonObject(with: data) as! [String: Any]
    }
}

struct SocketFailure: Error {}
