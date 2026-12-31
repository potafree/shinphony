import Foundation
#if canImport(UIKit)
import HostRender
import ShinDesign
import ShinModels
import ShinStore
import UIKit
import XCTest
@testable import SettingsUI

@MainActor
final class BackgroundKeepAliveUIKitTests: XCTestCase {
    private func makeModel(_ backend: InMemoryDefaultsBackend = InMemoryDefaultsBackend()) async
        -> BackgroundKeepAliveSettingsModel
    {
        let model = BackgroundKeepAliveSettingsModel(
            store: DefaultsBackgroundKeepAliveStore(store: DefaultsStore(backend: backend)))
        await model.load()
        return model
    }

    private func page(_ model: BackgroundKeepAliveSettingsModel, theme: ShinTheme = .shinphonyDark)
        -> BackgroundKeepAliveViewController
    {
        BackgroundKeepAliveViewController(theme: theme, model: model)
    }

    private func hostedNav(_ vc: UIViewController) -> UINavigationController {
        let nav = UINavigationController(rootViewController: UIViewController())
        nav.navigationBar.prefersLargeTitles = true
        nav.pushViewController(vc, animated: false)
        return nav
    }

    private func findViews(in root: UIView, identifier: String) -> [UIView] {
        var found: [UIView] = []
        if root.accessibilityIdentifier == identifier { found.append(root) }
        for subview in root.subviews { found += findViews(in: subview, identifier: identifier) }
        return found
    }

    private func cell(_ vc: BackgroundKeepAliveViewController, _ section: Int, _ row: Int) -> UITableViewCell {
        vc.tableView(vc.tableView, cellForRowAt: IndexPath(row: row, section: section))
    }

    func testPageListsEveryScopeAndStrategyWithTheCurrentCheckmark() async throws {
        let model = await makeModel()
        let vc = page(model)
        vc.loadViewIfNeeded()

        let scopeSection = BackgroundKeepAliveViewController.Section.scope.rawValue
        XCTAssertEqual(vc.tableView(vc.tableView, numberOfRowsInSection: scopeSection), BackgroundKeepAliveScope.allCases.count)
        for (row, scope) in BackgroundKeepAliveScope.allCases.enumerated() {
            let rowCell = cell(vc, scopeSection, row)
            XCTAssertEqual(rowCell.accessibilityIdentifier, "settings.keepalive.scope.\(scope.rawValue)")
            let config = rowCell.contentConfiguration as? UIListContentConfiguration
            XCTAssertEqual(config?.text, scope.label)
            XCTAssertEqual(config?.secondaryText, scope.detail)
            XCTAssertEqual(rowCell.accessoryType, scope == .mostRecent ? .checkmark : .none, scope.rawValue)
        }

        let outputSection = BackgroundKeepAliveViewController.Section.output.rawValue
        XCTAssertEqual(vc.tableView(vc.tableView, numberOfRowsInSection: outputSection), BackgroundTerminalStrategy.allCases.count)
        for (row, strategy) in BackgroundTerminalStrategy.allCases.enumerated() {
            let rowCell = cell(vc, outputSection, row)
            XCTAssertEqual(rowCell.accessibilityIdentifier, "settings.keepalive.strategy.\(strategy.rawValue)")
            let config = rowCell.contentConfiguration as? UIListContentConfiguration
            XCTAssertEqual(config?.text, strategy.label)
            XCTAssertEqual(config?.secondaryText, strategy.detail)
        }
    }

    func testTappingScopeAndStrategySelectsThem() async {
        let model = await makeModel()
        let vc = page(model)
        vc.loadViewIfNeeded()

        let scopeSection = BackgroundKeepAliveViewController.Section.scope.rawValue
        let allRow = try! XCTUnwrap(BackgroundKeepAliveScope.allCases.firstIndex(of: .all))
        vc.tableView(vc.tableView, didSelectRowAt: IndexPath(row: allRow, section: scopeSection))
        XCTAssertEqual(model.current.scope, .all)
        XCTAssertEqual(cell(vc, scopeSection, allRow).accessoryType, .checkmark)

        let outputSection = BackgroundKeepAliveViewController.Section.output.rawValue
        let pauseRow = try! XCTUnwrap(BackgroundTerminalStrategy.allCases.firstIndex(of: .pauseReading))
        vc.tableView(vc.tableView, didSelectRowAt: IndexPath(row: pauseRow, section: outputSection))
        XCTAssertEqual(model.current.strategy, .pauseReading)
    }

