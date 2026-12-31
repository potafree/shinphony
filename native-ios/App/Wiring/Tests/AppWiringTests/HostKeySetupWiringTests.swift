import AppWiring
import Foundation
import ServerUI
import SettingsUI
import ShinAuth
import ShinModels
import ShinPairing
import XCTest

/// NR-99b criterion 7: the per-computer page's snapshot and outcome words.
final class HostKeySetupWiringTests: XCTestCase {
    func testSnapshotReadsTheCurrentLoginWithoutChangingIt() {
        let key = DeviceKeyID.generate().rawValue
        var server = ServerProfile(id: "s1", name: "Mac mini", host: "192.0.2.50", port: 22, username: "alex")
        let password = HostKeySetupWiring.snapshot(server, keys: [], supported: true)
        XCTAssertEqual(password.loginMethod, .password)
        XCTAssertEqual(password.enrollTitle, "Set up device key")
        XCTAssertNil(password.deviceKeyName)
        server.authMethod = .sshKey
        server.identityKeyId = key
        let keyed = HostKeySetupWiring.snapshot(server, keys: [StoredSshKey(id: key, name: "Mac mini · This device")],
                                                supported: true)
        XCTAssertEqual(keyed.loginMethod, .deviceKey)
        XCTAssertEqual(keyed.deviceKeyText, "Mac mini · This device")
        server.identityKeyId = "imported-1"
        XCTAssertEqual(HostKeySetupWiring.snapshot(server, keys: [], supported: true).loginMethod, .importedSSHKey)
        XCTAssertFalse(HostKeySetupWiring.snapshot(server, keys: [], supported: false).enrollmentEnabled)
    }

    /// #723: the setup page offers the Face ID switch with the risk note, starting from the Security setting.
    func testSnapshotOffersTheFaceIDSwitchFromTheSecuritySetting() {
        let server = ServerProfile(id: "s1", name: "Mac mini", host: "192.0.2.50", port: 22, username: "alex")
        let off = HostKeySetupWiring.snapshot(server, keys: [], supported: true)
        XCTAssertFalse(off.requiresFaceID, "off unless the Security setting is on")
        XCTAssertTrue(off.showsFaceIDSwitch)
        XCTAssertEqual(off.faceIDRiskText, BiometricTexts.riskNote(kindName: "Face ID"))
        let on = HostKeySetupWiring.snapshot(server, keys: [], supported: true, requiresFaceID: true)
        XCTAssertTrue(on.requiresFaceID)
    }

    func testSnapshotListsJumpHostsThenTheComputer() {
        var server = ServerProfile(id: "s1", name: "Mac mini", host: "192.0.2.50", port: 22, username: "alex")
        server.jumpChain = [SshJumpHost(id: "j1", name: "Bastion", host: "192.0.2.1")]
        let snap = HostKeySetupWiring.snapshot(server, keys: [], supported: true)
        XCTAssertEqual(snap.routes.map(\.id), ["j1", "s1"])
        XCTAssertEqual(snap.routes.map(\.statusText), ["Password", "Password"])
    }

    func testSetupOutcomesKeepTheirOwnSentences() {
        XCTAssertEqual(HostKeySetupWiring.hostKeySetupError(DeviceKeySetupError.consentCancelled), .publicKeyConsentCancelled)
        XCTAssertEqual(
            HostKeySetupWiring.hostKeySetupError(
                DeviceKeySetupError.deviceKey(stage: "create", outcome: .cancelled, reason: "user_cancelled")),
            .nativeConsentCancelled(message: "Face ID was cancelled. Password login stays on; retry when ready."))
        XCTAssertEqual(HostKeySetupWiring.hostKeySetupError(DeviceKeySetupError.targetNotProven),
                       .other(DeviceKeySetupError.targetNotProven.description))
        XCTAssertEqual(HostKeySetupWiring.hostKeySetupError(DeviceKeyRouteNetworkError(code: "auth_rejected")),
                       .other("The password was not accepted by the computer."))
    }

    func testKeyRowsShowTheAlwaysAskSwitchFromThePolicy() {
        let withFace = DeviceKeyID.generate().rawValue
        let without = DeviceKeyID.generate().rawValue
        let keys = [StoredSshKey(id: withFace, name: "a", comment: "Secure Enclave · Device key"),
                    StoredSshKey(id: without, name: "b", comment: "Secure Enclave · Device key")]
        let rows = DeviceKeyRows.details(keys: keys, servers: [], publicKeys: [withFace: "x", without: "y"],
                                         alwaysAsk: [withFace], withoutFaceID: [without])
        XCTAssertEqual(rows.map(\.isFaceIdProtected), [true, false])
        XCTAssertEqual(rows.map(\.alwaysAsk), [true, false])
    }

