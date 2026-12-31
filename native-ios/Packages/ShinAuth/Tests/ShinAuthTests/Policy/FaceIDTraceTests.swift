import Foundation
import ShinAuth
import ShinKit
import ShinKitTesting
import XCTest

final class FaceIDTraceTests: XCTestCase {
    private func unlock(_ rig: GateRig, _ key: String = "k0") async -> KeyUnlock {
        await UnlockScope.flow(.connect) { await rig.gate.unlockForKey(key) }
    }

    private func facts(reused: Bool, why: String? = nil, age: Double? = nil, ms: Int? = nil, waitMs: Int? = nil,
                       inactive: Bool = false, biometry: Bool = true) -> UnlockFacts {
        UnlockFacts(biometry: biometry, reused: reused, why: why, ageSeconds: age, signMilliseconds: ms,
                    waitMilliseconds: waitMs, wentInactive: inactive)
    }

    func testFirstPromptOfAProcessIsAColdStartWithNoAge() async {
        let rig = await GateRig().enabled()
        _ = await unlock(rig)
        XCTAssertEqual(rig.unlocks.map(\.reason), ["unlock.prompted"])
        XCTAssertEqual(rig.lastData(), [
            "flow": .string("connect"), "credential": .string("key"),
            "policy": .string("once_per_unlock"), "why": .string("cold_start"),
        ])
    }

    func testDeviceLockClosesTheWindowClosedLockWithAge() async {
        let rig = await GateRig().enabled()
        _ = await unlock(rig)
        rig.advance(minutes: 12)
        await rig.gate.deviceLocked()
        _ = await unlock(rig)
        XCTAssertEqual(rig.lastData()["why"], .string("closed_lock"))
        XCTAssertEqual(rig.lastData()["age_s"], .int(600))
    }

    func testLongTripAwayIsClosedAwayAlsoBeforeTheAppCameBack() async {
        let rig = await GateRig().enabled()
        _ = await unlock(rig)
        await rig.gate.leftForeground()
        rig.advance(minutes: 16)
        let background = await UnlockScope.windowOnly { await rig.gate.unlockForKey("k0") }
        XCTAssertEqual(background, .refused)
        XCTAssertEqual(rig.unlocks.last?.reason, "unlock.refused")
        XCTAssertEqual(rig.lastData()["why"], .string("closed_away"))
        await rig.gate.returnedToForeground()
        _ = await unlock(rig)
        XCTAssertEqual(rig.unlocks.last?.reason, "unlock.prompted")
        XCTAssertEqual(rig.lastData()["why"], .string("closed_away"))
        XCTAssertEqual(rig.lastData()["age_s"], .int(900))
    }

    func testKeepUnlockedRunsOutExpired() async {
        let rig = await GateRig().enabled()
        _ = await rig.gate.setPolicy(.keepWhileOpen)
        _ = await rig.gate.setKeepOpenHours(1)
        _ = await unlock(rig)
        rig.advance(minutes: 61)
        _ = await unlock(rig)
        XCTAssertEqual(rig.lastData()["why"], .string("expired"))
        XCTAssertEqual(rig.lastData()["age_s"], .int(3600))
        XCTAssertEqual(rig.lastData()["policy"], .string("keep_while_open"))
    }

    func testSettingsChangeClosesTheWindowClosedSettings() async {
        let rig = await GateRig().enabled()
        _ = await unlock(rig)
        _ = await rig.gate.setPolicy(.oncePerUnlock)
        _ = await unlock(rig)
        XCTAssertEqual(rig.lastData()["why"], .string("closed_settings"))
    }

    func testEveryConnectionAndAlwaysAskKeysNameTheirPolicy() async {
        let rig = await GateRig().enabled()
        _ = await rig.gate.setAlwaysAsk("k1", true)
        _ = await unlock(rig)
        _ = await unlock(rig, "k1")
        XCTAssertEqual(rig.lastData()["why"], .string("always_ask_key"))
        _ = await rig.gate.setPolicy(.everyConnection)
        _ = await unlock(rig)
        _ = await unlock(rig)
        XCTAssertEqual(rig.lastData()["why"], .string("policy_every"))
    }

