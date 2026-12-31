#if canImport(UIKit)
import CoreGraphics
import Foundation
import HostRender
import ShinDesign
import ShinphonyRemoteScreen
import UIKit
import XCTest
@testable import ScreenUI

/// PR-A4 (`iter-20261221-131`, L3.1): the 8 deterministic Remote Screen UI Atlas scenes, host-rendered across
/// iPhone / iPad / Duo in Dark + Light, audited at AX3, plus the Duo hinge clearance of the floating overlays.
///
/// The scenes are built here from the same fixtures `native-ios/App/DebugAtlasScenes.swift` mounts in the app.
@MainActor
final class ScreenAtlasAndHingeUIKitTests: XCTestCase {
    private let opaqueGlass = ShinGlassEnvironment(glassAvailable: false, reduceTransparency: false, increaseContrast: false)

    /// Duo unfolded (`ShellLayout`: 951 x 669); the hinge band is 455.5 ..< 495.5 in view coordinates.
    private static let duoSize = CGSize(width: 951, height: 669)
    private static let duoFold = CGRect(x: 455.5, y: 0, width: 40, height: 669)

    private static let sceneIDs = [
        "screen-live-toolbar",
        "screen-live-keystrip-keyboard",
        "screen-zoom-region-magnifier",
        "screen-connecting-reconnecting",
        "screen-error-disconnected",
        "screen-desktop-locked-and-input-blocked",
        "screen-host-status-ready",
        "screen-host-status-setup-gap"
    ]

    private struct Device {
        let name: String
        let size: CGSize
        let folds: [CGRect]
    }

    private static let devices = [
        Device(name: "iphone", size: HostRender.Device.iPhone.size, folds: []),
        Device(name: "ipad", size: HostRender.Device.iPad.size, folds: []),
        Device(name: "duo", size: duoSize, folds: [duoFold])
    ]

    // MARK: - Fixtures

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

    private func makeController(
        platform: String? = "Darwin",
        dialer: ScreenSessionController.Dialer? = nil,
        transport: AtlasFakeTransport
    ) -> ScreenSessionController {
        ScreenSessionController(
            serverName: "Studio Mac",
            hostPlatform: platform,
            maxScreenSidePixels: 1704,
            autoReconnect: .disabled,
            networkMonitor: ManualScreenNetworkMonitor(),
            dialer: dialer ?? { ScreenDialEndpoint(transport: transport, token: "tok-atlas") }
        )
    }

    private func makeLive(
        platform: String? = "Darwin",
        theme: ShinTheme,
        size: CGSize = HostRender.Device.iPhone.size
    ) async throws -> (AtlasFakeTransport, ScreenSessionController, ScreenViewController) {
        let transport = AtlasFakeTransport()
        let controller = makeController(platform: platform, transport: transport)
        let vc = ScreenViewController(controller: controller, theme: theme, glassEnvironment: opaqueGlass)
        controller.connect()
        try await waitUntil { !transport.sent.isEmpty }
        transport.push(.welcome(version: 1, width: 1440, height: 900, codec: .hevc))
        try await waitUntil { controller.state == .connected }
        if let frame = ScreenPixelFrame.makeSyntheticDesktop(width: 1440, height: 900) {
            controller.presentSyntheticFrame(frame, cursor: ScreenCursorState(x: 720, y: 450, isVisible: true))
        }
        return (transport, controller, vc)
    }

    /// Mac Catalyst host tests cannot create a `UIWindow` (no NSApplication), so `view.keyboardLayoutGuide` — the
    /// controls stack's bottom anchor — collapses to y = 0 and the stack lands above the view. For renders only,
    /// slide it down to where a window would put it (above the keyboard, if one is up). Horizontal geometry, which
    /// is what the hinge checks, is untouched.
    private func settleHostedControlsForRender(_ vc: UIViewController, size: CGSize, keyboardHeight: CGFloat = 0) {
        vc.view.layoutIfNeeded()
        guard let stack = find(vc.view, "screen.controlsStack"), !stack.isHidden, stack.frame.maxY <= 0 else { return }
        let bottomInset = max(keyboardHeight, vc.view.safeAreaInsets.bottom) + 8
        stack.transform = CGAffineTransform(translationX: 0, y: size.height - bottomInset - stack.frame.maxY)
    }

