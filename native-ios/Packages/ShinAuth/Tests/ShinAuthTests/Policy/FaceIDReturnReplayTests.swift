import Foundation
import ShinAuth
import ShinKit
import ShinKitTesting
import XCTest

private struct ReplayRecord {
    let at: Date
    let step: String
    let outcome: String
    let reason: String
    let data: [String: Any]

    var line: String {
        var parts = [reason, outcome]
        if let cause = data["cause"] { parts.append("\(cause)") }
        if let trigger = data["trigger"] { parts.append("\(trigger)") }
        return parts.joined(separator: " ")
    }
}

private enum ReplayBundle {
    static func records(_ name: String) throws -> [ReplayRecord] {
        let url = TraceSchema.repositoryRoot.appendingPathComponent("fixtures/replay/unlock/\(name).json")
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let app = try XCTUnwrap(json["app"] as? [[String: Any]])
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return try app.map { record in
            ReplayRecord(at: try XCTUnwrap(format.date(from: try XCTUnwrap(record["at"] as? String))),
                         step: try XCTUnwrap(record["step"] as? String),
                         outcome: try XCTUnwrap(record["outcome"] as? String),
                         reason: try XCTUnwrap(record["reason"] as? String),
                         data: record["data"] as? [String: Any] ?? [:])
        }
    }

    static func sequence(_ records: [ReplayRecord]) -> [String] {
        records.filter { $0.step == "unlock" || $0.step == "connect" }.map(\.line)
    }

    static func gap(_ from: ReplayRecord, _ to: ReplayRecord) -> Duration {
        .milliseconds(Int((to.at.timeIntervalSince(from.at) * 1000).rounded()))
    }
}

final class FaceIDReturnReplayTests: XCTestCase {
    func testReplayTF191ObservedTraceIsTheBug() throws {
        let observed = try ReplayBundle.records("tf191-faceid-return-jump-other")
        XCTAssertEqual(observed.first { $0.reason == "app.foreground" }?.data["away_s"] as? Int, 28800)
        XCTAssertEqual(Array(ReplayBundle.sequence(observed).prefix(4)), [
            "unlock.refused skip", "connect.ssh_failed fail jump_other", "connect.ensure fail other return",
            "connect.failed fail other",
        ])
    }

    func testReplayTF191SameReturnReusesTheKeptUnlock() async throws {
        let observed = try ReplayBundle.records("tf191-faceid-return-jump-other")
        let refused = try XCTUnwrap(observed.first { $0.reason == "unlock.refused" })
        XCTAssertEqual(refused.data["policy"] as? String, "keep_while_open")
        XCTAssertEqual(refused.data["credential"] as? String, "device_key")
        let jump = observed.contains { $0.reason == "connect.ssh_failed" && $0.data["stage"] as? String == "jump" }
        let rig = ReturnRig(jump: jump)
        let result = await rig.returnThroughInactive(.milliseconds(1450))
        XCTAssertTrue(result.isReady, "\(result)")
        XCTAssertEqual(rig.unlockSequence, ["unlock.reused ok"])
        XCTAssertEqual(rig.trace.entries.first { $0.reason == "unlock.reused" }?.data, [
            "flow": .string("connect"), "credential": .string("device_key"), "policy": .string("keep_while_open"),
            "background": .bool(true), "age_s": .int(28800), "ms": .int(40), "inactive": .bool(false),
        ])
    }

    func testReplayTF192ObservedTraceIsTheBug() throws {
        let observed = try ReplayBundle.records("tf192-faceid-return-operation-not-active")
        XCTAssertEqual(observed.first { $0.reason == "app.foreground" }?.data["away_s"] as? Int, 1800)
        XCTAssertEqual(Array(ReplayBundle.sequence(observed).prefix(4)), [
            "unlock.refused skip", "connect.ssh_failed fail unlock_interrupted",
            "connect.ensure fail unlock_interrupted return", "connect.failed fail unlock_interrupted",
        ])
        let refused = try XCTUnwrap(observed.first { $0.reason == "unlock.refused" })
        XCTAssertEqual(refused.data["fail"] as? String, "operation_not_active")
        let sweeps = observed.filter { $0.reason == "notify.sweep" }
        XCTAssertEqual(sweeps.count, 2)
        XCTAssertGreaterThan(try XCTUnwrap(sweeps.last).at, refused.at)
    }

    func testReplayTF192SameReturnConnectsWhenIOSGoesInactiveAgain() async throws {
        let observed = try ReplayBundle.records("tf192-faceid-return-operation-not-active")
        let refused = try XCTUnwrap(observed.first { $0.reason == "unlock.refused" })
        XCTAssertEqual(refused.data["credential"] as? String, "device_key")
        let secondResume = try XCTUnwrap(observed.last { $0.reason == "notify.sweep" })
        let jump = observed.contains { $0.reason == "connect.ssh_failed" && $0.data["stage"] as? String == "jump" }
        let rig = ReturnRig(jump: jump)
        let result = await rig.returnThroughSecondInactive(ReplayBundle.gap(refused, secondResume))
        XCTAssertTrue(result.isReady, "\(result)")
        XCTAssertEqual(rig.unlockSequence, ["unlock.reused ok"])
    }

    func testReplayTF193ObservedTraceIsTheFalseSystemPrompt() throws {
        let observed = try ReplayBundle.records("tf193-faceid-return-end-wait-at-the-bound")
        XCTAssertEqual(ReplayBundle.sequence(observed), [
            "unlock.reused ok", "unlock.system_prompted ok", "connect.ensure ok return", "connect.reconnected ok",
        ])
        let reused = try XCTUnwrap(observed.first { $0.reason == "unlock.reused" })
        XCTAssertEqual(reused.data["ms"] as? Int, 3115)
        XCTAssertEqual(reused.data["inactive"] as? Bool, true)
    }

    func testReplayTF193SecondInactiveIsNotASystemPrompt() async throws {
        let observed = try ReplayBundle.records("tf193-faceid-return-end-wait-at-the-bound")
        let secondResume = try XCTUnwrap(observed.last { $0.reason == "notify.sweep" })
        let reused = try XCTUnwrap(observed.first { $0.reason == "unlock.reused" })
        let rig = ReturnRig(jump: false)
        await rig.keys.setSignFacts(UnlockFacts(biometry: true, reused: true, why: nil, ageSeconds: 28800.5,
                                                signMilliseconds: 10, waitMilliseconds: 3105, wentInactive: false))
        let result = await rig.returnThroughSecondInactive(ReplayBundle.gap(reused, secondResume))
        XCTAssertTrue(result.isReady, "\(result)")
        XCTAssertEqual(rig.unlockSequence, ["unlock.reused ok"])
        XCTAssertEqual(rig.trace.entries.first { $0.reason == "unlock.reused" }?.data["wait_ms"], .int(3105))
    }
}