    func testCancelledPromptCarriesItsWhyToo() async {
        let rig = await GateRig().enabled()
        await rig.auth.script([.cancelled])
        let result = await unlock(rig)
        XCTAssertEqual(result, .cancelled)
        XCTAssertEqual(rig.unlocks.map(\.reason), ["unlock.cancelled"])
        XCTAssertEqual(rig.lastData()["why"], .string("cold_start"))
    }

    func testReuseNamesNoWhy() async {
        let rig = await GateRig().enabled()
        _ = await unlock(rig)
        _ = await unlock(rig)
        XCTAssertEqual(rig.unlocks.last?.reason, "unlock.reused")
        XCTAssertNil(rig.lastData()["why"])
    }

    func testProtectedPasswordAsksOnEachReadPerReadPassword() async {
        let rig = await GateRig().enabled()
        _ = await unlock(rig)
        rig.clock.advance(by: .seconds(70))
        await rig.gate.recordPasswordPrompt(confirmed: true)
        XCTAssertEqual(rig.lastData(), [
            "flow": .string("other"), "credential": .string("password"), "policy": .string("per_read"),
            "why": .string("per_read_password"), "age_s": .int(60),
        ])
    }

    func testDeviceKeyPromptTakesTheSignerWhyAndAge() async {
        let rig = await GateRig().enabled()
        await rig.gate.recordDeviceKeyUse(prompted: true, confirmed: true,
                                          facts: facts(reused: false, why: "closed_away", age: 1000.4))
        XCTAssertEqual(rig.unlocks.map(\.reason), ["unlock.prompted"])
        XCTAssertEqual(rig.lastData(), [
            "flow": .string("other"), "credential": .string("device_key"), "policy": .string("once_per_unlock"),
            "why": .string("closed_away"), "age_s": .int(900),
        ])
    }

    func testOpenAppWindowButSignerAskedIsNativeCacheEmpty() async {
        let rig = await GateRig().enabled()
        _ = await unlock(rig)
        await rig.gate.recordDeviceKeyUse(prompted: true, confirmed: true,
                                          facts: facts(reused: false, why: "closed_settings"))
        XCTAssertEqual(rig.lastData()["why"], .string("native_cache_empty"))
        XCTAssertEqual(rig.lastData()["native"], .string("closed_settings"))
    }

    func testSignerWithoutAReasonIsDeviceKey() async {
        let rig = await GateRig().enabled()
        await rig.gate.recordDeviceKeyUse(prompted: true, confirmed: false, facts: nil)
        XCTAssertEqual(rig.unlocks.map(\.reason), ["unlock.cancelled"])
        XCTAssertEqual(rig.lastData()["why"], .string("device_key"))
    }

    func testSlowOrInactiveReuseIsRecordedAsASystemPrompt() async {
        let rig = await GateRig().enabled()
        await rig.gate.recordDeviceKeyUse(prompted: false, confirmed: true,
                                          facts: facts(reused: true, age: 640, ms: 300, inactive: true))
        await rig.gate.recordDeviceKeyUse(prompted: false, confirmed: true,
                                          facts: facts(reused: true, age: 30, ms: 1500))
        await rig.gate.recordDeviceKeyUse(prompted: false, confirmed: true,
                                          facts: facts(reused: true, age: 30, ms: 40))
        XCTAssertEqual(rig.unlocks.map(\.reason), [
            "unlock.reused", "unlock.system_prompted", "unlock.reused", "unlock.system_prompted", "unlock.reused",
        ])
        let system = rig.unlocks.filter { $0.reason == "unlock.system_prompted" }.map(\.data)
        XCTAssertEqual(system, [
            ["flow": .string("other"), "credential": .string("device_key"), "policy": .string("once_per_unlock"),
             "cached_age_s": .int(600), "inactive": .bool(true), "slow": .bool(false)],
            ["flow": .string("other"), "credential": .string("device_key"), "policy": .string("once_per_unlock"),
             "cached_age_s": .int(10), "inactive": .bool(false), "slow": .bool(true)],
        ])
    }

