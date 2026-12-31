import Foundation
#if canImport(UIKit)
import HostRender
import ServerUI
import ShinDesign
import UIKit
import XCTest

@MainActor
final class HostKeySetupUIKitTests: XCTestCase {
    private func findViews(in root: UIView, identifier: String) -> [UIView] {
        var found: [UIView] = []
        if root.accessibilityIdentifier == identifier { found.append(root) }
        for subview in root.subviews { found += findViews(in: subview, identifier: identifier) }
        return found
    }

    private func findView(in root: UIView, identifier: String) -> UIView? {
        findViews(in: root, identifier: identifier).first
    }

    private func findCell(in root: UIView, identifier: String) -> UITableViewCell? {
        findView(in: root, identifier: identifier) as? UITableViewCell
    }

    private func listConfig(_ cell: UITableViewCell) throws -> UIListContentConfiguration {
        try XCTUnwrap(cell.contentConfiguration as? UIListContentConfiguration)
    }

    private func snapshot(
        loginMethod: HostLoginMethod = .password,
        usesDeviceKey: Bool = false,
        supported: Bool = true,
        deviceKeyName: String? = "iPhone key",
        name: String = "Studio Mac mini",
        routes: [HostKeyRouteNode] = []
    ) -> HostKeySetupSnapshot {
        HostKeySetupSnapshot(
            id: "studio",
            name: name,
            loginMethod: loginMethod,
            usesDeviceKey: usesDeviceKey,
            supported: supported,
            biometricName: "Face ID",
            deviceKeyName: deviceKeyName,
            routes: routes)
    }

    private func hostedNav(_ vc: UIViewController) -> UINavigationController {
        let nav = UINavigationController(rootViewController: UIViewController())
        nav.navigationBar.prefersLargeTitles = true
        nav.pushViewController(vc, animated: false)
        return nav
    }

    func testUnsupportedDeviceKeepsPasswordAndDisablesEnrollment() throws {
        var enrollCalls = 0
        let vc = HostKeySetupViewController(
            theme: .shinphonyDark,
            snapshot: { self.snapshot(supported: false) },
            onEnroll: { enrollCalls += 1 },
            onConnectionSettings: {})
        _ = HostRender.host(hostedNav(vc), size: HostRender.Device.iPhone.size, theme: .dark)
        vc.view.layoutIfNeeded()

        let methodCell = try XCTUnwrap(findCell(in: vc.view, identifier: "host-key-setup.method-cell"))
        XCTAssertEqual(try listConfig(methodCell).secondaryText, "Password")
        let reason = try XCTUnwrap(findView(in: vc.view, identifier: "host-key-setup.unsupported-reason") as? UILabel)
        XCTAssertTrue(reason.text?.contains("supported physical iPhone or iPad") ?? false)
        XCTAssertTrue(reason.text?.contains("Password login stays available") ?? false)
        let enrollCell = try XCTUnwrap(findCell(in: vc.view, identifier: "host-key-setup.enroll-cell"))
        let enrollConfig = try listConfig(enrollCell)
        XCTAssertEqual(enrollConfig.text, "Set up device key")
        XCTAssertEqual(enrollConfig.textProperties.color, ShinTheme.shinphonyDark.textSecondary.uiColor)
        vc.activateEnrollment()
        XCTAssertEqual(enrollCalls, 0)
        XCTAssertEqual(vc.currentSnapshot.methodText, "Password")
    }