    private func postKeyboard(height: CGFloat, in size: CGSize) {
        NotificationCenter.default.post(
            name: UIResponder.keyboardWillShowNotification,
            object: nil,
            userInfo: [
                UIResponder.keyboardFrameEndUserInfoKey: NSValue(cgRect: CGRect(x: 0, y: size.height - height, width: size.width, height: height)),
                UIResponder.keyboardAnimationDurationUserInfoKey: NSNumber(value: 0.0)
            ]
        )
    }

    /// Builds one atlas scene. `retain` keeps controllers and transports alive for the render.
    private func buildScene(
        _ id: String,
        device: Device,
        theme: ShinTheme,
        retain: inout [AnyObject]
    ) async throws -> UIViewController {
        switch id {
        case "screen-live-toolbar":
            let (transport, controller, vc) = try await makeLive(theme: theme, size: device.size)
            retain += [transport, controller]
            vc.folds = device.folds
            return vc
        case "screen-live-keystrip-keyboard":
            let (transport, controller, vc) = try await makeLive(theme: theme, size: device.size)
            retain += [transport, controller]
            vc.folds = device.folds
            HostRender.host(vc, size: device.size, theme: theme == .appLight ? .light : .dark)
            vc.controlsController.setKeyStripVisible(true)
            vc.controlsController.tapSpecialKey(.command)
            postKeyboard(height: 300, in: device.size)
            transport.push(.caret(x: 400, y: 820, width: 2, height: 14, source: 1))
            try await waitUntil { controller.caret != nil }
            return vc
        case "screen-zoom-region-magnifier":
            let (transport, controller, vc) = try await makeLive(theme: theme, size: device.size)
            retain += [transport, controller]
            vc.folds = device.folds
            transport.push(.region(x: 360, y: 225, width: 720, height: 450))
            if let whole = ScreenPixelFrame.makeSyntheticDesktop(width: 1440, height: 900),
               let region = ScreenPixelFrame.makeSyntheticDesktop(width: 720, height: 450) {
                controller.presentSyntheticFrame(
                    region, backdrop: whole, region: CGRect(x: 360, y: 225, width: 720, height: 450))
            }
            return vc
        case "screen-connecting-reconnecting":
            let transport = AtlasFakeTransport()
            let controller = makeController(dialer: {
                try await Task.sleep(nanoseconds: 3_600_000_000_000)
                throw CancellationError()
            }, transport: transport)
            let vc = ScreenViewController(controller: controller, theme: theme, glassEnvironment: opaqueGlass)
            controller.connect()
            try await waitUntil { if case .connecting = controller.state { return true } else { return false } }
            retain += [transport, controller]
            vc.folds = device.folds
            return vc
        case "screen-error-disconnected":
            let (transport, controller, vc) = try await makeLive(platform: "Linux", theme: theme, size: device.size)
            retain += [transport, controller]
            transport.push(.bye(reason: .hostStopped, detail: "no-desktop"))
            try await waitUntil { if case .failed = controller.state { return true } else { return false } }
            vc.folds = device.folds
            return vc
        case "screen-desktop-locked-and-input-blocked":
            let (transport, controller, vc) = try await makeLive(theme: theme, size: device.size)
            retain += [transport, controller]
            transport.push(.desktopState(.locked))
            transport.push(.inputBlocked(true))
            try await waitUntil { controller.desktopState == .locked && controller.isInputBlocked }
            vc.folds = device.folds
            return vc
        case "screen-host-status-ready":
            let status = HookScreenStatus(
                installed: true, running: true, enabled: true, screenPermission: true, inputPermission: true,
                desktop: "active", ports: [47310])
            let sheet = ScreenHostStatusViewController(
                hostName: "kubuntu", platform: .linux,
                status: HookAppStatus(state: .ready, version: "1.1.0+12", screenStatus: status), theme: theme)
            return UINavigationController(rootViewController: sheet)
        case "screen-host-status-setup-gap":
            let status = HookScreenStatus(
                installed: false, running: false, enabled: false, screenPermission: false, inputPermission: false,
                desktop: "none", ports: [])
            let sheet = ScreenHostStatusViewController(
                hostName: "review-server", platform: .linux,
                status: HookAppStatus(state: .notInstalled, screenStatus: status), theme: theme)
            return UINavigationController(rootViewController: sheet)
        default:
            XCTFail("unknown scene \(id)")
            return UIViewController()
        }
    }

