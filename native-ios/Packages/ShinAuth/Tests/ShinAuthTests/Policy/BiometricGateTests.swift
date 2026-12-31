import ShinAuth
import ShinKit
import ShinKitTesting
import XCTest

final class BiometricGateTests: XCTestCase {
    func testGateOffByDefaultUsesKeysWithoutAsking() async {
        let rig = GateRig(fallback: .cancelled)
        let result = await rig.gate.unlockForKey(nil)
        XCTAssertEqual(result, .notNeeded)
        let prompts = await rig.prompts()
        XCTAssertEqual(prompts, 0)
    }

    func testTurningGateOnNeedsAConfirmation() async {
        let rig = GateRig(answers: [.cancelled, .unlocked])
        let refused = await rig.gate.setEnabled(true)
        XCTAssertFalse(refused)
        let offAfterCancel = await rig.gate.currentSettings().enabled
        XCTAssertFalse(offAfterCancel)
        let accepted = await rig.gate.setEnabled(true)
        XCTAssertTrue(accepted)
        let on = await rig.gate.currentSettings().enabled
        XCTAssertTrue(on)
        let reasons = await rig.auth.reasons
        XCTAssertEqual(reasons, ["prompt.turnOn", "prompt.turnOn"])
    }

    func testOneFaceIDCoversAShortTripToAnotherApp() async {
        let rig = await GateRig().enabled()
        _ = await rig.gate.unlockForKey(nil)
        var prompts = await rig.prompts()
        XCTAssertEqual(prompts, 2)
        await rig.gate.leftForeground()
        rig.advance(minutes: 5)
        await rig.gate.returnedToForeground()
        let again = await rig.gate.unlockForKey(nil)
        XCTAssertEqual(again, .reused)
        prompts = await rig.prompts()
        XCTAssertEqual(prompts, 2)
        let open = await rig.gate.hasOpenWindow()
        XCTAssertTrue(open)
    }

    func testAwayLongerThanTheTimeoutAsksAgain() async {
        let rig = await GateRig().enabled()
        _ = await rig.gate.unlockForKey(nil)
        await rig.gate.leftForeground()
        rig.advance(minutes: 16)
        await rig.gate.returnedToForeground()
        let open = await rig.gate.hasOpenWindow()
        XCTAssertFalse(open)
        let result = await rig.gate.unlockForKey(nil)
        XCTAssertEqual(result, .confirmed)
        let prompts = await rig.prompts()
        XCTAssertEqual(prompts, 3)
    }

    func testWindowLastsWhileTheAppStaysInFront() async {
        let rig = await GateRig().enabled()
        _ = await rig.gate.unlockForKey(nil)
        rig.advance(minutes: 120)
        _ = await rig.gate.unlockForKey(nil)
        let prompts = await rig.prompts()
        XCTAssertEqual(prompts, 2)
    }

    func testDeviceLockingAsksAgain() async {
        let rig = await GateRig().enabled()
        _ = await rig.gate.unlockForKey(nil)
        await rig.gate.deviceLocked()
        let open = await rig.gate.hasOpenWindow()
        XCTAssertFalse(open)
        _ = await rig.gate.unlockForKey(nil)
        let prompts = await rig.prompts()
        XCTAssertEqual(prompts, 3)
    }

    func testEveryConnectionAsksEveryTime() async {
        let rig = await GateRig().enabled()
        let changed = await rig.gate.setPolicy(.everyConnection)
        XCTAssertTrue(changed)
        _ = await rig.gate.unlockForKey(nil)
        _ = await rig.gate.unlockForKey(nil)
        let prompts = await rig.prompts()
        XCTAssertEqual(prompts, 3)
        let open = await rig.gate.hasOpenWindow()
        XCTAssertFalse(open)
    }

    func testAlwaysAskForThisKeyOverridesTheWindow() async {
        let rig = await GateRig().enabled()
        let set = await rig.gate.setAlwaysAsk("imported-a", true)
        XCTAssertTrue(set)
        _ = await rig.gate.unlockForKey("imported-b")
        var prompts = await rig.prompts()
        XCTAssertEqual(prompts, 2)
        _ = await rig.gate.unlockForKey("imported-a")
        prompts = await rig.prompts()
        XCTAssertEqual(prompts, 3)
        _ = await rig.gate.unlockForKey("imported-b")
        prompts = await rig.prompts()
        XCTAssertEqual(prompts, 3)
        let a = await rig.gate.alwaysAsks("imported-a")
        let b = await rig.gate.alwaysAsks("imported-b")
        XCTAssertTrue(a)
        XCTAssertFalse(b)
    }

    func testClosedWindowNeverPromptsWithoutATap() async {
        let rig = await GateRig().enabled()
        let background = await UnlockScope.windowOnly { await rig.gate.unlockForKey(nil) }
        XCTAssertEqual(background, .refused)
        var prompts = await rig.prompts()
        XCTAssertEqual(prompts, 1)
        _ = await rig.gate.unlockForKey(nil)
        prompts = await rig.prompts()
        XCTAssertEqual(prompts, 2)
        let reused = await UnlockScope.windowOnly { await rig.gate.unlockForKey(nil) }
        XCTAssertEqual(reused, .reused)
        prompts = await rig.prompts()
        XCTAssertEqual(prompts, 2)
    }

