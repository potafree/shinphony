#if canImport(UIKit)
import CoreGraphics
import Foundation
import HostRender
import ShinDesign
import ShinphonyRemoteScreen
import UIKit
import XCTest
@testable import ScreenUI

/// #939 PR-A3 (OD-7, spec §6.3): the quiet Connection row and the UDP Acceleration switch in the status sheet, no
/// HUD clutter, and the dimmed frame hold during automatic retry 1. Tier A renders go to `HOSTRENDER_OUT`
/// (`build/ui-review/iter-20261222-132/pr-a3-udp-status/`).
@MainActor
final class ScreenTransportStatusUIKitTests: XCTestCase {
    private let opaqueGlass = ShinGlassEnvironment(glassAvailable: false, reduceTransparency: false, increaseContrast: false)

    private func find(_ root: UIView, _ identifier: String) -> UIView? {
        if root.accessibilityIdentifier == identifier { return root }
        for child in root.subviews {
            if let found = find(child, identifier) { return found }
        }
        return nil
    }

    private func cell(_ sheet: ScreenHostStatusViewController, _ id: String) -> UITableViewCell? {
        sheet.tableView.layoutIfNeeded()
        for section in 0..<sheet.tableView.numberOfSections {
            for row in 0..<sheet.tableView.numberOfRows(inSection: section) {
                let path = IndexPath(row: row, section: section)
                let cell = sheet.tableView.cellForRow(at: path)
                    ?? sheet.tableView.dataSource?.tableView(sheet.tableView, cellForRowAt: path)
                if cell?.accessibilityIdentifier == id { return cell }
            }
        }
        return nil
    }

