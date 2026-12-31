import ShinAuth
import ShinKit
import ShinKitTesting
import XCTest

/// AU-1 (5) at the gate API: every change that keeps keys unlocked for longer needs a successful authenticate, and a
/// failed one leaves the settings unchanged. Tightening asks nothing.
final class GateRelaxingTests: XCTestCase {
    private static let key = "se-p256:11111111-1111-1111-1111-111111111111"
    private static let other = "se-p256:22222222-2222-2222-2222-222222222222"

    private func rig(_ values: StoredBiometricValues, answers: [UnlockOutcome]) -> GateRig {
        GateRig(stored: .ok(values), answers: answers)
    }

    /// #723: turning Face ID off no longer asks; the risk is stated under the switch instead.
    func testTurningOffAsksNothing() async {
        let rig = rig(StoredBiometricValues(enabled: true), answers: [.cancelled])
        let accepted = await rig.gate.setEnabled(false)
        XCTAssertTrue(accepted)
        let enabled = await rig.gate.currentSettings().enabled
        XCTAssertFalse(enabled)
        let reasons = await rig.auth.reasons
        XCTAssertEqual(reasons, [])
    }

    func testWeakerPolicyNeedsAuthenticateStricterDoesNot() async {
        let rig = rig(StoredBiometricValues(enabled: true, policy: .everyConnection), answers: [.cancelled, .unlocked])
        let refused = await rig.gate.setPolicy(.oncePerUnlock)
        XCTAssertFalse(refused)
        var policy = await rig.gate.currentSettings().policy
        XCTAssertEqual(policy, .everyConnection)
        let accepted = await rig.gate.setPolicy(.oncePerUnlock)
        XCTAssertTrue(accepted)
        let stricter = await rig.gate.setPolicy(.everyConnection)
        XCTAssertTrue(stricter)
        policy = await rig.gate.currentSettings().policy
        XCTAssertEqual(policy, .everyConnection)
        let prompts = await rig.prompts()
        XCTAssertEqual(prompts, 2)
    }

    func testLongerTimeoutNeedsAuthenticateShorterDoesNot() async {
        let rig = rig(StoredBiometricValues(enabled: true, windowMinutes: 15), answers: [.cancelled])
        let refused = await rig.gate.setWindowMinutes(60)
        XCTAssertFalse(refused)
        var minutes = await rig.gate.currentSettings().windowMinutes
        XCTAssertEqual(minutes, 15)
        let shorter = await rig.gate.setWindowMinutes(5)
        XCTAssertTrue(shorter)
        minutes = await rig.gate.currentSettings().windowMinutes
        XCTAssertEqual(minutes, 5)
        let prompts = await rig.prompts()
        XCTAssertEqual(prompts, 1)
    }

    func testLongerKeepUnlockedNeedsAuthenticateShorterDoesNot() async {
        let rig = rig(StoredBiometricValues(enabled: true, policy: .keepWhileOpen, keepOpenHours: 4),
                      answers: [.cancelled])
        let refused = await rig.gate.setKeepOpenHours(8)
        XCTAssertFalse(refused)
        var hours = await rig.gate.currentSettings().keepOpenHours
        XCTAssertEqual(hours, 4)
        let shorter = await rig.gate.setKeepOpenHours(1)
        XCTAssertTrue(shorter)
        hours = await rig.gate.currentSettings().keepOpenHours
        XCTAssertEqual(hours, 1)
        let prompts = await rig.prompts()
        XCTAssertEqual(prompts, 1)
    }

    func testAlwaysAskOffNeedsAuthenticateOnDoesNot() async {
        let rig = rig(StoredBiometricValues(enabled: true), answers: [.cancelled])
        let on = await rig.gate.setAlwaysAsk(Self.key, true)
        XCTAssertTrue(on)
        let refused = await rig.gate.setAlwaysAsk(Self.key, false)
        XCTAssertFalse(refused)
        let still = await rig.gate.alwaysAsks(Self.key)
        XCTAssertTrue(still)
        let prompts = await rig.prompts()
        XCTAssertEqual(prompts, 1)
    }

