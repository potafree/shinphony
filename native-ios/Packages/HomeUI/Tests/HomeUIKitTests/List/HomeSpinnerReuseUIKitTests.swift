import Foundation
#if canImport(UIKit)
import HostRender
import Inventory
import ShinDesign
import ShinModels
import UIKit
import XCTest
@testable import HomeUI

/// Power P2 (BL-10) and the Home list layout: an activity indicator must not keep turning once its cell is
/// reused, has scrolled off screen, or the layout does not need re-measuring.
@MainActor
final class HomeSpinnerReuseUIKitTests: XCTestCase {
    private func connectingInput() -> HomeListInput {
        var machine = HomeTestSupport.treeMachine("s1", "Mac mini", groups: [], connected: false, stateLabel: "Not connected")
        machine.connect = .connecting(nil)
        var input = HomeTestSupport.input(tree: ConversationTree(machines: [machine]), expandedMachines: ["s1"])
        input.layout = .cards
        return input
    }

    private func phone(_ input: HomeListInput) -> HomeListViewController {
        let vc = HomeListViewController(theme: .appDark)
        vc.apply(input)
        _ = HostRender.host(vc, size: CGSize(width: 393, height: 852), theme: .dark)
        vc.collectionView.layoutIfNeeded()
        return vc
    }

    private func dashboard(_ input: HomeListInput) -> HomeListViewController {
        let vc = HomeListViewController(theme: .appDark, presentation: .dashboard)
        vc.title = "Home"
        vc.apply(input)
        _ = HostRender.host(vc, size: CGSize(width: 1046, height: 1000), theme: .dark)
        vc.collectionView.layoutIfNeeded()
        return vc
    }

    func testListSpinnerStopsOnPrepareForReuse() throws {
        let vc = phone(connectingInput())
        let path = try XCTUnwrap(vc.indexPath(ofItemId: "computer:s1"))
        let cell = try XCTUnwrap(vc.collectionView.cellForItem(at: path) as? HomeListCell)
        cell.layoutIfNeeded()
        XCTAssertTrue(cell.statusSpinner.isAnimating, "the connecting row turns its indicator")

        cell.prepareForReuse()
        XCTAssertFalse(cell.statusSpinner.isAnimating, "a reused row does not keep the connecting indicator running")
    }

    func testListSpinnerStopsWhenTheRowEndsDisplaying() throws {
        let vc = phone(connectingInput())
        let path = try XCTUnwrap(vc.indexPath(ofItemId: "computer:s1"))
        let cell = try XCTUnwrap(vc.collectionView.cellForItem(at: path) as? HomeListCell)
        cell.layoutIfNeeded()
        XCTAssertTrue(cell.statusSpinner.isAnimating)

        let delegate: UICollectionViewDelegate = vc
        delegate.collectionView?(vc.collectionView, didEndDisplaying: cell, forItemAt: path)
        XCTAssertFalse(cell.statusSpinner.isAnimating, "a row that scrolled off screen stops its indicator")
    }

    func testCardSpinnerStopsOnPrepareForReuse() throws {
        let vc = dashboard(connectingInput())
        let path = try XCTUnwrap(vc.indexPath(ofItemId: "connect:s1"))
        let cell = try XCTUnwrap(vc.collectionView.cellForItem(at: path) as? HomeSessionCardCell)
        XCTAssertTrue(cell.spinner.isAnimating, "the connecting card turns its indicator")

        cell.prepareForReuse()
        XCTAssertFalse(cell.spinner.isAnimating, "a reused card does not keep the connecting indicator running")
    }

    func testCardSpinnerStopsWhenTheCardEndsDisplaying() throws {
        let vc = dashboard(connectingInput())
        let path = try XCTUnwrap(vc.indexPath(ofItemId: "connect:s1"))
        let cell = try XCTUnwrap(vc.collectionView.cellForItem(at: path) as? HomeSessionCardCell)
        XCTAssertTrue(cell.spinner.isAnimating)

        let delegate: UICollectionViewDelegate = vc
        delegate.collectionView?(vc.collectionView, didEndDisplaying: cell, forItemAt: path)
        XCTAssertFalse(cell.spinner.isAnimating, "a card that scrolled off screen stops its indicator")
    }

    /// PW-7: the 30 s poll applies the same snapshot every tick; `apply` re-measured the whole grid each time.
    func testApplyingIdenticalSnapshotTwiceInvalidatesLayoutOnce() {
        let vc = HomeListViewController(theme: .shinphonyDark)
        _ = HostRender.host(vc, size: CGSize(width: 393, height: 852), theme: .dark)
        vc.collectionView.layoutIfNeeded()
        let input = HomeTestSupport.input(entries: [HomeTestSupport.entry("a"), HomeTestSupport.entry("b")])

        let before = vc.layoutInvalidationCount
        vc.apply(input)
        let afterFirst = vc.layoutInvalidationCount
        XCTAssertEqual(afterFirst, before + 1, "a new snapshot invalidates the layout once")

        vc.apply(input)
        XCTAssertEqual(vc.layoutInvalidationCount, afterFirst, "an identical snapshot does not invalidate the layout again")
    }
}
#endif
