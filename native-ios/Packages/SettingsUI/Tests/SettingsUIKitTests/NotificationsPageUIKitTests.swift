import Foundation
#if canImport(UIKit)
import HostRender
import ShinDesign
import ShinL10n
import UIKit
import XCTest
@testable import SettingsUI

@MainActor
final class NotificationsPageUIKitTests: XCTestCase {
    final class Recorder: @unchecked Sendable {
        var permissionGranted = true
        var permissionDeniedNowValue = false
        var registrations = 0
        var buy = 0
    }

    private func makeModel(
        recorder: Recorder,
        freeTier: Bool = false,
        hasPro: Bool = true,
        configured: Bool = true,
        hasCredentials: Bool = true,
        hosts: [NotificationHostInput] = [
            NotificationHostInput(id: "ready-host", name: "Ready host"),
            NotificationHostInput(id: "running-host", name: "Running host"),
            NotificationHostInput(id: "failed-host", name: "Failed host"),
        ],
        statuses: [String: NotificationHostStatus] = [
            "ready-host": .ready,
            "running-host": .running(detail: "Downloading on host"),
            "failed-host": .failed(detail: notificationInstallErrorMessage(code: "codex_config_changed")),
        ]
    ) -> NotificationSettingsModel {
        let actions = NotificationSettingsActions(
            requestPermission: { recorder.permissionGranted },
            permissionDeniedNow: { recorder.permissionDeniedNowValue },
            registerDevice: { _ in recorder.registrations += 1 },
            onBuy: { recorder.buy += 1 })
        return NotificationSettingsModel(
            hosts: hosts, freeTier: freeTier, hasPro: hasPro,
            requiresInvitation: false, configured: configured,
            hasCredentials: hasCredentials, initialStatuses: statuses,
            actions: actions)
    }

    private func findViews(in root: UIView, identifier: String) -> [UIView] {
        var found: [UIView] = []
        if root.accessibilityIdentifier == identifier { found.append(root) }
        for subview in root.subviews { found += findViews(in: subview, identifier: identifier) }
        return found
    }

    private func findCell(in root: UIView, identifier: String) -> UITableViewCell? {
        findViews(in: root, identifier: identifier).first as? UITableViewCell
    }

    private func listConfig(_ cell: UITableViewCell) throws -> UIListContentConfiguration {
        try XCTUnwrap(cell.contentConfiguration as? UIListContentConfiguration)
    }

    private func hostedNav(_ vc: UIViewController) -> UINavigationController {
        let nav = UINavigationController(rootViewController: UIViewController())
        nav.navigationBar.prefersLargeTitles = true
        nav.pushViewController(vc, animated: false)
        return nav
    }

    func testComputersListIsOneRowPerHostWithDisclosure() throws {
        let recorder = Recorder()
        let model = makeModel(recorder: recorder)
        let vc = NotificationsViewController(theme: .shinphonyDark, model: model)
        vc.traitOverrides.userInterfaceIdiom = .phone
        _ = HostRender.host(hostedNav(vc), size: HostRender.Device.iPhone.size, theme: .dark)
        vc.view.layoutIfNeeded()

        XCTAssertEqual(vc.title, "Notifications")
        for id in ["ready-host", "running-host", "failed-host"] {
            let cell = try XCTUnwrap(findCell(in: vc.view, identifier: "notifications.host.\(id)"))
            XCTAssertEqual(cell.accessoryType, .disclosureIndicator, id)
            XCTAssertNil(findCell(in: vc.view, identifier: "notifications.install.\(id)"), "actions live on the host page")
            XCTAssertNil(findCell(in: vc.view, identifier: "notifications.check.\(id)"), id)
        }
        let failed = try XCTUnwrap(findCell(in: vc.view, identifier: "notifications.host.failed-host"))
        XCTAssertEqual(try listConfig(failed).secondaryText, "Needs attention")
        XCTAssertEqual(try listConfig(failed).textProperties.lineBreakMode, .byWordWrapping)

        let reregister = try XCTUnwrap(findCell(in: vc.view, identifier: "notifications.reregister"))
        XCTAssertEqual(try listConfig(reregister).text, "Re-register this iPhone")
        XCTAssertNil(findCell(in: vc.view, identifier: "notifications.enable"), "configured: no enable row at the top")
    }

