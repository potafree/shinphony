import Foundation
import ShinAuth
import ShinModels
import XCTest
@testable import ShinPairing

final class DeviceKeyStatusTests: XCTestCase {
    func testOldCompletedRecordForAnotherTargetCannotClaimReady() {
        let host = ServerProfile(id: "stale-journal", name: "Computer", host: "new.invalid", port: 22, username: "owner",
                                 authMethod: .sshKey, identityKeyId: jumpKeyOld)
        let record: [String: JSONValue] = ["phase": .string("complete"), "keyId": .string(jumpKeyOld),
                                           "target": .string(#"["old.invalid",22,"owner"]"#)]
        let status = DeviceKeyStatus(host, record: record, supported: true)
        XCTAssertFalse(status.isReady)
        XCTAssertEqual(status, .finishSetup)
        XCTAssertEqual(DeviceKeyStatus.actionTitle(host), "Continue device key setup")
        var current = record
        current["target"] = .string(#"["new.invalid",22,"owner"]"#)
        XCTAssertEqual(DeviceKeyStatus(host, record: current, supported: true), .ready)
    }

    func testSummaryAndSetupAllowPasswordRoutesButRestrictImportedTargetKeys() {
        let password = ServerProfile(id: "matrix", name: "Computer", host: "fixture.invalid", port: 22, username: "owner")
        var key = password
        key.authMethod = .sshKey
        key.identityKeyId = "imported"
        var jump = password
        jump.jumpChain = [SshJumpHost(host: "jump.invalid", port: 22, username: "owner")]
        for (profile, allowed) in [(password, true), (key, false), (jump, true)] {
            XCTAssertEqual(DeviceKeyRoute.canSetUp(profile), allowed)
            XCTAssertEqual(DeviceKeyStatus(profile, record: nil, supported: true),
                           allowed ? .notSetUp : .connectionSetupNeeded)
        }
        XCTAssertEqual(DeviceKeyStatus.loginDescription(jump), "Password login via jump host")
        XCTAssertEqual(DeviceKeyStatus.loginDescription(key), "SSH key login")
        XCTAssertEqual(DeviceKeyStatus.loginDescription(password), "Password login")
    }

    func testReviewIsExplicitCancellingDoesNotInstallOrClaimKeyLogin() async throws {
        let host = ServerProfile(id: "h", name: "My computer", host: "example.invalid", port: 22, username: "owner")
        let h = await KeySetupHarness(servers: [host])
        await h.passwords.set("h", "owner-secret")
        let shown = Shown()
        do {
            try await h.setup.setUp(host, secret: "owner-secret", biometry: true) { key, preview in
                await shown.set(preview, key)
                return .cancel
            }
            XCTFail("cancel installed")
        } catch {
            XCTAssertEqual(error as? DeviceKeySetupError, .consentCancelled)
            XCTAssertTrue(String(describing: error).contains("Setup cancelled"))
        }
        let previewRead = await shown.preview
        let preview = try XCTUnwrap(previewRead)
        XCTAssertTrue(preview.fileDescription.contains("authorized_keys"))
        XCTAssertTrue(preview.savedPasswordChoiceRequired)
        let installed = await h.hook.installed
        XCTAssertTrue(installed.isEmpty)
        let server = await h.server
        let record = await h.migration.read("h")
        XCTAssertFalse(DeviceKeyStatus(server, record: record, supported: true).isReady)
        XCTAssertEqual(server.authMethod, .password)
    }

    func testAKeyIsCreatedWithFaceIdUnlessTheCreationRunsWithoutItAndAKeyWithoutFaceIdIsRemembered() async throws {
        let plain = ServerProfile(id: "parent", name: "Target", host: "target.invalid", port: 22, username: "target-user")
        let withFaceID = await KeySetupHarness(servers: [plain])
        try await withFaceID.enroll(biometry: true)
        let firstRead = await withFaceID.scripted.created.last
        let first = try XCTUnwrap(firstRead)
        XCTAssertTrue(first.biometry)
        let opensFirst = await withFaceID.scripted.opensWithoutBiometry(first.id)
        XCTAssertFalse(opensFirst)
        let without = await KeySetupHarness(servers: [plain])
        try await without.enroll(biometry: false)
        let secondRead = await without.scripted.created.last
        let second = try XCTUnwrap(secondRead)
        XCTAssertFalse(second.biometry)
        let opensSecond = await without.scripted.opensWithoutBiometry(second.id)
        XCTAssertTrue(opensSecond)
    }
}

private actor Shown {
    var preview: DeviceKeyInstallPreview?
    var key: PublicDeviceKey?
    func set(_ preview: DeviceKeyInstallPreview, _ key: PublicDeviceKey) {
        self.preview = preview
        self.key = key
    }
}