    /// NR-99b r3: a device without a Secure Enclave says that, not "set up Face ID", and offers no setup.
    func testNoSecureEnclaveShowsItsOwnReason() throws {
        let reasonText = "This device has no Secure Enclave, so it can't keep a device key. Password login stays available for this computer."
        let snap = HostKeySetupSnapshot(id: "studio", name: "Studio", loginMethod: .password, usesDeviceKey: false,
                                        supported: false, biometricName: "Face ID", deviceKeyName: nil,
                                        unavailableReason: reasonText)
        var enrollCalls = 0
        let vc = HostKeySetupViewController(theme: .shinphonyDark, snapshot: { snap }, onEnroll: { enrollCalls += 1 },
                                            onConnectionSettings: {})
        _ = HostRender.host(hostedNav(vc), size: HostRender.Device.iPhone.size, theme: .dark)
        vc.view.layoutIfNeeded()
        let reason = try XCTUnwrap(findView(in: vc.view, identifier: "host-key-setup.unsupported-reason") as? UILabel)
        XCTAssertEqual(reason.text, reasonText)
        XCTAssertEqual(snap.withDeviceKeyInUse().unsupportedReason, reasonText)
        vc.activateEnrollment()
        XCTAssertEqual(enrollCalls, 0)
    }

    func testCurrentPasswordProfileSupersedesStaleImportedKeyRoute() throws {
        let vc = HostKeySetupViewController(
            theme: .shinphonyDark,
            snapshot: { self.snapshot(loginMethod: .password, deviceKeyName: "iPhone key") },
            onEnroll: {},
            onConnectionSettings: {})
        _ = HostRender.host(hostedNav(vc), size: HostRender.Device.iPhone.size, theme: .dark)
        vc.view.layoutIfNeeded()

        XCTAssertEqual(vc.currentSnapshot.methodText, "Password")
        XCTAssertEqual(vc.title, "Studio Mac mini")
        XCTAssertNil(findCell(in: vc.view, identifier: "host-key-setup.computer-cell"))
        let enrollCell = try XCTUnwrap(findCell(in: vc.view, identifier: "host-key-setup.enroll-cell"))
        let enrollConfig = try listConfig(enrollCell)
        XCTAssertEqual(enrollConfig.text, "Set up device key")
        XCTAssertEqual(enrollConfig.textProperties.color, ShinTheme.shinphonyDark.accent.uiColor)
        let keyCell = try XCTUnwrap(findCell(in: vc.view, identifier: "host-key-setup.device-key-cell"))
        XCTAssertEqual(try listConfig(keyCell).secondaryText, "iPhone key")
    }

    func testReturningFromConnectionSettingsRereadsEligibilityWithoutChangingAuth() throws {
        var current = snapshot(loginMethod: .deviceKey, usesDeviceKey: true, deviceKeyName: "iPhone key")
        var enrollCalls = 0
        let vc = HostKeySetupViewController(
            theme: .shinphonyDark,
            snapshot: { current },
            onEnroll: { enrollCalls += 1 },
            onConnectionSettings: {
                // The settings page explicitly saved a password connection.
                current = self.snapshot(loginMethod: .password, usesDeviceKey: false, deviceKeyName: "iPhone key")
            })
        _ = HostRender.host(hostedNav(vc), size: HostRender.Device.iPhone.size, theme: .dark)
        vc.view.layoutIfNeeded()
        XCTAssertEqual(vc.currentSnapshot.methodText, "Device key")

        vc.activateConnectionSettings()
        vc.view.layoutIfNeeded()

        XCTAssertEqual(enrollCalls, 0)
        XCTAssertEqual(vc.currentSnapshot.loginMethod, .password)
        XCTAssertEqual(vc.currentSnapshot.methodText, "Password")
        let methodCell = try XCTUnwrap(findCell(in: vc.view, identifier: "host-key-setup.method-cell"))
        XCTAssertEqual(try listConfig(methodCell).secondaryText, "Password")
        let enrollCell = try XCTUnwrap(findCell(in: vc.view, identifier: "host-key-setup.enroll-cell"))
        XCTAssertEqual(try listConfig(enrollCell).text, "Set up device key")
    }

