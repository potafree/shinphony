#if canImport(UIKit)
import AppShell
import HostRender
import ShinDesign
import UIKit
import XCTest

@MainActor
final class ShellUI3Tests: XCTestCase {
    /// D2 (R1b): the shell bar uses the system default appearance, so iOS 26+ draws Liquid Glass; only the title
    /// colours and the tint are set. No custom background effect, colour or image; scroll-edge/compact fall back to
    /// the system (transparent at the scroll edge).
    func testNavigationBarUsesSystemGlassAppearance() {
        for theme in [ShinTheme.appLight, .appDark] {
            let root = ShellFixtures.root(.navigationStack, theme: theme)
            HostRender.host(root, size: HostRender.Device.iPhone.size, theme: theme.isDark ? .dark : .light)
            let navigation = root.listNavigationController
            XCTAssertTrue(navigation.topViewController === root.listController)
            XCTAssertTrue(type(of: navigation.navigationBar) == UINavigationBar.self)
            XCTAssertFalse(navigation.isNavigationBarHidden)
            let appearance = navigation.navigationBar.standardAppearance
            let system = UINavigationBarAppearance()
            system.configureWithDefaultBackground()
            XCTAssertEqual(appearance.backgroundEffect, system.backgroundEffect, "no custom backgroundEffect")
            XCTAssertEqual(appearance.backgroundColor, system.backgroundColor, "no opaque frame fill")
            XCTAssertNil(appearance.backgroundImage)
            XCTAssertNil(navigation.navigationBar.scrollEdgeAppearance)
            XCTAssertNil(navigation.navigationBar.compactAppearance)
            XCTAssertEqual(appearance.titleTextAttributes[.foregroundColor] as? UIColor, theme.text.uiColor)
            XCTAssertEqual(appearance.largeTitleTextAttributes[.foregroundColor] as? UIColor, theme.text.uiColor)
            XCTAssertEqual(navigation.navigationBar.tintColor, theme.accent.uiColor)
            XCTAssertTrue(navigation.navigationBar.prefersLargeTitles)
            XCTAssertEqual(root.listController.navigationItem.title, "Shinphony")
        }
    }

    /// Large titles are opt-in: a page that leaves `.automatic` shows the inline title; `.always` keeps it.
    func testLargeTitlesAreOptInPerPage() {
        let root = ShellFixtures.root(.navigationStack, theme: .appLight)
        HostRender.host(root, size: HostRender.Device.iPhone.size, theme: .light)
        XCTAssertEqual(root.listController.navigationItem.largeTitleDisplayMode, .never)
        let large = UIViewController()
        large.title = "Settings"
        large.navigationItem.largeTitleDisplayMode = .always
        root.showPage(large, drawsOwnTopBar: false, animated: false)
        XCTAssertEqual(large.navigationItem.largeTitleDisplayMode, .always)
        let plain = UIViewController()
        root.showPage(plain, drawsOwnTopBar: false, animated: false)
        XCTAssertEqual(plain.navigationItem.largeTitleDisplayMode, .never)
        let opted = UIViewController()
        opted.navigationItem.largeTitleDisplayMode = .always
        let list = ShellRootViewController(theme: .appDark, container: .navigationStack, list: opted)
        HostRender.host(list, size: HostRender.Device.iPhone.size)
        XCTAssertEqual(opted.navigationItem.largeTitleDisplayMode, .always)
    }

