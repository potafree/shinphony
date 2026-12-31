import Foundation
import XCTest
@testable import ShinSSH

final class SFTPErrorLocalizedTests: XCTestCase {
    func testNoSuchFileAndPermissionDeniedProduceHumanLocalizedDescription() {
        let missing = SFTPError.status(.noSuchFile, path: "~/shots/a.jpg")
        let missingText = missing.localizedDescription
        XCTAssertTrue(missingText.contains("a.jpg") || missingText.contains("~/shots/a.jpg"))
        XCTAssertTrue(missingText.lowercased().contains("not found"), "got: \(missingText)")
        XCTAssertFalse(missingText.contains("error 0"), "got: \(missingText)")

        let denied = SFTPError.status(.permissionDenied, path: "/root/secret.jpg")
        let deniedText = denied.localizedDescription
        XCTAssertTrue(deniedText.lowercased().contains("permission"), "got: \(deniedText)")
        XCTAssertTrue(deniedText.contains("/root/secret.jpg"))
        XCTAssertFalse(deniedText.contains("error 0"), "got: \(deniedText)")

        XCTAssertNotEqual(missingText, deniedText)
        XCTAssertTrue(SFTPError.tooLarge(path: "/tmp/big.jpg", limit: 1024).localizedDescription.contains("1024"))
        XCTAssertTrue(SFTPError.fileExists(path: "/tmp/x.jpg").localizedDescription.contains("/tmp/x.jpg"))
    }
}
