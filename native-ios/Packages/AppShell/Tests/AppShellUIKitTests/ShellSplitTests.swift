#if canImport(UIKit)
import AppShell
import HostRender
import ShinDesign
import UIKit
import XCTest

@MainActor
final class ShellSplitTests: XCTestCase {
    func testPadRootIsSidebarAndContentSplit() throws {
        let root = ShellFixtures.root(.splitView)
        HostRender.host(root, size: HostRender.Device.iPad.size)
        let split = try XCTUnwrap(root.splitController)
        XCTAssertEqual(split.style, .doubleColumn)
        XCTAssertTrue(split.viewController(for: .primary) === root.listNavigationController)
        XCTAssertTrue(root.listNavigationController.viewControllers.first === root.listController)
        XCTAssertNil(split.viewController(for: .compact))
        XCTAssertTrue(split.viewController(for: .secondary) === root.contentNavigationController)
        XCTAssertTrue(root.contentNavigationController.viewControllers.first === root.contentRoot)
        XCTAssertEqual(split.preferredSplitBehavior, .tile)
    }

    /// D4 (R2a): no "Open a session from the list." page; the detail column is the canvas or the app's dashboard.
    func testDetailPaneHasNoEmptyStateMessage() throws {
        let root = ShellFixtures.root(.splitView)
        HostRender.host(root, size: HostRender.Device.iPad.size)
        XCTAssertNil(HostRender.geometry(of: root.view)["shell.empty-content"])
        XCTAssertEqual(root.contentRoot.view.backgroundColor, root.theme.canvas.uiColor)
    }

    func testClosingTheSessionReturnsTheDetailToTheEmptyState() throws {
        let root = ShellFixtures.root(.splitView)
        HostRender.host(root, size: HostRender.Device.iPad.size)
        let page = UIViewController()
        root.showPage(page, drawsOwnTopBar: true, animated: false)
        XCTAssertTrue(root.contentNavigationController.viewControllers.last === page)
        root.closePage(page, animated: false)
        XCTAssertEqual(root.contentNavigationController.viewControllers.count, 1)
        XCTAssertTrue(root.contentNavigationController.viewControllers.first === root.contentRoot)
    }

    func testClosingABackgroundSessionKeepsTheOneOnScreen() {
        let root = ShellFixtures.root(.splitView)
        HostRender.host(root, size: HostRender.Device.iPad.size)
        let first = UIViewController()
        let second = UIViewController()
        root.showPage(first, drawsOwnTopBar: true, animated: false)
        root.showPage(second, drawsOwnTopBar: true, animated: false)
        root.closePage(first, animated: false)
        XCTAssertTrue(root.contentNavigationController.viewControllers.first === second)
    }

    func testPhoneClosingShowsNoEmptyDetail() {
        let root = ShellFixtures.root(.navigationStack)
        HostRender.host(root, size: HostRender.Device.iPhone.size)
        root.showPage(UIViewController(), drawsOwnTopBar: true, animated: false)
        root.showEmptyContent(animated: false)
        XCTAssertNil(root.splitController)
        XCTAssertEqual(root.listNavigationController.viewControllers.count, 2)
    }

    func testPhoneRootHasNoSplitView() {
        let root = ShellFixtures.root(.navigationStack)
        HostRender.host(root, size: HostRender.Device.iPhone.size)
        XCTAssertNil(root.splitController)
        XCTAssertTrue(root.children.first === root.listNavigationController)
    }

    func testCollapseShowsListUntilASessionIsOpen() throws {
        let root = ShellFixtures.root(.splitView)
        HostRender.host(root, size: HostRender.Device.iPad.size)
        let split = try XCTUnwrap(root.splitController)
        let delegate = try XCTUnwrap(split.delegate)
        XCTAssertEqual(delegate.splitViewController?(split, topColumnForCollapsingToProposedTopColumn: .secondary), .primary)
        root.showTerminal(UIViewController(), title: "api", animated: false)
        XCTAssertEqual(delegate.splitViewController?(split, topColumnForCollapsingToProposedTopColumn: .primary), .secondary)
    }

    func testEntryOpensInContentColumnOnPad() throws {
        let root = ShellFixtures.root(.splitView)
        HostRender.host(root, size: HostRender.Device.iPad.size)
        root.showEntry(id: ShellFixtures.entryID, animated: false)
        XCTAssertEqual(root.contentNavigationController.viewControllers.map(\.title), ["Connect"])
        XCTAssertEqual(root.restorationState, ShellRestorationState(selectedEntry: ShellFixtures.entryID, showsContent: true))
    }

    func testBookPostureSnapsSidebarToFold() throws {
        let root = ShellFixtures.root(.splitView)
        HostRender.host(root, size: CGSize(width: 951, height: 669))
        root.updateFolds([ShellRect(x: 455.5, y: 0, width: 40, height: 669)])
        let split = try XCTUnwrap(root.splitController)
        XCTAssertEqual(split.preferredPrimaryColumnWidth, 455.5)
        XCTAssertEqual(split.maximumPrimaryColumnWidth, 455.5)
        root.updateFolds([])
        XCTAssertEqual(split.preferredPrimaryColumnWidth, UISplitViewController.automaticDimension)
    }