    /// The key page asks first (`confirmRelaxing`); the gate uses that yes once instead of asking again.
    func testAConfirmYesCoversTheNextRelaxingChangeOnce() async {
        let rig = rig(StoredBiometricValues(enabled: true, alwaysAsk: [Self.key, Self.other]),
                      answers: [.unlocked, .cancelled])
        let confirmed = await rig.gate.confirmRelaxing(.alwaysAskOff)
        XCTAssertEqual(confirmed, .unlocked)
        let off = await rig.gate.setAlwaysAsk(Self.key, false)
        XCTAssertTrue(off)
        var prompts = await rig.prompts()
        XCTAssertEqual(prompts, 1)
        let reused = await rig.gate.setAlwaysAsk(Self.other, false)
        XCTAssertFalse(reused, "the token is single-use")
        prompts = await rig.prompts()
        XCTAssertEqual(prompts, 2)
    }

    func testATokenCoversOnlyItsKindOfChange() async {
        let rig = rig(StoredBiometricValues(enabled: true, alwaysAsk: [Self.key]), answers: [.unlocked, .cancelled, .cancelled])
        _ = await rig.gate.confirmRelaxing(.alwaysAskOff)
        let longer = await rig.gate.setWindowMinutes(60)
        XCTAssertFalse(longer)
        let off = await rig.gate.setAlwaysAsk(Self.key, false)
        XCTAssertFalse(off, "a mismatched use dropped the token")
    }

    func testOnlyAYesMintsAToken() async {
        let rig = rig(StoredBiometricValues(enabled: true, alwaysAsk: [Self.key]), answers: [.cancelled, .cancelled])
        let refused = await rig.gate.confirmRelaxing(.alwaysAskOff)
        XCTAssertEqual(refused, .cancelled)
        let off = await rig.gate.setAlwaysAsk(Self.key, false)
        XCTAssertFalse(off)
    }

    func testATokenDoesNotSurviveALock() async {
        let rig = rig(StoredBiometricValues(enabled: true, alwaysAsk: [Self.key]), answers: [.unlocked, .cancelled])
        _ = await rig.gate.confirmRelaxing(.alwaysAskOff)
        await rig.gate.deviceLocked()
        await rig.gate.deviceUnlocked()
        let off = await rig.gate.setAlwaysAsk(Self.key, false)
        XCTAssertFalse(off)
    }

    func testATokenDoesNotSurviveLeavingTheForeground() async {
        let rig = rig(StoredBiometricValues(enabled: true, alwaysAsk: [Self.key]), answers: [.unlocked, .cancelled])
        _ = await rig.gate.confirmRelaxing(.alwaysAskOff)
        await rig.gate.leftForeground()
        await rig.gate.returnedToForeground()
        let off = await rig.gate.setAlwaysAsk(Self.key, false)
        XCTAssertFalse(off)
    }

    func testAStaleTokenDoesNotCover() async {
        let rig = rig(StoredBiometricValues(enabled: true, alwaysAsk: [Self.key]), answers: [.unlocked, .cancelled])
        _ = await rig.gate.confirmRelaxing(.alwaysAskOff)
        rig.clock.advance(by: BiometricGate.relaxGrace)
        let off = await rig.gate.setAlwaysAsk(Self.key, false)
        XCTAssertFalse(off)
    }

    func testPlainConfirmMintsNothing() async {
        let rig = rig(StoredBiometricValues(enabled: true, alwaysAsk: [Self.key]), answers: [.unlocked, .cancelled])
        _ = await rig.gate.confirm(.relaxSettings)
        let off = await rig.gate.setAlwaysAsk(Self.key, false)
        XCTAssertFalse(off)
    }
}