    // MARK: - 1. Registered in page-map.json

    func testPageMapRegistersEightScreenScenesAndNoScreenUIExemptions() throws {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<6 { url.deleteLastPathComponent() }
        url.appendPathComponent("docs/ui-atlas/page-map.json")
        let data = try Data(contentsOf: url)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertTrue((json["domains"] as? [String] ?? []).contains("screen"))
        let scenes = (json["scenes"] as? [[String: Any]] ?? []).filter { $0["domain"] as? String == "screen" }
        XCTAssertEqual(scenes.compactMap { $0["id"] as? String }.sorted(), Self.sceneIDs.sorted())
        for scene in scenes {
            XCTAssertEqual(Set(scene["devices"] as? [String] ?? []), ["iphone", "ipad", "duo"], "\(scene["id"] ?? "")")
        }
        let exemptions = (json["exemptions"] as? [[String: Any]] ?? []).compactMap { $0["viewController"] as? String }
        XCTAssertEqual(exemptions.filter { $0.hasPrefix("ScreenUI.") }, [], "0 ScreenUI exemptions")
    }

    // MARK: - 2. 8 scenes x 3 devices x Dark/Light render + AX3 audit

    func testEightScenesRenderOnThreeDevicesInDarkAndLightWithAX3Audit() async throws {
        var rendered = 0
        var auditLines: [String] = []
        var violations: [String] = []
        for device in Self.devices {
            for (themeName, shinTheme, hostTheme) in [("dark", ShinTheme.appDark, HostRender.Theme.dark), ("light", .appLight, .light)] {
                for id in Self.sceneIDs {
                    var retain: [AnyObject] = []
                    let vc = try await buildScene(id, device: device, theme: shinTheme, retain: &retain)
                    HostRender.host(vc, size: device.size, theme: hostTheme)
                    settleHostedControlsForRender(
                        vc, size: device.size, keyboardHeight: id == "screen-live-keystrip-keyboard" ? 300 : 0)
                    let png = try HostRender.png(of: vc, size: device.size, theme: hostTheme)
                    XCTAssertGreaterThan(png.count, 4_000, "\(id) \(device.name) \(themeName)")
                    if let base = HostRender.outputDirectory {
                        try HostRender.write(
                            png, name: "\(id)-\(themeName)",
                            to: base.appendingPathComponent(device.name))
                    }
                    rendered += 1
                    if themeName == "dark" {
                        let report = AccessibilityAudit.run(
                            vc, screen: "\(id)@\(device.name)", size: device.size, theme: hostTheme, category: .accessibilityExtraLarge)
                        auditLines.append(report.summary)
                        if !report.truncations.isEmpty || !report.hitTargetViolations.isEmpty || !report.horizontalOverflows.isEmpty {
                            violations.append(report.detail())
                        }
                    }
                    (retain.compactMap { $0 as? ScreenSessionController }).forEach { $0.close() }
                }
            }
        }
        print("SCREEN_ATLAS_RENDERS rendered=\(rendered)")
        auditLines.forEach { print($0) }
        XCTAssertEqual(rendered, 8 * 3 * 2)
        XCTAssertEqual(violations, [], "AX3 audit: 0 truncation / hit-target / overflow violations")
    }

    // MARK: - 3. Duo hinge clearance