    /// r3 (1) → #723 round 2 (4): with the switch off a device key needs the Secure Enclave and a passcode only; Face
    /// ID is needed only to turn the switch on. No Secure Enclave or no passcode says why.
    func testAvailabilityNeedsTheSecureEnclaveAndAPasscode() {
        let server = ServerProfile(id: "s1", name: "Mac mini", host: "192.0.2.50", port: 22, username: "alex")
        let full = DeviceKeyAvailability(secureEnclave: { true }, passcode: { true }, biometrics: { true })
        XCTAssertTrue(full.supported)
        let fullPage = HostKeySetupWiring.snapshot(server, keys: [], availability: full)
        XCTAssertTrue(fullPage.enrollmentEnabled(requiresFaceID: true))
        XCTAssertNil(fullPage.faceIDUnavailableReason)

        let passcodeOnly = DeviceKeyAvailability(secureEnclave: { true }, passcode: { true }, biometrics: { false })
        XCTAssertTrue(passcodeOnly.supported, "passcode only + off → supported")
        let off = HostKeySetupWiring.snapshot(server, keys: [], availability: passcodeOnly)
        XCTAssertTrue(off.enrollmentEnabled(requiresFaceID: false))
        XCTAssertNil(off.unsupportedReason)
        XCTAssertFalse(off.enrollmentEnabled(requiresFaceID: true), "passcode only + on → no setup")
        let explained = try? XCTUnwrap(off.setupFooter(requiresFaceID: true))
        XCTAssertTrue(explained?.contains("Face ID") ?? false, "on explains Face ID is unavailable")
        XCTAssertEqual(explained, DeviceKeyAvailability.faceIDUnavailableReason(biometricName: "Face ID"))

        let noPasscode = DeviceKeyAvailability(secureEnclave: { true }, passcode: { false }, biometrics: { false })
        XCTAssertFalse(noPasscode.supported, "no passcode → unsupported")
        let locked = HostKeySetupWiring.snapshot(server, keys: [], availability: noPasscode)
        XCTAssertFalse(locked.enrollmentEnabled(requiresFaceID: false))
        XCTAssertEqual(locked.unsupportedReason, DeviceKeyAvailability.noPasscodeReason)
        XCTAssertTrue(locked.unsupportedReason?.contains("passcode") ?? false)

        let noEnclave = DeviceKeyAvailability(secureEnclave: { false }, passcode: { true }, biometrics: { true })
        XCTAssertFalse(noEnclave.supported)
        let page = HostKeySetupWiring.snapshot(server, keys: [], availability: noEnclave)
        XCTAssertFalse(page.enrollmentEnabled(requiresFaceID: false))
        XCTAssertEqual(page.unsupportedReason, DeviceKeyAvailability.noSecureEnclaveReason)
    }

    /// r3 (3): a device key that cannot be made or used reads as a sentence, never a reason code.
    func testDeviceKeyFailuresReadAsSentencesWithoutCodes() {
        let create = HostKeySetupWiring.hostKeySetupError(
            DeviceKeySetupError.deviceKey(stage: "create", outcome: .failed, reason: "key_create_failed"))
        XCTAssertEqual(create, .other("Couldn't create a device key on this device. Password login still works."))
        let enclave = HostKeySetupWiring.hostKeySetupError(
            DeviceKeySetupError.deviceKey(stage: "create", outcome: .failed, reason: "secure_enclave_unavailable"))
        XCTAssertEqual(enclave, .other("Couldn't create a device key on this device. Password login still works."))
        let sign = HostKeySetupWiring.hostKeySetupError(
            DeviceKeySetupError.deviceKey(stage: "sign", outcome: .failed, reason: "key_unusable"))
        XCTAssertEqual(sign, .other("Couldn't use the device key on this device. Password login still works."))
        for error in [create, enclave, sign] {
            guard case let .other(text) = error else { return XCTFail("a sentence") }
            XCTAssertFalse(text.contains("(") || text.contains("_"), "no reason code in \(text)")
        }
    }
}
