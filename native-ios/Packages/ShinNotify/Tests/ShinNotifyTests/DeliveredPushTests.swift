import Foundation
import ShinModels
import XCTest
@testable import ShinNotify

/// The tap half of flutter_test/task_push_test.dart, on the native boundary that keeps the bounded hint.
final class DeliveredPushTests: XCTestCase {
    static var payload: [String: Any] { [
        "version": 1,
        "hostId": "local-host_1",
        "eventId": "event-1",
        "status": "attention",
        "command": "must never execute",
    ] }

    func testTapPayloadAcceptsOnlyBoundedKnownRoutingFields() throws {
        let tap = try XCTUnwrap(DeliveredPush.tapPayload(userInfo: ["shinphony": Self.payload]))
        XCTAssertEqual(tap["hostId"], "local-host_1")
        XCTAssertEqual(tap["status"], "attention")
        XCTAssertNil(tap["command"], "unknown fields are dropped")
        var version2 = Self.payload
        version2["version"] = 2
        let tap2 = DeliveredPush.tapPayload(userInfo: ["shinphony": version2])
        XCTAssertEqual(tap2?["hostId"], "local-host_1")
        XCTAssertEqual(tap2?["status"], "attention")
        func with(_ key: String, _ value: Any?) -> [String: Any] {
            var copy = Self.payload
            copy[key] = value
            return copy
        }
        let bad: [Any?] = [
            nil, [Any](), "text",
            with("version", 3),
            with("hostId", "../host"),
            with("eventId", String.times("x", 65)),
            with("status", "execute"),
            with("hostId", nil),
        ]
        for value in bad {
            var userInfo: [AnyHashable: Any] = [:]
            if let value { userInfo["shinphony"] = value }
            XCTAssertNil(DeliveredPush.tapPayload(userInfo: userInfo), "\(String(describing: value))")
        }
    }

    func testColdStartTapDrainsOnceAndInvalidPayloadIsIgnored() async {
        let slot = PendingPushTap()
        let kept = await slot.put(userInfo: ["shinphony": [
            "version": 1, "hostId": "host", "eventId": "event", "status": "completed",
        ]])
        XCTAssertTrue(kept)
        let first = await slot.take()
        XCTAssertEqual(first?["status"], "completed")
        XCTAssertEqual(first?["eventId"], "event")
        let second = await slot.take()
        XCTAssertNil(second)
        let invalid = await slot.put(userInfo: ["shinphony": ["version": 1, "hostId": "host"]])
        XCTAssertFalse(invalid)
        let none = await slot.take()
        XCTAssertNil(none)
    }

    func testBoundsDetailsRouteAndDeliveryTime() throws {
        let envelope: [String: Any] = [
            "v": 1, "epk": String.times("e", 43), "n": String.times("n", 16), "ct": String.times("c", 40),
        ]
        let userInfo: [AnyHashable: Any] = [
            "aps": ["alert": ["title": "x"]],
            "shinphony": [
                "version": 2, "hostId": "h", "eventId": "e", "status": "attention",
                "details": ["category": "question", "title": String.times("t", 401), "body": "1. Yes", "extra": "x",
                            "agent": 7],
                "route": envelope,
            ] as [String: Any],
            "hostRef": String.times("r", 22),
            "contextJSON": String.times("j", 1201),
        ]
        let at = Date(timeIntervalSince1970: 1_800_000_000.5)
        let tap = try XCTUnwrap(DeliveredPush.tapPayload(userInfo: userInfo, deliveredAt: at))
        XCTAssertEqual(tap["version"], 1)
        XCTAssertEqual(tap["at"], .int(1_800_000_000_500))
        XCTAssertEqual(tap["details"], .object(["category": "question", "body": "1. Yes"]))
        XCTAssertEqual(tap["hostRef"], .string(.times("r", 22)))
        XCTAssertEqual(tap["route"]?.objectValue?["ct"], .string(.times("c", 40)))
        XCTAssertNil(tap["contextJSON"], "over 1200 bytes")
        var badRoute = userInfo
        var inner = userInfo["shinphony"] as! [String: Any]
        inner["route"] = ["v": 1, "epk": "short", "n": String.times("n", 16), "ct": String.times("c", 40)]
        badRoute["shinphony"] = inner
        XCTAssertNil(try XCTUnwrap(DeliveredPush.tapPayload(userInfo: badRoute))["route"])
        XCTAssertNil(DeliveredPush.tapPayload(userInfo: userInfo, deliveredAt: Date(timeIntervalSince1970: 1))?["at"])
    }
}

