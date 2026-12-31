#if canImport(UIKit)
import AppShell
import HostRender
import ShinDesign
import UIKit
import XCTest

@MainActor
final class ShellInjectedListTests: XCTestCase {
    func testAnInjectedListIsTheListPage() {
        let list = UIViewController()
        list.title = "Home"
        let root = ShellRootViewController(theme: .shinphonyDark, container: .navigationStack, list: list)
        HostRender.host(root, size: HostRender.Device.iPhone.size)
        XCTAssertTrue(root.list === list)
        XCTAssertTrue(root.listNavigationController.topViewController === list)
        XCTAssertFalse(root.listNavigationController.isNavigationBarHidden)
        XCTAssertNil(root.listController)
    }

    func testAPageWithItsOwnTopBarHidesTheNavigationBarOnPushAndRestoresItOnPop() {
        let root = ShellRootViewController(theme: .shinphonyDark, container: .navigationStack, list: UIViewController())
        HostRender.host(root, size: HostRender.Device.iPhone.size)
        let page = UIViewController()
        root.showPage(page, drawsOwnTopBar: true, animated: false)
        HostRender.host(root, size: HostRender.Device.iPhone.size)
        XCTAssertTrue(root.listNavigationController.topViewController === page)
        XCTAssertTrue(root.listNavigationController.isNavigationBarHidden)
        root.listNavigationController.popViewController(animated: false)
        XCTAssertFalse(root.listNavigationController.isNavigationBarHidden)
        let plain = UIViewController()
        root.showPage(plain, drawsOwnTopBar: false, animated: false)
        XCTAssertFalse(root.listNavigationController.isNavigationBarHidden)
    }

    func testOnIPadAPageGoesToTheContentColumn() {
        let list = UIViewController()
        let root = ShellRootViewController(theme: .shinphonyDark, container: .splitView, list: list)
        HostRender.host(root, size: HostRender.Device.iPad.size)
        let page = UIViewController()
        root.showPage(page, drawsOwnTopBar: true, animated: false)
        XCTAssertTrue(root.contentNavigationController.topViewController === page)
        XCTAssertTrue(root.contentNavigationController.isNavigationBarHidden)
        XCTAssertTrue(root.listNavigationController.topViewController === list)
    }
    func testCancelledPopHasNoDeparturesOrCaptures() {
        let root = ShellRootViewController(theme: .shinphonyDark, container: .navigationStack, list: UIViewController())
        let page = UIViewController()
        root.showPage(page, drawsOwnTopBar: true, animated: false)
        var departures: [UIViewController] = []
        root.onReturnToList = { departures.append($0) }
        root.completeReturnToList(from: page, cancelled: true)
        XCTAssertTrue(departures.isEmpty)
        XCTAssertTrue(root.contentNavigationController.topViewController === page)
    }

    func testCommittedPopUsesStartingPageOnce() {
        let root = ShellRootViewController(theme: .shinphonyDark, container: .navigationStack, list: UIViewController())
        let page = UIViewController()
        root.showPage(page, drawsOwnTopBar: true, animated: false)
        var departures: [UIViewController] = []
        root.onReturnToList = { departures.append($0) }
        root.listNavigationController.popToRootViewController(animated: false)
        root.completeReturnToList(from: page, cancelled: false)
        XCTAssertEqual(departures.map(ObjectIdentifier.init), [ObjectIdentifier(page)])
        XCTAssertTrue(root.listNavigationController.topViewController === root.list)
    }

    func testContentPopDisabledOnTerminalAndRestoredOnSettings() throws {
        guard #available(iOS 26.0, *) else { throw XCTSkip("Content pop requires iOS 26") }
        let root = ShellRootViewController(theme: .shinphonyDark, container: .navigationStack, list: UIViewController())
        HostRender.host(root, size: HostRender.Device.iPhone.size)
        let page = UIViewController()
        root.showPage(page, drawsOwnTopBar: true, animated: false)
        let nav = root.contentNavigationController
        let recognizer = try XCTUnwrap(nav.interactiveContentPopGestureRecognizer)
        XCTAssertFalse(recognizer.isEnabled)
        nav.pushViewController(UIViewController(), animated: false)
        XCTAssertTrue(recognizer.isEnabled)
    }
    func testOuterAncestorContentPopIsRestoredAfterTerminalDeparture() throws {
        guard #available(iOS 26.0, *) else { throw XCTSkip("Content pop requires iOS 26") }
        let root = ShellRootViewController(theme: .shinphonyDark, container: .navigationStack, list: UIViewController())
        let outer = UINavigationController(rootViewController: UIViewController())
        outer.pushViewController(root, animated: false)
        HostRender.host(outer, size: HostRender.Device.iPhone.size)
        let pop = try XCTUnwrap(outer.interactiveContentPopGestureRecognizer)
        let original = pop.isEnabled
        let page = UIViewController()
        root.showPage(page, drawsOwnTopBar: true, animated: false)
        XCTAssertFalse(pop.isEnabled)
        root.listNavigationController.popToRootViewController(animated: false)
        XCTAssertEqual(pop.isEnabled, original)
    }
    func testTerminalEdgePopRequiresPredecessorAndHonorsPageVeto() throws {
        let root = ShellRootViewController(theme: .shinphonyDark, container: .navigationStack, list: UIViewController())
        HostRender.host(root, size: HostRender.Device.iPhone.size)
        let nav = root.listNavigationController
        let recognizer = try XCTUnwrap(nav.interactivePopGestureRecognizer)
        XCTAssertFalse(nav.gestureRecognizerShouldBegin(recognizer))
        let page = UIViewController()
        root.showPage(page, drawsOwnTopBar: true, animated: false)
        XCTAssertTrue(nav.gestureRecognizerShouldBegin(recognizer))
        nav.allowsInteractivePop = { $0 !== page }
        XCTAssertFalse(nav.gestureRecognizerShouldBegin(recognizer))
        nav.popToRootViewController(animated: false)
        XCTAssertFalse(nav.gestureRecognizerShouldBegin(recognizer))
    }
}
#endif