    func testTogglesChangeNotificationsAndReconnect() async {
        let model = await makeModel()
        let vc = page(model)
        vc.loadViewIfNeeded()

        XCTAssertFalse(model.current.notificationsEnabled)
        XCTAssertTrue(model.current.reconnectOnReturn)
        let optionsSection = BackgroundKeepAliveViewController.Section.options.rawValue

        let notificationCell = cell(vc, optionsSection, 0)
        let notificationSwitch = findViews(in: notificationCell, identifier: "settings.keepalive.notifications.switch")
            .first as? ShinSwitch
        notificationSwitch?.tapForTesting()
        XCTAssertTrue(model.current.notificationsEnabled)

        let reconnectCell = cell(vc, optionsSection, 1)
        let reconnectSwitch = findViews(in: reconnectCell, identifier: "settings.keepalive.reconnect.switch")
            .first as? ShinSwitch
        reconnectSwitch?.tapForTesting()
        XCTAssertFalse(model.current.reconnectOnReturn)
    }

    func testRootRowAppearsOnlyWhenWiredAndPushesThePage() async {
        let background = await makeModel()
        let appearance = AppearanceSettingsModel(
            store: DefaultsAppearanceStore(store: DefaultsStore(backend: InMemoryDefaultsBackend())))
        let plain = SettingsRootViewController(
            theme: .shinphonyDark, model: appearance, appVersion: "1", appBuild: "1")
        XCTAssertFalse(plain.mainRows.contains(.backgroundKeepAlive))

        let wired = SettingsRootViewController(
            theme: .shinphonyDark, model: appearance, appVersion: "1", appBuild: "1")
        wired.backgroundKeepAlive = background
        XCTAssertTrue(wired.mainRows.contains(.backgroundKeepAlive))

        let nav = UINavigationController(rootViewController: wired)
        HostRender.host(nav, size: HostRender.Device.iPhone.size, theme: .dark)
        let row = try! XCTUnwrap(wired.mainRows.firstIndex(of: .backgroundKeepAlive))
        wired.tableView(wired.tableView, didSelectRowAt: IndexPath(row: row, section: 0))
        XCTAssertTrue(nav.topViewController is BackgroundKeepAliveViewController)
        nav.topViewController?.loadViewIfNeeded()
        XCTAssertEqual(nav.topViewController?.title, "Background Keepalive")
    }

    func testRendersDarkLightAX3() async throws {
        var written = 0
        func render(_ name: String, _ theme: ShinTheme, _ host: HostRender.Theme, _ size: CGSize,
                    _ category: UIContentSizeCategory) throws {
            let model = BackgroundKeepAliveSettingsModel(
                store: DefaultsBackgroundKeepAliveStore(store: DefaultsStore(backend: InMemoryDefaultsBackend())))
            let vc = page(model, theme: theme)
            let nav = hostedNav(vc)
            _ = HostRender.host(nav, size: size, theme: host, contentSizeCategory: category)
            nav.beginAppearanceTransition(true, animated: false)
            nav.endAppearanceTransition()
            nav.view.layoutIfNeeded()
            XCTAssertFalse(vc.view.hasAmbiguousLayout, name)
            let png = try HostRender.png(of: nav, size: size, theme: host, contentSizeCategory: category)
            XCTAssertGreaterThan(png.count, 1000, name)
            if let directory = HostRender.outputDirectory {
                try HostRender.write(png, name: name, to: directory)
                written += 1
            }
        }

        try render("w1-keepalive-background-dark", .appDark, .dark, HostRender.Device.iPhone.size, .large)
        try render("w1-keepalive-background-light", .appLight, .light, HostRender.Device.iPhone.size, .large)
        try render("w1-keepalive-background-ax3-dark", .appDark, .dark,
                   CGSize(width: 320, height: 1600), .accessibilityExtraLarge)
        if HostRender.outputDirectory != nil { XCTAssertEqual(written, 3) }
    }
}
#endif
