#if canImport(UIKit)
import AppShell
import HostRender
import ShinDesign
import UIKit
import XCTest

@MainActor
final class ShellThemeTests: XCTestCase {
    func testThemeSwitchRecoloursWithoutRebuildingTheViewTree() throws {
        let root = ShellFixtures.root(.splitView, theme: .appDark)
        HostRender.host(root, size: HostRender.Device.iPad.size)
        let page = root.showTerminal(UIViewController(), title: "api", animated: false)
        HostRender.host(root, size: HostRender.Device.iPad.size)
        let before = ShellFixtures.allViews(in: root.view).map(ObjectIdentifier.init)
        root.apply(theme: .appLight)
        root.view.layoutIfNeeded()
        let after = ShellFixtures.allViews(in: root.view).map(ObjectIdentifier.init)
        XCTAssertEqual(Set(before), Set(after))
        XCTAssertEqual(root.theme, .appLight)
        XCTAssertEqual(root.overrideUserInterfaceStyle, .light)
        XCTAssertEqual(root.listController.tableView.backgroundColor, ShinTheme.appLight.frame.uiColor)
        XCTAssertEqual(page.topBar?.backgroundColor, ShinTheme.appLight.frame.uiColor)
        XCTAssertEqual(page.topBar?.titleLabel.textColor, ShinTheme.appLight.text.uiColor)
        XCTAssertEqual(root.listNavigationController.navigationBar.tintColor, ShinTheme.appLight.accent.uiColor)
        root.apply(theme: .appDark)
        XCTAssertEqual(root.overrideUserInterfaceStyle, .dark)
        XCTAssertEqual(root.listNavigationController.navigationBar.tintColor, ShinTheme.appDark.accent.uiColor)
    }

    func testThemeMenuOffersTheBuiltInThemes() throws {
        var chosen: [ShinThemeID] = []
        let root = ShellRootViewController(theme: .shinphonyDark, container: .navigationStack,
                                           entries: ShellFixtures.entries()) { chosen.append($0) }
        HostRender.host(root, size: HostRender.Device.iPhone.size)
        let menu = try XCTUnwrap(root.listController.navigationItem.trailingItemGroups.first?.barButtonItems.first?.menu)
        let actions = menu.children.compactMap { $0 as? UIAction }
        XCTAssertEqual(actions.map(\.title), ShinThemeID.builtIns.map(\.label))
        XCTAssertEqual(actions.first?.state, .on)
        root.choose(theme: .solarizedLight)
        XCTAssertEqual(chosen, [.solarizedLight])
        XCTAssertEqual(root.theme, .solarizedLight)
    }
}
#endif
