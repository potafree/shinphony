import AppCore
import MigrationUI
import XCTest

@MainActor
final class MigrationUITests: XCTestCase {
    func testRecoveryScreenCopyNamesTheRecoveryActions() {
        XCTAssertEqual(MigrationRecoveryScreen.unreadableTitle, "Could not read saved computers")
        XCTAssertEqual(MigrationRecoveryScreen.unreadableMessage, "Your data has not been deleted.")
        XCTAssertEqual(MigrationRecoveryScreen.sendDiagnosticsTitle, "Send diagnostics")
        XCTAssertEqual(MigrationRecoveryScreen.addComputerTitle, "Add a computer")
        XCTAssertFalse(MigrationRecoveryScreen.recoveryListTitle.isEmpty)
        XCTAssertFalse(MigrationRecoveryScreen.recoveryListSubtitle.isEmpty)
    }

    func testRecoveryCopyNeverClaimsTheServerRejectedTheDevice() {
        let all = [
            MigrationRecoveryScreen.unreadableTitle,
            MigrationRecoveryScreen.unreadableMessage,
            MigrationRecoveryScreen.unreadableDetail,
            MigrationRecoveryScreen.recoveryListTitle,
            MigrationRecoveryScreen.recoveryListSubtitle,
        ] + MigrationRecoveryItem.Kind.allCases.map { MigrationRecoveryItem(kind: $0).title }
        for text in all {
            XCTAssertFalse(text.lowercased().contains("rejected"), text)
        }
    }

    func testAllRecoveryKindsHaveCopyAndUniqueIdentifiers() {
        let items = MigrationRecoveryItem.Kind.allCases.map { MigrationRecoveryItem(kind: $0) }
        XCTAssertEqual(Set(items.map(\.id)).count, MigrationRecoveryItem.Kind.allCases.count)
        for item in items {
            XCTAssertFalse(item.title.isEmpty)
            XCTAssertFalse(item.message.isEmpty)
            XCTAssertFalse((item.title + " " + item.message).lowercased().contains("rejected"))
        }
        XCTAssertTrue(items.first { $0.kind == .journalBlocksCredentials }?.blocksCredentialUse == true)
    }
}