    func testHostPageReadyHasCheckAndTurnOffWithoutInstall() throws {
        let recorder = Recorder()
        let model = makeModel(recorder: recorder)
        let vc = NotificationHostViewController(theme: .shinphonyDark, model: model, hostId: "ready-host")
        _ = HostRender.host(hostedNav(vc), size: HostRender.Device.iPhone.size, theme: .dark)
        vc.view.layoutIfNeeded()

        XCTAssertEqual(vc.title, "Ready host")
        let status = try XCTUnwrap(findCell(in: vc.view, identifier: "notifications.host.ready-host.status"))
        XCTAssertEqual(try listConfig(status).secondaryText, "Ready")
        XCTAssertNotNil(findCell(in: vc.view, identifier: "notifications.check.ready-host"))
        XCTAssertNil(findCell(in: vc.view, identifier: "notifications.install.ready-host"), "ready replaces setup")
        let turnOff = try XCTUnwrap(findCell(in: vc.view, identifier: "notifications.revoke.ready-host"))
        XCTAssertEqual(try listConfig(turnOff).text, "Turn off notifications for this computer")
        XCTAssertEqual(try listConfig(turnOff).textProperties.color, ShinTheme.shinphonyDark.error.uiColor)
    }

    func testHostPageFailedShowsRetryAndReasonInFooter() throws {
        let recorder = Recorder()
        let model = makeModel(recorder: recorder)
        let vc = NotificationHostViewController(theme: .shinphonyDark, model: model, hostId: "failed-host")
        _ = HostRender.host(hostedNav(vc), size: HostRender.Device.iPhone.size, theme: .dark)
        vc.view.layoutIfNeeded()

        let retry = try XCTUnwrap(findCell(in: vc.view, identifier: "notifications.install.failed-host"))
        XCTAssertEqual(try listConfig(retry).text, "Retry setup")
        XCTAssertEqual(try listConfig(retry).textProperties.color, ShinTheme.shinphonyDark.accent.uiColor)
        XCTAssertEqual(try listConfig(retry).textProperties.lineBreakMode, .byWordWrapping)
        XCTAssertNil(findCell(in: vc.view, identifier: "notifications.host.failed-host.detail"), "reason is the section footer, not a cell")
        let footerView = try XCTUnwrap(vc.tableView(vc.tableView, viewForFooterInSection: 0) as? UITableViewHeaderFooterView)
        let footer = try XCTUnwrap((footerView.contentView.subviews.first as? UILabel)?.text)
        XCTAssertTrue(footer.contains("Codex settings on this host changed"), footer)
        let status = try XCTUnwrap(findCell(in: vc.view, identifier: "notifications.host.failed-host.status"))
        XCTAssertEqual(try listConfig(status).secondaryText, "Needs attention")
    }

    func testHostPageRunningShowsProgressWithoutSecondInstall() throws {
        let recorder = Recorder()
        let model = makeModel(recorder: recorder)
        let vc = NotificationHostViewController(theme: .shinphonyDark, model: model, hostId: "running-host")
        _ = HostRender.host(hostedNav(vc), size: HostRender.Device.iPhone.size, theme: .dark)
        vc.view.layoutIfNeeded()

        XCTAssertNotNil(findCell(in: vc.view, identifier: "notifications.progress.running-host"))
        XCTAssertNil(findCell(in: vc.view, identifier: "notifications.install.running-host"), "never a second install while running")
        let detail = try XCTUnwrap(findCell(in: vc.view, identifier: "notifications.host.running-host.progress-detail"))
        XCTAssertEqual(try listConfig(detail).text, "Downloading on host")
        XCTAssertNotNil(findCell(in: vc.view, identifier: "notifications.background-notice"),
                        "running host page shows non-blocking background setup notice")
    }

