import Foundation
#if canImport(UIKit)
import HostRender
import Inventory
import ShinDesign
import ShinModels
import UIKit
import XCTest
@testable import HomeUI

/// Wave F3a (#753, A7②): Home keeps a slot above its list for the Next Step pill (D5), so the pill no longer
/// needs the empty-Home page that is removed when the first computer is saved.
@MainActor
final class F3HomeTopAccessoryUIKitTests: XCTestCase {
    private func home() -> HomeListViewController {
        let vc = HomeListViewController(theme: .appDark)
        vc.apply(HomeTestSupport.input(tree: ConversationTree(machines: [
            HomeTestSupport.treeMachine("s1", "Mac mini", groups: [], connected: true, stateLabel: "Connected"),
        ])))
        _ = HostRender.host(vc, size: CGSize(width: 393, height: 852), theme: .dark)
        vc.collectionView.layoutIfNeeded()
        return vc
    }

    func testTopAccessorySitsAboveTheFirstRowAndScrollsWithTheList() throws {
        let vc = home()
        let banner = UIView()
        banner.accessibilityIdentifier = "test.banner"
        var askedWidths: [CGFloat] = []
        vc.setTopAccessory(banner) { width in
            askedWidths.append(width)
            return 60
        }
        vc.view.setNeedsLayout()
        vc.view.layoutIfNeeded()
        XCTAssertTrue(banner.superview === vc.collectionView, "inside the scroll view, so it scrolls away with the list")
        XCTAssertEqual(askedWidths.last, 393)
        XCTAssertEqual(banner.frame.height, 60)
        XCTAssertEqual(banner.frame.maxY, 0, accuracy: 0.5)
        XCTAssertEqual(banner.frame.width, 393, accuracy: 0.5)
        XCTAssertEqual(vc.collectionView.contentInset.top, 60)
        let first = try XCTUnwrap(vc.collectionView.cellForItem(at: IndexPath(item: 0, section: 0)))
        XCTAssertGreaterThanOrEqual(first.frame.minY, 0)

        vc.setTopAccessory(nil, height: nil)
        vc.view.setNeedsLayout()
        vc.view.layoutIfNeeded()
        XCTAssertNil(banner.superview)
        XCTAssertEqual(vc.collectionView.contentInset.top, 0)
    }

    func testAZeroHeightAccessoryTakesNoRoom() {
        let vc = home()
        let banner = UIView()
        vc.setTopAccessory(banner) { _ in 0 }
        vc.view.setNeedsLayout()
        vc.view.layoutIfNeeded()
        XCTAssertEqual(vc.collectionView.contentInset.top, 0)
        XCTAssertTrue(banner.isHidden)
    }
}
#endif