    func testNativeConsentCancelIsDistinctFromPublicKeyConsentCancel() throws {
        var thrown: HostKeySetupError = .nativeConsentCancelled(message: "Biometric confirmation cancelled. Retry when ready.")
        var enrollCalls = 0
        let vc = HostKeySetupViewController(
            theme: .shinphonyDark,
            snapshot: { self.snapshot() },
            onEnroll: {
                enrollCalls += 1
                throw thrown
            },
            onConnectionSettings: {})
        _ = HostRender.host(hostedNav(vc), size: HostRender.Device.iPhone.size, theme: .dark)
        vc.view.layoutIfNeeded()

        vc.activateEnrollment()
        vc.view.layoutIfNeeded()
        XCTAssertEqual(enrollCalls, 1)
        let messageCell = try XCTUnwrap(findCell(in: vc.view, identifier: "host-key-setup.message-cell"))
        let message = try listConfig(messageCell).text
        XCTAssertEqual(message, "Biometric confirmation cancelled. Retry when ready.")
        XCTAssertFalse(message?.contains("Setup cancelled") ?? true)
        XCTAssertEqual(vc.currentSnapshot.methodText, "Password")

        thrown = .publicKeyConsentCancelled
        vc.activateEnrollment()
        vc.view.layoutIfNeeded()
        let secondCell = try XCTUnwrap(findCell(in: vc.view, identifier: "host-key-setup.message-cell"))
        XCTAssertTrue((try listConfig(secondCell).text)?.contains("Setup cancelled") ?? false)
        XCTAssertEqual(vc.currentSnapshot.methodText, "Password")
    }

    func testLongRouteRowsKeepNameAndStatusAt320ptAnd2xText() throws {
        let longName = "A very long computer name for device key setup"
        let routes = [
            HostKeyRouteNode(id: "jump-one", name: longName, statusText: "Password"),
            HostKeyRouteNode(id: "studio", name: longName, statusText: "Password"),
        ]
        let vc = HostKeySetupViewController(
            theme: .solarizedLight,
            snapshot: { self.snapshot(name: longName, routes: routes) },
            onEnroll: {},
            onConnectionSettings: {})
        let nav = hostedNav(vc)
        _ = HostRender.host(nav, size: CGSize(width: 320, height: 2400), theme: .light, contentSizeCategory: .accessibilityExtraExtraExtraLarge)
        nav.beginAppearanceTransition(true, animated: false)
        nav.endAppearanceTransition()
        nav.view.layoutIfNeeded()

        XCTAssertEqual(vc.title, longName)
        for node in routes {
            let cell = try XCTUnwrap(findCell(in: vc.view, identifier: "host-key-setup.node.\(node.id)"))
            let config = try listConfig(cell)
            XCTAssertEqual(config.text, longName)
            XCTAssertEqual(config.secondaryText, "Password")
            XCTAssertGreaterThanOrEqual(cell.bounds.height, 44)
            XCTAssertLessThanOrEqual(cell.frame.maxX, 320)
        }
        let settingsCell = try XCTUnwrap(findCell(in: vc.view, identifier: "host-key-setup.connection-settings"))
        XCTAssertEqual(try listConfig(settingsCell).text, "Connection settings")
        XCTAssertEqual(settingsCell.accessoryType, .disclosureIndicator)
        XCTAssertGreaterThanOrEqual(settingsCell.bounds.height, 44)
        XCTAssertFalse(vc.view.hasAmbiguousLayout)
        // Every visible text label wraps on words (never truncates a word).
        for view in findViews(in: vc.view, identifier: "host-key-setup.section-header") {
            guard let label = view as? UILabel else { continue }
            XCTAssertEqual(label.numberOfLines, 0)
            XCTAssertEqual(label.font.fontDescriptor.symbolicTraits.contains(.traitBold), false)
        }
    }

