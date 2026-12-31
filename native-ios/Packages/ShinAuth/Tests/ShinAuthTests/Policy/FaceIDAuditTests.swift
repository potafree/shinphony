import ShinAuth
import ShinKit
import ShinKitTesting
import XCTest

final class FaceIDAuditTests: XCTestCase {
    func testEveryFlowOncePerUnlockPromptsOnceForManyKeyReads() async {
        for flow in UnlockFlow.allCases {
            let rig = await GateRig().enabled()
            await rig.auth.resetCount()
            await UnlockScope.flow(flow) {
                for index in 0..<3 { _ = await rig.gate.unlockForKey("k\(index)") }
            }
            await UnlockScope.flow(flow) { _ = await rig.gate.unlockForKey("k0") }
            let prompts = await rig.prompts()
            XCTAssertEqual(prompts, 1, flow.rawValue)
            XCTAssertEqual(rig.unlocks.first?.reason, "unlock.prompted")
            XCTAssertEqual(rig.unlocks.first?.data, [
                "flow": .string(flow.rawValue), "credential": .string("key"),
                "policy": .string("once_per_unlock"), "why": .string("cold_start"),
            ])
            XCTAssertEqual(Set(rig.unlocks.dropFirst().map(\.reason)), ["unlock.reused"], flow.rawValue)
        }
    }

    func testEveryConnectionOneRunReadingTheKeyTwiceAsksOnce() async {
        let rig = await GateRig().enabled()
        _ = await rig.gate.setPolicy(.everyConnection)
        await rig.auth.resetCount()
        for _ in 0..<2 {
            await UnlockScope.flow(.connect) {
                _ = await rig.gate.unlockForKey("k0")
                _ = await rig.gate.unlockForKey("k0")
            }
        }
        let prompts = await rig.prompts()
        XCTAssertEqual(prompts, 2)
        XCTAssertEqual(Set(rig.unlocks.map { $0.data["policy"] }), [.string("every_connection")])
    }

    func testSetupUpdateAndCheckNeverAskTwiceInOneRun() async {
        let rig = await GateRig().enabled()
        _ = await rig.gate.setPolicy(.everyConnection)
        _ = await rig.gate.setAlwaysAsk("k0", true)
        for flow in [UnlockFlow.setup, .update, .check] {
            await rig.auth.resetCount()
            await UnlockScope.flow(flow) {
                for _ in 0..<4 {
                    _ = await rig.gate.unlockForKey("k0")
                    _ = await rig.gate.unlockForKey("k1")
                }
            }
            let prompts = await rig.prompts()
            XCTAssertEqual(prompts, 1, flow.rawValue)
        }
    }

    func testAlwaysAskKeyAsksOncePerRunInsideAnOpenWindow() async {
        let rig = await GateRig().enabled()
        await UnlockScope.flow(.connect) { _ = await rig.gate.unlockForKey(nil) }
        _ = await rig.gate.setAlwaysAsk("k0", true)
        await rig.auth.resetCount()
        await UnlockScope.flow(.connect) {
            _ = await rig.gate.unlockForKey("k0")
            _ = await rig.gate.unlockForKey("k0")
        }
        let prompts = await rig.prompts()
        XCTAssertEqual(prompts, 1)
        XCTAssertEqual(rig.lastData()["policy"], .string("always_ask"))
    }

    func testBackgroundWorkNeverPromptsAndIsTracedAsBackground() async {
        let rig = await GateRig().enabled()
        await rig.auth.resetCount()
        let result = await UnlockScope.windowOnly {
            await UnlockScope.flow(.connect) { await rig.gate.unlockForKey("k0") }
        }
        XCTAssertEqual(result, .refused)
        let prompts = await rig.prompts()
        XCTAssertEqual(prompts, 0)
        XCTAssertEqual(rig.unlocks.count, 1)
        XCTAssertEqual(rig.unlocks.first?.reason, "unlock.refused")
        XCTAssertEqual(rig.unlocks.first?.outcome, .skip)
        XCTAssertEqual(rig.unlocks.first?.data["background"], .bool(true))
    }

