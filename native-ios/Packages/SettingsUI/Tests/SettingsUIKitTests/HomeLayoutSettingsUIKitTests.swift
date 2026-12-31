import Foundation
#if canImport(UIKit)
import HostRender
import ShinDesign
import ShinModels
import ShinStore
import UIKit
import XCTest
@testable import SettingsUI

/// R2a (#670): the General section's Home layout row and its Cards / List page.
@MainActor
final class HomeLayoutSettingsUIKitTests: XCTestCase {
    func testHomeLayoutRowFollowsAppearanceAndOpensItsPage() async throws {
        let appearance = AppearanceSettingsModel(store: DefaultsAppearanceStore(store: DefaultsStore(backend: InMemoryDefaultsBackend())))
        let backend = InMemoryDefaultsBackend()
        var changes: [HomeLayout] = []
        let layout = HomeLayoutSettingsModel(store: DefaultsHomeLayoutStore(store: DefaultsStore(backend: backend))) { changes.append($0) }
        await layout.load()
        let vc = SettingsRootViewController(theme: .appLight, model: appearance, appVersion: "1", appBuild: "1")
        vc.homeLayout = layout
        let navigation = UINavigationController(rootViewController: vc)
        HostRender.host(navigation, size: HostRender.Device.iPhone.size, theme: .light)
        XCTAssertEqual(Array(vc.mainRows.prefix(2)), [.appearance, .homeLayout])
        let cell = vc.tableView(vc.tableView, cellForRowAt: IndexPath(row: 1, section: 0))
        XCTAssertEqual(cell.textLabel?.text, "Home layout")
        XCTAssertEqual(cell.detailTextLabel?.text, "Cards")
        vc.tableView(vc.tableView, didSelectRowAt: IndexPath(row: 1, section: 0))
        let page = try XCTUnwrap(navigation.topViewController as? HomeLayoutViewController)
        page.loadViewIfNeeded()
        XCTAssertEqual(page.title, "Home layout")
        XCTAssertEqual(page.tableView.numberOfRows(inSection: 0), 2)
        XCTAssertEqual(page.tableView(page.tableView, cellForRowAt: IndexPath(row: 0, section: 0)).accessoryType, .checkmark)
        page.selectRow(at: 1)
        await layout.flush()
        XCTAssertEqual(changes, [.list])
        XCTAssertEqual(page.tableView(page.tableView, cellForRowAt: IndexPath(row: 1, section: 0)).accessoryType, .checkmark)
        vc.homeLayout = nil
        XCTAssertFalse(vc.mainRows.contains(.homeLayout))
    }
}
#endif
