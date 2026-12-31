#if canImport(UIKit)
import Foundation
import HostRender
import ShinDesign
import ShinModels
import ShinPairing
import ShinStore
import UIKit
import XCTest
@testable import SettingsUI

/// F2b (#752): the open Settings stack follows a Light/Dark change, sub-pages use inline titles, and the smaller
/// findings C1③⑤, C4, C6, C7 of the feature-map spec.
@MainActor
final class F2SettingsPolishUIKitTests: XCTestCase {
    private func descendants(of view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func find(_ identifier: String, in root: UIView) -> UIView? {
        ([root] + descendants(of: root)).first { $0.accessibilityIdentifier == identifier }
    }

    private func appearanceModel() async -> AppearanceSettingsModel {
        let model = AppearanceSettingsModel(
            store: DefaultsAppearanceStore(store: DefaultsStore(backend: InMemoryDefaultsBackend())))
        await model.load()
        return model
    }

    private func makeRoot(theme: ShinTheme) async -> SettingsRootViewController {
        let root = SettingsRootViewController(
            theme: theme, model: await appearanceModel(), appVersion: "1.3.0", appBuild: "229")
        root.onNotifications = { _ in }
        root.onSecurity = { _ in }
        root.onDeviceKeys = { _ in }
        root.onVoice = { _ in }
        root.onHelp = { _ in }
        return root
    }

    private func cardColor(_ vc: SettingsListViewController) -> UIColor? {
        vc.view.layoutIfNeeded()
        return vc.tableView.visibleCells.first?.backgroundConfiguration?.backgroundColor
    }

    // MARK: C1① live theme

    func testOpenSettingsStackFollowsALightDarkChange() async throws {
        let dark = ShinTheme.appDark, light = ShinTheme.appLight
        let root = await makeRoot(theme: dark)
        let nav = UINavigationController(rootViewController: root)
        HostRender.host(nav, size: HostRender.Device.iPad.size, theme: .dark)
        let appearance = AppearanceViewController(theme: dark, model: await appearanceModel())
        let help = HelpAndPrivacyViewController(theme: dark, appVersion: "1.3.0", appBuild: "229")
        let licence = LicenceDetailViewController(theme: dark, entry: LicenceEntry(name: "libssh2", text: "BSD"))
        nav.pushViewController(help, animated: false)
        nav.pushViewController(licence, animated: false)
        nav.pushViewController(appearance, animated: false)
        nav.view.layoutIfNeeded()
        XCTAssertEqual(root.view.backgroundColor, dark.canvas.uiColor)

        SettingsThemeRefresh.apply(light, to: nav)
        nav.view.layoutIfNeeded()

        for page in [root, appearance, help] as [SettingsListViewController] {
            let name = "\(type(of: page))"
            XCTAssertEqual(page.theme, light, name)
            XCTAssertEqual(page.view.backgroundColor, light.surfaceRaised.uiColor, "\(name) page")
            XCTAssertEqual(page.tableView.backgroundColor, light.surfaceRaised.uiColor, "\(name) table")
            XCTAssertEqual(page.tableView.separatorColor, light.hairline.uiColor, "\(name) separators")
        }
        // The page on screen redraws its cards and text at once.
        XCTAssertEqual(cardColor(appearance), light.raised.uiColor)
        XCTAssertEqual(appearance.tableView.visibleCells.first?.textLabel?.textColor, light.text.uiColor)
        // Pages under it are right when the user goes back.
        nav.popToRootViewController(animated: false)
        nav.view.layoutIfNeeded()
        XCTAssertEqual(cardColor(root), light.raised.uiColor)
        XCTAssertEqual(root.tableView.visibleCells.first?.textLabel?.textColor, light.text.uiColor)
        let sidebar = try XCTUnwrap(find("settings.sidebar", in: root.view))
        XCTAssertEqual(sidebar.backgroundColor, light.sidebar.uiColor)
        XCTAssertEqual(licence.view.backgroundColor, light.canvas.uiColor)
    }

    // MARK: C1③④⑤ chrome

    func testSidebarDrawsOnlyItsTrailingEdge() async throws {
        let root = await makeRoot(theme: .appLight)
        HostRender.host(root, size: HostRender.Device.iPad.size, theme: .light)
        let sidebar = try XCTUnwrap(find("settings.sidebar", in: root.view))
        XCTAssertEqual(sidebar.layer.borderWidth, 0, "no frame on all four sides")
        let edge = try XCTUnwrap(find("settings.sidebar.edge", in: sidebar))
        XCTAssertEqual(edge.frame.maxX, sidebar.bounds.maxX, accuracy: 0.5)
        XCTAssertLessThanOrEqual(edge.frame.width, 1)
        XCTAssertEqual(edge.frame.height, sidebar.bounds.height, accuracy: 0.5)
    }

    func testOnlyTheRootUsesALargeTitle() async throws {
        let root = await makeRoot(theme: .appLight)
        let pages: [UIViewController] = [
            AppearanceViewController(theme: .appLight, model: await appearanceModel()),
            LicencesViewController(theme: .appLight, licences: []),
            LicenceDetailViewController(theme: .appLight, entry: LicenceEntry(name: "libssh2", text: "BSD")),
            PairedDevicesViewController(theme: .appLight, model: nil, onClose: {}),
            SettingsPlaceholderViewController(theme: .appLight, title: "Terminal", message: "Later."),
        ]
        let nav = UINavigationController(rootViewController: root)
        HostRender.host(nav, size: HostRender.Device.iPhone.size, theme: .light)
        XCTAssertEqual(root.navigationItem.largeTitleDisplayMode, .always)
        for page in pages {
            nav.pushViewController(page, animated: false)
            nav.view.layoutIfNeeded()
            XCTAssertEqual(page.navigationItem.largeTitleDisplayMode, .never, "\(type(of: page))")
            nav.popViewController(animated: false)
        }
    }

    func testKeysRowUsesTheNameOfThePageItOpens() async throws {
        let root = await makeRoot(theme: .appLight)
        HostRender.host(root, size: CGSize(width: 393, height: 1200), theme: .light)
        let row = try XCTUnwrap(find("settings.row.deviceKeys", in: root.view) as? UITableViewCell)
        XCTAssertEqual(row.textLabel?.text, "SSH Keys")
        XCTAssertEqual(row.accessibilityLabel, "SSH Keys")
    }

    // MARK: C7 paired devices, licence text

    private func pairing(_ profile: String, thisPhone: Bool) -> JSONValue {
        .object([
            "profile": .string(profile), "lane": .string("production"), "private": .bool(false),
            "created": .string("2026-10-12T08:00:00Z"), "last": .null, "thisPhone": .bool(thisPhone),
        ])
    }

    func testPairedDevicesSwipeOffersRemoveAndKeepsTheBackButton() throws {
        let report = try XCTUnwrap(HostPairingsReport.parse(
            ["pairings": .array([pairing("own", thisPhone: true), pairing("other", thisPhone: false)])],
            hostId: "host-1", ownProfile: "own", afterNewPairing: false))
        let sheet = try XCTUnwrap(HostPairingsSheetModel(
            report: report, hostName: "Mac mini", now: Date(timeIntervalSince1970: 1_700_000_000),
            onRetire: { _ in report }))
        var closed = 0
        let vc = PairedDevicesViewController(theme: .appLight, model: sheet, onClose: { closed += 1 })
        let nav = UINavigationController(rootViewController: UIViewController())
        nav.pushViewController(vc, animated: false)
        HostRender.host(nav, size: HostRender.Device.iPhone.size, theme: .light)

        XCTAssertNil(vc.navigationItem.leftBarButtonItem, "the system Back button stays")
        XCTAssertFalse(vc.navigationItem.hidesBackButton)
        let swipe = try XCTUnwrap(
            vc.tableView.delegate?.tableView?(
                vc.tableView, trailingSwipeActionsConfigurationForRowAt: IndexPath(row: 0, section: 0)),
            "swipe-to-remove uses the delegate method UIKit calls")
        XCTAssertEqual(swipe.actions.map(\.title), ["Remove"])
        XCTAssertEqual(swipe.actions.first?.style, .destructive)
        // Leaving with Back keeps every pairing, as "Keep all" did.
        nav.popViewController(animated: false)
        vc.viewWillDisappear(false)
        XCTAssertTrue(sheet.isClosed)
        XCTAssertEqual(closed, 0, "Back already left the page; no second pop")
    }

    func testLicenceTextFollowsDynamicType() throws {
        func pointSize(_ category: UIContentSizeCategory) -> CGFloat {
            let vc = LicenceDetailViewController(theme: .appLight, entry: LicenceEntry(name: "libssh2", text: "BSD"))
            HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .light, contentSizeCategory: category)
            return vc.textFont?.pointSize ?? 0
        }
        XCTAssertGreaterThan(pointSize(.accessibilityExtraLarge), pointSize(.large) + 4)
    }

    // MARK: C6 notifications

    func testNotificationHostActionRowsUseBodyText() throws {
        let model = NotificationSettingsModel(
            hosts: [NotificationHostInput(id: "ready-host", name: "Ready host")], freeTier: false, hasPro: true,
            requiresInvitation: false, configured: true, hasCredentials: true,
            initialStatuses: ["ready-host": .ready], actions: NotificationSettingsActions())
        let vc = NotificationHostViewController(theme: .appLight, model: model, hostId: "ready-host")
        let nav = UINavigationController(rootViewController: UIViewController())
        nav.pushViewController(vc, animated: false)
        HostRender.host(nav, size: HostRender.Device.iPhone.size, theme: .light)
        XCTAssertEqual(vc.navigationItem.largeTitleDisplayMode, .never)
        let check = try XCTUnwrap(find("notifications.check.ready-host", in: vc.view) as? UITableViewCell)
        let config = try XCTUnwrap(check.contentConfiguration as? UIListContentConfiguration)
        XCTAssertEqual(config.textProperties.font.pointSize, ShinTypography.font(for: .body, category: .large).pointSize)
        XCTAssertEqual(check.backgroundConfiguration?.backgroundColor, ShinTheme.appLight.raised.uiColor)
    }
}
#endif
