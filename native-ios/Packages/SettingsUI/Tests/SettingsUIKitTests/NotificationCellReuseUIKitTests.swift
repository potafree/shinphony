import Foundation
#if canImport(UIKit)
import HostRender
import ShinDesign
import UIKit
import XCTest
@testable import SettingsUI

/// Issue #856 (latent UIKit): `configureCell` shares one reuse identifier between custom-subview cells and
/// `UIListContentConfiguration` cells. Removing subviews without first clearing `contentConfiguration` rips UIKit's
/// `UIListContentView` out of a recycled cell, so a reload (or a status change) leaves rows blank.
@MainActor
final class NotificationCellReuseUIKitTests: XCTestCase {
    final class Recorder: @unchecked Sendable {
        var permissionGranted = true
        var permissionDeniedNowValue = false
        var registrations = 0
        var buy = 0
    }

    private func makeModel(recorder: Recorder) -> NotificationSettingsModel {
        let actions = NotificationSettingsActions(
            requestPermission: { recorder.permissionGranted },
            permissionDeniedNow: { recorder.permissionDeniedNowValue },
            registerDevice: { _ in recorder.registrations += 1 },
            onBuy: { recorder.buy += 1 })
        return NotificationSettingsModel(
            hosts: [
                NotificationHostInput(id: "ready-host", name: "Ready host"),
                NotificationHostInput(id: "running-host", name: "Running host"),
                NotificationHostInput(id: "failed-host", name: "Failed host"),
            ],
            freeTier: false, hasPro: true,
            requiresInvitation: false, configured: true,
            hasCredentials: true,
            initialStatuses: [
                "ready-host": .ready,
                "running-host": .running(detail: "Downloading on host"),
                "failed-host": .failed(detail: notificationInstallErrorMessage(code: "codex_config_changed")),
            ],
            actions: actions)
    }

    private func hostedNav(_ vc: UIViewController) -> UINavigationController {
        let nav = UINavigationController(rootViewController: UIViewController())
        nav.navigationBar.prefersLargeTitles = true
        nav.pushViewController(vc, animated: false)
        return nav
    }

    private func allCells(in root: UIView) -> [UITableViewCell] {
        var found: [UITableViewCell] = []
        if let cell = root as? UITableViewCell { found.append(cell) }
        for subview in root.subviews { found += allCells(in: subview) }
        return found
    }

    private func assertContentCellsAttached(
        _ root: UIView, _ context: String,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let cells = allCells(in: root)
        XCTAssertFalse(cells.isEmpty, "\(context): no cells laid out", file: file, line: line)
        for cell in cells {
            // Only cells whose content comes from a `UIContentConfiguration` are checked: on Mac Catalyst those show
            // as UILabels directly in `contentView`; when the bug detaches them the content view is empty.
            guard cell.contentConfiguration != nil else { continue }
            let attached = cell.contentView.subviews.contains { subview in
                !subview.isHidden && subview.alpha > 0
                    && subview.bounds.width > 0 && subview.bounds.height > 0
            }
            XCTAssertTrue(
                attached,
                "\(context): \(cell.accessibilityIdentifier ?? "?") has a contentConfiguration but no visible "
                    + "content -> the row is blank; subviews=\(cell.contentView.subviews)",
                file: file, line: line)
        }
    }

    func testNotificationsReloadKeepsListContentViewAttached() throws {
        let recorder = Recorder()
        let vc = NotificationsViewController(theme: .shinphonyDark, model: makeModel(recorder: recorder))
        _ = HostRender.host(hostedNav(vc), size: HostRender.Device.iPhone.size, theme: .dark)
        vc.view.layoutIfNeeded()

        vc.tableView.reloadData()
        vc.view.layoutIfNeeded()
        assertContentCellsAttached(vc.view, "NotificationsViewController")
    }

    func testNotificationHostReloadKeepsListContentViewAttached() throws {
        let recorder = Recorder()
        let model = makeModel(recorder: recorder)
        let vc = NotificationHostViewController(theme: .shinphonyDark, model: model, hostId: "ready-host")
        _ = HostRender.host(hostedNav(vc), size: HostRender.Device.iPhone.size, theme: .dark)
        vc.view.layoutIfNeeded()

        vc.tableView.reloadData()
        vc.view.layoutIfNeeded()
        assertContentCellsAttached(vc.view, "NotificationHostViewController")
    }
}
#endif
