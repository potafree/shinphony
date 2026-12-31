import Foundation
#if canImport(UIKit)
import HostRender
import ShinDesign
import ShinStore
import UIKit
import XCTest
@testable import SettingsUI

@MainActor
final class NotificationPreviewUIKitTests: XCTestCase {
    private func makePreviewModel(_ backend: InMemoryKeychainBackend = InMemoryKeychainBackend()) async
        -> NotificationPreviewSettingsModel
    {
        let model = NotificationPreviewSettingsModel(
            store: KeychainNotificationPreviewStore(store: KeychainStore(backend: backend)))
        await model.load()
        return model
    }

    private func makeNotificationsModel() -> NotificationSettingsModel {
        NotificationSettingsModel(
            hosts: [], freeTier: true, hasPro: false, requiresInvitation: false,
            configured: false, hasCredentials: false, actions: NotificationSettingsActions())
    }

    private func hostedNav(_ vc: UIViewController) -> UINavigationController {
        let nav = UINavigationController(rootViewController: UIViewController())
        nav.navigationBar.prefersLargeTitles = true
        nav.pushViewController(vc, animated: false)
        return nav
    }

    private func previewCell(_ vc: NotificationsViewController) -> (UITableViewCell, IndexPath)? {
        for section in 0 ..< vc.numberOfSections(in: vc.tableView) {
            for row in 0 ..< vc.tableView(vc.tableView, numberOfRowsInSection: section) {
                let indexPath = IndexPath(row: row, section: section)
                let candidate = vc.tableView(vc.tableView, cellForRowAt: indexPath)
                if candidate.accessibilityIdentifier == "notifications.preview" { return (candidate, indexPath) }
            }
        }
        return nil
    }

    private func listConfig(_ cell: UITableViewCell) -> UIListContentConfiguration? {
        cell.contentConfiguration as? UIListContentConfiguration
    }

    func testPreviewRowShowsTheSelectedLevel() async throws {
        let preview = await makePreviewModel()
        _ = preview.select(.none)
        let vc = NotificationsViewController(theme: .shinphonyDark, model: makeNotificationsModel(), previewModel: preview)
        vc.loadViewIfNeeded()

        let (cell, _) = try XCTUnwrap(previewCell(vc))
        XCTAssertEqual(listConfig(cell)?.text, "Notification preview")
        XCTAssertEqual(listConfig(cell)?.secondaryText, "None")
        XCTAssertEqual(cell.accessibilityLabel, "Notification preview, None")
    }

    func testPreviewRowFallsBackToFullWithoutAModel() async throws {
        let vc = NotificationsViewController(theme: .shinphonyDark, model: makeNotificationsModel())
        vc.loadViewIfNeeded()
        let (cell, _) = try XCTUnwrap(previewCell(vc))
        XCTAssertEqual(listConfig(cell)?.secondaryText, "Full")
    }

    func testPreviewRowShowsDisclosureOnlyWhenTheModelIsWired() async throws {
        let preview = await makePreviewModel()
        let wired = NotificationsViewController(theme: .shinphonyDark, model: makeNotificationsModel(), previewModel: preview)
        wired.loadViewIfNeeded()
        let (wiredCell, _) = try XCTUnwrap(previewCell(wired))
        XCTAssertEqual(wiredCell.accessoryType, .disclosureIndicator, "wired preview row opens a picker")

        let plain = NotificationsViewController(theme: .shinphonyDark, model: makeNotificationsModel())
        plain.loadViewIfNeeded()
        let (plainCell, _) = try XCTUnwrap(previewCell(plain))
        XCTAssertEqual(plainCell.accessoryType, .none, "static preview row does not navigate")
    }

    func testTappingPreviewPushesThePickerAndSelectionMovesTheCheckmark() async throws {
        let preview = await makePreviewModel()
        let vc = NotificationsViewController(theme: .shinphonyDark, model: makeNotificationsModel(), previewModel: preview)
        let nav = hostedNav(vc)
        HostRender.host(nav, size: HostRender.Device.iPhone.size, theme: .dark)
        vc.loadViewIfNeeded()

        let (_, indexPath) = try XCTUnwrap(previewCell(vc))
        vc.tableView(vc.tableView, didSelectRowAt: indexPath)
        let picker = try XCTUnwrap(nav.topViewController as? NotificationPreviewPickerViewController)
        picker.loadViewIfNeeded()
        XCTAssertEqual(picker.tableView(picker.tableView, numberOfRowsInSection: 0), NotificationPreviewLevel.allCases.count)
        XCTAssertEqual(picker.tableView(picker.tableView, cellForRowAt: IndexPath(row: 0, section: 0)).accessoryType, .checkmark)

        picker.selectRow(at: 2)
        XCTAssertEqual(preview.current, .none)
        XCTAssertEqual(picker.tableView(picker.tableView, cellForRowAt: IndexPath(row: 2, section: 0)).accessoryType, .checkmark)
        XCTAssertEqual(picker.tableView(picker.tableView, cellForRowAt: IndexPath(row: 0, section: 0)).accessoryType, .none)
    }

    func testRendersDarkLight() async throws {
        var written = 0
        func render(_ name: String, _ theme: ShinTheme, _ host: HostRender.Theme) async throws {
            let preview = await makePreviewModel()
            _ = preview.select(.title)
            let vc = NotificationsViewController(theme: theme, model: makeNotificationsModel(), previewModel: preview)
            let nav = hostedNav(vc)
            _ = HostRender.host(nav, size: HostRender.Device.iPhone.size, theme: host)
            nav.beginAppearanceTransition(true, animated: false)
            nav.endAppearanceTransition()
            nav.view.layoutIfNeeded()
            XCTAssertFalse(vc.view.hasAmbiguousLayout, name)
            let png = try HostRender.png(of: nav, size: HostRender.Device.iPhone.size, theme: host, contentSizeCategory: .large)
            XCTAssertGreaterThan(png.count, 1000, name)
            if let directory = HostRender.outputDirectory {
                try HostRender.write(png, name: name, to: directory)
                written += 1
            }
        }

        try await render("w1-keepalive-notifications-preview-dark", .appDark, .dark)
        try await render("w1-keepalive-notifications-preview-light", .appLight, .light)
        if HostRender.outputDirectory != nil { XCTAssertEqual(written, 2) }
    }
}
#endif