    private func makeSheet(theme: ShinTheme = .appDark) -> ScreenHostStatusViewController {
        ScreenHostStatusViewController(
            hostName: "Studio Mac",
            platform: .macOS,
            status: HookAppStatus(state: .ready, version: "0.5.0"),
            theme: theme
        )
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

    private func export(_ data: Data, _ name: String) throws {
        guard let directory = HostRender.outputDirectory else { return }
        try HostRender.write(data, name: name, to: directory)
    }

    // MARK: Status sheet rows

    func testTransportRowsAreHiddenWhileNotConnected() {
        let sheet = makeSheet()
        sheet.onUDPAccelerationChanged = { _ in }
        HostRender.host(UINavigationController(rootViewController: sheet), size: HostRender.Device.iPhone.size)
        XCTAssertNil(cell(sheet, "screenHost.transport"))
        XCTAssertNil(cell(sheet, "screenHost.udpMode"))
    }

    func testConnectionRowShowsEachPathInNeutralSecondaryText() {
        let theme = ShinTheme.appDark
        let sheet = makeSheet(theme: theme)
        sheet.onUDPAccelerationChanged = { _ in }
        HostRender.host(UINavigationController(rootViewController: sheet), size: HostRender.Device.iPhone.size)
        let cases: [(ScreenTransportMode, String)] = [
            (.udpActive(rttMs: 18), "Direct (UDP) · 18 ms"),
            (.probingUDP, "SSH · Checking UDP…"),
            (.sshOnly, "SSH tunnel · 42 ms"),
            (.fallbackSSH(reason: .timeout), "SSH tunnel · 42 ms")
        ]
        for (mode, expected) in cases {
            sheet.updateTransport(ScreenTransportDisclosure(mode: mode, sshRttMs: 42), udpAccelerationEnabled: true)
            let row = cell(sheet, "screenHost.transport")
            let config = row?.contentConfiguration as? UIListContentConfiguration
            XCTAssertEqual(config?.text, "Connection")
            XCTAssertEqual(config?.secondaryText, expected)
            XCTAssertEqual(config?.secondaryTextProperties.color, theme.textSecondary.uiColor,
                           "\(mode): neutral, never warning/danger")
            XCTAssertNotEqual(config?.secondaryTextProperties.color, theme.warning.uiColor)
            XCTAssertEqual(row?.accessibilityLabel, "Connection, \(expected)")
        }
    }

    func testUDPAccelerationSwitchUsesTheNeutralTrackAndReportsTheChange() {
        let theme = ShinTheme.appDark
        let sheet = makeSheet(theme: theme)
        var changes: [Bool] = []
        sheet.onUDPAccelerationChanged = { changes.append($0) }
        sheet.updateTransport(ScreenTransportDisclosure(mode: .udpActive(rttMs: 18), sshRttMs: 42),
                              udpAccelerationEnabled: true)
        HostRender.host(UINavigationController(rootViewController: sheet), size: HostRender.Device.iPhone.size)
        let row = cell(sheet, "screenHost.udpMode")
        XCTAssertEqual((row?.contentConfiguration as? UIListContentConfiguration)?.text, "UDP Acceleration")
        let toggle = try? XCTUnwrap(row?.accessoryView as? ShinSwitch)
        XCTAssertEqual(toggle?.accessibilityIdentifier, "screenHost.udpMode.switch")
        XCTAssertEqual(toggle?.switchOn, true, "default on")
        XCTAssertEqual(toggle?.switchControl.onTintColor, theme.switchOnTint.uiColor)
        XCTAssertNotEqual(toggle?.switchControl.onTintColor, UIColor.systemGreen, "never platform green (D3)")
        XCTAssertGreaterThanOrEqual(toggle?.sizeThatFits(.zero).height ?? 0, 44)
        toggle?.tapForTesting()
        XCTAssertEqual(changes, [false])
        XCTAssertFalse(sheet.udpAccelerationEnabled)
    }

    func testUDPAccelerationRowNeedsAHandler() {
        let sheet = makeSheet()
        sheet.updateTransport(ScreenTransportDisclosure(mode: .sshOnly, sshRttMs: 42), udpAccelerationEnabled: true)
        HostRender.host(UINavigationController(rootViewController: sheet), size: HostRender.Device.iPhone.size)
        XCTAssertNotNil(cell(sheet, "screenHost.transport"))
        XCTAssertNil(cell(sheet, "screenHost.udpMode"))
    }

    // MARK: Live binding (ScreenViewController → sheet → controller)

    private func makeLive(theme: ShinTheme = .appDark, autoReconnect: ScreenAutoReconnectPolicy = .disabled,
                          transport: TransportTestFake = TransportTestFake(),
                          dialer: ScreenSessionController.Dialer? = nil)
        async throws -> (TransportTestFake, ScreenSessionController, ScreenViewController) {
        let controller = ScreenSessionController(
            serverName: "Studio Mac",
            autoReconnect: autoReconnect,
            networkMonitor: ManualScreenNetworkMonitor(),
            dialer: dialer ?? { ScreenDialEndpoint(transport: transport, token: "tok") }
        )
        let vc = ScreenViewController(controller: controller, theme: theme, glassEnvironment: opaqueGlass)
        HostRender.host(vc, size: HostRender.Device.iPhone.size)
        controller.connect()
        try await waitUntil { transport.started }
        transport.push(.welcome(version: 1, width: 1440, height: 900, codec: .hevc))
        try await waitUntil { controller.state == .connected }
        if let frame = ScreenPixelFrame.makeSyntheticDesktop(width: 1440, height: 900) {
            controller.presentSyntheticFrame(frame)
        }
        return (transport, controller, vc)
    }

    func testBoundSheetFollowsTheSessionAndTheSwitchTurnsUDPOff() async throws {
        let (_, controller, vc) = try await makeLive()
        var persisted: [Bool] = []
        vc.onUDPAccelerationChanged = { persisted.append($0) }
        let sheet = makeSheet()
        vc.bindTransport(to: sheet)
        HostRender.host(UINavigationController(rootViewController: sheet), size: HostRender.Device.iPhone.size)
        let config = cell(sheet, "screenHost.transport")?.contentConfiguration as? UIListContentConfiguration
        XCTAssertEqual(config?.secondaryText, "SSH tunnel")
        sheet.udpAccelerationToggled(false)
        XCTAssertFalse(controller.udpAccelerationEnabled)
        XCTAssertEqual(persisted, [false])
        controller.close()
        XCTAssertNil(sheet.transport, "rows hide once the session is gone")
    }

    func testLiveHUDNeverMentionsTheTransport() async throws {
        let (_, controller, vc) = try await makeLive()
        let hud = try XCTUnwrap(find(vc.view, "screen.hud.label") as? UILabel)
        let text = hud.text ?? ""
        XCTAssertFalse(text.contains("UDP"), "HUD: \(text)")
        XCTAssertFalse(text.contains("SSH"), "HUD: \(text)")
        controller.close()
    }

    // MARK: OD-7 frame hold during automatic retry 1

    func testAutomaticRetryOneKeepsTheLastPictureDimmedUnderAReconnectingHUD() async throws {
        let first = TransportTestFake()
        let dials = TransportDialCounter()
        let (_, controller, vc) = try await makeLive(autoReconnect: .standard, transport: first, dialer: {
            if dials.next() == 1 { return ScreenDialEndpoint(transport: first, token: "tok") }
            try await Task.sleep(nanoseconds: 3_600_000_000_000)
            throw CancellationError()
        })
        first.drop()
        try await waitUntil {
            if case .reconnecting(1, _) = controller.state { return true }
            return false
        }
        XCTAssertTrue(controller.isAutomaticRetry)
        XCTAssertTrue(vc.isHoldingFrameForReconnect)
        let hud = try XCTUnwrap(find(vc.view, "screen.hud.label") as? UILabel)
        XCTAssertEqual(hud.text, "Reconnecting…")
        XCTAssertFalse(try XCTUnwrap(find(vc.view, "screen.hud")).isHidden)
        XCTAssertNotNil(controller.currentFrame, "the last CVPixelBuffer stays")
        let png = try HostRender.png(of: vc, size: HostRender.Device.iPhone.size, theme: .dark)
        try export(png, "pr-a3-reconnect-hold-iphone-dark")
        controller.close()
        XCTAssertFalse(vc.isHoldingFrameForReconnect)
    }

    func testFrameHoldEndsAfterItsLimitAndShowsTheReconnectingPage() async throws {
        let first = TransportTestFake()
        let dials = TransportDialCounter()
        let (_, controller, vc) = try await makeLive(autoReconnect: .standard, transport: first, dialer: {
            if dials.next() == 1 { return ScreenDialEndpoint(transport: first, token: "tok") }
            try await Task.sleep(nanoseconds: 3_600_000_000_000)
            throw CancellationError()
        })
        vc.reconnectHoldLimit = 0.1
        first.drop()
        try await waitUntil { vc.isHoldingFrameForReconnect }
        try await waitUntil { !vc.isHoldingFrameForReconnect }
        if case .reconnecting(1, _) = controller.state {} else { XCTFail("still retry 1: \(controller.state)") }
        controller.close()
    }

    func testUserReconnectAfterAFailureShowsTheProgressPageNotAStalePicture() async throws {
        let (transport, controller, vc) = try await makeLive()
        transport.drop()
        try await waitUntil { if case .failed = controller.state { return true } else { return false } }
        controller.reconnect()
        XCTAssertFalse(controller.isAutomaticRetry)
        XCTAssertFalse(vc.isHoldingFrameForReconnect)
        controller.close()
    }

    // MARK: Tier A renders

    func testHostRendersTransportStatusScenes() throws {
        let themes: [(String, ShinTheme, HostRender.Theme)] = [("dark", .appDark, .dark), ("light", .appLight, .light)]
        let scenes: [(String, ScreenTransportMode, Bool)] = [
            ("udp-active", .udpActive(rttMs: 18), true),
            ("probing", .probingUDP, true),
            ("ssh-tunnel", .fallbackSSH(reason: .timeout), true),
            ("ssh-only-switch-off", .sshOnly, false)
        ]
        let devices: [(String, CGSize)] = [("iphone", HostRender.Device.iPhone.size), ("ipad", HostRender.Device.iPad.size)]
        var rendered = 0
        for (themeName, theme, hostTheme) in themes {
            for (sceneName, mode, enabled) in scenes {
                for (deviceName, size) in devices {
                    let sheet = makeSheet(theme: theme)
                    sheet.onUDPAccelerationChanged = { _ in }
                    sheet.updateTransport(ScreenTransportDisclosure(mode: mode, sshRttMs: 42),
                                          udpAccelerationEnabled: enabled)
                    let nav = UINavigationController(rootViewController: sheet)
                    let png = try HostRender.png(of: nav, size: size, theme: hostTheme)
                    XCTAssertGreaterThan(png.count, 5_000)
                    try export(png, "screen-host-status-\(sceneName)-\(deviceName)-\(themeName)")
                    rendered += 1
                }
            }
            // AX3: the rows wrap instead of truncating.
            let sheet = makeSheet(theme: theme)
            sheet.onUDPAccelerationChanged = { _ in }
            sheet.updateTransport(ScreenTransportDisclosure(mode: .udpActive(rttMs: 18), sshRttMs: 42),
                                  udpAccelerationEnabled: true)
            let nav = UINavigationController(rootViewController: sheet)
            let png = try HostRender.png(of: nav, size: HostRender.Device.iPhone.size, theme: hostTheme,
                                         contentSizeCategory: .accessibilityExtraLarge)
            try export(png, "screen-host-status-udp-active-iphone-\(themeName)-ax3")
            rendered += 1
            for id in ["screenHost.transport", "screenHost.udpMode"] {
                let row = try XCTUnwrap(cell(sheet, id), id)
                XCTAssertGreaterThanOrEqual(row.bounds.height, 44, "\(id) at AX3")
            }
        }
        XCTAssertEqual(rendered, 18)
        print("SCREEN_UDP_STATUS renders=\(rendered)")
    }
}

final class TransportDialCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func next() -> Int { lock.withLock { count += 1; return count } }
}

final class TransportTestFake: ScreenByteTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var onReceive: (@Sendable (Data) -> Void)?
    private var onClose: (@Sendable (String?) -> Void)?
    private var closed = false

    var started: Bool { lock.withLock { onReceive != nil } }

    func start(onReceive: @escaping @Sendable (Data) -> Void, onClose: @escaping @Sendable (String?) -> Void) {
        lock.withLock {
            self.onReceive = onReceive
            self.onClose = onClose
        }
    }

    func send(_ data: Data) {}

    func close() {
        lock.withLock {
            closed = true
            onReceive = nil
            onClose = nil
        }
    }

    func push(_ message: ScreenHostMessage) {
        let callback = lock.withLock { closed ? nil : onReceive }
        callback?(message.encoded())
    }

    func drop() {
        let callback: (@Sendable (String?) -> Void)? = lock.withLock {
            guard !closed else { return nil }
            closed = true
            return onClose
        }
        callback?(nil)
    }
}
#endif