    func testHostPageQueuedShowsBackgroundNoticeProgressDetailAndCheckWithoutRedundantInstall() throws {
        let recorder = Recorder()
        let model = makeModel(
            recorder: recorder,
            hosts: [
                NotificationHostInput(id: "queued-host", name: "Mini PC"),
                NotificationHostInput(id: "ready-host", name: "Devbox"),
            ],
            statuses: [
                "queued-host": .queued(detail: "The server has accepted setup. You can leave this page."),
                "ready-host": .ready,
            ])

        let listVC = NotificationsViewController(theme: .appDark, model: model)
        _ = HostRender.host(hostedNav(listVC), size: HostRender.Device.iPhone.size, theme: .dark)
        listVC.view.layoutIfNeeded()
        XCTAssertNotNil(findCell(in: listVC.view, identifier: "notifications.background-notice"),
                        "Notifications list shows inline background setup notice while a host is queued")
        let queuedListCell = try XCTUnwrap(findCell(in: listVC.view, identifier: "notifications.host.queued-host"))
        XCTAssertEqual(try listConfig(queuedListCell).secondaryText, "Setting up in background")

        let hostVC = NotificationHostViewController(theme: .appDark, model: model, hostId: "queued-host")
        _ = HostRender.host(hostedNav(hostVC), size: HostRender.Device.iPhone.size, theme: .dark)
        hostVC.view.layoutIfNeeded()

        let statusCell = try XCTUnwrap(findCell(in: hostVC.view, identifier: "notifications.host.queued-host.status"))
        XCTAssertEqual(try listConfig(statusCell).secondaryText, "Setting up in background")
        XCTAssertNotNil(findCell(in: hostVC.view, identifier: "notifications.background-notice"),
                        "queued host page shows inline background setup notice")
        let detailCell = try XCTUnwrap(findCell(in: hostVC.view, identifier: "notifications.host.queued-host.progress-detail"))
        XCTAssertEqual(try listConfig(detailCell).text, "The server has accepted setup. You can leave this page.")
        XCTAssertNotNil(findCell(in: hostVC.view, identifier: "notifications.progress.queued-host"))
        XCTAssertNotNil(findCell(in: hostVC.view, identifier: "notifications.check.queued-host"))
        XCTAssertNil(findCell(in: hostVC.view, identifier: "notifications.install.queued-host"),
                     "queued host page must not show redundant Set up notifications button")
    }

