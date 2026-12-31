import Foundation
import ShinAuth
import ShinKit
import ShinKitTesting
import XCTest

struct ReturnRig {
    static let keyID = "se-p256:44444444-4444-4444-4444-444444444444"

    let base: GateRig
    let lifecycle: ManualLifecyclePhaseSource
    let credentials: PolicyCredentialGate
    let request: UnlockRequest

    var keys: RecordingDeviceKeys { base.keys }
    var clock: ManualClock { base.clock }
    var trace: RecordingTraceSink { base.trace }

    init(jump: Bool, bound: Duration = .seconds(10)) {
        base = GateRig(stored: .ok(StoredBiometricValues(enabled: true, policy: .keepWhileOpen, keepOpenHours: 8)))
        lifecycle = ManualLifecyclePhaseSource(.active)
        credentials = PolicyCredentialGate(gate: base.gate, deviceKeys: base.keys, lifecycle: lifecycle,
                                           clock: base.clock, activeBound: bound)
        request = UnlockRequest(credentialID: Self.keyID, hop: jump ? .jump(index: 0) : .target)
    }

    var unlockSequence: [String] {
        trace.entries.filter { $0.step.rawValue == "unlock" }.map { "\($0.reason ?? "") \($0.outcome.rawValue)" }
    }

    func reconnectOnReturn() async -> DeviceKeyUse {
        let credentials = credentials
        let request = request
        return await UnlockScope.flow(.connect) { await credentials.deviceSigningKey(request, intent: .silent) }
    }

    func returnThroughInactive(_ transition: Duration) async -> DeviceKeyUse {
        let lifecycle = lifecycle
        await keys.onAfterWindowCheck { lifecycle.set(.inactive) }
        return await resume(after: transition)
    }

    func returnThroughSecondInactive(_ transition: Duration) async -> DeviceKeyUse {
        let lifecycle = lifecycle
        await keys.onSignatureReturns { lifecycle.set(.inactive) }
        return await resume(after: transition)
    }

    private func resume(after transition: Duration) async -> DeviceKeyUse {
        let task = Task { await reconnectOnReturn() }
        await clock.waitForSleepers(1)
        clock.advance(by: transition)
        lifecycle.set(.active)
        return await task.value
    }
}

final class FaceIDReturnTimingTests: XCTestCase {
    func testForegroundRequiredIsUnlockInterruptedNeverJumpOther() {
        for code in ["foreground_required", "password_interrupted", "biometry_interrupted"] {
            XCTAssertEqual(UnlockCause.of(nativeCode: code), .unlockInterrupted, code)
        }
        let stop = CredentialAuthorization.interrupted(reason: "inactive_wait_timeout").stop(at: .jump(index: 0))
        XCTAssertEqual(stop, LocalUnlockStop(cause: .unlockInterrupted, hop: .jump(index: 0),
                                             reason: "inactive_wait_timeout"))
        XCTAssertEqual(stop?.cause.failureCode, "unlock_interrupted")
        XCTAssertEqual(stop?.cause.unlockOutcome, .interrupted)
        XCTAssertNil(CredentialAuthorization.ready.stop(at: .target))
    }

    func testRefusalWithoutPromptIsUnlockNeeded() {
        XCTAssertEqual(CredentialAuthorization.needsUser.stop(at: .jump(index: 0))?.cause.failureCode, "unlock_needed")
        XCTAssertEqual(CredentialAuthorization.cancelled(reason: "user_cancelled").stop(at: .target)?.cause.failureCode,
                       "face_id_cancelled")
        XCTAssertEqual(UnlockCause.of(nativeCode: "biometry_cancelled"), .faceIDCancelled)
        XCTAssertEqual(UnlockCause.of(nativeCode: "password_cancelled"), .faceIDCancelled)
        XCTAssertNil(UnlockCause.of(nativeCode: "authentication_failed"))
    }