    func testKeyWithoutFaceIDRecordsNothing() async {
        let rig = await GateRig().enabled()
        await rig.gate.recordDeviceKeyUse(prompted: false, confirmed: true, facts: .withoutBiometry)
        XCTAssertTrue(rig.unlocks.isEmpty)
    }

    func testBackgroundAndForegroundRecordedOnceWithTimeAway() async {
        let rig = GateRig()
        await rig.gate.returnedToForeground()
        await rig.gate.leftForeground()
        await rig.gate.leftForeground()
        rig.advance(minutes: 11)
        await rig.gate.returnedToForeground()
        await rig.gate.returnedToForeground()
        XCTAssertEqual(Self.lifecycle(rig), ["app.background", "app.foreground"])
        XCTAssertEqual(rig.trace.entries.last?.data, ["away_s": .int(600)])
    }

    func testDeviceLockAndUnlockRecordedOnChangeOnly() async {
        let rig = GateRig()
        await rig.gate.deviceLocked()
        await rig.gate.deviceLocked()
        await rig.gate.deviceUnlocked()
        await rig.gate.deviceUnlocked()
        await rig.gate.deviceLocked()
        XCTAssertEqual(Self.lifecycle(rig), ["device.locked", "device.unlocked", "device.locked"])
        XCTAssertTrue(rig.trace.entries.allSatisfy { $0.data.isEmpty })
    }

    func testNoFaceIDPlatformRecordsNoLifecycle() async {
        let rig = GateRig(available: false)
        await rig.gate.leftForeground()
        await rig.gate.returnedToForeground()
        await rig.gate.deviceLocked()
        XCTAssertTrue(Self.lifecycle(rig).isEmpty)
    }

    func testEveryUnlockAppAndDeviceRecordFitsTheSchemaDataRules() async throws {
        let schema = try TraceSchema.load()
        let rig = GateRig(answers: [.unlocked, .unlocked, .unlocked, .cancelled])
        _ = await rig.gate.setEnabled(true)
        _ = await rig.gate.setAlwaysAsk("k1", true)
        _ = await unlock(rig)
        _ = await unlock(rig, "k1")
        await rig.gate.leftForeground()
        rig.advance(minutes: 120)
        await rig.gate.deviceLocked()
        await rig.gate.deviceUnlocked()
        await rig.gate.returnedToForeground()
        _ = await unlock(rig)
        await rig.gate.recordPasswordPrompt(confirmed: true)
        await rig.gate.recordDeviceKeyUse(prompted: false, confirmed: true,
                                          facts: facts(reused: true, age: 9000, ms: 4000, inactive: true))
        await rig.gate.recordDeviceKeyUse(prompted: true, confirmed: true,
                                          facts: facts(reused: false, why: "closed_away", age: 12))
        await UnlockScope.windowOnly {
            await rig.gate.recordDeviceKeyUse(prompted: true, confirmed: false, facts: nil,
                                              failure: "inactive_wait_timeout")
        }
        XCTAssertEqual(Set(rig.trace.entries.map(\.step.rawValue)), ["unlock", "app", "device"])
        for entry in rig.trace.entries {
            try schema.check(entry)
        }
    }

    func testEveryGateReasonIsInTheSchemaAppList() throws {
        let schema = try TraceSchema.load()
        let codes = UnlockTraceReason.allCases.map { "\($0.step.rawValue).\($0.code)" }
            + LifecycleTraceReason.allCases.map { "\($0.step.rawValue).\($0.code)" }
        XCTAssertEqual(codes.filter { !schema.appReasons.contains($0) }, [])
        XCTAssertEqual(UnlockWhy.allCases.map(\.rawValue), schema.unlockWhy)
        XCTAssertEqual(UnlockFailCode.codes, schema.unlockFail)
        XCTAssertEqual(TraceSeconds.buckets, schema.ageBuckets)
    }