    func testEveryConnectionNeverAuthorizesABackgroundReconnect() async {
        let rig = await GateRig().enabled()
        _ = await rig.gate.setPolicy(.everyConnection)
        _ = await rig.gate.unlockForKey(nil)
        let background = await UnlockScope.windowOnly { await rig.gate.unlockForKey(nil) }
        XCTAssertEqual(background, .refused)
        let prompts = await rig.prompts()
        XCTAssertEqual(prompts, 2)
    }

    func testDenialBlocksTheKeyAndTheNextTapMayAskAgain() async {
        let rig = await GateRig().enabled()
        await rig.auth.script([.cancelled])
        let denied = await rig.gate.unlockForKey(nil)
        XCTAssertEqual(denied, .cancelled)
        var open = await rig.gate.hasOpenWindow()
        XCTAssertFalse(open)
        let next = await rig.gate.unlockForKey(nil)
        XCTAssertEqual(next, .confirmed)
        let prompts = await rig.prompts()
        XCTAssertEqual(prompts, 3)
        open = await rig.gate.hasOpenWindow()
        XCTAssertTrue(open)
    }

    func testTimeoutChoiceIsStoredAndReadBack() async {
        let rig = await GateRig().enabled()
        let initial = await rig.gate.currentSettings().windowMinutes
        XCTAssertEqual(initial, 15)
        let saved = await rig.gate.setWindowMinutes(60)
        XCTAssertTrue(saved)
        let next = rig.restarted()
        let readBack = await next.currentSettings()
        XCTAssertEqual(readBack.windowMinutes, 60)
        XCTAssertEqual(readBack.policy, .oncePerUnlock)
    }

    func testSwitchingThePolicyClosesTheWindow() async {
        let rig = await GateRig().enabled()
        _ = await rig.gate.unlockForKey(nil)
        var open = await rig.gate.hasOpenWindow()
        XCTAssertTrue(open)
        _ = await rig.gate.setPolicy(.everyConnection)
        open = await rig.gate.hasOpenWindow()
        XCTAssertFalse(open)
        _ = await rig.gate.setPolicy(.oncePerUnlock)
        open = await rig.gate.hasOpenWindow()
        XCTAssertFalse(open)
    }

    /// #723: turning it off closes the window and asks nothing (AU-1 asked once).
    func testTurningTheGateOffClosesTheWindowWithoutAsking() async {
        let rig = await GateRig().enabled()
        _ = await rig.gate.unlockForKey(nil)
        let off = await rig.gate.setEnabled(false)
        XCTAssertTrue(off)
        let open = await rig.gate.hasOpenWindow()
        XCTAssertFalse(open)
        let result = await rig.gate.unlockForKey(nil)
        XCTAssertEqual(result, .notNeeded)
        let prompts = await rig.prompts()
        XCTAssertEqual(prompts, 2, "turn on + one unlock; turning off asks nothing")
    }

    func testNativeHardwareWindowFollowsThePolicy() async throws {
        let rig = await GateRig().enabled()
        _ = await rig.gate.setWindowMinutes(5)
        let key = "se-p256:11111111-1111-1111-1111-111111111111"
        _ = await rig.gate.setAlwaysAsk(key, true)
        await rig.gate.syncDeviceKeys()
        let configured = await rig.keys.windows
        var last = try XCTUnwrap(configured.last)
        XCTAssertEqual(last.seconds, 300)
        XCTAssertEqual(last.alwaysAsk.map(\.rawValue), [key])
        _ = await rig.gate.setPolicy(.everyConnection)
        let reconfigured = await rig.keys.windows
        last = try XCTUnwrap(reconfigured.last)
        XCTAssertEqual(last.seconds, 0)
        await rig.gate.deviceLocked()
        let locks = await rig.keys.lockNowCount
        XCTAssertGreaterThan(locks, 0)
    }

    func testUnreadableU5FallsToEveryConnectionAndSaysSoOnce() async {
        let rig = GateRig(stored: .unreadable(alwaysAsk: ["imported-a"]))
        let settings = await rig.gate.currentSettings()
        XCTAssertEqual(settings, BiometricSettings.strictest(alwaysAsk: ["imported-a"]))
        let first = await rig.gate.takeNotice()
        let second = await rig.gate.takeNotice()
        XCTAssertEqual(first, .resetToStrictest)
        XCTAssertNil(second)
        _ = await rig.gate.unlockForKey(nil)
        _ = await rig.gate.unlockForKey(nil)
        let prompts = await rig.prompts()
        XCTAssertEqual(prompts, 2)
        let window = await rig.keys.windows.last
        XCTAssertEqual(window?.seconds, 0)
        let saves = await rig.settings.saves
        XCTAssertEqual(saves, 0)
        let clean = GateRig(stored: .ok(StoredBiometricValues(enabled: true, policy: .keepWhileOpen)))
        let none = await clean.gate.takeNotice()
        XCTAssertNil(none)
    }

    func testFailedSettingsSaveKeepsTheOldChoice() async {
        let rig = await GateRig().enabled()
        await rig.settings.setFailSave(true)
        let changed = await rig.gate.setPolicy(.keepWhileOpen)
        XCTAssertFalse(changed)
        let policy = await rig.gate.currentSettings().policy
        XCTAssertEqual(policy, .oncePerUnlock)
    }

    func testUnlockRunIsSafeFromTwoTasks() async {
        let run = UnlockRun(flow: .connect)
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<2 {
                group.addTask {
                    for _ in 0..<500 {
                        run.markConfirmed()
                        _ = run.isConfirmed
                    }
                }
            }
        }
        XCTAssertTrue(run.isConfirmed)
    }
}
