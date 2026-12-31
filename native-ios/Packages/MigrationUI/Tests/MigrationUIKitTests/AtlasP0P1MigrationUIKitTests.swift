#if canImport(UIKit)
import AppCore
import HostRender
import ShinDesign
import UIKit
import XCTest
@testable import MigrationUI

@MainActor
final class AtlasP0P1MigrationUIKitTests: XCTestCase {
    /// P0-3: MigrationRecoveryListViewController uses UITableViewHeaderFooterView so Duo's right safe area
    /// does not clip the second line ("was deleted.") of the recovery subtitle.
    func testP0_3_RecoveryListUsesTableViewHeaderFooterViewAndDoesNotClipOnDuo() throws {
        let items = [MigrationRecoveryItem(kind: .passwordNeedsReentry)]
        let vc = MigrationRecoveryListViewController(theme: .appDark, items: items)
        vc.additionalSafeAreaInsets = UIEdgeInsets(top: 0, left: 0, bottom: 0, right: 68)
        _ = HostRender.host(vc, size: CGSize(width: 466, height: 678), theme: .dark)
        vc.tableView.reloadData()
        vc.view.layoutIfNeeded()

        let header = try XCTUnwrap(vc.tableView(vc.tableView, viewForHeaderInSection: 0))
        XCTAssertTrue(
            header is UITableViewHeaderFooterView,
            "Section header must be a UITableViewHeaderFooterView so UITableView sizes it with Duo safeAreaInsets")

        vc.tableView.layoutIfNeeded()
        let label = vc.subtitleLabel
        XCTAssertEqual(label.text, MigrationRecoveryScreen.recoveryListSubtitle)
        XCTAssertTrue(label.isDescendant(of: header))
        let needed = label.sizeThatFits(CGSize(width: max(label.bounds.width, 1), height: .greatestFiniteMagnitude))
        XCTAssertGreaterThanOrEqual(
            label.bounds.height + 1, needed.height,
            "Recovery subtitle must not clip its second line on Duo (height \(label.bounds.height) < needed \(needed.height))")
    }

    /// P1-1: Migration recovery screens use iPad copy on .pad idiom.
    func testP1_1_MigrationRecoveryScreensUseIPadCopyOnPadIdiom() throws {
        let diag = MigrationDiagnosticRecord(statuses: [.serverProfiles: .unreadable(reason: "corrupt")])
        let unreadable = MigrationUnreadableViewController(theme: .appDark, diagnostic: diag)
        unreadable.traitOverrides.userInterfaceIdiom = .pad
        _ = HostRender.host(unreadable, size: CGSize(width: 834, height: 1194), theme: .dark)
        unreadable.view.layoutIfNeeded()

        let detail = try XCTUnwrap(unreadable.messageLabel.text)
        XCTAssertTrue(detail.contains("this iPad"), "Unreadable detail must say this iPad on pad: \(detail)")
        XCTAssertFalse(detail.contains("iPhone"), "Unreadable detail must not say iPhone on pad: \(detail)")

        let items = [
            MigrationRecoveryItem(kind: .deviceKeyNeedsPairing),
            MigrationRecoveryItem(kind: .notificationsNeedSetup),
        ]
        let list = MigrationRecoveryListViewController(theme: .appDark, items: items)
        list.traitOverrides.userInterfaceIdiom = .pad
        _ = HostRender.host(list, size: CGSize(width: 834, height: 1194), theme: .dark)
        list.view.layoutIfNeeded()
        for banner in list.banners {
            let text = banner.messageLabel.text ?? ""
            XCTAssertTrue(text.contains("this iPad"), "Banner must say this iPad on pad: \(text)")
            XCTAssertFalse(text.contains("iPhone"), "Banner must not say iPhone on pad: \(text)")
        }
    }

    /// 1.3.1 Atlas P1-4: on Duo (466 x 678, right system rail ~68 pt) the unreadable screen's scroll view, card
    /// and buttons stay inside the safe area and centre on it.
    func testAtlas131_P1_4_UnreadableStaysInsideDuoRightSafeArea() throws {
        let diag = MigrationDiagnosticRecord(statuses: [.serverProfiles: .unreadable(reason: "corrupt")])
        let vc = MigrationUnreadableViewController(theme: .appDark, diagnostic: diag)
        ForcedSafeArea.apply(UIEdgeInsets(top: 0, left: 0, bottom: 0, right: 68), to: vc)
        _ = HostRender.host(vc, size: CGSize(width: 466, height: 678), theme: .dark)
        vc.view.layoutIfNeeded()
        let safe = vc.view.safeAreaLayoutGuide.layoutFrame
        XCTAssertEqual(safe.maxX, 398, accuracy: 0.5)
        let scroll = vc.scrollView.convert(vc.scrollView.bounds, to: vc.view)
        XCTAssertLessThanOrEqual(scroll.maxX, safe.maxX + 0.5, "scrollView \(scroll) enters the Duo rail")
        XCTAssertGreaterThanOrEqual(scroll.minX, safe.minX - 0.5)
        for (name, button) in [("Add a computer", vc.addButton), ("Send diagnostics", vc.sendButton)] {
            let rect = button.convert(button.bounds, to: vc.view)
            XCTAssertLessThanOrEqual(rect.maxX, safe.maxX + 0.5, "\(name) \(rect) enters the Duo rail")
            XCTAssertEqual(rect.midX, safe.midX, accuracy: 0.5, "\(name) centres on the safe area")
        }
    }
}
#endif
