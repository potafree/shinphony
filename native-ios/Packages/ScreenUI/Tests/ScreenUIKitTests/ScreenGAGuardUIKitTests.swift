#if canImport(UIKit)
import Foundation
import HostRender
import ShinDesign
import ShinphonyRemoteScreen
import UIKit
import XCTest
@testable import ScreenUI

/// Collects every user-visible string under a view: labels, button titles, menus, bar items, list cells.
@MainActor
enum ScreenGAStrings {
    /// Whole words only: "label" or "available" are not "lab".
    static let forbidden = try! NSRegularExpression(
        pattern: #"\b(beta|lab|experimental|testflight)\b"#, options: [.caseInsensitive])

    static func offending(_ texts: [String]) -> [String] {
        texts.filter { text in
            forbidden.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
        }
    }

    static func collect(_ controller: UIViewController) -> [String] {
        var out: [String] = []
        let items = [controller.title, controller.navigationItem.title].compactMap { $0 }
        out.append(contentsOf: items)
        let barItems = (controller.navigationItem.leftBarButtonItems ?? []) + (controller.navigationItem.rightBarButtonItems ?? [])
        for item in barItems {
            out.append(contentsOf: [item.title, item.accessibilityLabel].compactMap { $0 })
            if let menu = item.menu { out.append(contentsOf: menuTitles(menu)) }
        }
        if let view = controller.viewIfLoaded { out.append(contentsOf: collect(view)) }
        return out
    }

    static func collect(_ root: UIView) -> [String] {
        var out: [String] = []
        if let label = root as? UILabel, let text = label.text { out.append(text) }
        if let button = root as? UIButton {
            out.append(contentsOf: [button.currentTitle, button.configuration?.title].compactMap { $0 })
            if let menu = button.menu { out.append(contentsOf: menuTitles(menu)) }
        }
        if let cell = root as? UITableViewCell, let config = cell.contentConfiguration as? UIListContentConfiguration {
            out.append(contentsOf: [config.text, config.secondaryText].compactMap { $0 })
        }
        if let a11y = root.accessibilityLabel { out.append(a11y) }
        for child in root.subviews { out.append(contentsOf: collect(child)) }
        return out.filter { !$0.isEmpty }
    }

    static func menuTitles(_ menu: UIMenu) -> [String] {
        var out = [menu.title]
        for child in menu.children {
            if let sub = child as? UIMenu {
                out.append(contentsOf: menuTitles(sub))
            } else if let action = child as? UIAction {
                out.append(action.title)
            }
        }
        return out.filter { !$0.isEmpty }
    }
}

@MainActor
final class ScreenGAGuardTests: XCTestCase {
    private let opaqueGlass = ShinGlassEnvironment(glassAvailable: false, reduceTransparency: false, increaseContrast: false)

    private func find(_ root: UIView, _ identifier: String) -> UIView? {
        if root.accessibilityIdentifier == identifier { return root }
        for child in root.subviews {
            if let found = find(child, identifier) { return found }
        }
        return nil
    }

