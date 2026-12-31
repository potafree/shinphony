import Foundation
import LocalAuthentication
@testable import ShinAuth
import ShinAuthShared
import ShinAuthTesting
import ShinKit
import ShinKitTesting
import XCTest

/// #735: a failed device-key use names why (fixed reason, Security or LocalAuthentication status) and whether Face ID
/// was shown, so a user trace can tell the causes apart.
final class DeviceKeyFailureDetailTests: XCTestCase {
    private let backend = SoftwareDeviceKeyBackend()
    private let clock = ManualClock()
    private let lifecycle = ManualLifecyclePhaseSource(.active)

    private func store(_ script: BiometricScript) async -> SecureEnclaveDeviceKeyStore<ScriptedBiometricContext> {
        await SecureEnclaveDeviceKeyStore.make(backend: backend, lifecycle: lifecycle, clock: clock,
                                               makeContext: { script.makeContext() })
    }

    /// A key the Dart app made with Face ID: already in the enclave.
    private func dartKey(biometry: Bool = true) throws -> DeviceKeyID {
        let id = DeviceKeyID.generate()
        _ = try backend.create(id: id.rawValue, context: LAContext(), biometry: biometry)
        return id
    }

    private func failure<T>(_ outcome: AuthOutcome<T>) -> AuthFailure? {
        if case let .failed(failure) = outcome { return failure }
        return nil
    }

    func testAnUnusableKeyAfterFaceIDCarriesItsOSStatusAndThePrompt() async throws {
        let id = try dartKey()
        backend.keyFailure = HardwareSshKeyLookupFailure(stage: "copy", status: Int(errSecItemNotFound))
        let script = BiometricScript([.confirm])
        let outcome = await store(script).signingKey(id)
        let failure = try XCTUnwrap(self.failure(outcome), "\(outcome)")
        XCTAssertEqual(failure.reason, "key_unusable")
        XCTAssertEqual(failure.systemCode, Int(errSecItemNotFound))
        XCTAssertEqual(failure.prompted, true)
        XCTAssertEqual(script.evaluations, 1)
    }

    func testAKeyOutsideTheEnclaveIsNamed() async throws {
        let id = try dartKey()
        backend.keyFailure = HardwareSshKeyLookupFailure(stage: "token", status: 0)
        let outcome = await store(BiometricScript([.confirm])).signingKey(id)
        let failure = try XCTUnwrap(self.failure(outcome))
        XCTAssertEqual(failure.reason, "key_not_enclave")
        XCTAssertNil(failure.systemCode)
    }

    func testAKeyWithoutBiometryFailsWithoutAPrompt() async throws {
        let id = try dartKey(biometry: false)
        backend.keyFailure = HardwareSshKeyLookupFailure(stage: "copy", status: Int(errSecInteractionNotAllowed))
        let script = BiometricScript([.confirm])
        let outcome = await store(script).signingKey(id)
        let failure = try XCTUnwrap(self.failure(outcome))
        XCTAssertEqual(failure.reason, "key_unusable")
        XCTAssertEqual(failure.systemCode, Int(errSecInteractionNotAllowed))
        XCTAssertEqual(failure.prompted, false)
        XCTAssertEqual(script.evaluations, 0)
    }

    func testAFaceIDFailureCarriesTheLAErrorCode() async throws {
        let id = try dartKey()
        let outcome = await store(BiometricScript([.unavailable])).signingKey(id)
        let failure = try XCTUnwrap(self.failure(outcome))
        XCTAssertEqual(failure.reason, "unavailable")
        XCTAssertEqual(failure.systemCode, LAError.Code.biometryNotAvailable.rawValue)
    }

    func testAClosedWindowSaysNoPromptWasShown() async throws {
        let id = try dartKey()
        let outcome = await store(BiometricScript()).signingKeyWithoutPrompt(id)
        let failure = try XCTUnwrap(self.failure(outcome))
        XCTAssertEqual(failure.reason, DeviceKeyWindow.closedReason)
        XCTAssertEqual(failure.prompted, false)
    }

    /// The gate hands the store's failure on (`DeviceKeyUse.unusable`) instead of flattening it to a reason.
    func testTheGateKeepsTheStoreFailure() async throws {
        let id = try dartKey()
        backend.keyFailure = HardwareSshKeyLookupFailure(stage: "copy", status: Int(errSecItemNotFound))
        let store = await store(BiometricScript([.confirm]))
        let gate = PolicyCredentialGate(
            gate: BiometricGate(settings: MemoryBiometricSettings(.absent), authenticator: FakeDeviceAuthenticator(),
                                deviceKeys: store, clock: clock, promptText: { _ in "" }),
            deviceKeys: store, lifecycle: lifecycle, clock: clock)
        let use = await gate.deviceSigningKey(UnlockRequest(credentialID: id.rawValue, hop: .target),
                                              intent: .interactive)
        guard case let .unusable(failure) = use else { return XCTFail("\(use)") }
        XCTAssertEqual(failure.systemCode, Int(errSecItemNotFound))
        XCTAssertEqual(use.authorization, .unavailable(reason: "key_unusable"))
    }
}
