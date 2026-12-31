import Foundation
import LocalAuthentication
import ShinAuth
import ShinAuthTesting
import ShinKit
import ShinKitTesting
import XCTest

private final class ScriptedLAContext: LAContext, @unchecked Sendable {
    var evaluated = 0
    let error: LAError?
    let kind: LABiometryType

    init(kind: LABiometryType, error: LAError?) {
        self.kind = kind
        self.error = error
        super.init()
    }

    override var biometryType: LABiometryType { kind }

    override func canEvaluatePolicy(_ policy: LAPolicy, error: NSErrorPointer) -> Bool { kind != .none }

    override func evaluatePolicy(_ policy: LAPolicy, localizedReason: String,
                                 reply: @escaping (Bool, (any Error)?) -> Void) {
        evaluated += 1
        reply(error == nil, error)
    }
}

final class AuthenticatorAndGateTests: XCTestCase {
    func testBiometryKindNeverEvaluates() async {
        let context = ScriptedLAContext(kind: .faceID, error: nil)
        let kind = await SystemDeviceAuthenticator(makeContext: { context }).biometryKind()
        XCTAssertEqual(kind, .faceID)
        XCTAssertEqual(context.evaluated, 0)
    }

    func testAuthenticateMapsUserCancelToCancelled() async {
        let cancelled = ScriptedLAContext(kind: .faceID, error: LAError(.userCancel))
        let confirmed = ScriptedLAContext(kind: .faceID, error: nil)
        let outcome = await SystemDeviceAuthenticator(makeContext: { cancelled }).authenticate(reason: "r")
        let unlocked = await SystemDeviceAuthenticator(makeContext: { confirmed }).authenticate(reason: "r")
        XCTAssertEqual(outcome, .cancelled)
        XCTAssertEqual(unlocked, .unlocked)
        XCTAssertEqual(cancelled.evaluated, 1)
    }

    func testDeviceKeyGateAsksNothingInNeedsUserAndPromptsOnceInUnlock() async {
        let keys = FakeDeviceKeyStore()
        let id = DeviceKeyID.generate()
        _ = await keys.create(id, biometry: true)
        let promptsAfterCreate = await keys.prompts
        let gate: any CredentialGate = DeviceKeyCredentialGate(keys: keys)
        let request = UnlockRequest(credentialID: id.rawValue, hop: .target)

        let before = await gate.needsUser(request)
        let promptsAfterNeedsUser = await keys.prompts
        let unlocked = await gate.unlock(request)
        let after = await gate.needsUser(request)
        let promptsAfterUnlock = await keys.prompts
        let reference = CountingCredentialGate(needsUser: .yes, outcome: .unlocked)
        let referenceBefore = await reference.needsUser(request)
        let referenceUnlocked = await reference.unlock(request)
        let referenceRequests = await reference.unlockRequests

        XCTAssertEqual(before, .yes)
        XCTAssertEqual(promptsAfterNeedsUser - promptsAfterCreate, 0)
        XCTAssertEqual(unlocked, .unlocked)
        XCTAssertEqual(promptsAfterUnlock - promptsAfterCreate, 1)
        XCTAssertEqual(after, .no)
        XCTAssertEqual([before, unlocked == .unlocked ? .yes : .no], [referenceBefore, referenceUnlocked == .unlocked ? .yes : .no])
        XCTAssertEqual(referenceRequests, [request])
        let other = await gate.needsUser(UnlockRequest(credentialID: "pw-bio:x", hop: .jump(index: 0)))
        XCTAssertEqual(other, .unknown)
    }
}