    func testUnlockCausesReadAsTheConnectState() {
        XCTAssertEqual(UnlockCause.needsUnlock.connectCause, "needs_unlock")
        XCTAssertEqual(UnlockCause.unlockInterrupted.connectCause, "unlock_interrupted")
        for cause in UnlockCause.allCases {
            XCTAssertNotEqual(cause.unlockOutcome, .unlocked)
            XCTAssertFalse(cause.connectCause.contains("jump"))
            XCTAssertFalse(cause.connectCause.contains("auth"))
            XCTAssertFalse(cause.failureCode.contains("failed"))
        }
    }

    func testInactiveAfterACredentialWaitsForResumed() async {
        let clock = ManualClock()
        let lifecycle = ManualLifecyclePhaseSource(.inactive)
        let check = ForegroundCheck(lifecycle: lifecycle, clock: clock, bound: .milliseconds(200))
        let task = Task { await check.untilActive() }
        await clock.waitForSleepers(1)
        clock.advance(by: .milliseconds(50))
        lifecycle.set(.active)
        let result = await task.value
        XCTAssertEqual(result, .active)
    }

    func testInactivePastTheBoundOrAwayCancels() async {
        let clock = ManualClock()
        let lifecycle = ManualLifecyclePhaseSource(.inactive)
        let check = ForegroundCheck(lifecycle: lifecycle, clock: clock, bound: .milliseconds(200))
        let timed = Task { await check.untilActive() }
        await clock.waitForSleepers(1)
        clock.advance(by: .milliseconds(200))
        let timedOut = await timed.value
        XCTAssertEqual(timedOut, .timedOut)
        let away = Task { await check.untilActive() }
        await clock.waitForSleepers(1)
        lifecycle.set(.background)
        let background = await away.value
        XCTAssertEqual(background, .background)
    }

    func testRefusalCarriesTheNativeReason() async {
        let rig = await GateRig().enabled()
        await UnlockScope.windowOnly {
            await rig.gate.recordDeviceKeyUse(prompted: true, confirmed: false, facts: nil,
                                              failure: "inactive_wait_timeout")
        }
        XCTAssertEqual(rig.unlocks.last?.reason, "unlock.refused")
        XCTAssertEqual(rig.lastData(), [
            "flow": .string("other"), "credential": .string("device_key"), "policy": .string("once_per_unlock"),
            "background": .bool(true), "why": .string("device_key"), "fail": .string("inactive_wait_timeout"),
        ])
        await rig.gate.recordDeviceKeyUse(prompted: true, confirmed: false, facts: nil,
                                          failure: "a reason nobody listed")
        XCTAssertEqual(rig.lastData()["fail"], .string("other"))
    }

    func testDeviceKeyReuseCarriesAgeMsInactive() async {
        let rig = await GateRig().enabled()
        await rig.gate.recordDeviceKeyUse(
            prompted: false, confirmed: true,
            facts: UnlockFacts(biometry: true, reused: true, why: nil, ageSeconds: 28900.2, signMilliseconds: 120,
                               waitMilliseconds: nil, wentInactive: false))
        XCTAssertEqual(rig.unlocks.last?.reason, "unlock.reused")
        XCTAssertEqual(rig.lastData(), [
            "flow": .string("other"), "credential": .string("device_key"), "policy": .string("once_per_unlock"),
            "age_s": .int(28800), "ms": .int(120), "inactive": .bool(false),
        ])
    }

    func testWaitMsIsCarriedAndAWaitAloneIsQuiet() async {
        let rig = await GateRig().enabled()
        await rig.gate.recordDeviceKeyUse(
            prompted: false, confirmed: true,
            facts: UnlockFacts(biometry: true, reused: true, why: nil, ageSeconds: 1800, signMilliseconds: 10,
                               waitMilliseconds: 3105, wentInactive: false))
        XCTAssertEqual(rig.unlocks.map(\.reason), ["unlock.reused"])
        XCTAssertEqual(rig.lastData()["wait_ms"], .int(3105))
        XCTAssertEqual(rig.lastData()["ms"], .int(10))
    }

