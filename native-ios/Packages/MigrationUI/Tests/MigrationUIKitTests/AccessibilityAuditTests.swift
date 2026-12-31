#if canImport(UIKit)
import AppCore
import HostRender
import MigrationUI
import ShinDesign
import UIKit
import XCTest

@MainActor
final class AccessibilityAuditTests: XCTestCase {
    private func diagnostic() -> MigrationDiagnosticRecord {
        MigrationDiagnosticRecord(statuses: [
            .serverProfiles: .unreadable(reason: "malformed"),
            .knownHosts: .unreadable(reason: "malformed"),
            .faceIDPolicy: .ok(count: 6),
        ])
    }

    private func allItems() -> [MigrationRecoveryItem] {
        MigrationRecoveryItem.Kind.allCases.map { MigrationRecoveryItem(kind: $0) }
    }

    private func assertClean(_ reports: [AccessibilityAuditReport], file: StaticString = #filePath, line: UInt = #line) {
        for report in reports where !report.isClean {
            XCTFail(report.detail(), file: file, line: line)
        }
    }

    func testMigrationScreensHaveNoAX3OrAX5Violations() {
        let unreadable = AccessibilityAudit.matrix("migration-unreadable") {
            MigrationUnreadableViewController(theme: .shinphonyDark, diagnostic: self.diagnostic())
        }
        assertClean(unreadable)
        let list = AccessibilityAudit.matrix("migration-recovery-list") {
            MigrationRecoveryListViewController(theme: .shinphonyDark, items: self.allItems(), onSelect: { _ in })
        }
        assertClean(list)
        let banner = AccessibilityAudit.matrix("migration-banner") {
            let host = UIViewController()
            let view = MigrationNoticeBanner(
                theme: .shinphonyDark, item: MigrationRecoveryItem(kind: .deviceKeyNeedsPairing), onTap: {})
            view.translatesAutoresizingMaskIntoConstraints = false
            host.view.addSubview(view)
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: host.view.leadingAnchor, constant: 16),
                view.trailingAnchor.constraint(equalTo: host.view.trailingAnchor, constant: -16),
                view.topAnchor.constraint(equalTo: host.view.topAnchor, constant: 40),
            ])
            return host
        }
        assertClean(banner)
    }
}
#endif