    func testReadOutsideAnyFlowIsTracedAsOther() async {
        let rig = await GateRig().enabled()
        _ = await rig.gate.unlockForKey("k0")
        XCTAssertEqual(rig.unlocks.count, 1)
        XCTAssertEqual(rig.lastData()["flow"], .string("other"))
    }

    func testCancelledFaceIDIsCancelledNeverInterrupted() async {
        let rig = await GateRig().enabled()
        await rig.auth.script([.cancelled])
        let result = await UnlockScope.flow(.connect) { await rig.gate.unlockForKey("k0") }
        XCTAssertEqual(result, .cancelled)
        XCTAssertEqual(result.unlockOutcome, .cancelled)
        XCTAssertEqual(rig.unlocks.count, 1)
        XCTAssertEqual(rig.unlocks.first?.reason, "unlock.cancelled")
        XCTAssertEqual(rig.unlocks.first?.outcome, .fail)
    }

    func testCancelledPromptInARunDoesNotCountAsConfirmed() async {
        let rig = await GateRig().enabled()
        await rig.auth.resetCount()
        await rig.auth.script([.cancelled, .unlocked])
        await UnlockScope.flow(.connect) {
            let first = await rig.gate.unlockForKey("k0")
            XCTAssertEqual(first, .cancelled)
            let retry = await rig.gate.unlockForKey("k0")
            XCTAssertEqual(retry, .confirmed)
        }
        let prompts = await rig.prompts()
        XCTAssertEqual(prompts, 2)
    }

    func testUnlockRecordsCarryNoKeyID() async {
        let rig = await GateRig().enabled()
        await UnlockScope.flow(.keyInstall) { _ = await rig.gate.unlockForKey("secret-key-id") }
        let text = rig.unlocks.map { "\($0)" }.joined()
        XCTAssertFalse(text.contains("secret-key-id"))
        XCTAssertFalse(rig.unlocks.isEmpty)
    }

    func testProtectedPasswordReadIsTracedPerRead() async {
        let rig = await GateRig().enabled()
        await UnlockScope.flow(.connect) {
            await rig.gate.recordPasswordPrompt(confirmed: true)
            await rig.gate.recordPasswordPrompt(confirmed: false)
        }
        XCTAssertEqual(rig.unlocks.map(\.reason), ["unlock.prompted", "unlock.cancelled"])
        XCTAssertEqual(rig.unlocks.first?.data, [
            "flow": .string("connect"), "credential": .string("password"),
            "policy": .string("per_read"), "why": .string("per_read_password"),
        ])
    }

    func testKeepUnlockedChoicesAreOneFourAndEightHours() async {
        XCTAssertEqual(BiometricChoices.keepOpenHours, [1, 4, 8])
        XCTAssertEqual(BiometricChoices.defaultKeepOpenHours, 4)
        let hours = await GateRig().gate.currentSettings().keepOpenHours
        XCTAssertEqual(hours, 4)
    }

    func testSavedTwentyFourHoursReadsAsEightAlsoForTheSigner() async throws {
        let rig = GateRig(stored: .ok(StoredBiometricValues(enabled: true, policy: .keepWhileOpen, keepOpenHours: 24)))
        let hours = await rig.gate.currentSettings().keepOpenHours
        XCTAssertEqual(hours, 8)
        await rig.gate.syncDeviceKeys()
        let configured = await rig.keys.windows
        let window = try XCTUnwrap(configured.last)
        XCTAssertEqual(window.maxAgeSeconds, 8 * 3600)
    }

    func testSavedHourCountNeverOfferedFallsBackToFour() async {
        let rig = GateRig(stored: .ok(StoredBiometricValues(keepOpenHours: 3)))
        let hours = await rig.gate.currentSettings().keepOpenHours
        XCTAssertEqual(hours, 4)
    }

