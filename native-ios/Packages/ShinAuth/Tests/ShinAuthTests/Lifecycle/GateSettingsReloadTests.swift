import ShinAuth
import ShinKit
import ShinKitTesting
import XCTest

/// AU-1 (4): Settings › Security writes through a store that tells the running gate, so no relaunch is needed.
final class GateSettingsReloadTests: XCTestCase {
    func testTurningOnInSettingsIsSeenByTheRunningGate() async {
        let rig = GateRig()
        let before = await rig.gate.unlockForKey("k")
        XCTAssertEqual(before, .notNeeded)
        let settingsPage = BiometricGateSettingsStore(base: rig.settings, gate: rig.gate)

        let saved = await settingsPage.save(StoredBiometricValues(BiometricSettings(enabled: true)))

        XCTAssertTrue(saved)
        let after = await rig.gate.unlockForKey("k")
        XCTAssertEqual(after, .confirmed)
        let prompts = await rig.prompts()
        XCTAssertEqual(prompts, 1)
    }

    func testStricterPolicyFromSettingsClosesTheOpenWindowAndReachesTheSigner() async {
        let rig = GateRig(stored: .ok(StoredBiometricValues(enabled: true, policy: .oncePerUnlock)))
        _ = await rig.gate.unlockForKey("k")
        var open = await rig.gate.hasOpenWindow()
        XCTAssertTrue(open)
        let settingsPage = BiometricGateSettingsStore(base: rig.settings, gate: rig.gate)

        _ = await settingsPage.save(StoredBiometricValues(BiometricSettings(enabled: true, policy: .everyConnection)))

        open = await rig.gate.hasOpenWindow()
        XCTAssertFalse(open)
        let policy = await rig.gate.currentSettings().policy
        XCTAssertEqual(policy, .everyConnection)
        let window = await rig.keys.windows.last
        XCTAssertEqual(window?.seconds, 0)
    }

    func testAFailedSaveLeavesTheGateAsItWas() async {
        let rig = GateRig()
        _ = await rig.gate.currentSettings()
        await rig.settings.setFailSave(true)
        let settingsPage = BiometricGateSettingsStore(base: rig.settings, gate: rig.gate)

        let saved = await settingsPage.save(StoredBiometricValues(BiometricSettings(enabled: true)))

        XCTAssertFalse(saved)
        let enabled = await rig.gate.currentSettings().enabled
        XCTAssertFalse(enabled)
    }
}
