import Foundation
#if canImport(UIKit)
import HostRender
import ShinAuth
import ShinModels
import ShinPairing
import ShinDesign
import UIKit
import XCTest
@testable import SettingsUI

final class SecurityMemoryStore: BiometricSettingsStore, @unchecked Sendable {
    var stored: StoredBiometricSettings
    init(_ stored: StoredBiometricSettings) { self.stored = stored }
    func load() async -> StoredBiometricSettings { stored }
    func save(_ values: StoredBiometricValues) async -> Bool { stored = .ok(values); return true }
}

@MainActor
final class SecurityPagesUIKitTests: XCTestCase {
    private func listedPairing(_ profile: String, thisPhone: Bool, isPrivate: Bool = false,
                               lastCode: String? = nil) -> JSONValue {
        .object([
            "profile": .string(profile),
            "lane": .string("production"),
            "private": .bool(isPrivate),
            "created": .string("2026-10-12T08:00:00Z"),
            "last": lastCode.map { .object(["code": .string($0), "at": .string("2026-11-29T21:30:00Z")]) } ?? .null,
            "thisPhone": .bool(thisPhone),
        ])
    }

    private func sheetModel(own: String, others: [(String, Bool)]) -> HostPairingsSheetModel? {
        let rows: [JSONValue] = [listedPairing(own, thisPhone: true)] + others.map { listedPairing($0.0, thisPhone: $0.1) }
        guard let report = HostPairingsReport.parse(["pairings": .array(rows)], hostId: "host-1",
                                                    ownProfile: own, afterNewPairing: false) else { return nil }
        return HostPairingsSheetModel(report: report, hostName: "Mac mini",
                                      now: Date(timeIntervalSince1970: 1_700_000_000),
                                      onRetire: { _ in report })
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

    private func findCell(in root: UIView, identifier: String) -> UITableViewCell? {
        findViews(in: root, identifier: identifier).first as? UITableViewCell
    }

    private func listConfig(_ cell: UITableViewCell) throws -> UIListContentConfiguration {
        try XCTUnwrap(cell.contentConfiguration as? UIListContentConfiguration)
    }

    private func securityModel() -> SecuritySettingsModel {
        let store = SecurityMemoryStore(.ok(StoredBiometricValues(enabled: true, policy: .oncePerUnlock)))
        let model = SecuritySettingsModel(store: store, confirm: { true },
                                          initial: BiometricSettings(enabled: true, policy: .oncePerUnlock))
        return model
    }

    private func offSecurityModel() -> SecuritySettingsModel {
        SecuritySettingsModel(store: SecurityMemoryStore(.absent), confirm: { false }, initial: BiometricSettings())
    }

    /// #723: off (the new default) shows only the switch, and the risk note is the footer under it.
    func testSecurityPageOffShowsTheRiskFooterOnly() throws {
        let vc = SecurityViewController(theme: .shinphonyDark, model: offSecurityModel())
        _ = HostRender.host(hostedNav(vc), size: HostRender.Device.iPhone.size, theme: .dark)
        vc.view.layoutIfNeeded()
        let row = try XCTUnwrap(findCell(in: vc.view, identifier: "security.face-id"))
        row.layoutIfNeeded()
        // The wrapped title is measured, not clipped (the first render cut "keys").
        func labels(_ view: UIView) -> [UILabel] { view.subviews.flatMap { ($0 as? UILabel).map { [$0] } ?? labels($0) } }
        let title = try XCTUnwrap(labels(row.contentView).first { $0.text == "Require Face ID for SSH keys" })
        let needed = title.sizeThatFits(CGSize(width: title.bounds.width, height: .greatestFiniteMagnitude)).height
        XCTAssertGreaterThanOrEqual(title.bounds.height + 0.5, needed)
        XCTAssertNil(findCell(in: vc.view, identifier: "security.ask-again"), "Ask again only applies when on")
        let footerView = try XCTUnwrap(vc.tableView(vc.tableView, viewForFooterInSection: 0) as? UITableViewHeaderFooterView)
        let footer = try XCTUnwrap((footerView.contentView.subviews.first as? UILabel)?.text)
        XCTAssertEqual(footer, BiometricTexts.riskNote(kindName: "Face ID"))
    }

    func testSecurityPageShowsFaceIDPolicyAndTimeoutRows() throws {
        let model = securityModel()
        let vc = SecurityViewController(theme: .shinphonyDark, model: model)
        _ = HostRender.host(hostedNav(vc), size: HostRender.Device.iPhone.size, theme: .dark)
        vc.view.layoutIfNeeded()
        let toggle = try XCTUnwrap(findCell(in: vc.view, identifier: "security.face-id"))
        XCTAssertEqual(toggle.accessibilityLabel?.contains("Require Face ID for SSH keys"), true)
        let ask = try XCTUnwrap(findCell(in: vc.view, identifier: "security.ask-again"))
        XCTAssertEqual(try listConfig(ask).secondaryText, "Once per unlock")
        XCTAssertNotNil(findCell(in: vc.view, identifier: "security.window"))
        let footerView = try XCTUnwrap(vc.tableView(vc.tableView, viewForFooterInSection: 0) as? UITableViewHeaderFooterView)
        let footer = try XCTUnwrap((footerView.contentView.subviews.first as? UILabel)?.text)
        XCTAssertTrue(footer.contains("Asks again after Shinphony restarts"), footer)
    }

    func testSecurityViewControllerSurvivesPolicyShrinkWhileCovered() async throws {
        let model = securityModel()
        let vc = SecurityViewController(theme: .shinphonyDark, model: model)
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        vc.viewWillAppear(false)
        vc.tableView.layoutIfNeeded()
        let table = vc.tableView
        XCTAssertEqual(table.numberOfRows(inSection: 0), 3)
        let oldPath = IndexPath(row: 2, section: 0)
        XCTAssertEqual(vc.tableView(table, cellForRowAt: oldPath).accessibilityIdentifier, "security.window")

        // Simulate pushing BiometricPolicyViewController and selecting Every connection while covered.
        vc.viewWillDisappear(false)
        let updated = await model.setPolicy(.everyConnection)
        XCTAssertTrue(updated)
        table.setNeedsLayout()
        table.layoutIfNeeded()
        XCTAssertEqual(vc.tableView(table, numberOfRowsInSection: 0), 3)
        XCTAssertEqual(vc.tableView(table, cellForRowAt: oldPath).accessibilityIdentifier, "security.window")

        // Returning to Security reloads the snapshot to 2 rows; stale index paths stay bounds-safe.
        vc.viewWillAppear(false)
        table.layoutIfNeeded()
        XCTAssertEqual(table.numberOfRows(inSection: 0), 2)
        XCTAssertNil(vc.tableView(table, cellForRowAt: oldPath).accessibilityIdentifier)
        vc.tableView(table, didSelectRowAt: oldPath)
    }

    // F5 (#755, C11): the trusted host keys had no entry outside a host-key failure.
    func testSecurityPageOffersKnownHostsWhenWired() throws {
        let vc = SecurityViewController(theme: .shinphonyDark, model: offSecurityModel())
        var opened = 0
        vc.onKnownHosts = { opened += 1 }
        _ = HostRender.host(hostedNav(vc), size: HostRender.Device.iPhone.size, theme: .dark)
        vc.view.layoutIfNeeded()
        XCTAssertEqual(vc.numberOfSections(in: vc.tableView), 2)
        let row = try XCTUnwrap(findCell(in: vc.view, identifier: "security.known-hosts"))
        XCTAssertEqual(try listConfig(row).text, "Known Hosts")
        XCTAssertEqual(row.accessoryType, .disclosureIndicator)
        let header = try XCTUnwrap(vc.tableView(vc.tableView, viewForHeaderInSection: 1) as? UITableViewHeaderFooterView)
        XCTAssertEqual((header.contentView.subviews.first as? UILabel)?.text, "Trusted computers")
        vc.tableView(vc.tableView, didSelectRowAt: IndexPath(row: 0, section: 1))
        XCTAssertEqual(opened, 1)
    }

    func testSecurityPageHasNoKnownHostsRowUnlessWired() {
        let vc = SecurityViewController(theme: .shinphonyDark, model: offSecurityModel())
        _ = HostRender.host(hostedNav(vc), size: HostRender.Device.iPhone.size, theme: .dark)
        vc.view.layoutIfNeeded()
        XCTAssertEqual(vc.numberOfSections(in: vc.tableView), 1)
        XCTAssertNil(findCell(in: vc.view, identifier: "security.known-hosts"))
    }

    func testPolicyPageIsCheckmarkedListNotDialog() throws {
        let model = securityModel()
        let vc = BiometricPolicyViewController(theme: .shinphonyDark, model: model)
        _ = HostRender.host(hostedNav(vc), size: HostRender.Device.iPhone.size, theme: .dark)
        vc.view.layoutIfNeeded()
        let once = try XCTUnwrap(findCell(in: vc.view, identifier: "security.policy.oncePerUnlock"))
        XCTAssertEqual(once.accessoryType, .checkmark)
        let every = try XCTUnwrap(findCell(in: vc.view, identifier: "security.policy.everyConnection"))
        XCTAssertEqual(every.accessoryType, .none)
        XCTAssertEqual(try listConfig(once).text, "Once per unlock")
    }

    func testHookPageCompleteShowsHelperAndCleanupStatus() throws {
        let bound = TargetBoundSecuritySummary()
        bound.retarget("host-1")
        let gen = bound.beginLoad(for: "host-1")
        bound.completeLoad(generation: gen, for: "host-1",
                           summary: HostSecuritySummary(title: "SSH login", status: "Cleanup pending"))
        let model = HookSetupModel(
            initialStatus: HookStatus(.ready),
            check: { HookStatus(.ready) },
            install: { _ in HookStatus(.ready) })
        let vc = HookHostViewController(theme: .shinphonyDark, model: model, summary: bound,
                                        onNotifications: {}, onSecureLogin: {})
        _ = HostRender.host(hostedNav(vc), size: HostRender.Device.iPhone.size, theme: .dark)
        vc.view.layoutIfNeeded()
        let status = try XCTUnwrap(findCell(in: vc.view, identifier: "hook.status"))
        XCTAssertEqual(try listConfig(status).secondaryText, "Up to date")
        let cleanup = try XCTUnwrap(findCell(in: vc.view, identifier: "hook.cleanup"))
        XCTAssertEqual(try listConfig(cleanup).secondaryText, "Cleanup pending")
    }

    func testHookPageFailedCheckShowsFailureAndNoInstallClaim() async throws {
        let model = HookSetupModel(
            initialStatus: HookStatus(.ready),
            check: { throw NSError(domain: "test", code: 1) },
            install: { _ in HookStatus(.ready) })
        let vc = HookHostViewController(theme: .shinphonyDark, model: model,
                                        summary: TargetBoundSecuritySummary(),
                                        onNotifications: {}, onSecureLogin: {})
        _ = HostRender.host(hostedNav(vc), size: HostRender.Device.iPhone.size, theme: .dark)
        await model.retry()
        vc.tableView.reloadData()
        vc.view.layoutIfNeeded()
        let status = try XCTUnwrap(findCell(in: vc.view, identifier: "hook.status"))
        XCTAssertNotEqual(try listConfig(status).secondaryText, "Up to date")
    }

    func testPairedDevicesListAndEmptyState() throws {
        let sheet = try XCTUnwrap(sheetModel(own: "current-phone",
                                             others: [("old-phone", true), ("other-phone", false)]))
        let vc = PairedDevicesViewController(theme: .shinphonyDark, model: sheet, onClose: {})
        _ = HostRender.host(hostedNav(vc), size: HostRender.Device.iPhone.size, theme: .dark)
        vc.view.layoutIfNeeded()
        let first = try XCTUnwrap(findCell(in: vc.view, identifier: "pairings.row.old-phone"))
        XCTAssertEqual(first.accessoryType, UITableViewCell.AccessoryType.none, "no checkmark selection on paired devices")
        let second = try XCTUnwrap(findCell(in: vc.view, identifier: "pairings.row.other-phone"))
        XCTAssertEqual(second.accessoryType, UITableViewCell.AccessoryType.none)
        XCTAssertNil(findCell(in: vc.view, identifier: "pairings.remove"), "no Remove selected row")
        XCTAssertNotNil(vc.navigationItem.rightBarButtonItem, "nav Edit button")
        let swipe = vc.tableView(vc.tableView, trailingSwipeActionsConfigurationForRowAt: IndexPath(row: 0, section: 0))
        XCTAssertEqual(swipe?.actions.first?.title, "Remove")

        let empty = PairedDevicesViewController(theme: .shinphonyDark, model: nil, onClose: {})
        _ = HostRender.host(hostedNav(empty), size: HostRender.Device.iPhone.size, theme: .dark)
        empty.view.layoutIfNeeded()
        let text = try XCTUnwrap(findCell(in: empty.view, identifier: "pairings.empty"))
        XCTAssertTrue((text.accessibilityLabel ?? "").contains("No other pairings"))
        XCTAssertNil(findCell(in: empty.view, identifier: "pairings.remove"))
        XCTAssertNil(empty.navigationItem.rightBarButtonItem)
    }

    private func findLabel(in root: UIView, text: String) -> UILabel? {
        if let label = root as? UILabel, label.text == text { return label }
        for subview in root.subviews {
            if let found = findLabel(in: subview, text: text) { return found }
        }
        return nil
    }

    private func labelFontSize(in view: UIView?) -> CGFloat? {
        guard let view else { return nil }
        if let label = view as? UILabel { return label.font.pointSize }
        for subview in view.subviews {
            if let size = labelFontSize(in: subview) { return size }
        }
        return nil
    }

    func testAllTextGrowsFromLargeToAX3OnBothPages() throws {
        let ax3 = UIContentSizeCategory.accessibilityExtraLarge

        func hookFonts(_ category: UIContentSizeCategory) throws -> (row: CGFloat, value: CGFloat, header: CGFloat, footer: CGFloat) {
            let model = HookSetupModel(initialStatus: HookStatus(.unknown),
                                       check: { throw NSError(domain: "test", code: 1) },
                                       install: { _ in HookStatus(.ready) })
            let vc = HookHostViewController(theme: .shinphonyDark, model: model,
                                            summary: TargetBoundSecuritySummary(),
                                            onNotifications: {}, onSecureLogin: {})
            _ = HostRender.host(hostedNav(vc), size: HostRender.Device.iPhone.size, theme: .dark, contentSizeCategory: category)
            vc.updateTraitsIfNeeded()
            let cell = vc.tableView(vc.tableView, cellForRowAt: IndexPath(row: 0, section: 0))
            let config = try listConfig(cell)
            let header = vc.tableView(vc.tableView, viewForHeaderInSection: 0)
            let footer = vc.tableView(vc.tableView, viewForFooterInSection: 0)
            return (config.textProperties.font.pointSize,
                    config.secondaryTextProperties.font.pointSize,
                    try XCTUnwrap(labelFontSize(in: header)),
                    try XCTUnwrap(labelFontSize(in: footer)))
        }
        let hookLarge = try hookFonts(.large)
        let hookAX3 = try hookFonts(ax3)
        XCTAssertGreaterThan(hookAX3.row, hookLarge.row)
        XCTAssertGreaterThan(hookAX3.value, hookLarge.value)
        XCTAssertGreaterThan(hookAX3.header, hookLarge.header)
        XCTAssertGreaterThan(hookAX3.footer, hookLarge.footer)
        XCTAssertEqual(hookAX3.value, hookAX3.row, accuracy: 0.5, "hook value tracks its row label")

        func notifFonts(_ category: UIContentSizeCategory) throws -> (row: CGFloat, value: CGFloat, header: CGFloat, footer: CGFloat) {
            let model = NotificationSettingsModel(
                hosts: [NotificationHostInput(id: "h1", name: "Demo host")],
                freeTier: false, hasPro: true, requiresInvitation: false,
                configured: true, hasCredentials: true,
                actions: NotificationSettingsActions())
            let vc = NotificationsViewController(theme: .shinphonyDark, model: model)
            _ = HostRender.host(hostedNav(vc), size: HostRender.Device.iPhone.size, theme: .dark, contentSizeCategory: category)
            vc.updateTraitsIfNeeded()
            let cell = vc.tableView(vc.tableView, cellForRowAt: IndexPath(row: 0, section: 1))
            let config = try listConfig(cell)
            let header = vc.tableView(vc.tableView, viewForHeaderInSection: 1)
            let footer = vc.tableView(vc.tableView, viewForFooterInSection: 0)
            return (config.textProperties.font.pointSize,
                    config.secondaryTextProperties.font.pointSize,
                    try XCTUnwrap(labelFontSize(in: header)),
                    try XCTUnwrap(labelFontSize(in: footer)))
        }
        let notifLarge = try notifFonts(.large)
        let notifAX3 = try notifFonts(ax3)
        XCTAssertGreaterThan(notifAX3.row, notifLarge.row)
        XCTAssertGreaterThan(notifAX3.value, notifLarge.value)
        XCTAssertGreaterThan(notifAX3.header, notifLarge.header)
        XCTAssertGreaterThan(notifAX3.footer, notifLarge.footer)
        XCTAssertEqual(notifAX3.row, hookAX3.row, accuracy: 0.5, "row labels share one category across pages")
        XCTAssertEqual(notifAX3.header, hookAX3.header, accuracy: 0.5, "headers share one category across pages")
        XCTAssertEqual(notifAX3.footer, hookAX3.footer, accuracy: 0.5, "footers share one category across pages")
    }

    func testSwitchRowLeadingAlignsWithConfigRows() throws {
        let securityVC = SecurityViewController(theme: .shinphonyDark, model: securityModel())
        _ = HostRender.host(hostedNav(securityVC), size: HostRender.Device.iPhone.size, theme: .dark)
        securityVC.view.layoutIfNeeded()
        let switchLabel = try XCTUnwrap(findLabel(in: securityVC.view, text: "Require Face ID for SSH keys"))
        let configLabel = try XCTUnwrap(findLabel(in: securityVC.view, text: "Ask again"))
        let switchX = switchLabel.convert(CGPoint(x: 0, y: 0), to: securityVC.view).x
        let configX = configLabel.convert(CGPoint(x: 0, y: 0), to: securityVC.view).x
        XCTAssertEqual(switchX, configX, accuracy: 1, "security switch row leading matches config rows")

        let model = NotificationSettingsModel(
            hosts: [NotificationHostInput(id: "h1", name: "Demo host")],
            freeTier: false, hasPro: true, requiresInvitation: false,
            configured: true, hasCredentials: true,
            actions: NotificationSettingsActions())
        let notifVC = NotificationsViewController(theme: .shinphonyDark, model: model)
        _ = HostRender.host(hostedNav(notifVC), size: HostRender.Device.iPhone.size, theme: .dark)
        notifVC.view.layoutIfNeeded()
        let liveLabel = try XCTUnwrap(findLabel(in: notifVC.view, text: "Terminal lines in Live Activity"))
        let previewLabel = try XCTUnwrap(findLabel(in: notifVC.view, text: "Notification preview"))
        let liveX = liveLabel.convert(CGPoint(x: 0, y: 0), to: notifVC.view).x
        let previewX = previewLabel.convert(CGPoint(x: 0, y: 0), to: notifVC.view).x
        XCTAssertEqual(liveX, previewX, accuracy: 1, "notifications switch row leading matches config rows")
    }

    func testHookPageFailedReasonIsFooterAndSecondHeaderGone() async throws {
        let model = HookSetupModel(
            initialStatus: HookStatus(.ready),
            check: { throw NSError(domain: "test", code: 1) },
            install: { _ in HookStatus(.ready) })
        let vc = HookHostViewController(theme: .shinphonyDark, model: model,
                                        summary: TargetBoundSecuritySummary(),
                                        onNotifications: {}, onSecureLogin: {})
        _ = HostRender.host(hostedNav(vc), size: HostRender.Device.iPhone.size, theme: .dark)
        await model.retry()
        vc.tableView.reloadData()
        vc.view.layoutIfNeeded()
        XCTAssertNotNil(findCell(in: vc.view, identifier: "hook.status"))
        XCTAssertNil(findCell(in: vc.view, identifier: "hook.error"), "failure reason is the footer, not a cell")
        let footer = vc.tableView(vc.tableView, viewForFooterInSection: 0)
        func firstLabelText(in view: UIView) -> String? {
            if let label = view as? UILabel { return label.text }
            for subview in view.subviews {
                if let text = firstLabelText(in: subview) { return text }
            }
            return nil
        }
        let footerText = footer.flatMap { firstLabelText(in: $0) }
        let footerLabel = try XCTUnwrap(footerText)
        XCTAssertFalse(footerLabel.isEmpty)
        XCTAssertNil(vc.tableView(vc.tableView, viewForHeaderInSection: 1), "second section has no Hook header")
    }

    func testSecurityPagesRenderInNavControllerDarkLightAndAX3() throws {
        var written = 0
        func render(_ name: String, _ make: @MainActor () -> UIViewController,
                    _ theme: ShinTheme, _ style: HostRender.Theme,
                    size: CGSize = HostRender.Device.iPhone.size,
                    category: UIContentSizeCategory = .large) throws {
            let vc = make()
            let nav = hostedNav(vc)
            _ = HostRender.host(nav, size: size, theme: style, contentSizeCategory: category)
            nav.beginAppearanceTransition(true, animated: false)
            nav.endAppearanceTransition()
            nav.view.layoutIfNeeded()
            XCTAssertFalse(vc.view.hasAmbiguousLayout, name)
            let png = try HostRender.png(of: nav, size: size, theme: style, contentSizeCategory: category)
            XCTAssertGreaterThan(png.count, 1000, name)
            if let directory = HostRender.outputDirectory {
                try HostRender.write(png, name: name, to: directory)
            }
            written += 1
        }
        for (suffix, theme, style) in [("dark", ShinTheme.appDark, HostRender.Theme.dark),
                                       ("light", ShinTheme.appLight, HostRender.Theme.light)] {
            try render("security-\(suffix)", { SecurityViewController(theme: theme, model: self.securityModel()) }, theme, style)
            try render("security-faceid-off-\(suffix)", {
                SecurityViewController(theme: theme, model: self.offSecurityModel())
            }, theme, style)
            let bound = TargetBoundSecuritySummary()
            bound.retarget("host-1")
            let complete = HookSetupModel(initialStatus: HookStatus(.ready),
                                          check: { HookStatus(.ready) }, install: { _ in HookStatus(.ready) })
            try render("hook-complete-\(suffix)", {
                HookHostViewController(theme: theme, model: complete, summary: bound,
                                       onNotifications: {}, onSecureLogin: {})
            }, theme, style)
            let failed = HookSetupModel(initialStatus: HookStatus(.unknown),
                                        check: { throw NSError(domain: "test", code: 1) },
                                        install: { _ in HookStatus(.ready) })
            try render("hook-failed-\(suffix)", {
                HookHostViewController(theme: theme, model: failed, summary: TargetBoundSecuritySummary(),
                                       onNotifications: {}, onSecureLogin: {})
            }, theme, style)
            try render("pairings-empty-\(suffix)", {
                PairedDevicesViewController(theme: theme, model: nil, onClose: {})
            }, theme, style)
        }
        let paired = try XCTUnwrap(sheetModel(own: "own", others: [("old-phone", true)]))
        try render("pairings-list-dark", {
            PairedDevicesViewController(theme: .shinphonyDark, model: paired, onClose: {})
        }, .appDark, .dark)
        try render("pairings-list-light", {
            PairedDevicesViewController(theme: .appLight, model: paired, onClose: {})
        }, .appLight, .light)

        let axHook = HookSetupModel(initialStatus: HookStatus(.ready),
                                    check: { HookStatus(.ready) }, install: { _ in HookStatus(.ready) })
        try render("hook-320-ax3-dark", {
            HookHostViewController(theme: .shinphonyDark, model: axHook, summary: TargetBoundSecuritySummary(),
                                   onNotifications: {}, onSecureLogin: {})
        }, .appDark, .dark, size: CGSize(width: 320, height: 1600),
           category: .accessibilityExtraLarge)
        let notifModel = NotificationSettingsModel(
            hosts: [NotificationHostInput(id: "h1", name: "Demo host")],
            freeTier: false, hasPro: true, requiresInvitation: false,
            configured: true, hasCredentials: true,
            actions: NotificationSettingsActions())
        try render("notifications-320-ax3-dark", {
            NotificationsViewController(theme: .shinphonyDark, model: notifModel)
        }, .appDark, .dark, size: CGSize(width: 320, height: 1600),
           category: .accessibilityExtraLarge)
        XCTAssertEqual(written, 14)
    }
}
#endif
