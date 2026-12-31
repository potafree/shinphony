import Foundation
#if canImport(UIKit)
import HostRender
import Sessions
import ShinDesign
import UIKit
import XCTest
@testable import HomeUI

/// Wave F3b (#753, A5): the Space row opens a real pull-down menu. It used to add a 1×1 button at the cell's
/// coordinates in the page's view and send it `touchUpInside`, which does not open a `UIMenu`.
@MainActor
final class F3bNewSessionSpaceMenuUIKitTests: XCTestCase {
    private func panel() -> NewSessionViewController {
        let probe = NewSessionProbe(
            supportedKinds: [.herdr, .rex, .tmux],
            herdrSpaces: [HerdrSpace(id: "sp1", name: "proj", live: 1), HerdrSpace(id: "sp2", name: "notes", live: 1)],
            tmuxSessions: ["main"])
        let model = NewSessionModel(probe: probe, operationId: "0123456789abcdef0123456789abcdef",
                                    nowMillis: { 1_763_250_000_000 })
        let vc = NewSessionViewController(theme: .appDark, model: model, creator: FakeNewSessionCreator(), computerName: "Mac mini")
        HostRender.host(vc, size: CGSize(width: 393, height: 852), theme: .dark)
        vc.view.layoutIfNeeded()
        vc.tableView.layoutIfNeeded()
        return vc
    }

    private func spaceCell(_ vc: NewSessionViewController) -> UITableViewCell? {
        vc.tableView.visibleCells.first { $0.accessibilityIdentifier == "newSession.space" }
    }

    func testTheSpaceRowIsAMenuButtonCoveringTheRow() throws {
        let vc = panel()
        let cell = try XCTUnwrap(spaceCell(vc))
        let button = try XCTUnwrap(vc.spaceMenuButton)
        XCTAssertTrue(button.superview === cell, "over the whole row, not inside its content")
        XCTAssertTrue(button.showsMenuAsPrimaryAction)
        XCTAssertEqual(button.accessibilityIdentifier, "newSession.space.menu")
        let frame = button.convert(button.bounds, to: cell)
        XCTAssertEqual(frame.width, cell.bounds.width, accuracy: 1)
        XCTAssertEqual(frame.height, cell.bounds.height, accuracy: 1)
        XCTAssertGreaterThanOrEqual(frame.height, 44)
        let menu = try XCTUnwrap(button.menu)
        let titles = menu.children.map(\.title)
        XCTAssertEqual(Array(titles.prefix(2)), ["proj", "notes"])
        XCTAssertEqual(titles.last, "None")
        XCTAssertEqual(menu.children.compactMap { ($0 as? UIAction)?.state }.filter { $0 == .on }.count, 1)
        XCTAssertEqual(button.accessibilityLabel, "Space")
        XCTAssertEqual(button.accessibilityValue, vc.model.herdrChoiceTitle)
    }

    func testSelectingTheRowAddsNoStrayButtonToThePage() throws {
        let vc = panel()
        let cell = try XCTUnwrap(spaceCell(vc))
        let path = try XCTUnwrap(vc.tableView.indexPath(for: cell))
        let before = vc.view.subviews.count
        vc.tableView(vc.tableView, didSelectRowAt: path)
        XCTAssertEqual(vc.view.subviews.count, before)
        XCTAssertFalse(vc.view.subviews.contains { $0 is UIButton && $0.bounds.width <= 1 })
    }

    func testChoosingASpaceUpdatesTheRowAndTheMenu() throws {
        let vc = panel()
        vc.chooseHerdrSpace(.existing(HerdrSpace(id: "sp2", name: "notes", live: 1)))
        vc.tableView.layoutIfNeeded()
        let button = try XCTUnwrap(vc.spaceMenuButton)
        XCTAssertEqual(button.accessibilityValue, "notes")
        let on = button.menu?.children.compactMap { $0 as? UIAction }.first { $0.state == .on }
        XCTAssertEqual(on?.title, "notes")
        XCTAssertTrue(button.isDescendant(of: try XCTUnwrap(spaceCell(vc))))
    }

    /// Found while verifying A5: the "None" action assigned `.none` to an optional `HerdrSpaceChoice`, which is
    /// `Optional.none`, so the choice fell back to the default space and "None" could never be picked.
    func testNoneCanBeChosen() throws {
        let vc = panel()
        XCTAssertNotEqual(vc.model.herdrChoiceTitle, "None")
        vc.chooseHerdrSpace(HerdrSpaceChoice.none)
        XCTAssertEqual(vc.model.resolvedHerdrChoice.kind, .none)
        XCTAssertEqual(vc.model.herdrChoiceTitle, "None")
        vc.tableView.layoutIfNeeded()
        let on = try XCTUnwrap(vc.spaceMenuButton).menu?.children.compactMap { $0 as? UIAction }.first { $0.state == .on }
        XCTAssertEqual(on?.title, "None")
    }
}
#endif