    private func waitUntil(timeout: TimeInterval = 3.0, _ condition: @escaping @MainActor () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline {
                XCTFail("Timed out waiting for UIKit condition")
                return
            }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    private func makeConnected(
        platform uname: String?
    ) async throws -> (GAFakeTransport, ScreenSessionController, ScreenViewController) {
        let transport = GAFakeTransport()
        let controller = ScreenSessionController(
            serverName: "Studio",
            hostPlatform: uname,
            networkMonitor: ManualScreenNetworkMonitor(),
            dialer: { ScreenDialEndpoint(transport: transport, token: "tok") }
        )
        let vc = ScreenViewController(controller: controller, theme: .appDark, glassEnvironment: opaqueGlass)
        controller.connect()
        try await waitUntil { !transport.sent.isEmpty }
        transport.push(.welcome(version: 1, width: 1440, height: 900, codec: .hevc))
        try await waitUntil { controller.state == .connected }
        if let frame = ScreenPixelFrame.makeSyntheticDesktop(width: 1440, height: 900) {
            controller.presentSyntheticFrame(frame)
        }
        return (transport, controller, vc)
    }

    // MARK: - L1-D

    func testInputBlockedBannerUsesPlatformAccurateCopy() async throws {
        let expected: [(String, String)] = [
            ("Darwin", "Secure Input is on at the Mac"),
            ("Windows", "An administrator window is in front; control is blocked"),
            ("Linux", "Desktop input is blocked by a system prompt or permission policy")
        ]
        for (uname, text) in expected {
            let (transport, controller, vc) = try await makeConnected(platform: uname)
            transport.push(.inputBlocked(true))
            try await waitUntil { controller.isInputBlocked }
            HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
            let banner = try XCTUnwrap(find(vc.view, "screen.inputBlockedBanner"))
            XCTAssertFalse(banner.isHidden, uname)
            let labels = ScreenGAStrings.collect(banner)
            XCTAssertTrue(labels.contains(text), "\(uname): \(labels)")
            controller.close()
        }
    }

    func testHostStatusSheetLinuxPermissionsAndHeadlessGuidance() throws {
        let portalMissing = HookScreenStatus(
            installed: true, running: true, enabled: true, screenPermission: false, inputPermission: false,
            desktop: "active", ports: [47310]
        )
        let linux = ScreenHostStatusViewController(
            hostName: "kubuntu",
            platform: .linux,
            status: HookAppStatus(state: .needsGrants, version: "0.5.0", screenStatus: portalMissing)
        )
        HostRender.host(UINavigationController(rootViewController: linux), size: HostRender.Device.iPhone.size, theme: .dark)
        let linuxText = ScreenGAStrings.collect(linux).joined(separator: "\n")
        XCTAssertFalse(linuxText.contains("Mac"), linuxText)
        XCTAssertFalse(linuxText.contains("Screen Recording"), linuxText)
        XCTAssertFalse(linuxText.contains("Accessibility"), linuxText)
        XCTAssertTrue(linuxText.contains("Desktop Portal"), linuxText)

        let headless = HookScreenStatus(
            installed: false, running: false, enabled: false, screenPermission: false, inputPermission: false,
            desktop: "none", ports: []
        )
        let server = ScreenHostStatusViewController(
            hostName: "review-server",
            platform: .linux,
            status: HookAppStatus(state: .notInstalled, screenStatus: headless)
        )
        HostRender.host(UINavigationController(rootViewController: server), size: HostRender.Device.iPhone.size, theme: .dark)
        let serverText = ScreenGAStrings.collect(server).joined(separator: "\n")
        XCTAssertTrue(
            serverText.contains(
                "Remote screen requires a desktop session running the Shinphony Hook App on macOS, Windows, or Linux. "
                    + "Headless SSH servers continue to work for Terminal, Files, and Git."),
            serverText
        )

        let mac = ScreenHostStatusViewController(
            hostName: "Studio Mac",
            platform: .macOS,
            status: HookAppStatus(state: .needsGrants, version: "0.5.0", screenStatus: portalMissing)
        )
        HostRender.host(UINavigationController(rootViewController: mac), size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertTrue(ScreenGAStrings.collect(mac).joined(separator: "\n").contains("Screen Recording"))
    }

    // MARK: - L1-E

    func testZeroBetaOrLabStringsInShippingRemoteScreenUI() async throws {
        var offending: [String] = []

        // ScreenViewController: closed, connecting, live, input blocked, locked, secure, failed.
        let idle = ScreenSessionController(
            serverName: "Studio", networkMonitor: ManualScreenNetworkMonitor(),
            dialer: { throw ScreenHostHandoffError("unreachable") }
        )
        let closedVC = ScreenViewController(controller: idle, theme: .appDark, glassEnvironment: opaqueGlass)
        HostRender.host(closedVC, size: HostRender.Device.iPhone.size, theme: .dark)
        offending += ScreenGAStrings.offending(ScreenGAStrings.collect(closedVC))

        let pending = GAFakeTransport()
        let connecting = ScreenSessionController(
            serverName: "Studio", networkMonitor: ManualScreenNetworkMonitor(),
            dialer: { ScreenDialEndpoint(transport: pending, token: "tok") }
        )
        let connectingVC = ScreenViewController(controller: connecting, theme: .appDark, glassEnvironment: opaqueGlass)
        connecting.connect()
        try await waitUntil { !pending.sent.isEmpty }
        HostRender.host(connectingVC, size: HostRender.Device.iPhone.size, theme: .dark)
        offending += ScreenGAStrings.offending(ScreenGAStrings.collect(connectingVC))
        connecting.close()

        for uname in ["Darwin", "Windows", "Linux"] {
            let (transport, controller, vc) = try await makeConnected(platform: uname)
            HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
            offending += ScreenGAStrings.offending(ScreenGAStrings.collect(vc))
            transport.push(.inputBlocked(true))
            try await waitUntil { controller.isInputBlocked }
            HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .light)
            offending += ScreenGAStrings.offending(ScreenGAStrings.collect(vc))
            for (wire, state) in [(ScreenHostDesktopState.locked, ScreenDesktopState.locked), (.secure, .secure)] {
                transport.push(.desktopState(wire))
                try await waitUntil { controller.desktopState == state }
                HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
                offending += ScreenGAStrings.offending(ScreenGAStrings.collect(vc))
            }
            transport.push(.bye(reason: .permissionMissing, detail: ""))
            try await waitUntil {
                if case .failed = controller.state { return true }
                return false
            }
            HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
            offending += ScreenGAStrings.offending(ScreenGAStrings.collect(vc))
            controller.close()
        }

        // ScreenHostStatusViewController: every Hook App state on every platform, plus busy and outcome rows.
        let running = HookScreenStatus(
            installed: true, running: true, enabled: true, screenPermission: true, inputPermission: false,
            desktop: "active", ports: [47310]
        )
        for platform in ScreenHostPlatform.allCases {
            for state in HookAppState.allCases {
                let sheet = ScreenHostStatusViewController(
                    hostName: "Studio",
                    platform: platform,
                    status: HookAppStatus(state: state, version: "0.5.0", availableVersion: "0.5.1", screenStatus: running)
                )
                HostRender.host(UINavigationController(rootViewController: sheet), size: HostRender.Device.iPhone.size, theme: .dark)
                offending += ScreenGAStrings.offending(ScreenGAStrings.collect(sheet))
            }
        }

        XCTAssertEqual(offending, [], "shipping Remote screen UI must not say Beta / Lab / Experimental / TestFlight")
    }

    // MARK: - Tier A renders (3-platform status sheet, Linux headless, Linux input blocked)

    func testHostRendersThreePlatformStatusSheetsAndLinuxBanner() async throws {
        let portalMissing = HookScreenStatus(
            installed: true, running: true, enabled: true, screenPermission: false, inputPermission: false,
            desktop: "active", ports: [47310]
        )
        let headless = HookScreenStatus(
            installed: false, running: false, enabled: false, screenPermission: false, inputPermission: false,
            desktop: "none", ports: []
        )
        let scenes: [(String, String, ScreenHostPlatform, HookAppStatus)] = [
            ("ga-status-macos-grants", "Studio Mac", .macOS, HookAppStatus(state: .needsGrants, version: "0.5.0", screenStatus: portalMissing)),
            ("ga-status-windows-grants", "Gaming PC", .windows, HookAppStatus(state: .needsGrants, version: "0.5.0", screenStatus: portalMissing)),
            ("ga-status-linux-portal", "kubuntu", .linux, HookAppStatus(state: .needsGrants, version: "0.5.0", screenStatus: portalMissing)),
            ("ga-status-linux-headless", "review-server", .linux, HookAppStatus(state: .notInstalled, screenStatus: headless))
        ]
        var rendered = 0
        for (themeName, shinTheme, hostTheme) in [("dark", ShinTheme.appDark, HostRender.Theme.dark), ("light", .appLight, .light)] {
            for (name, host, platform, status) in scenes {
                let sheet = ScreenHostStatusViewController(hostName: host, platform: platform, status: status, theme: shinTheme)
                let png = try HostRender.png(
                    of: UINavigationController(rootViewController: sheet), size: HostRender.Device.iPhone.size, theme: hostTheme)
                XCTAssertGreaterThan(png.count, 4_000)
                if let directory = HostRender.outputDirectory {
                    try HostRender.write(png, name: "\(name)-\(themeName)", to: directory)
                }
                rendered += 1
            }
        }
        let (transport, controller, vc) = try await makeConnected(platform: "Linux")
        transport.push(.inputBlocked(true))
        try await waitUntil { controller.isInputBlocked }
        let png = try HostRender.png(of: vc, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertGreaterThan(png.count, 4_000)
        if let directory = HostRender.outputDirectory {
            try HostRender.write(png, name: "ga-screen-linux-input-blocked-dark", to: directory)
        }
        rendered += 1
        controller.close()
        print("SCREEN_GA_RENDERS rendered=\(rendered)")
        XCTAssertEqual(rendered, 9)
    }

    // MARK: - U24 wiring seam

    func testControlChangesAreReportedForU24Persistence() async throws {
        let (_, controller, vc) = try await makeConnected(platform: "Darwin")
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        var reported: [(ScreenInputMode, ScreenQualityChoice)] = []
        vc.onControlsChanged = { mode, quality in reported.append((mode, quality)) }

        vc.controlsController.setInputMode(.directTouch)
        vc.controlsController.selectQuality(.balanced)
        vc.controlsController.setKeyStripVisible(true) // not a U24 setting: no report

        XCTAssertEqual(reported.count, 2, "\(reported)")
        XCTAssertEqual(reported.first?.0, .directTouch)
        XCTAssertEqual(reported.first?.1, .auto)
        XCTAssertEqual(reported.last?.0, .directTouch)
        XCTAssertEqual(reported.last?.1, .balanced)
        controller.close()
    }
}

private final class GAFakeTransport: ScreenByteTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var onReceive: (@Sendable (Data) -> Void)?
    private var bytes: [Data] = []
    private var closed = false

    var sent: [Data] { lock.withLock { bytes } }

    func start(onReceive: @escaping @Sendable (Data) -> Void, onClose: @escaping @Sendable (String?) -> Void) {
        lock.withLock { self.onReceive = onReceive }
    }

    func send(_ data: Data) {
        lock.withLock { if !closed { bytes.append(data) } }
    }

    func close() {
        lock.withLock {
            closed = true
            onReceive = nil
        }
    }

    func push(_ message: ScreenHostMessage) {
        let cb = lock.withLock { closed ? nil : onReceive }
        cb?(message.encoded())
    }
}
#endif
