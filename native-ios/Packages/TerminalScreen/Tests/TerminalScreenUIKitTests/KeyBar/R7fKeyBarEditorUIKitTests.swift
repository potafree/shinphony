#if canImport(UIKit)
import Foundation
import HostRender
import ShinDesign
import ShinModels
import UIKit
import XCTest
@testable import TerminalScreen

/// R7f (#708).
/// 1. Duo: the Key Bar editor's bar lost its title and Done once the table was dragged. The cause is iOS 27's navigation
///    bar minimization (`UINavigationItem.navigationBarMinimization`, `.automatic` minimizes on scroll and drops the
///    horizontal bar items); Done is the editor's only save exit, so the editor opts out.
/// 2. iPad: reordering in the popover-sized editor changes the model and what is saved.
@MainActor
final class R7fKeyBarEditorUIKitTests: XCTestCase {
    final class Store: KeyBarPersisting, @unchecked Sendable {
        var snapshot = KeyBarSettingsSnapshot(
            activeRawNames: TerminalAccessoryAction.defaultActions.map(\.rawValue), customActions: [])
        func loadKeyBarSettings() async -> KeyBarSettingsSnapshot { snapshot }
        func saveKeyBarSettings(_ snapshot: KeyBarSettingsSnapshot) async { self.snapshot = snapshot }
    }

    private func editor(size: CGSize, store: Store) async -> (UINavigationController, KeyBarSettingsViewController) {
        let model = KeyBarSettingsModel()
        await model.load(from: store)
        let vc = KeyBarSettingsViewController(theme: .appLight, model: model)
        let nav = UINavigationController(rootViewController: vc)
        HostRender.host(nav, size: size, theme: .light)
        nav.view.layoutIfNeeded()
        return (nav, vc)
    }

    /// The Duo window of run 6 (466 x 678): after the table scrolls to its end and back, the bar still has Done, and the
    /// editor has opted out of bar minimization (iOS 27+), which is what removed Done on the simulator.
    func testKeyBarEditorKeepsDoneAfterDrag() async throws {
        let (nav, vc) = await editor(size: CGSize(width: 466, height: 678), store: Store())
        let table = vc.tableView
        table.layoutIfNeeded()
        let end = max(0, table.contentSize.height - table.bounds.height + table.adjustedContentInset.bottom)
        XCTAssertGreaterThan(end, 0, "the editor scrolls on this screen")
        table.setContentOffset(CGPoint(x: 0, y: end), animated: false)
        nav.view.layoutIfNeeded()
        table.setContentOffset(CGPoint(x: 0, y: -table.adjustedContentInset.top), animated: false)
        nav.view.layoutIfNeeded()

        let done = try XCTUnwrap(vc.navigationItem.rightBarButtonItems?.first { $0.title == "Done" }, "Done in the bar")
        XCTAssertEqual(done.style, .done)
        XCTAssertFalse(nav.isNavigationBarHidden)
        #if compiler(>=6.4)
        if #available(iOS 27.0, macCatalyst 27.0, *) {
            XCTAssertEqual(vc.navigationItem.navigationBarMinimization.minimizationBehavior, .never,
                           "the bar never minimizes: minimizing drops Done, the only save exit")
        }
        #endif
    }

    /// iPad run 6: the popover's table was 548 x 660. Moving Backspace below its neighbour changes the model and the saved
    /// order (the product side of B5; the simulator failure was the test's key bar reading, see STATE-R7f).
    func testIPadPopoverReorderChangesTheModelAndTheSavedOrder() async throws {
        let store = Store()
        let (_, vc) = await editor(size: CGSize(width: 548, height: 660), store: store)
        let before = vc.model.activeActions
        let index = try XCTUnwrap(before.firstIndex(of: .backspace))
        XCTAssertLessThan(index + 1, before.count)
        let neighbour = before[index + 1]
        let activeSection = KeyBarSettingsViewController.Section.active.rawValue
        XCTAssertTrue(vc.tableView(vc.tableView, canMoveRowAt: IndexPath(row: index, section: activeSection)))
        vc.tableView(vc.tableView, moveRowAt: IndexPath(row: index, section: activeSection), to: IndexPath(row: index + 1, section: activeSection))
        XCTAssertEqual(vc.model.activeActions[index], neighbour)
        XCTAssertEqual(vc.model.activeActions[index + 1], .backspace)
        XCTAssertNotEqual(vc.model.activeActions, before)
        await vc.model.save()
        XCTAssertEqual(store.snapshot.activeRawNames, vc.model.activeActions.map(\.rawValue), "saved order")
    }
}
#endif
