import Foundation
#if canImport(UIKit)
import HostRender
import ShinDesign
import UIKit
import XCTest
@testable import HomeUI

/// Wave F3b (#753, A6): the switcher is a titled sheet with a Close button; its search field grows with the text
/// size; an empty switcher says so; scrolling puts the keyboard away; rows can be closed or have their address
/// copied from the menu.
@MainActor
final class F3bSwitcherUIKitTests: XCTestCase {
    private func switcher(sessions: [SwitcherSession] = SwitcherR3bUIKitTests.sessions(),
                          category: UIContentSizeCategory = .large) -> SessionSwitcherViewController {
        let vc = SessionSwitcherViewController(theme: .appDark, sessions: sessions, currentID: "fix")
        HostRender.host(vc, size: CGSize(width: 393, height: 760), theme: .dark, contentSizeCategory: category)
        vc.view.layoutIfNeeded()
        vc.tableView.layoutIfNeeded()
        return vc
    }

    func testTheSheetIsANavigationControllerTitledSessionsWithClose() throws {
        let vc = SessionSwitcherViewController(theme: .appDark, sessions: SwitcherR3bUIKitTests.sessions(), currentID: "fix")
        let phone = vc.makeSheet(regularWidth: false)
        XCTAssertTrue(phone.viewControllers.first === vc)
        vc.loadViewIfNeeded()
        XCTAssertEqual(vc.navigationItem.title, "Sessions")
        XCTAssertEqual(vc.navigationItem.largeTitleDisplayMode, .never)
        let close = try XCTUnwrap(vc.navigationItem.rightBarButtonItem)
        XCTAssertEqual(close.accessibilityIdentifier, "switcher.close")
        XCTAssertEqual(close.accessibilityLabel ?? close.title, "Close")
        XCTAssertTrue(vc.navigationItem.shinBarNeverMinimizes, "Close stays on screen while the list scrolls")
        XCTAssertEqual(phone.modalPresentationStyle, .pageSheet)
        let sheet = try XCTUnwrap(phone.sheetPresentationController)
        XCTAssertEqual(sheet.detents.count, 2)
        XCTAssertTrue(sheet.prefersGrabberVisible)

        let pad = SessionSwitcherViewController(theme: .appDark, sessions: [], currentID: nil).makeSheet(regularWidth: true)
        XCTAssertEqual(pad.modalPresentationStyle, .formSheet)
        XCTAssertEqual(pad.preferredContentSize.width, SessionSwitcherViewController.panelWidth)
    }

    func testCloseDismissesWithoutSelecting() {
        let vc = switcher()
        var selected: [String] = []
        var dismissed = 0
        vc.onSelect = { selected.append($0) }
        vc.dismissSelf = { dismissed += 1 }
        vc.closeTapped()
        XCTAssertEqual(dismissed, 1)
        XCTAssertEqual(selected, [])
    }

    func testSearchFieldIsAtLeast44AndGrowsWithTheTextSize() {
        let normal = switcher()
        XCTAssertEqual(normal.searchField.frame.height, 44, accuracy: 0.5)
        let large = switcher(category: .accessibilityExtraExtraExtraLarge)
        XCTAssertGreaterThan(large.searchField.frame.height, 50)
        let font = try? XCTUnwrap(large.searchField.font)
        XCTAssertGreaterThan(font?.pointSize ?? 0, normal.searchField.font?.pointSize ?? 99)
        XCTAssertGreaterThanOrEqual(large.searchField.frame.height, ceil(font?.lineHeight ?? 0))
        XCTAssertEqual(large.tableView.frame.minY, large.searchField.frame.maxY + 12, accuracy: 0.5)
    }

    func testAnEmptySwitcherSaysThereAreNoOpenSessions() {
        let vc = switcher(sessions: [])
        XCTAssertFalse(vc.emptyLabel.isHidden)
        XCTAssertEqual(vc.emptyLabel.text, "No open sessions")
        XCTAssertEqual(vc.emptyLabel.numberOfLines, 0)
        vc.applySessions(SwitcherR3bUIKitTests.sessions(), currentID: "fix")
        XCTAssertTrue(vc.emptyLabel.isHidden)
        vc.applyFilter("zzz")
        XCTAssertFalse(vc.emptyLabel.isHidden)
        XCTAssertEqual(vc.emptyLabel.text, "No matches")
    }

    func testScrollingPutsTheKeyboardAway() {
        XCTAssertEqual(switcher().tableView.keyboardDismissMode, .onDrag)
    }

    func testRowMenuOffersCopyAddressAndCloseWhenWired() throws {
        let vc = switcher()
        XCTAssertEqual(vc.contextMenuActions(forFilteredIndex: 0).map(\.title), ["Open", "Rename"])
        var copied: [String] = []
        var closed: [String] = []
        vc.onCopyAddress = { copied.append($0) }
        vc.onClose = { closed.append($0) }
        let actions = vc.contextMenuActions(forFilteredIndex: 0)
        XCTAssertEqual(actions.map(\.title), ["Open", "Rename", "Copy address", "Close"])
        XCTAssertTrue(try XCTUnwrap(actions.last).attributes.contains(.destructive))
        let id = try XCTUnwrap(vc.filteredSessions.first?.id)
        vc.performCopyAddress(id)
        vc.performClose(id)
        XCTAssertEqual(copied, [id])
        XCTAssertEqual(closed, [id])
        XCTAssertFalse(vc.sessions.contains { $0.id == id }, "the closed row leaves the list at once")
    }
}
#endif
