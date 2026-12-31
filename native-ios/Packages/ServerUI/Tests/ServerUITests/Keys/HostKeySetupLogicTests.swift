import Foundation
import ServerUI
import XCTest

final class HostKeySetupLogicTests: XCTestCase {
    private func snapshot(
        loginMethod: HostLoginMethod = .password,
        usesDeviceKey: Bool = false,
        supported: Bool = true,
        deviceKeyName: String? = nil,
        name: String = "Studio Mac mini",
        routes: [HostKeyRouteNode] = []
    ) -> HostKeySetupSnapshot {
        HostKeySetupSnapshot(
            id: "studio",
            name: name,
            loginMethod: loginMethod,
            usesDeviceKey: usesDeviceKey,
            supported: supported,
            biometricName: "Face ID",
            deviceKeyName: deviceKeyName,
            routes: routes)
    }

    private static let risk = "Without Face ID, anyone holding your unlocked iPhone can open Shinphony."

    /// #723: the setup switch starts off unless the Security setting is on; off shows the risk under it.
    func testFaceIDSwitchStartsOffAndShowsTheRisk() {
        let plain = snapshot()
        XCTAssertFalse(plain.requiresFaceID, "off by default")
        XCTAssertFalse(plain.showsFaceIDSwitch, "no risk text, no switch (pages that do not offer it)")
        let offered = HostKeySetupSnapshot(
            id: "studio", name: "Studio Mac mini", loginMethod: .password, usesDeviceKey: false, supported: true,
            biometricName: "Face ID", deviceKeyName: nil, faceIDRiskText: Self.risk)
        XCTAssertTrue(offered.showsFaceIDSwitch)
        XCTAssertFalse(offered.requiresFaceID)
        XCTAssertEqual(offered.setupFooter(requiresFaceID: false), Self.risk)
        XCTAssertNil(offered.setupFooter(requiresFaceID: true))
        let on = HostKeySetupSnapshot(
            id: "studio", name: "Studio Mac mini", loginMethod: .password, usesDeviceKey: false, supported: true,
            biometricName: "Face ID", deviceKeyName: nil, requiresFaceID: true, faceIDRiskText: Self.risk)
        XCTAssertTrue(on.requiresFaceID, "follows the Security setting")
        let unsupported = HostKeySetupSnapshot(
            id: "studio", name: "Studio Mac mini", loginMethod: .password, usesDeviceKey: false, supported: false,
            biometricName: "Face ID", deviceKeyName: nil, faceIDRiskText: Self.risk)
        XCTAssertFalse(unsupported.showsFaceIDSwitch)
        XCTAssertEqual(unsupported.setupFooter(requiresFaceID: false), unsupported.unsupportedReason)
    }

    /// Round 2 (4): without Face ID on this device, the switch still shows; off sets up with the passcode alone, on
    /// explains that Face ID is unavailable and does not offer setup.
    func testWithoutFaceIDTheSwitchOnExplainsAndBlocksSetup() {
        let reason = "Face ID isn't set up on this iPhone."
        let page = HostKeySetupSnapshot(
            id: "studio", name: "Studio Mac mini", loginMethod: .password, usesDeviceKey: false, supported: true,
            biometricName: "Face ID", deviceKeyName: nil, faceIDRiskText: Self.risk, faceIDUnavailableReason: reason)
        XCTAssertTrue(page.showsFaceIDSwitch)
        XCTAssertTrue(page.enrollmentEnabled(requiresFaceID: false), "off: the passcode is enough")
        XCTAssertEqual(page.setupFooter(requiresFaceID: false), Self.risk)
        XCTAssertFalse(page.enrollmentEnabled(requiresFaceID: true), "on: needs Face ID")
        XCTAssertEqual(page.setupFooter(requiresFaceID: true), reason)
        let able = HostKeySetupSnapshot(
            id: "studio", name: "Studio Mac mini", loginMethod: .password, usesDeviceKey: false, supported: true,
            biometricName: "Face ID", deviceKeyName: nil, faceIDRiskText: Self.risk)
        XCTAssertTrue(able.enrollmentEnabled(requiresFaceID: true))
        XCTAssertEqual(page.withDeviceKeyInUse().faceIDUnavailableReason, reason)
    }

    func testUnsupportedDeviceRetainsPasswordAndDisablesEnrollment() {
        let setup = snapshot(supported: false)
        XCTAssertEqual(setup.methodText, "Password")
        XCTAssertFalse(setup.enrollmentEnabled)
        XCTAssertTrue(setup.unsupportedReason?.contains("supported physical iPhone or iPad") ?? false)
        XCTAssertTrue(setup.unsupportedReason?.contains("Password login stays available") ?? false)
        XCTAssertEqual(setup.enrollTitle, "Set up device key")
    }

    func testCurrentPasswordProfileSupersedesStaleImportedKeyRoute() {
        // The stale route said imported SSH key; the current profile is password.
        let setup = snapshot(loginMethod: .password, usesDeviceKey: false, deviceKeyName: "iPhone key")
        XCTAssertEqual(setup.methodText, "Password")
        XCTAssertTrue(setup.enrollmentEnabled)
        XCTAssertEqual(setup.enrollTitle, "Set up device key")
        XCTAssertEqual(setup.deviceKeyText, "iPhone key")
    }

    func testDeviceKeyInUseShowsContinueSetup() {
        let setup = snapshot(loginMethod: .deviceKey, usesDeviceKey: true, deviceKeyName: "iPhone key")
        XCTAssertEqual(setup.methodText, "Device key")
        XCTAssertEqual(setup.enrollTitle, "Continue device key setup")
    }

    func testNativeConsentCancellationStaysDistinctFromPublicKeyCancellation() {
        for message in [
            "Biometric confirmation cancelled. Retry when ready.",
            "The system interrupted biometric confirmation. Return to Shinphony and retry.",
            "SSH authentication was interrupted. Open and unlock Shinphony, then retry.",
        ] {
            let error = HostKeySetupError.nativeConsentCancelled(message: message)
            XCTAssertEqual(error.message, message)
            XCTAssertTrue(error.isNativeConsentCancellation)
            XCTAssertFalse(error.isPublicKeyConsentCancellation)
            XCTAssertFalse(error.message.contains("Setup cancelled"))
        }
        let publicKey = HostKeySetupError.publicKeyConsentCancelled
        XCTAssertTrue(publicKey.isPublicKeyConsentCancellation)
        XCTAssertFalse(publicKey.isNativeConsentCancellation)
        XCTAssertTrue(publicKey.message.contains("Setup cancelled"))
    }
}
