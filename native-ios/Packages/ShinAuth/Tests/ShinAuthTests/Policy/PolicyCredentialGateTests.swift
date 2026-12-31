import ShinAuth
import ShinKit
import ShinKitTesting
import XCTest

final class PolicyCredentialGateTests: XCTestCase {
    private static let imported = UnlockRequest(credentialID: "imported-a", hop: .target)
    private static let password = UnlockRequest(credentialID: "pw-bio:00000000-0000-0000-0000-000000000001",
                                                hop: .jump(index: 0))
    private static let device = UnlockRequest(credentialID: ReturnRig.keyID, hop: .target)

    private func make(_ rig: GateRig, phase: LifecyclePhase = .active)
        -> (PolicyCredentialGate, ManualLifecyclePhaseSource) {
        let lifecycle = ManualLifecyclePhaseSource(phase)
        return (PolicyCredentialGate(gate: rig.gate, deviceKeys: rig.keys, lifecycle: lifecycle, clock: rig.clock),
                lifecycle)
    }

    func testSilentPollingMakesZeroAuthGateCalls() async {
        let rig = await GateRig().enabled()
        await rig.keys.setWindowOpen(false)
        await rig.auth.resetCount()
        let (credentials, _) = make(rig)
        for request in [Self.imported, Self.password, Self.device] {
            for _ in 0..<5 {
                let result = await credentials.authorize(request, intent: .silent)
                XCTAssertEqual(result, .needsUser, request.credentialID)
            }
        }
        let use = await credentials.deviceSigningKey(Self.device, intent: .silent)
        XCTAssertEqual(use.authorization, .needsUser)
        let prompts = await rig.prompts()
        XCTAssertEqual(prompts, 0)
        let calls = await rig.keys.calls
        XCTAssertFalse(calls.contains("signingKey"))
        XCTAssertFalse(calls.contains("sign"))
    }

    func testWindowClosingBetweenCheckAndSigningIsNeedsUnlockWithoutPrompt() async {
        let rig = await GateRig().enabled()
        let keys = rig.keys
        await keys.onAfterWindowCheck { await keys.setWindowOpen(false) }
        let (credentials, _) = make(rig)

        let use = await credentials.deviceSigningKey(Self.device, intent: .silent)

        XCTAssertEqual(use.authorization, .needsUser)
        XCTAssertEqual(use.authorization.stop(at: .target)?.cause.connectCause, "needs_unlock")
        let prompts = await keys.prompts
        XCTAssertEqual(prompts, 0)
        let calls = await keys.calls
        XCTAssertFalse(calls.contains("signingKey"))
    }

    func testSilentUseInsideAnOpenWindowGoesThroughWithoutPrompting() async {
        let rig = await GateRig().enabled()
        _ = await rig.gate.unlockForKey("imported-a")
        await rig.auth.resetCount()
        let (credentials, _) = make(rig)
        let needs = await credentials.needsUser(Self.imported)
        XCTAssertEqual(needs, .no)
        let result = await credentials.authorize(Self.imported, intent: .silent)
        XCTAssertEqual(result, .ready)
        let prompts = await rig.prompts()
        XCTAssertEqual(prompts, 0)
    }

    func testNeedsUserNeverPromptsForAnyCredentialKind() async {
        let rig = await GateRig().enabled()
        await rig.keys.setWindowOpen(false)
        await rig.auth.resetCount()
        let (credentials, _) = make(rig)
        let imported = await credentials.needsUser(Self.imported)
        let password = await credentials.needsUser(Self.password)
        let device = await credentials.needsUser(Self.device)
        XCTAssertEqual([imported, password, device], [.yes, .yes, .yes])
        await rig.keys.setWindowOpen(true)
        let open = await credentials.needsUser(Self.device)
        XCTAssertEqual(open, .no)
        let off = GateRig()
        let (offCredentials, _) = make(off)
        let gateOff = await offCredentials.needsUser(Self.imported)
        XCTAssertEqual(gateOff, .no)
        let prompts = await rig.prompts()
        XCTAssertEqual(prompts, 0)
    }

    func testBiometricSuccessAndReturnToActiveAreTwoEvents() async {
        for (next, expected) in [(LifecyclePhase.active, CredentialAuthorization.ready),
                                 (.background, .interrupted(reason: "background"))] {
            let rig = await GateRig().enabled()
            let (credentials, lifecycle) = make(rig)
            await rig.auth.onPrompt { lifecycle.set(.inactive) }
            let task = Task { await credentials.authorize(Self.imported, intent: .interactive) }
            await rig.clock.waitForSleepers(1)
            let prompts = await rig.prompts()
            XCTAssertEqual(prompts, 2)
            lifecycle.set(next)
            let result = await task.value
            XCTAssertEqual(result, expected, "\(next)")
        }
    }

    func testPromptConfirmedWhileTheAppWentAwayDoesNotOpenTheWindow() async {
        let rig = await GateRig().enabled()
        let (credentials, lifecycle) = make(rig)
        await rig.auth.resetCount()
        await rig.gate.leftForeground()
        lifecycle.set(.background)
        let result = await credentials.authorize(Self.imported, intent: .interactive)
        XCTAssertEqual(result, .interrupted(reason: "background"))
        let open = await rig.gate.hasOpenWindow()
        XCTAssertFalse(open)
        let prompts = await rig.prompts()
        XCTAssertEqual(prompts, 0)
    }

    func testLocalCancelIsNotARemoteRefusalAndGoingBackDoesNotLoop() async {
        let rig = await GateRig().enabled()
        let (credentials, _) = make(rig)
        await rig.auth.resetCount()
        await rig.auth.script([.cancelled])
        let cancelled = await credentials.authorize(Self.password, intent: .interactive)
        XCTAssertEqual(cancelled, .ready)
        let imported = await credentials.authorize(Self.imported, intent: .interactive)
        XCTAssertEqual(imported, .cancelled(reason: "user_cancelled"))
        let stop = imported.stop(at: .jump(index: 1))
        XCTAssertEqual(stop?.cause, .faceIDCancelled)
        XCTAssertEqual(stop?.hop, .jump(index: 1))
        XCTAssertEqual(stop?.cause.unlockOutcome, .cancelled)
        for _ in 0..<3 {
            let back = await credentials.authorize(Self.imported, intent: .silent)
            XCTAssertEqual(back, .needsUser)
        }
        let prompts = await rig.prompts()
        XCTAssertEqual(prompts, 1)
        let unlock = await credentials.unlock(Self.imported)
        XCTAssertEqual(unlock, .unlocked)
    }

    func testDeviceKeyUnlockConfirmsThroughTheSigner() async {
        let rig = await GateRig().enabled()
        await rig.keys.setWindowOpen(false)
        await rig.keys.setSignFacts(UnlockFacts(biometry: true, reused: false, why: "cold_start", ageSeconds: nil,
                                                signMilliseconds: 900, waitMilliseconds: nil, wentInactive: true))
        let (credentials, _) = make(rig)
        let outcome = await UnlockScope.flow(.connect) { await credentials.unlock(Self.device) }
        XCTAssertEqual(outcome, .unlocked)
        XCTAssertEqual(rig.unlocks.map(\.reason), ["unlock.prompted"])
        XCTAssertEqual(rig.lastData()["why"], .string("cold_start"))
        await rig.keys.setSignResult(.cancelled(reason: "biometry_cancelled"))
        let cancelled = await credentials.unlock(Self.device)
        XCTAssertEqual(cancelled, .cancelled)
        XCTAssertEqual(rig.unlocks.last?.reason, "unlock.cancelled")
    }
}
