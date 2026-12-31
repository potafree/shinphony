import Foundation
@testable import ShinAuth
import ShinAuthShared
import ShinAuthTesting
import ShinKit
import ShinKitTesting
import XCTest

/// NR-99b r3: a device without a Secure Enclave (the iOS Simulator) is refused before Face ID, as the Flutter plugin
/// does (`secure_enclave_unavailable`), and a Keychain refusal keeps its OSStatus for the debug log and the trace
/// instead of collapsing into `key_unusable`.
final class DeviceKeyCreateFailureTests: XCTestCase {
    private func store(_ backend: SoftwareDeviceKeyBackend, _ script: BiometricScript) async
        -> SecureEnclaveDeviceKeyStore<ScriptedBiometricContext> {
        await SecureEnclaveDeviceKeyStore.make(backend: backend, lifecycle: ManualLifecyclePhaseSource(.active),
                                               clock: ManualClock(), makeContext: { script.makeContext() })
    }

    func testCreateWithoutASecureEnclaveFailsBeforeFaceID() async {
        let backend = SoftwareDeviceKeyBackend()
        backend.secureEnclaveAvailable = false
        let script = BiometricScript([.confirm])
        let store = await store(backend, script)
        let outcome = await store.create(DeviceKeyID.generate(), biometry: true)
        XCTAssertEqual(outcome, .failed(AuthFailure(.unavailable, reason: "secure_enclave_unavailable")))
        XCTAssertEqual(script.contextsMade, 0, "no Face ID prompt for a key that cannot be made")
    }

    func testAKeychainRefusalKeepsItsStatus() async {
        let backend = SoftwareDeviceKeyBackend()
        backend.createFailure = HardwareSshKeyCreateFailure(stage: "generate", domain: "NSOSStatusErrorDomain",
                                                            status: -25293)
        let script = BiometricScript([.confirm])
        let store = await store(backend, script)
        let outcome = await store.create(DeviceKeyID.generate(), biometry: true)
        XCTAssertEqual(outcome, .failed(AuthFailure(.unavailable, reason: "key_create_failed", systemCode: -25293)))
    }

    func testTheCreateFailureDescriptionNamesOnlyTheStepAndStatus() {
        let failure = HardwareSshKeyCreateFailure(stage: "generate", domain: "NSOSStatusErrorDomain", status: -25293)
        XCTAssertEqual(failure.description, "generate NSOSStatusErrorDomain -25293")
    }
}