/// M87: every push of every Hook pipeline fixture (fixtures/pipeline, the Hook's testdata copy) passes
/// this layer with its routing facts and details intact, as plaintext and as a private push.
final class PipelineFixturePushTests: XCTestCase {
    static var fixtureDirectory: URL {
        var url = URL(fileURLWithPath: #filePath)
        while url.pathComponents.count > 1 {
            url.deleteLastPathComponent()
            let candidate = url.appendingPathComponent("fixtures/pipeline")
            if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        }
        return url
    }

    func testEveryPipelineFixturePushPassesTheDeliveredPushBoundary() throws {
        let files = try FileManager.default.contentsOfDirectory(at: Self.fixtureDirectory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        XCTAssertGreaterThanOrEqual(files.count, 100, "fixture copy missing")
        var fixtures = 0, pushes = 0
        for file in files {
            let object = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
            let steps = try XCTUnwrap(object?["steps"] as? [[String: Any]], file.lastPathComponent)
            fixtures += 1
            for step in steps {
                for push in (step["pushes"] as? [[String: Any]]) ?? [] {
                    pushes += 1
                    try check(push, fixture: file.lastPathComponent)
                }
            }
        }
        XCTAssertEqual(fixtures, files.count)
        XCTAssertGreaterThan(pushes, fixtures)
        print("pipeline fixtures: \(fixtures) fixtures, \(pushes) pushes")
    }

    private func check(_ push: [String: Any], fixture: String) throws {
        let details = try XCTUnwrap(push["details"] as? [String: Any], fixture)
        var shinphony: [String: Any] = [
            "version": 2, "hostId": "host", "eventId": push["eventId"] as Any, "status": push["status"] as Any,
            "details": details,
        ]
        if let route = details["route"] { shinphony["context"] = route }
        let plain = try XCTUnwrap(DeliveredPush.tapPayload(userInfo: ["aps": [:], "shinphony": shinphony]),
                                  "\(fixture) \(push["eventId"] ?? "")")
        XCTAssertEqual(plain["eventId"], .string(push["eventId"] as? String ?? "?"), fixture)
        XCTAssertEqual(plain["status"], .string(push["status"] as? String ?? "?"), fixture)
        let kept = plain["details"]?.objectValue ?? [:]
        for key in ["category", "agent", "title", "body", "project", "session"] {
            if let value = details[key] as? String {
                XCTAssertEqual(kept[key], .string(value), "\(fixture): details.\(key) dropped")
            }
        }
        if details["route"] != nil {
            XCTAssertNotNil(plain["context"], "\(fixture): route dropped")
        }
        shinphony.removeValue(forKey: "context")
        let opened = try JSONSerialization.data(withJSONObject: details["route"] ?? [String: Any](), options: [.sortedKeys])
        let sealed = try XCTUnwrap(DeliveredPush.tapPayload(userInfo: [
            "shinphony": shinphony, "hostRef": String.times("R", 22),
            "contextJSON": String(decoding: opened, as: UTF8.self),
        ]), fixture)
        XCTAssertEqual(sealed["hostRef"], .string(.times("R", 22)), fixture)
        XCTAssertNotNil(sealed["contextJSON"], "\(fixture): opened route dropped")
    }
}