    func testSlowOrInactiveSignatureIsStillReported() async {
        let rig = await GateRig().enabled()
        for (ms, inactive) in [(1500, false), (20, true)] {
            await rig.gate.recordDeviceKeyUse(
                prompted: false, confirmed: true,
                facts: UnlockFacts(biometry: true, reused: true, why: nil, ageSeconds: 30, signMilliseconds: ms,
                                   waitMilliseconds: 0, wentInactive: inactive))
        }
        XCTAssertEqual(rig.unlocks.filter { $0.reason == "unlock.system_prompted" }.count, 2)
    }

    func testFirstReturnConnectWaitsForActive() async {
        for jump in [false, true] {
            let rig = ReturnRig(jump: jump)
            let result = await rig.returnThroughInactive(.milliseconds(300))
            XCTAssertTrue(result.isReady, "jump=\(jump) \(result)")
            let calls = await rig.keys.calls
            XCTAssertEqual(calls.filter { $0 != "configure" }, ["signingKeyWithoutPrompt"])
            XCTAssertEqual(rig.unlockSequence, ["unlock.reused ok"])
        }
    }

    func testSecondInactiveAsTheSignatureReturnsWaitsForActive() async {
        for jump in [false, true] {
            let rig = ReturnRig(jump: jump)
            let result = await rig.returnThroughSecondInactive(.milliseconds(300))
            XCTAssertTrue(result.isReady, "jump=\(jump) \(result)")
            XCTAssertEqual(rig.unlockSequence, ["unlock.reused ok"])
        }
    }

    func testSecondInactiveOf3Point3SecondsConnectsFirstTime() async {
        let rig = ReturnRig(jump: false)
        let result = await rig.returnThroughSecondInactive(.milliseconds(3300))
        XCTAssertTrue(result.isReady, "\(result)")
    }

    func testClosedWindowShowsTheConnectStateWithoutSigning() async {
        let rig = ReturnRig(jump: true)
        await rig.keys.setWindowOpen(false)
        let result = await rig.reconnectOnReturn()
        XCTAssertEqual(result.authorization, .needsUser)
        XCTAssertEqual(result.authorization.stop(at: rig.request.hop)?.cause.connectCause, "needs_unlock")
        let calls = await rig.keys.calls
        XCTAssertFalse(calls.contains("signingKey"))
        XCTAssertFalse(calls.contains("sign"))
    }

    func testInactivePastTheBoundIsUnlockInterruptedAndRetryConnects() async {
        let rig = ReturnRig(jump: true, bound: .milliseconds(50))
        let lifecycle = rig.lifecycle
        await rig.keys.onAfterWindowCheck { lifecycle.set(.inactive) }
        let task = Task { await rig.reconnectOnReturn() }
        await rig.clock.waitForSleepers(1)
        rig.clock.advance(by: .milliseconds(50))
        let result = await task.value
        XCTAssertEqual(result.authorization, .interrupted(reason: "inactive_wait_timeout"))
        XCTAssertEqual(result.authorization.stop(at: rig.request.hop),
                       LocalUnlockStop(cause: .unlockInterrupted, hop: .jump(index: 0), reason: "inactive_wait_timeout"))
        let refused = rig.trace.entries.last { $0.step.rawValue == "unlock" }
        XCTAssertEqual(refused?.reason, "unlock.refused")
        XCTAssertEqual(refused?.data["fail"], .string("inactive_wait_timeout"))
        lifecycle.set(.active)
        let request = rig.request
        let retry = await UnlockScope.flow(.connect) {
            await rig.credentials.deviceSigningKey(request, intent: .interactive)
        }
        XCTAssertTrue(retry.isReady, "\(retry)")
    }
}
