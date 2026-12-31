#if canImport(UIKit)
import AppShell
import HostRender
import ShinDesign
import UIKit
import XCTest

/// R2a (#670, D4): the iPad detail column is the Home dashboard, never an empty "Open a session" page.
@MainActor
final class ShellDashboardTests: XCTestCase {
    final class Dashboard: UIViewController, ShellThemeable {
        private(set) var themes: [ShinTheme] = []
        func apply(theme: ShinTheme) { themes.append(theme) }
    }

    private func root(_ dashboard: Dashboard, container: ShellContainer = .splitView) -> ShellRootViewController {
        let root = ShellRootViewController(theme: .appDark, container: container, list: UIViewController(), placeholder: dashboard)
        HostRender.host(root, size: HostRender.Device.iPad.size)
        return root
    }

    func testInjectedDashboardIsTheDetailRootWithNoEmptyPage() {
        let dashboard = Dashboard()
        let root = root(dashboard)
        XCTAssertTrue(root.contentRoot === dashboard)
        XCTAssertTrue(root.contentNavigationController.viewControllers.first === dashboard)
        XCTAssertNil(HostRender.geometry(of: root.view)["shell.empty-content"])
    }

    func testClosingTheSessionReturnsToTheDashboard() {
        let dashboard = Dashboard()
        let root = root(dashboard)
        let page = UIViewController()
        root.showPage(page, drawsOwnTopBar: true, animated: false)
        XCTAssertTrue(root.contentNavigationController.viewControllers.first === page)
        root.closePage(page, animated: false)
        XCTAssertEqual(root.contentNavigationController.viewControllers.count, 1)
        XCTAssertTrue(root.contentNavigationController.viewControllers.first === dashboard)
        root.showPage(UIViewController(), drawsOwnTopBar: false, animated: false)
        root.showEmptyContent(animated: false)
        XCTAssertTrue(root.contentNavigationController.viewControllers.first === dashboard)
    }

    func testTerminalReplacesTheDashboardAndThemesReachIt() {
        let dashboard = Dashboard()
        let root = root(dashboard)
        let page = root.showTerminal(UIViewController(), title: "api", animated: false)
        XCTAssertEqual(root.contentNavigationController.viewControllers.count, 1)
        XCTAssertTrue(root.contentNavigationController.viewControllers.first === page)
        root.showEmptyContent(animated: false)
        root.apply(theme: .appLight)
        XCTAssertEqual(dashboard.themes.last, .appLight)
    }

    func testPhoneIgnoresThePlaceholder() {
        let dashboard = Dashboard()
        let list = UIViewController()
        let root = ShellRootViewController(theme: .appDark, container: .navigationStack, list: list, placeholder: dashboard)
        HostRender.host(root, size: HostRender.Device.iPhone.size)
        XCTAssertTrue(root.listNavigationController.viewControllers.first === list)
        XCTAssertFalse(root.listNavigationController.viewControllers.contains(dashboard))
    }
}
#endif