    func testHostPageReadyWithNoteShowsAdvisoryWithoutBackgroundBannerOrViewProgress() async throws {
        let note = "Codex backend could not be fully verified. For reliable task-to-terminal routing, start or resume Codex with --no-daemon in the intended tmux pane. No settings were changed.\nThe local service is running. Notification delivery is not verified.\nAutomatic update: Service is up to date."
        let recorder = Recorder()
        let actions = NotificationSettingsActions(
            requestPermission: { recorder.permissionGranted },
            permissionDeniedNow: { recorder.permissionDeniedNowValue },
            registerDevice: { _ in recorder.registrations += 1 },
            pair: { _ in "paircode-secret-1034" },
            onBuy: { recorder.buy += 1 })
        let model = NotificationSettingsModel(
            hosts: [NotificationHostInput(id: "codex-host", name: "Mac mini")],
            freeTier: false, hasPro: true,
            requiresInvitation: false, configured: true,
            hasCredentials: true,
            initialStatuses: ["codex-host": .readyWithNote(detail: note)],
            actions: actions)
        model.otherPairingsCounts["codex-host"] = 2
        await model.pair(hostId: "codex-host")

        let listVC = NotificationsViewController(theme: .appDark, model: model)
        _ = HostRender.host(hostedNav(listVC), size: HostRender.Device.iPhone.size, theme: .dark)
        listVC.view.layoutIfNeeded()
        XCTAssertNil(findCell(in: listVC.view, identifier: "notifications.background-notice"),
                     "Notifications list must not show background setup banner for readyWithNote")
        let listCell = try XCTUnwrap(findCell(in: listVC.view, identifier: "notifications.host.codex-host"))
        XCTAssertEqual(try listConfig(listCell).secondaryText, "Ready")

        let hostVC = NotificationHostViewController(theme: .appDark, model: model, hostId: "codex-host")
        let hostNav = hostedNav(hostVC)
        _ = HostRender.host(hostNav, size: HostRender.Device.iPhone.size, theme: .dark)
        hostNav.beginAppearanceTransition(true, animated: false)
        hostNav.endAppearanceTransition()
        hostNav.view.layoutIfNeeded()

        let statusCell = try XCTUnwrap(findCell(in: hostVC.view, identifier: "notifications.host.codex-host.status"))
        XCTAssertEqual(try listConfig(statusCell).secondaryText, "Ready")
        XCTAssertNil(findCell(in: hostVC.view, identifier: "notifications.background-notice"),
                     "readyWithNote must not show background setup notice")
        XCTAssertNil(findCell(in: hostVC.view, identifier: "notifications.progress.codex-host"),
                     "readyWithNote must not show View progress")
        XCTAssertNil(findCell(in: hostVC.view, identifier: "notifications.install.codex-host"),
                     "readyWithNote must not show Set up button")
        let detailCell = try XCTUnwrap(findCell(in: hostVC.view, identifier: "notifications.host.codex-host.progress-detail"))
        XCTAssertEqual(try listConfig(detailCell).text, note)
        XCTAssertNotNil(findCell(in: hostVC.view, identifier: "notifications.check.codex-host"))
        XCTAssertNotNil(findCell(in: hostVC.view, identifier: "notifications.other-pairings.codex-host"))
        XCTAssertNotNil(findCell(in: hostVC.view, identifier: "notifications.pair.codex-host"))
        XCTAssertNotNil(findCell(in: hostVC.view, identifier: "notifications.copy-pair.codex-host"))
        XCTAssertNotNil(findCell(in: hostVC.view, identifier: "notifications.revoke.codex-host"))

        if let directory = HostRender.outputDirectory {
            for (suffix, theme, style) in [("dark", ShinTheme.appDark, HostRender.Theme.dark),
                                           ("light", ShinTheme.appLight, HostRender.Theme.light)] {
                let vc = NotificationHostViewController(theme: theme, model: model, hostId: "codex-host")
                let nav = hostedNav(vc)
                _ = HostRender.host(nav, size: HostRender.Device.iPhone.size, theme: style)
                nav.beginAppearanceTransition(true, animated: false)
                nav.endAppearanceTransition()
                nav.view.layoutIfNeeded()
                XCTAssertFalse(vc.view.hasAmbiguousLayout, suffix)
                let png = try HostRender.png(of: nav, size: HostRender.Device.iPhone.size, theme: style, contentSizeCategory: .large)
                XCTAssertGreaterThan(png.count, 1000, suffix)
                try HostRender.write(png, name: "notifications-host-ready-with-note-\(suffix)", to: directory)
            }
        }
    }