    private static func lifecycle(_ rig: GateRig) -> [String] {
        rig.trace.entries.filter { ["app", "device"].contains($0.step.rawValue) }.compactMap(\.reason)
    }
}

struct TraceSchema {
    struct Rule {
        let steps: [String]
        let data: [String: Any]
    }

    let rules: [Rule]
    let appReasons: Set<String>
    let unlockWhy: [String]
    let unlockFail: [String]
    let ageBuckets: [Int]

    static var repositoryRoot: URL {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<7 { url.deleteLastPathComponent() }
        return url
    }

    static func load() throws -> TraceSchema {
        let url = repositoryRoot.appendingPathComponent("fixtures/replay/schema/trace-v1.schema.json")
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let defs = try XCTUnwrap(json["$defs"] as? [String: Any])
        let record = try XCTUnwrap(defs["record"] as? [String: Any])
        let all = try XCTUnwrap(record["allOf"] as? [[String: Any]])
        var rules: [Rule] = []
        for rule in all {
            guard let condition = (rule["if"] as? [String: Any])?["properties"] as? [String: Any],
                  (condition["layer"] as? [String: Any])?["const"] as? String == "app",
                  let data = ((rule["then"] as? [String: Any])?["properties"] as? [String: Any])?["data"]
                    as? [String: Any],
                  let steps = (condition["step"] as? [String: Any])?["enum"] as? [String] else { continue }
            rules.append(Rule(steps: steps, data: data))
        }
        let unlock = try XCTUnwrap(json["x-unlock"] as? [String: Any])
        return TraceSchema(rules: rules, appReasons: Set(try appReasonList(json)),
                           unlockWhy: try XCTUnwrap(unlock["why"] as? [String]),
                           unlockFail: try XCTUnwrap(unlock["fail"] as? [String]),
                           ageBuckets: try XCTUnwrap(unlock["age_s"] as? [Int]))
    }

    private static func appReasonList(_ json: [String: Any]) throws -> [String] {
        let reasons = try XCTUnwrap(json["x-reasons"] as? [String: Any])
        let app = try XCTUnwrap(reasons["app"] as? [String: [String]])
        return app.values.flatMap { $0 }
    }

    func check(_ entry: TraceEntry) throws {
        if entry.step.rawValue == "device" {
            XCTAssertTrue(entry.data.isEmpty, "\(entry)")
            return
        }
        let rule = try XCTUnwrap(rules.first { $0.steps.contains(entry.step.rawValue) }, "\(entry)")
        let allowed = try XCTUnwrap(rule.data["properties"] as? [String: [String: Any]])
        for key in rule.data["required"] as? [String] ?? [] {
            XCTAssertNotNil(entry.data[key], "\(entry) lacks \(key)")
        }
        for (key, value) in entry.data {
            let spec = try XCTUnwrap(allowed[key], "\(entry) has \(key)")
            switch value {
            case let .string(text):
                let values = try XCTUnwrap(spec["enum"] as? [Any], "\(entry) \(key)")
                XCTAssertTrue(values.contains { ($0 as? String) == text }, "\(entry) \(key)=\(text)")
            case let .int(number):
                if let values = spec["enum"] as? [Any] {
                    XCTAssertTrue(values.contains { ($0 as? Int) == number }, "\(entry) \(key)=\(number)")
                } else {
                    XCTAssertEqual(spec["type"] as? String, "integer", "\(entry) \(key)")
                    XCTAssertGreaterThanOrEqual(number, spec["minimum"] as? Int ?? 0)
                }
            case .bool:
                XCTAssertEqual(spec["type"] as? String, "boolean", "\(entry) \(key)")
            }
        }
    }
}