    /// Duo/side rail (R1b): shell bar items are `UIBarButtonItemGroup`s with an explicit visibility priority.
    func testShellBarItemsAreGroupsWithVisibilityPriority() throws {
        let a = UIBarButtonItem(systemItem: .add)
        let b = UIBarButtonItem(image: UIImage(systemName: "gearshape"))
        let group = ShellBarItems.group([a, b], priority: .high)
        XCTAssertEqual(group.barButtonItems, [a, b])
        XCTAssertEqual(ShellBarItems.priority(of: a), .high)
        XCTAssertEqual(ShellBarItems.priority(of: b), .high)
        #if compiler(>=6.4)
        if #available(iOS 27, *) {
            XCTAssertEqual(a.visibilityPriority, .high)
        }
        #endif
        let low = UIBarButtonItem(title: "More")
        _ = ShellBarItems.group([low], priority: .low)
        XCTAssertEqual(ShellBarItems.priority(of: low), .low)
        #if compiler(>=6.4)
        if #available(iOS 27, *) {
            XCTAssertEqual(low.visibilityPriority, .low)
        }
        #endif

        let root = ShellFixtures.root(.navigationStack, theme: .appDark)
        HostRender.host(root, size: HostRender.Device.iPhone.size)
        let groups = root.listController.navigationItem.trailingItemGroups
        XCTAssertEqual(groups.count, 1)
        let appearance = try XCTUnwrap(groups.first?.barButtonItems.first)
        XCTAssertEqual(appearance.accessibilityLabel, "Appearance")
        XCTAssertEqual(ShellBarItems.priority(of: appearance), .low)
        root.apply(theme: .appLight)
        XCTAssertEqual(root.listController.navigationItem.trailingItemGroups.count, 1)
    }

    func testTerminalPageTopBarIsTheShinDesignView() throws {
        let root = ShellFixtures.root(.navigationStack)
        HostRender.host(root, size: HostRender.Device.iPhone.size)
        let page = root.showTerminal(UIViewController(), title: "api — hc", animated: false)
        HostRender.host(root, size: HostRender.Device.iPhone.size)
        XCTAssertTrue(root.listNavigationController.topViewController === page)
        XCTAssertTrue(root.listNavigationController.isNavigationBarHidden)
        let bar = try XCTUnwrap(page.topBar)
        XCTAssertEqual(bar.accessibilityIdentifier, "terminal-page.top-bar")
        XCTAssertFalse(ShellFixtures.allViews(in: page.view).contains { $0 is UINavigationBar })
        XCTAssertEqual(bar.backgroundColor, ShinTheme.shinphonyDark.frame.uiColor) // R3 redesigns this header
        XCTAssertEqual(bar.titleLabel.text, "api — hc")
        XCTAssertFalse(bar.backButton.isHidden)
        XCTAssertGreaterThanOrEqual(bar.backButton.bounds.height, ShinHitSize.touch)
        root.listNavigationController.popViewController(animated: false)
        XCTAssertFalse(root.listNavigationController.isNavigationBarHidden)
    }

    /// NR-98d: New session ▸ Create dismisses its sheet and pushes the terminal page at once. UIKit defers that push,
    /// so the bar must follow the page the navigation controller is about to show, not `topViewController` at push
    /// time (the simulator showed the system back bar above the page's own top bar).
    func testTheSystemBarFollowsThePageAboutToShow() throws {
        let root = ShellFixtures.root(.navigationStack)
        HostRender.host(root, size: HostRender.Device.iPhone.size)
        let navigation = root.listNavigationController
        let page = UIViewController()
        root.showPage(page, drawsOwnTopBar: true, animated: false)
        navigation.setNavigationBarHidden(false, animated: false)
        let delegate = try XCTUnwrap(navigation.delegate, "the shell navigation decides its bar per shown page")
        delegate.navigationController?(navigation, willShow: page, animated: false)
        XCTAssertTrue(navigation.isNavigationBarHidden, "no system bar over a page with its own top bar")
        delegate.navigationController?(navigation, willShow: root.listController, animated: false)
        XCTAssertFalse(navigation.isNavigationBarHidden, "the list shows the system bar")
    }

    /// NR-98d (B2 crash): switching sessions pushed each page over the last, so going back to the previous session
    /// pushed a page already in the stack (UIKit aborts). The stack is the list plus the current page.
    func testSwitchingPagesKeepsTheListAndOnePageAndCanReturnToAnEarlierPage() {
        let root = ShellFixtures.root(.navigationStack)
        HostRender.host(root, size: HostRender.Device.iPhone.size)
        let navigation = root.listNavigationController
        let first = UIViewController(), second = UIViewController()
        root.showPage(first, drawsOwnTopBar: true, animated: false)
        root.showPage(second, drawsOwnTopBar: true, animated: false)
        XCTAssertEqual(navigation.viewControllers.count, 2)
        XCTAssertTrue(navigation.topViewController === second)
        root.showPage(first, drawsOwnTopBar: true, animated: false)
        XCTAssertEqual(navigation.viewControllers.count, 2)
        XCTAssertTrue(navigation.topViewController === first)
        XCTAssertTrue(navigation.isNavigationBarHidden)
        root.showPage(first, drawsOwnTopBar: true, animated: false)
        XCTAssertEqual(navigation.viewControllers.count, 2)
    }
}
#endif