    func testSelectingKeepUnlockedNeedsFaceIDAndCancelKeepsOldChoice() async {
        let rig = await GateRig().enabled()
        await rig.auth.resetCount()
        await rig.auth.script([.cancelled, .unlocked])
        let refused = await rig.gate.setPolicy(.keepWhileOpen)
        XCTAssertFalse(refused)
        var policy = await rig.gate.currentSettings().policy
        XCTAssertEqual(policy, .oncePerUnlock)
        let accepted = await rig.gate.setPolicy(.keepWhileOpen)
        XCTAssertTrue(accepted)
        policy = await rig.gate.currentSettings().policy
        XCTAssertEqual(policy, .keepWhileOpen)
        let prompts = await rig.prompts()
        XCTAssertEqual(prompts, 2)
        let reasons = await rig.auth.reasons
        XCTAssertEqual(reasons.last, "prompt.keepUnlocked")
    }

    func testStricterChoiceNeedsNoFaceIDAndClosesTheWindow() async {
        let rig = await GateRig().enabled()
        _ = await rig.gate.setPolicy(.keepWhileOpen)
        _ = await rig.gate.unlockForKey("k0")
        var open = await rig.gate.hasOpenWindow()
        XCTAssertTrue(open)
        await rig.auth.resetCount()
        let changed = await rig.gate.setPolicy(.oncePerUnlock)
        XCTAssertTrue(changed)
        let prompts = await rig.prompts()
        XCTAssertEqual(prompts, 0)
        open = await rig.gate.hasOpenWindow()
        XCTAssertFalse(open)
    }

    func testKeepUnlockedSurvivesLongTripAndDeviceLock() async {
        let rig = await GateRig().enabled()
        _ = await rig.gate.setPolicy(.keepWhileOpen)
        _ = await rig.gate.unlockForKey("k0")
        await rig.auth.resetCount()
        await rig.gate.leftForeground()
        rig.advance(minutes: 120)
        await rig.gate.returnedToForeground()
        await rig.gate.deviceLocked()
        _ = await rig.gate.unlockForKey("k0")
        let prompts = await rig.prompts()
        XCTAssertEqual(prompts, 0)
        let locks = await rig.keys.lockNowCount
        XCTAssertEqual(locks, 0)
    }

    func testKeepUnlockedEndsNHoursAfterTheConfirmation() async {
        let rig = await GateRig().enabled()
        _ = await rig.gate.setPolicy(.keepWhileOpen)
        _ = await rig.gate.setKeepOpenHours(1)
        _ = await rig.gate.unlockForKey("k0")
        rig.advance(minutes: 59)
        var open = await rig.gate.hasOpenWindow()
        XCTAssertTrue(open)
        rig.advance(minutes: 1)
        open = await rig.gate.hasOpenWindow()
        XCTAssertFalse(open)
        await rig.auth.resetCount()
        _ = await rig.gate.unlockForKey("k0")
        let prompts = await rig.prompts()
        XCTAssertEqual(prompts, 1)
    }

    func testRestartAsksAgainUnderKeepUnlocked() async {
        let rig = await GateRig().enabled()
        _ = await rig.gate.setPolicy(.keepWhileOpen)
        _ = await rig.gate.unlockForKey("k0")
        let restarted = rig.restarted()
        await rig.auth.resetCount()
        _ = await restarted.unlockForKey("k0")
        let prompts = await rig.prompts()
        XCTAssertEqual(prompts, 1)
    }

    func testDeviceKeySignerGetsTheSameKeepUnlockedMode() async throws {
        let rig = await GateRig().enabled()
        _ = await rig.gate.setPolicy(.keepWhileOpen)
        _ = await rig.gate.setKeepOpenHours(8)
        let configured = await rig.keys.windows
        var window = try XCTUnwrap(configured.last)
        XCTAssertEqual(window, UnlockWindow(seconds: 8 * 3600, maxAgeSeconds: 8 * 3600, keepOpen: true, alwaysAsk: []))
        _ = await rig.gate.setPolicy(.oncePerUnlock)
        let reconfigured = await rig.keys.windows
        window = try XCTUnwrap(reconfigured.last)
        XCTAssertEqual(window, UnlockWindow(seconds: 15 * 60, maxAgeSeconds: 0, keepOpen: false, alwaysAsk: []))
    }
}