    func testNotificationHostTableSurvivesModelShrinkAfterViewWillDisappear() async throws {
        let model = makeModel(recorder: Recorder())
        let vc = NotificationHostViewController(theme: .shinphonyDark, model: model, hostId: "running-host")
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        vc.viewWillAppear(false)
        vc.tableView.layoutIfNeeded()
        let table = vc.tableView
        let oldCount = table.numberOfRows(inSection: 0)
        XCTAssertGreaterThan(oldCount, 3)
        let oldPath = IndexPath(row: oldCount - 1, section: 0)
        let oldIdentifier = vc.tableView(table, cellForRowAt: oldPath).accessibilityIdentifier
        XCTAssertEqual(oldIdentifier, "notifications.pair.running-host")

        vc.viewWillDisappear(false)
        await model.checkHostStatus(hostId: "running-host")
        XCTAssertEqual(model.status(for: "running-host"), .ready)
        table.setNeedsLayout()
        table.layoutIfNeeded()
        XCTAssertEqual(vc.tableView(table, numberOfRowsInSection: 0), oldCount)
        XCTAssertEqual(vc.tableView(table, cellForRowAt: oldPath).accessibilityIdentifier, oldIdentifier)

        vc.viewWillAppear(false)
        table.layoutIfNeeded()
        XCTAssertEqual(table.numberOfRows(inSection: 0), 3)
        XCTAssertNil(vc.tableView(table, cellForRowAt: oldPath).accessibilityIdentifier)
        vc.tableView(table, didSelectRowAt: oldPath)
        vc.viewWillDisappear(false)
    }

    func testNotificationsListSurvivesSectionShrinkAfterViewWillDisappear() async throws {
        let model = makeModel(recorder: Recorder())
        let vc = NotificationsViewController(theme: .shinphonyDark, model: model)
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        vc.viewWillAppear(false)
        vc.tableView.layoutIfNeeded()
        let table = vc.tableView
        XCTAssertEqual(table.numberOfSections, 5)
        let oldPath = IndexPath(row: 0, section: 4)
        XCTAssertEqual(vc.tableView(table, cellForRowAt: oldPath).accessibilityIdentifier, "notifications.disable")

        vc.viewWillDisappear(false)
        await model.disableDevice()
        XCTAssertFalse(model.canDisableDevice)
        table.setNeedsLayout()
        table.layoutIfNeeded()
        XCTAssertEqual(vc.numberOfSections(in: table), 5)
        XCTAssertEqual(vc.tableView(table, cellForRowAt: oldPath).accessibilityIdentifier, "notifications.disable")

        vc.viewWillAppear(false)
        table.layoutIfNeeded()
        XCTAssertEqual(table.numberOfSections, 3)
        XCTAssertEqual(vc.tableView(table, numberOfRowsInSection: oldPath.section), 0)
        XCTAssertNil(vc.tableView(table, cellForRowAt: oldPath).accessibilityIdentifier)
        XCTAssertNil(vc.tableView(table, viewForHeaderInSection: oldPath.section))
        XCTAssertNil(vc.tableView(table, viewForFooterInSection: oldPath.section))
        vc.tableView(table, didSelectRowAt: oldPath)
        vc.viewWillDisappear(false)
    }

    func testFreePromptedStateNeverShowsBuyRowOrProPrompt() throws {
        let recorder = Recorder()
        let model = makeModel(recorder: recorder, freeTier: false, hasPro: false, configured: false, hasCredentials: false)
        let vc = NotificationsViewController(theme: .shinphonyDark, model: model)
        vc.traitOverrides.userInterfaceIdiom = .phone
        _ = HostRender.host(hostedNav(vc), size: HostRender.Device.iPhone.size, theme: .dark)
        vc.view.layoutIfNeeded()
        XCTAssertNil(findCell(in: vc.view, identifier: "notifications.buy"))
        XCTAssertNil(findCell(in: vc.view, identifier: "notifications.enable"))
        XCTAssertNil(findCell(in: vc.view, identifier: "notifications.reregister"))
    }