    /// #882 (PR 1A): in book posture at 951x669 with vertical fold 455.5...495.5 (gap 40pt), the primary sidebar ends
    /// at 455.5 and the secondary content navigation controller insets its leading safe area by 40pt so no secondary
    /// content intersects the hinge; clearing folds resets the inset back to 0.
    func testBookPostureInsetsContentSafeAreaClearOfVerticalFold() throws {
        let content = UIViewController()
        let root = ShellRootViewController(theme: .appDark, container: .splitView, list: UIViewController(), placeholder: content)
        let size = CGSize(width: 951, height: 669)
        HostRender.host(root, size: size)

        let fold = ShellRect(x: 455.5, y: 0, width: 40, height: 669)
        root.updateFolds([fold])
        HostRender.host(root, size: size)

        let split = try XCTUnwrap(root.splitController)
        XCTAssertEqual(split.preferredPrimaryColumnWidth, 455.5, accuracy: 0.5)
        XCTAssertEqual(split.maximumPrimaryColumnWidth, 455.5, accuracy: 0.5)
        XCTAssertEqual(root.listNavigationController.view.frame.width, 455.5, accuracy: 0.5)
        XCTAssertEqual(root.contentNavigationController.additionalSafeAreaInsets.left, 40, accuracy: 0.5)
        XCTAssertTrue(root.contentNavigationController.isNavigationBarHidden,
                      "empty secondary navigation bar stays hidden over placeholder/dashboard beside sidebar")

        // Verify a terminal page shown in the secondary column keeps its header controls clear of 455.5..<495.5.
        let page = root.showTerminal(UIViewController(), title: "api", animated: false)
        HostRender.host(root, size: size)
        let bar = try XCTUnwrap(page.topBar)
        let foldRect = CGRect(x: fold.x, y: fold.y, width: fold.width, height: fold.height)
        for control in [bar.backButton, bar.titleLabel] as [UIView] where !control.isHidden {
            let frame = control.convert(control.bounds, to: root.view)
            XCTAssertFalse(frame.intersects(foldRect), "\(control) must clear vertical fold 455.5..<495.5, got \(frame)")
        }

        // Pushed pages without their own top bar still show the system bar; closing returns to hidden dashboard bar.
        let pushed = UIViewController()
        root.showPage(pushed, drawsOwnTopBar: false, animated: false)
        XCTAssertFalse(root.contentNavigationController.isNavigationBarHidden)
        root.closePage(pushed, animated: false)
        XCTAssertTrue(root.contentNavigationController.isNavigationBarHidden)

        // Clearing folds resets the hinge safe-area inset back to 0.
        root.updateFolds([])
        XCTAssertEqual(root.contentNavigationController.additionalSafeAreaInsets.left, 0, accuracy: 0.5)
    }

    func testTerminalTopBarKeepsControlsOffAVerticalFold() throws {
        let root = ShellFixtures.root(.navigationStack)
        let size = CGSize(width: 951, height: 669)
        HostRender.host(root, size: size)
        let page = root.showTerminal(UIViewController(), title: "api", animated: false)
        let fold = ShellRect(x: 455.5, y: 0, width: 40, height: 669)
        root.updateFolds([fold])
        HostRender.host(root, size: size)
        let bar = try XCTUnwrap(page.topBar)
        let foldRect = CGRect(x: fold.x, y: fold.y, width: fold.width, height: fold.height)
        for control in [bar.backButton, bar.titleLabel] as [UIView] {
            let frame = control.convert(control.bounds, to: root.view)
            XCTAssertFalse(frame.intersects(foldRect), "\(control) on the fold: \(frame)")
        }
    }
    func testCollapsedSplitPopResetsSecondaryToContentRoot() {
        let root = ShellRootViewController(theme: .shinphonyDark, container: .splitView, list: UIViewController())
        HostRender.host(root, size: HostRender.Device.iPhone.size)
        let page = UIViewController()
        root.showPage(page, drawsOwnTopBar: true, animated: false)
        var departures = 0
        root.onReturnToList = { _ in departures += 1 }
        root.completeReturnToList(from: page, cancelled: false)
        XCTAssertEqual(root.contentNavigationController.viewControllers.count, 1)
        XCTAssertTrue(root.contentNavigationController.topViewController === root.contentRoot)
        XCTAssertEqual(departures, 1)
    }

    func testHiddenPrimaryDiffersFromExpandedVisibleSidebar() throws {
        let root = ShellFixtures.root(.splitView)
        HostRender.host(root, size: HostRender.Device.iPad.size)
        let split = try XCTUnwrap(root.splitController)
        XCTAssertTrue(ShellRootViewController.sidebarVisible(collapsed: false, displayMode: .oneBesideSecondary))
        XCTAssertFalse(ShellRootViewController.sidebarVisible(collapsed: false, displayMode: .secondaryOnly))
        XCTAssertFalse(ShellRootViewController.sidebarVisible(collapsed: true, displayMode: split.displayMode))
    }

}
#endif
