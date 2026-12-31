import Foundation
import ServerUI
import XCTest

final class DeviceKeyDetailLogicTests: XCTestCase {
    private func detail(
        isFaceIdProtected: Bool = true,
        alwaysAsk: Bool = true,
        privateKeyAvailable: Bool = true,
        installedOn: [String] = ["Studio"]
    ) -> DeviceKeyDetail {
        DeviceKeyDetail(
            id: "device-key-1",
            name: "iPhone key",
            typeLabel: "Device key",
            fingerprint: "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA",
            publicKeyLine: "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKtxZ3CAxf0SjC5PiOTV3IkxfURJVABr1jheHjvP61Ve",
            installedOn: installedOn,
            isFaceIdProtected: isFaceIdProtected,
            alwaysAsk: alwaysAsk,
            privateKeyAvailable: privateKeyAvailable)
    }

    func testMissingPrivateKeyNeedsReimport() {
        let missing = detail(privateKeyAvailable: false)
        XCTAssertTrue(missing.needsReimport)
        XCTAssertEqual(missing.listRowSubtitle, "Needs re-import")
        XCTAssertFalse(missing.showsAlwaysAskSwitch)
        let present = detail()
        XCTAssertFalse(present.needsReimport)
        XCTAssertNotEqual(present.listRowSubtitle, "Needs re-import")
        XCTAssertTrue(present.listRowSubtitle.contains("Device key"))
    }

    func testKeyWithoutFaceIDHasNoAlwaysAskSwitch() {
        let key = detail(isFaceIdProtected: false, alwaysAsk: false)
        XCTAssertFalse(key.showsAlwaysAskSwitch)
        XCTAssertTrue(key.faceIdCaption?.contains("does not ask for Face ID") ?? false)
        XCTAssertTrue(key.faceIdCaption?.contains("Anyone who unlocks this iPhone") ?? false)
        let protected = detail(isFaceIdProtected: true)
        XCTAssertTrue(protected.showsAlwaysAskSwitch)
        XCTAssertNil(protected.faceIdCaption)
    }

    func testCopyAndShareTextIsPublicKeyOnly() {
        let key = detail()
        XCTAssertEqual(key.copyText, key.publicKeyLine)
        XCTAssertEqual(key.shareText, key.publicKeyLine)
        XCTAssertFalse(key.copyText.contains("PRIVATE"))
        XCTAssertFalse(key.shareText.contains(detail(privateKeyAvailable: false).name) && key.shareText.isEmpty)
    }

    func testListRowSubtitleShowsCommentAndImportDate() {
        let key = DeviceKeyDetail(
            id: "deploy-key", name: "Deploy", typeLabel: "Imported key",
            fingerprint: "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA",
            publicKeyLine: "ssh-ed25519 AAAA", installedOn: [],
            isFaceIdProtected: false, alwaysAsk: false, privateKeyAvailable: true,
            comment: "prod", importedDateText: "2024-01-02")
        XCTAssertEqual(key.listRowSubtitle, "prod\nAdded 2024-01-02")
        let needsReimport = DeviceKeyDetail(
            id: "deploy-key", name: "Deploy", typeLabel: "Imported key",
            fingerprint: "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA",
            publicKeyLine: "ssh-ed25519 AAAA", installedOn: [],
            isFaceIdProtected: false, alwaysAsk: false, privateKeyAvailable: false,
            comment: "prod", importedDateText: "2024-01-02")
        XCTAssertEqual(needsReimport.listRowSubtitle, "Needs re-import")
    }

    func testInstalledOnTextNamesKnownHostsOrSaysUnknown() {
        XCTAssertEqual(detail(installedOn: ["Studio", "Build box"]).installedOnText, "Studio, Build box")
        XCTAssertEqual(detail(installedOn: []).installedOnText, "Not known on this device")
    }
}