    func testDeniedPermissionIsFooterWithOpenSettingsAndNoEnable() async throws {
        let recorder = Recorder()
        recorder.permissionGranted = false
        let model = makeModel(recorder: recorder, configured: false, hasCredentials: false)
        _ = await model.enableNotifications(invite: "")
        XCTAssertEqual(recorder.registrations, 0)
        let vc = NotificationsViewController(theme: .shinphonyDark, model: model)
        vc.traitOverrides.userInterfaceIdiom = .phone
        _ = HostRender.host(hostedNav(vc), size: HostRender.Device.iPhone.size, theme: .dark)
        vc.view.layoutIfNeeded()

        XCTAssertNil(findCell(in: vc.view, identifier: "notifications.enable"), "enable hidden while denied")
        XCTAssertNil(findCell(in: vc.view, identifier: "notifications.denied"), "denied copy is the footer, not a red cell")
        XCTAssertNotNil(findCell(in: vc.view, identifier: "notifications.open-settings"))
        let footerView = try XCTUnwrap(vc.tableView(vc.tableView, viewForFooterInSection: 0) as? UITableViewHeaderFooterView)
        let footer = try XCTUnwrap((footerView.contentView.subviews.first as? UILabel)?.text)
        XCTAssertEqual(footer, "Notifications are not allowed. Turn them on in iOS Settings.")

        vc.viewWillAppear(false)
        recorder.permissionDeniedNowValue = false
        await model.refreshPermissionDenied()
        vc.view.layoutIfNeeded()
        XCTAssertNotNil(findCell(in: vc.view, identifier: "notifications.enable"), "enable returns once permission is granted")
        vc.viewWillDisappear(false)
    }

    func testPageFits320ptAX3AndTabletReadingWidth() throws {
        let recorder = Recorder()
        let model = makeModel(recorder: recorder)
        let vc = NotificationsViewController(theme: .shinphonyDark, model: model)
        let nav = hostedNav(vc)
        _ = HostRender.host(nav, size: CGSize(width: 320, height: 1600), theme: .dark, contentSizeCategory: .accessibilityExtraLarge)
        nav.beginAppearanceTransition(true, animated: false)
        nav.endAppearanceTransition()
        _ = try HostRender.png(of: nav, size: CGSize(width: 320, height: 1600), theme: .dark, contentSizeCategory: .accessibilityExtraLarge)
        vc.updateTraitsIfNeeded()
        nav.view.layoutIfNeeded()
        XCTAssertFalse(vc.view.hasAmbiguousLayout)
        XCTAssertLessThanOrEqual(vc.tableView.frame.maxX, 320)
        for cell in vc.tableView.visibleCells {
            guard let config = cell.contentConfiguration as? UIListContentConfiguration else { continue }
            XCTAssertEqual(config.textProperties.lineBreakMode, .byWordWrapping, cell.accessibilityIdentifier ?? "?")
        }

        let hostVC = NotificationHostViewController(theme: .shinphonyDark, model: makeModel(recorder: Recorder()), hostId: "failed-host")
        let hostNav = hostedNav(hostVC)
        _ = HostRender.host(hostNav, size: CGSize(width: 320, height: 1600), theme: .dark, contentSizeCategory: .accessibilityExtraLarge)
        hostNav.beginAppearanceTransition(true, animated: false)
        hostNav.endAppearanceTransition()
        _ = try HostRender.png(of: hostNav, size: CGSize(width: 320, height: 1600), theme: .dark, contentSizeCategory: .accessibilityExtraLarge)
        hostVC.updateTraitsIfNeeded()
        hostNav.view.layoutIfNeeded()
        XCTAssertFalse(hostVC.view.hasAmbiguousLayout)

        let ipadModel = makeModel(recorder: Recorder())
        let ipadVC = NotificationsViewController(theme: .shinphonyDark, model: ipadModel)
        _ = HostRender.host(hostedNav(ipadVC), size: HostRender.Device.iPad.size, theme: .dark)
        ipadVC.view.layoutIfNeeded()
        XCTAssertEqual(ipadVC.tableView.frame.width, 640, accuracy: 1, "tablet reading width")
    }