    func testSetupPagesRenderInNavigationController() throws {
        var written = 0
        func render(_ name: String, _ snap: HostKeySetupSnapshot, _ theme: ShinTheme, _ style: HostRender.Theme) throws {
            let vc = HostKeySetupViewController(theme: theme, snapshot: { snap }, onEnroll: {}, onConnectionSettings: {})
            let nav = hostedNav(vc)
            _ = HostRender.host(nav, size: HostRender.Device.iPhone.size, theme: style)
            nav.beginAppearanceTransition(true, animated: false)
            nav.endAppearanceTransition()
            nav.view.layoutIfNeeded()
            XCTAssertFalse(vc.view.hasAmbiguousLayout, name)
            XCTAssertEqual(vc.navigationItem.largeTitleDisplayMode, .always, name)
            XCTAssertEqual(vc.title, snap.name, name)
            let png = try HostRender.png(of: nav, size: HostRender.Device.iPhone.size, theme: style, contentSizeCategory: .large)
            XCTAssertGreaterThan(png.count, 1000, name)
            if let directory = HostRender.outputDirectory {
                try HostRender.write(png, name: "host-key-setup-\(name)", to: directory)
            }
            written += 1
        }
        let routes = [
            HostKeyRouteNode(id: "jump-one", name: "Build jump host", statusText: "Password"),
            HostKeyRouteNode(id: "studio", name: "Studio Mac mini", statusText: "Password"),
        ]
        try render("supported-dark", snapshot(routes: routes), .shinphonyDark, .dark)
        try render("supported-light", snapshot(routes: routes), .solarizedLight, .light)
        try render("unsupported-dark", snapshot(supported: false, routes: routes), .shinphonyDark, .dark)
        try render("unsupported-light", snapshot(supported: false, routes: routes), .solarizedLight, .light)
        // #723: the Face ID switch off, with the risk as the setup footer.
        let risk = "Without Face ID, anyone holding your unlocked iPhone can open Shinphony and connect with your keys. "
            + "Device keys never leave this iPhone. For more protection, turn this on, or lock the app "
            + "with iOS (touch and hold the icon › Require Face ID)."
        let faceIDOff = HostKeySetupSnapshot(id: "studio", name: "Studio Mac mini", loginMethod: .password,
                                             usesDeviceKey: false, supported: true, biometricName: "Face ID",
                                             deviceKeyName: nil, faceIDRiskText: risk)
        try render("faceid-off-dark", faceIDOff, .shinphonyDark, .dark)
        try render("faceid-off-light", faceIDOff, .solarizedLight, .light)
        // #723 round 2: passcode only, the switch on: why Face ID can't be used, and no setup.
        let unavailable = HostKeySetupSnapshot(
            id: "studio", name: "Studio Mac mini", loginMethod: .password, usesDeviceKey: false, supported: true,
            biometricName: "Face ID", deviceKeyName: nil, requiresFaceID: true, faceIDRiskText: risk,
            faceIDUnavailableReason: "Face ID isn't set up on this iPhone, so this key can't ask for it. Turn this "
                + "off, or set up Face ID in iOS Settings.")
        try render("faceid-unavailable-dark", unavailable, .shinphonyDark, .dark)
        try render("faceid-unavailable-light", unavailable, .solarizedLight, .light)

        // One 320 pt / 2x-text render with a jump host and a long computer name.
        let longName = "A very long computer name for device key setup"
        let tall = HostKeySetupViewController(
            theme: .shinphonyDark,
            snapshot: { self.snapshot(name: longName, routes: [HostKeyRouteNode(id: "jump-one", name: longName, statusText: "Password"), HostKeyRouteNode(id: "studio", name: longName, statusText: "Password")]) },
            onEnroll: {},
            onConnectionSettings: {})
        let tallNav = hostedNav(tall)
        _ = HostRender.host(tallNav, size: CGSize(width: 320, height: 2400), theme: .dark, contentSizeCategory: .accessibilityExtraExtraExtraLarge)
        tallNav.beginAppearanceTransition(true, animated: false)
        tallNav.endAppearanceTransition()
        tallNav.view.layoutIfNeeded()
        let png = try HostRender.png(of: tallNav, size: CGSize(width: 320, height: 2400), theme: .dark, contentSizeCategory: .accessibilityExtraExtraExtraLarge)
        XCTAssertGreaterThan(png.count, 1000)
        if let directory = HostRender.outputDirectory {
            try HostRender.write(png, name: "host-key-setup-320-ax3-dark", to: directory)
        }
        written += 1
        XCTAssertEqual(written, 9)
    }
}
#endif