    func testHUDSlotAvoidsVerticalFoldAndIsFullWidthWithoutFolds() {
        XCTAssertEqual(ScreenHUDPlacement.slot(viewWidth: 393, folds: []), 0..<393)
        let slot = ScreenHUDPlacement.slot(viewWidth: 951, folds: [Self.duoFold])
        XCTAssertLessThanOrEqual(slot.upperBound, 455.5)
        XCTAssertGreaterThanOrEqual(slot.lowerBound, 0)
        // Horizontal folds (laptop posture) never move a centred overlay sideways.
        XCTAssertEqual(
            ScreenHUDPlacement.slot(viewWidth: 669, folds: [CGRect(x: 0, y: 300, width: 669, height: 40)]), 0..<669)
    }

    func testDuoFoldClearanceHudBannerToolbarAndKeysNeverStraddleTheHinge() async throws {
        let (transport, controller, vc) = try await makeLive(theme: .appDark, size: Self.duoSize)
        vc.folds = [Self.duoFold]
        transport.push(.inputBlocked(true))
        try await waitUntil { controller.isInputBlocked }
        vc.controlsController.setKeyStripVisible(true)
        HostRender.host(vc, size: Self.duoSize, theme: .dark)
        vc.view.layoutIfNeeded()

        let band = Self.duoFold
        for id in ["screen.hud", "screen.inputBlockedBanner", "screen.controlsStack", "screen.keyStrip", "screen.controlsToolbar"] {
            let view = try XCTUnwrap(find(vc.view, id), id)
            XCTAssertFalse(view.isHidden, id)
            let frame = view.convert(view.bounds, to: vc.view)
            XCTAssertFalse(frame.intersects(band), "\(id) \(frame) straddles the hinge \(band)")
            XCTAssertGreaterThanOrEqual(frame.minX, 0, id)
            XCTAssertLessThanOrEqual(frame.maxX, vc.view.bounds.width, id)
        }
        for view in allViews(vc.view) where (view.accessibilityIdentifier ?? "").hasPrefix("screen.key.") {
            let frame = view.convert(view.bounds, to: vc.view)
            XCTAssertFalse(frame.intersects(band), "\(view.accessibilityIdentifier ?? "") \(frame) straddles the hinge")
        }
        controller.close()
    }

    func testWithoutFoldsOverlaysStayCentredOnTheView() async throws {
        let (_, controller, vc) = try await makeLive(theme: .appDark)
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        let hud = try XCTUnwrap(find(vc.view, "screen.hud"))
        let frame = hud.convert(hud.bounds, to: vc.view)
        XCTAssertEqual(frame.midX, vc.view.bounds.midX, accuracy: 0.5)
        controller.close()
    }

    // MARK: - Helpers

    private func find(_ root: UIView, _ identifier: String) -> UIView? {
        if root.accessibilityIdentifier == identifier { return root }
        for child in root.subviews {
            if let found = find(child, identifier) { return found }
        }
        return nil
    }

    private func allViews(_ root: UIView) -> [UIView] {
        [root] + root.subviews.flatMap { allViews($0) }
    }
}

private final class AtlasFakeTransport: ScreenByteTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var onReceive: (@Sendable (Data) -> Void)?
    private let reader = ScreenHostReader()
    private var decoded: [ScreenHostMessage] = []
    private var closed = false

    var sent: [ScreenHostMessage] { lock.withLock { decoded } }

    func start(
        onReceive: @escaping @Sendable (Data) -> Void,
        onClose: @escaping @Sendable (String?) -> Void
    ) {
        lock.withLock { self.onReceive = onReceive }
    }

    func send(_ data: Data) {
        lock.withLock {
            guard !closed else { return }
            if let messages = try? reader.feed(data) { decoded.append(contentsOf: messages) }
        }
    }

    func close() {
        lock.withLock {
            closed = true
            onReceive = nil
        }
    }

    func push(_ message: ScreenHostMessage) {
        let callback = lock.withLock { closed ? nil : onReceive }
        callback?(message.encoded())
    }
}
#endif