    func testNotificationPagesRenderInNavController() async throws {
        var written = 0
        func renderList(_ name: String, _ model: NotificationSettingsModel, _ theme: ShinTheme, _ style: HostRender.Theme) throws {
            let vc = NotificationsViewController(theme: theme, model: model)
            let nav = hostedNav(vc)
            _ = HostRender.host(nav, size: HostRender.Device.iPhone.size, theme: style)
            XCTAssertEqual(vc.title, "Notifications", name)
            nav.beginAppearanceTransition(true, animated: false)
            nav.endAppearanceTransition()
            nav.view.layoutIfNeeded()
            XCTAssertFalse(vc.view.hasAmbiguousLayout, name)
            let png = try HostRender.png(of: nav, size: HostRender.Device.iPhone.size, theme: style, contentSizeCategory: .large)
            XCTAssertGreaterThan(png.count, 1000, name)
            if let directory = HostRender.outputDirectory {
                try HostRender.write(png, name: "notifications-\(name)", to: directory)
            }
            written += 1
        }
        func renderHost(_ name: String, _ model: NotificationSettingsModel, _ hostId: String, _ theme: ShinTheme, _ style: HostRender.Theme) throws {
            let vc = NotificationHostViewController(theme: theme, model: model, hostId: hostId)
            let nav = hostedNav(vc)
            _ = HostRender.host(nav, size: HostRender.Device.iPhone.size, theme: style)
            nav.beginAppearanceTransition(true, animated: false)
            nav.endAppearanceTransition()
            nav.view.layoutIfNeeded()
            XCTAssertFalse(vc.view.hasAmbiguousLayout, name)
            let png = try HostRender.png(of: nav, size: HostRender.Device.iPhone.size, theme: style, contentSizeCategory: .large)
            XCTAssertGreaterThan(png.count, 1000, name)
            if let directory = HostRender.outputDirectory {
                try HostRender.write(png, name: "notifications-\(name)", to: directory)
            }
            written += 1
        }

        try renderList("list-dark", makeModel(recorder: Recorder()), .appDark, .dark)
        try renderList("list-light", makeModel(recorder: Recorder()), .appLight, .light)
        try renderHost("host-ready-dark", makeModel(recorder: Recorder()), "ready-host", .appDark, .dark)
        try renderHost("host-ready-light", makeModel(recorder: Recorder()), "ready-host", .appLight, .light)
        try renderHost("host-failed-dark", makeModel(recorder: Recorder()), "failed-host", .appDark, .dark)
        try renderHost("host-failed-light", makeModel(recorder: Recorder()), "failed-host", .appLight, .light)

        let freeHosts = [NotificationHostInput(id: "demo-host", name: "Demo host")]
        try renderList("free-dark", makeModel(recorder: Recorder(), freeTier: true, hasPro: false, configured: false, hasCredentials: false, hosts: freeHosts, statuses: [:]), .appDark, .dark)
        try renderList("free-light", makeModel(recorder: Recorder(), freeTier: true, hasPro: false, configured: false, hasCredentials: false, hosts: freeHosts, statuses: [:]), .appLight, .light)

        for (suffix, theme, style) in [("denied-dark", ShinTheme.appDark, HostRender.Theme.dark),
                                       ("denied-light", ShinTheme.appLight, HostRender.Theme.light)] {
            let recorder = Recorder()
            recorder.permissionGranted = false
            let model = makeModel(recorder: recorder, configured: false, hasCredentials: false, hosts: freeHosts, statuses: [:])
            _ = await model.enableNotifications(invite: "")
            try renderList(suffix, model, theme, style)
        }

        let axVC = NotificationsViewController(theme: .shinphonyDark, model: makeModel(recorder: Recorder()))
        let axNav = hostedNav(axVC)
        _ = HostRender.host(axNav, size: CGSize(width: 320, height: 1600), theme: .dark, contentSizeCategory: .accessibilityExtraLarge)
        axNav.beginAppearanceTransition(true, animated: false)
        axNav.endAppearanceTransition()
        axNav.view.layoutIfNeeded()
        let axPNG = try HostRender.png(of: axNav, size: CGSize(width: 320, height: 1600), theme: .dark, contentSizeCategory: .accessibilityExtraLarge)
        XCTAssertGreaterThan(axPNG.count, 1000)
        if let directory = HostRender.outputDirectory {
            try HostRender.write(axPNG, name: "notifications-320-ax3-dark", to: directory)
        }
        written += 1
        XCTAssertEqual(written, 11, "list/ready/failed/free/denied x Dark+Light, plus 320pt AX3 Dark")
    }

    func testNotificationMultiHostAndQueuedPagesRenderDarkLightAndAX3() throws {
        func makeMultiHostModel() -> NotificationSettingsModel {
            makeModel(
                recorder: Recorder(),
                hosts: [
                    NotificationHostInput(id: "mini-pc", name: "Mini PC"),
                    NotificationHostInput(id: "devbox", name: "Devbox"),
                    NotificationHostInput(id: "studio", name: "Mac Studio"),
                ],
                statuses: [
                    "mini-pc": .queued(detail: "The server has accepted setup. You can leave this page."),
                    "devbox": .running(detail: "Pairing securely over SSH…"),
                    "studio": .ready,
                ])
        }

        func renderScene(
            _ name: String,
            vc: UIViewController,
            style: HostRender.Theme,
            size: CGSize = HostRender.Device.iPhone.size,
            category: UIContentSizeCategory = .large
        ) throws {
            let nav = hostedNav(vc)
            _ = HostRender.host(nav, size: size, theme: style, contentSizeCategory: category)
            nav.beginAppearanceTransition(true, animated: false)
            nav.endAppearanceTransition()
            nav.view.layoutIfNeeded()
            XCTAssertFalse(vc.view.hasAmbiguousLayout, name)
            let png = try HostRender.png(of: nav, size: size, theme: style, contentSizeCategory: category)
            XCTAssertGreaterThan(png.count, 1000, name)
            if let directory = HostRender.outputDirectory {
                try HostRender.write(png, name: "notifications-\(name)", to: directory)
            }
        }

        let axSize = CGSize(width: 320, height: 1600)
        for (suffix, theme, style) in [("dark", ShinTheme.appDark, HostRender.Theme.dark),
                                       ("light", ShinTheme.appLight, HostRender.Theme.light)] {
            try renderScene("multihost-list-\(suffix)", vc: NotificationsViewController(theme: theme, model: makeMultiHostModel()), style: style)
            try renderScene("multihost-list-320-ax3-\(suffix)", vc: NotificationsViewController(theme: theme, model: makeMultiHostModel()), style: style, size: axSize, category: .accessibilityExtraLarge)
            try renderScene("host-queued-\(suffix)", vc: NotificationHostViewController(theme: theme, model: makeMultiHostModel(), hostId: "mini-pc"), style: style)
            try renderScene("host-queued-320-ax3-\(suffix)", vc: NotificationHostViewController(theme: theme, model: makeMultiHostModel(), hostId: "mini-pc"), style: style, size: axSize, category: .accessibilityExtraLarge)
            try renderScene("host-running-\(suffix)", vc: NotificationHostViewController(theme: theme, model: makeMultiHostModel(), hostId: "devbox"), style: style)
        }

        try ShinL10n.withLanguage(.simplifiedChinese) {
            let zhModel = makeModel(
                recorder: Recorder(),
                hosts: [
                    NotificationHostInput(id: "mini-pc", name: "Mini PC"),
                    NotificationHostInput(id: "devbox", name: "Devbox"),
                ],
                statuses: [
                    "mini-pc": .queued(detail: "服务器已接受设置。你可以离开此页面。"),
                    "devbox": .running(detail: "正在通过 SSH 安全配对…"),
                ])
            try renderScene("multihost-list-zh-hans-dark", vc: NotificationsViewController(theme: .appDark, model: zhModel), style: .dark)
            try renderScene("host-queued-zh-hans-dark", vc: NotificationHostViewController(theme: .appDark, model: zhModel, hostId: "mini-pc"), style: .dark)
        }
    }
}
#endif
