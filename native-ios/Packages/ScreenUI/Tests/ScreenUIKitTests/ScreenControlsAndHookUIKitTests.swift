#if canImport(UIKit)
import CoreGraphics
import Foundation
import HostRender
import ShinDesign
import ShinL10n
import ShinphonyRemoteScreen
import UIKit
import XCTest
@testable import ScreenUI

@MainActor
final class ScreenControlsAndHookUIKitTests: XCTestCase {
    private let opaqueGlass = ShinGlassEnvironment(glassAvailable: false, reduceTransparency: false, increaseContrast: false)

    private func find(_ root: UIView, _ identifier: String) -> UIView? {
        if root.accessibilityIdentifier == identifier { return root }
        for child in root.subviews {
            if let found = find(child, identifier) { return found }
        }
        return nil
    }

    private func collectControls(in root: UIView) -> [UIControl] {
        guard !root.isHidden, root.alpha > 0.01 else { return [] }
        var out: [UIControl] = []
        if let control = root as? UIControl {
            out.append(control)
        }
        for child in root.subviews {
            out.append(contentsOf: collectControls(in: child))
        }
        return out
    }

    private func collectVisibleLabels(in root: UIView) -> [UILabel] {
        guard !root.isHidden, root.alpha > 0.01 else { return [] }
        var out: [UILabel] = []
        if let label = root as? UILabel, let text = label.text, !text.isEmpty {
            out.append(label)
        }
        for child in root.subviews {
            out.append(contentsOf: collectVisibleLabels(in: child))
        }
        return out
    }

    private func waitUntil(
        timeout: TimeInterval = 3.0,
        _ condition: @escaping @MainActor () -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline {
                XCTFail("Timed out waiting for UIKit condition")
                return
            }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    private func makeConnectedScreenVC(
        theme: ShinTheme = .appDark,
        clipboard: InMemoryScreenClipboard = InMemoryScreenClipboard(initialText: "paste-from-ios"),
        initialInputMode: ScreenInputMode = .trackpad
    ) async throws -> (NR89FakeTransport, ScreenSessionController, ScreenViewController) {
        let transport = NR89FakeTransport()
        let controller = ScreenSessionController(
            serverName: "Studio Mac",
            maxScreenSidePixels: 1704,
            networkMonitor: ManualScreenNetworkMonitor(),
            dialer: { ScreenDialEndpoint(transport: transport, token: "tok-ui") }
        )
        let vc = ScreenViewController(
            controller: controller,
            theme: theme,
            glassEnvironment: opaqueGlass,
            clipboard: clipboard,
            initialInputMode: initialInputMode
        )
        controller.connect()
        try await waitUntil { !transport.sentMessages.isEmpty }
        transport.push(.welcome(version: 1, width: 1440, height: 900, codec: .hevc))
        try await waitUntil { controller.state == .connected }
        if let frame = ScreenPixelFrame.makeSyntheticDesktop(width: 1440, height: 900) {
            controller.presentSyntheticFrame(
                frame,
                cursor: ScreenCursorState(x: 720, y: 450, isVisible: true)
            )
        }
        return (transport, controller, vc)
    }

    /// 1. Status HUD pill anchors cleanly to `safeAreaLayoutGuide.topAnchor` without colliding with video frame or bottom toolbar.
    func testStatusPillAnchorsToTopSafeAreaWithoutCollidingWithVideoOrBottomControls() async throws {
        let (transport, controller, vc) = try await makeConnectedScreenVC()
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)

        let hud = try XCTUnwrap(find(vc.view, "screen.hud"))
        let toolbar = try XCTUnwrap(find(vc.view, "screen.controlsToolbar"))
        XCTAssertFalse(hud.isHidden)
        XCTAssertFalse(toolbar.isHidden)

        let hudInRoot = hud.convert(hud.bounds, to: vc.view)
        let toolbarInRoot = toolbar.convert(toolbar.bounds, to: vc.view)
        let videoPictureRect = vc.videoView.convert(vc.videoView.viewport.frameRect, to: vc.view)

        XCTAssertLessThanOrEqual(
            hudInRoot.minY,
            vc.view.safeAreaInsets.top + 16,
            "HUD pill is anchored cleanly to safeAreaLayoutGuide.topAnchor"
        )
        XCTAssertFalse(hudInRoot.intersects(videoPictureRect), "HUD pill never collides with the fitted 16:10 video frame")
        XCTAssertFalse(hudInRoot.intersects(toolbarInRoot), "HUD pill never collides with bottom floating controls")
        XCTAssertFalse(toolbarInRoot.intersects(videoPictureRect), "Floating controls sit cleanly below the fitted video frame")

        transport.push(.inputBlocked(true))
        try await waitUntil { controller.isInputBlocked }
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        let banner = try XCTUnwrap(find(vc.view, "screen.inputBlockedBanner"))
        let bannerInRoot = banner.convert(banner.bounds, to: vc.view)
        XCTAssertFalse(hud.convert(hud.bounds, to: vc.view).intersects(bannerInRoot), "Input-blocked banner stacks cleanly below HUD pill")

        controller.close()
    }

    /// 2. Floating controls toolbar buttons >= 44pt drive mode toggle, key strip, quality, clipboard, voice, fit, and disconnect.
    func testFloatingControlsToolbarActionsAnd44PointTargets() async throws {
        let clipboard = InMemoryScreenClipboard(initialText: "hello from clipboard")
        let (transport, controller, vc) = try await makeConnectedScreenVC(clipboard: clipboard)
        var voiceTriggered = false
        vc.controlsController.onVoiceRequested = { deliver in
            voiceTriggered = true
            deliver("echo voice ok")
        }
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)

        let modeToggle = try XCTUnwrap(find(vc.view, "screen.toolbar.mode") as? UIControl)
        let keysToggle = try XCTUnwrap(find(vc.view, "screen.toolbar.keys") as? UIControl)
        let qualityBtn = try XCTUnwrap(find(vc.view, "screen.toolbar.quality") as? UIControl)
        let clipboardBtn = try XCTUnwrap(find(vc.view, "screen.toolbar.clipboard") as? UIControl)
        let voiceBtn = try XCTUnwrap(find(vc.view, "screen.toolbar.voice") as? UIControl)
        let fitBtn = try XCTUnwrap(find(vc.view, "screen.toolbar.fit") as? UIControl)
        let collapseBtn = try XCTUnwrap(find(vc.view, "screen.toolbar.collapse") as? UIControl)
        let disconnectBtn = try XCTUnwrap(find(vc.view, "screen.toolbar.disconnect") as? UIControl)

        for button in [modeToggle, keysToggle, qualityBtn, clipboardBtn, voiceBtn, fitBtn, collapseBtn, disconnectBtn] {
            XCTAssertGreaterThanOrEqual(button.bounds.width, 44, "\(button.accessibilityIdentifier ?? "button") width >= 44pt")
            XCTAssertGreaterThanOrEqual(button.bounds.height, 44, "\(button.accessibilityIdentifier ?? "button") height >= 44pt")
        }

        modeToggle.sendActions(for: .touchUpInside)
        XCTAssertEqual(vc.controlsController.inputMode, .directTouch)
        XCTAssertEqual(vc.gestureEngine.mode, .directTouch)

        keysToggle.sendActions(for: .touchUpInside)
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        let keyStrip = try XCTUnwrap(find(vc.view, "screen.keyStrip"))
        XCTAssertFalse(keyStrip.isHidden)

        for key in ScreenSpecialKey.allCases {
            let keyControl = try XCTUnwrap(find(vc.view, "screen.key.\(key.rawValue)") as? UIControl)
            XCTAssertGreaterThanOrEqual(keyControl.bounds.width, 44)
            XCTAssertGreaterThanOrEqual(keyControl.bounds.height, 44)
        }
        let escButton = try XCTUnwrap(find(vc.view, "screen.key.escape") as? UIControl)
        escButton.sendActions(for: .touchUpInside)
        XCTAssertTrue(transport.sentMessages.contains(.key(keysym: ScreenKeysym.escape, down: true)))

        vc.controlsController.selectQuality(.sharp)
        XCTAssertTrue(
            transport.sentMessages.contains(
                .settings(preset: 1, maxBitsPerSecond: 12_000_000, maxFps: 60, maxWidth: 0, maxHeight: 0)
            )
        )

        clipboardBtn.sendActions(for: .touchUpInside)
        XCTAssertTrue(transport.sentMessages.contains(.clipboard("hello from clipboard")))

        voiceBtn.sendActions(for: .touchUpInside)
        XCTAssertTrue(voiceTriggered)
        XCTAssertTrue(transport.sentMessages.contains(.text("echo voice ok")))

        vc.simulatePinch(factor: 2.2, focal: CGPoint(x: 196, y: 426))
        XCTAssertNil(controller.lastRequestedRegion, "the Region request waits for the zoom to settle (400 ms)")
        let settleMicros = Int64(ProcessInfo.processInfo.systemUptime * 1_000_000.0) + ScreenGestureEngine.regionSettleMicros
        vc.simulateTick(nowMicros: settleMicros)
        XCTAssertNotNil(controller.lastRequestedRegion)
        fitBtn.sendActions(for: .touchUpInside)
        XCTAssertEqual(vc.videoView.viewport.zoom, 1.0, accuracy: 0.001)
        XCTAssertNil(controller.lastRequestedRegion)

        collapseBtn.sendActions(for: .touchUpInside)
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertTrue(vc.controlsController.isCollapsed)
        let expandBtn = try XCTUnwrap(find(vc.view, "screen.toolbar.expand") as? UIControl)
        XCTAssertGreaterThanOrEqual(expandBtn.bounds.width, 44)
        XCTAssertGreaterThanOrEqual(expandBtn.bounds.height, 44)
        expandBtn.sendActions(for: .touchUpInside)
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertFalse(vc.controlsController.isCollapsed)

        disconnectBtn.sendActions(for: .touchUpInside)
        XCTAssertEqual(controller.state, .closed)
    }

    /// 3. Trackpad overlay cursor updates on simulated finger drag and click, and Direct Touch maps directly.
    func testTrackpadCursorOverlayAndTouchSimulation() async throws {
        let (transport, controller, vc) = try await makeConnectedScreenVC(initialInputMode: .trackpad)
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)

        let beforeFrame = vc.videoView.cursorOverlayView.frame
        vc.simulateTouchDown(id: 1, at: CGPoint(x: 180, y: 400), nowMicros: 0)
        vc.simulateTouchMove(id: 1, at: CGPoint(x: 220, y: 420), nowMicros: 100_000)
        vc.simulateTouchUp(id: 1, at: CGPoint(x: 220, y: 420), nowMicros: 150_000)
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)

        XCTAssertFalse(vc.videoView.cursorOverlayView.isHidden)
        XCTAssertNotEqual(vc.videoView.cursorOverlayView.frame.origin, beforeFrame.origin)

        vc.controlsController.setInputMode(.directTouch)
        let centerInView = vc.videoView.framePointToView(CGPoint(x: 360, y: 225))
        vc.simulateTouchDown(id: 2, at: centerInView, nowMicros: 500_000)
        vc.simulateTouchUp(id: 2, at: centerInView, nowMicros: 550_000)
        XCTAssertTrue(
            transport.sentMessages.contains { msg in
                if case let .pointer(_, _, buttons) = msg { return buttons == 1 }
                return false
            }
        )
        controller.close()
    }

    /// 4. `.insetGrouped` `ScreenHostStatusViewController` renders Hook states and executes Check/Install actions.
    func testScreenHostStatusViewControllerInsetGroupedStatesAndActions() async throws {
        var checkCalls = 0
        var installCalls = 0
        let initial = HookAppStatus(state: .notInstalled)
        let sheet = ScreenHostStatusViewController(
            hostName: "Studio Mac",
            platform: .macOS,
            status: initial,
            theme: .appDark
        )
        sheet.onRefreshStatus = {
            checkCalls += 1
            return HookAppStatus(state: .ready, version: "0.4.2")
        }
        sheet.onInstallOrUpdate = { isUpdate in
            XCTAssertFalse(isUpdate)
            installCalls += 1
            return HookAppInstallOutcome(ok: true, message: "The Hook App 0.4.2 is installed and running.")
        }

        let nav = UINavigationController(rootViewController: sheet)
        HostRender.host(nav, size: HostRender.Device.iPhone.size, theme: .dark)

        XCTAssertEqual(sheet.tableView.style, .insetGrouped)
        let statusCell = try XCTUnwrap(find(sheet.view, "screenHost.status"))
        XCTAssertGreaterThanOrEqual(statusCell.bounds.height, 44)
        let installCell = try XCTUnwrap(find(sheet.view, "screenHost.primaryAction"))
        XCTAssertGreaterThanOrEqual(installCell.bounds.height, 44)
        let checkCell = try XCTUnwrap(find(sheet.view, "screenHost.checkAgain"))
        XCTAssertGreaterThanOrEqual(checkCell.bounds.height, 44)

        await sheet.performPrimaryInstallAction()
        HostRender.host(nav, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertEqual(installCalls, 1)
        XCTAssertEqual(checkCalls, 1)
        XCTAssertEqual(sheet.status, HookAppStatus(state: .ready, version: "0.4.2"))
    }

    func testCheckAgainSurfacesStructuredHandoffErrorAndKeepsTransportFallback() async throws {
        for (theme, hostTheme, name) in [(ShinTheme.appDark, HostRender.Theme.dark, "dark"),
                                         (.appLight, .light, "light")] {
            let sheet = ScreenHostStatusViewController(
                hostName: "Studio PC", platform: .windows,
                status: HookAppStatus(state: .hookTooOld), theme: theme
            )
            sheet.onRefreshStatus = { throw ScreenHostHandoffError(L10n.Screen.reasonStateDir) }
            await sheet.performCheckAgain()
            XCTAssertEqual(sheet.status.state, .unknown)
            XCTAssertEqual(sheet.lastOutcome, HookAppInstallOutcome(ok: false, message: L10n.Screen.reasonStateDir))

            let nav = UINavigationController(rootViewController: sheet)
            let png = try HostRender.png(of: nav, size: HostRender.Device.iPhone.size, theme: hostTheme)
            XCTAssertTrue(collectVisibleLabels(in: sheet.view).contains { $0.text == L10n.Screen.reasonStateDir })
            try exportRender(png, name: "win-screen-state-dir-\(name)")

            sheet.onRefreshStatus = { throw CancellationError() }
            await sheet.performCheckAgain()
            XCTAssertEqual(sheet.status.state, .unknown)
            XCTAssertEqual(sheet.lastOutcome, HookAppInstallOutcome(ok: false, message: L10n.Screen.sshUnreachable("Studio PC")))
        }
    }

    /// 5. GA (PR-A3): the status sheet has exactly the host and action sections on every platform; the U25 Lab
    /// section and its switch are gone.
    func testScreenHostStatusSheetGatesU25LabSectionToTestFlightOnly() throws {
        for platform in ScreenHostPlatform.allCases {
            let sheet = ScreenHostStatusViewController(
                hostName: "Studio",
                platform: platform,
                status: HookAppStatus(state: .ready, version: "0.4.2"),
                theme: .appDark
            )
            HostRender.host(sheet, size: HostRender.Device.iPhone.size, theme: .dark)
            XCTAssertEqual(sheet.tableView.numberOfSections, 2, "\(platform)")
            XCTAssertNil(find(sheet.view, "screenHost.lab.switch"), "\(platform)")
            XCTAssertNil(find(sheet.view, "screenHost.lab.row"), "\(platform)")
        }
    }

    /// 6. Dynamic Type `AX3` audit verifies zero truncation, zero overlap, and >= 44pt targets on toolbar, key strip, and Hook sheet.
    func testDynamicTypeAX3ZeroTruncationAnd44PointTargetsAcrossToolbarAndHookSheet() async throws {
        let (_, controller, vc) = try await makeConnectedScreenVC(theme: .appDark)
        vc.controlsController.setKeyStripVisible(true)
        HostRender.host(
            vc,
            size: HostRender.Device.iPhone.size,
            theme: .dark,
            contentSizeCategory: .accessibilityExtraLarge
        )

        for control in collectControls(in: vc.controlsToolbarView) + collectControls(in: vc.keyStripView) {
            XCTAssertGreaterThanOrEqual(control.bounds.width, 44, "AX3 control width >= 44pt: \(control.accessibilityIdentifier ?? "?")")
            XCTAssertGreaterThanOrEqual(control.bounds.height, 44, "AX3 control height >= 44pt: \(control.accessibilityIdentifier ?? "?")")
        }

        for label in collectVisibleLabels(in: vc.controlsToolbarView) + collectVisibleLabels(in: vc.keyStripView) {
            guard label.bounds.width > 0 else { continue }
            let fitted = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude))
            XCTAssertGreaterThanOrEqual(label.bounds.height + 2.0, fitted.height, "AX3 label not vertically clipped: \(label.text ?? "")")
        }

        let hudRect = try XCTUnwrap(find(vc.view, "screen.hud")).convert(
            try XCTUnwrap(find(vc.view, "screen.hud")).bounds,
            to: vc.view
        )
        let keyStripRect = vc.keyStripView.convert(vc.keyStripView.bounds, to: vc.view)
        XCTAssertFalse(hudRect.intersects(keyStripRect), "AX3 HUD pill does not collide with expanded key strip")
        controller.close()

        let sheet = ScreenHostStatusViewController(
            hostName: "Studio MacBook Pro",
            platform: .macOS,
            status: HookAppStatus(state: .updateAvailable, version: "0.4.0", availableVersion: "0.4.2"),
            theme: .appLight
        )
        let nav = UINavigationController(rootViewController: sheet)
        HostRender.host(
            nav,
            size: HostRender.Device.iPhone.size,
            theme: .light,
            contentSizeCategory: .accessibilityExtraLarge
        )
        for label in collectVisibleLabels(in: sheet.tableView) {
            guard label.bounds.width > 0 else { continue }
            let fitted = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude))
            XCTAssertGreaterThanOrEqual(label.bounds.height + 2.0, fitted.height, "AX3 Hook sheet label not clipped: \(label.text ?? "")")
        }
    }

    /// 7. Zero-leak deallocation verification for `ScreenViewController` (with toolbar & key strip) and `ScreenHostStatusViewController`.
    func testScreenViewControllerWithControlsAndHookStatusSheetDeallocateWithZeroLeaks() async throws {
        weak var weakScreenVC: ScreenViewController?
        weak var weakControls: ScreenControlsController?
        weak var weakSession: ScreenSessionController?
        weak var weakHookVC: ScreenHostStatusViewController?

        do {
            let (_, controller, vc) = try await makeConnectedScreenVC()
            vc.controlsController.setKeyStripVisible(true)
            HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
            weakScreenVC = vc
            weakControls = vc.controlsController
            weakSession = controller
            controller.close()

            let hookVC = ScreenHostStatusViewController(
                hostName: "Studio Mac",
                platform: .macOS,
                status: HookAppStatus(state: .ready, version: "0.4.2"),
                theme: .appDark
            )
            HostRender.host(hookVC, size: HostRender.Device.iPhone.size, theme: .dark)
            weakHookVC = hookVC
        }

        try await waitUntil {
            weakScreenVC == nil && weakControls == nil && weakSession == nil && weakHookVC == nil
        }
        XCTAssertNil(weakScreenVC)
        XCTAssertNil(weakControls)
        XCTAssertNil(weakSession)
        XCTAssertNil(weakHookVC)
    }

    /// 8. Generates >= 8 Dark + Light + AX3 Tier A PNG renders under `HOSTRENDER_OUT` (`w2-screen/`).
    func testHostRendersTenNR88AndNR89ScenesAcrossDarkLightAndAX3() async throws {
        let themes: [(String, ShinTheme, HostRender.Theme)] = [
            ("dark", .appDark, .dark),
            ("light", .appLight, .light)
        ]
        var rendered = 0

        for (name, shinTheme, hostTheme) in themes {
            /// Scene A: Live remote screen with Trackpad mode + expanded floating controls toolbar
            let (_, ctrlToolbar, vcToolbar) = try await makeConnectedScreenVC(
                theme: shinTheme,
                initialInputMode: .trackpad
            )
            let pngToolbar = try HostRender.png(of: vcToolbar, size: HostRender.Device.iPhone.size, theme: hostTheme)
            XCTAssertGreaterThan(pngToolbar.count, 5_000)
            try exportRender(pngToolbar, name: "nr88-89-live-toolbar-\(name)")
            rendered += 1
            ctrlToolbar.close()

            /// Scene A2: Live remote screen with collapsed floating pill + Region Magnifier Lens active
            let (_, ctrlCollapsed, vcCollapsed) = try await makeConnectedScreenVC(
                theme: shinTheme,
                initialInputMode: .trackpad
            )
            vcCollapsed.controlsController.setCollapsed(true)
            HostRender.host(vcCollapsed, size: HostRender.Device.iPhone.size, theme: hostTheme)
            _ = vcCollapsed.gestureEngine.activateMagnifier(
                atViewPoint: CGPoint(x: 132, y: 426),
                magnification: 2.5
            )
            vcCollapsed.view.setNeedsLayout()
            let pngCollapsed = try HostRender.png(of: vcCollapsed, size: HostRender.Device.iPhone.size, theme: hostTheme)
            XCTAssertGreaterThan(pngCollapsed.count, 5_000)
            try exportRender(pngCollapsed, name: "nr88-89-collapsed-magnifier-\(name)")
            rendered += 1
            ctrlCollapsed.close()

            /// Scene B: Live remote screen with Direct Touch + expanded Key Strip + active sticky Cmd modifier + Region Zoom
            let (_, ctrlKeys, vcKeys) = try await makeConnectedScreenVC(
                theme: shinTheme,
                initialInputMode: .directTouch
            )
            if let backdrop = ScreenPixelFrame.makeSyntheticDesktop(width: 1440, height: 900, zoomedDetail: false),
               let sharp = ScreenPixelFrame.makeSyntheticDesktop(width: 720, height: 450, zoomedDetail: true) {
                ctrlKeys.presentSyntheticFrame(
                    sharp,
                    backdrop: backdrop,
                    region: CGRect(x: 360, y: 225, width: 720, height: 450),
                    cursor: ScreenCursorState(x: 720, y: 450, isVisible: true)
                )
            }
            vcKeys.controlsController.setKeyStripVisible(true)
            vcKeys.controlsController.tapSpecialKey(.command, nowMicros: 1_000)
            vcKeys.controlsController.selectQuality(.sharp)
            HostRender.host(vcKeys, size: HostRender.Device.iPhone.size, theme: hostTheme)
            vcKeys.simulatePinch(factor: 2.0, focal: CGPoint(x: 196, y: 360))
            let pngKeys = try HostRender.png(of: vcKeys, size: HostRender.Device.iPhone.size, theme: hostTheme)
            XCTAssertGreaterThan(pngKeys.count, 5_000)
            try exportRender(pngKeys, name: "nr88-89-keystrip-zoom-\(name)")
            rendered += 1
            ctrlKeys.close()

            /// Scene C: Live remote screen at AX3 Dynamic Type with floating toolbar & key strip
            let (_, ctrlAX3, vcAX3) = try await makeConnectedScreenVC(
                theme: shinTheme,
                initialInputMode: .trackpad
            )
            vcAX3.controlsController.setKeyStripVisible(true)
            let pngAX3 = try HostRender.png(
                of: vcAX3,
                size: HostRender.Device.iPhone.size,
                theme: hostTheme,
                contentSizeCategory: .accessibilityExtraLarge
            )
            XCTAssertGreaterThan(pngAX3.count, 5_000)
            try exportRender(pngAX3, name: "nr88-89-live-toolbar-ax3-\(name)")
            rendered += 1
            ctrlAX3.close()

            /// Scene D: Hook Screen Host `.insetGrouped` status & controls sheet
            let hookStatus = HookAppStatus(
                state: .updateAvailable,
                version: "0.4.0",
                availableVersion: "0.4.2",
                screenStatus: HookScreenStatus(
                    installed: true,
                    running: true,
                    enabled: true,
                    screenPermission: true,
                    inputPermission: true,
                    desktop: "active",
                    ports: [47310]
                )
            )
            let hookSheet = ScreenHostStatusViewController(
                hostName: "Studio Mac",
                platform: .macOS,
                status: hookStatus,
                theme: shinTheme
            )
            let hookNav = UINavigationController(rootViewController: hookSheet)
            let pngHook = try HostRender.png(of: hookNav, size: HostRender.Device.iPhone.size, theme: hostTheme)
            XCTAssertGreaterThan(pngHook.count, 4_000)
            try exportRender(pngHook, name: "nr89-hook-host-sheet-\(name)")
            rendered += 1

            /// Scene E: Hook Screen Host `.insetGrouped` sheet at AX3 Dynamic Type
            let hookStoreSheet = ScreenHostStatusViewController(
                hostName: "Studio MacBook Pro",
                platform: .macOS,
                status: HookAppStatus(state: .needsGrants, version: "0.4.2"),
                theme: shinTheme
            )
            let hookStoreNav = UINavigationController(rootViewController: hookStoreSheet)
            let pngHookAX3 = try HostRender.png(
                of: hookStoreNav,
                size: HostRender.Device.iPhone.size,
                theme: hostTheme,
                contentSizeCategory: .accessibilityExtraLarge
            )
            XCTAssertGreaterThan(pngHookAX3.count, 4_000)
            try exportRender(pngHookAX3, name: "nr89-hook-host-sheet-ax3-\(name)")
            rendered += 1
        }

        XCTAssertEqual(rendered, 12)
    }

    private func exportRender(_ data: Data, name: String) throws {
        guard let directory = HostRender.outputDirectory else { return }
        try HostRender.write(data, name: name, to: directory)
    }
}

private final class NR89FakeTransport: ScreenByteTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var onReceive: (@Sendable (Data) -> Void)?
    private var onClose: (@Sendable (String?) -> Void)?
    private let reader = ScreenHostReader()
    private var decoded: [ScreenHostMessage] = []
    private var closed = false

    var sentMessages: [ScreenHostMessage] { lock.withLock { decoded } }

    func start(
        onReceive: @escaping @Sendable (Data) -> Void,
        onClose: @escaping @Sendable (String?) -> Void
    ) {
        lock.withLock {
            self.onReceive = onReceive
            self.onClose = onClose
        }
    }

    func send(_ data: Data) {
        lock.withLock {
            guard !closed else { return }
            if let messages = try? reader.feed(data) {
                decoded.append(contentsOf: messages)
            }
        }
    }

    func close() {
        lock.withLock {
            closed = true
            onReceive = nil
            onClose = nil
        }
    }

    func push(_ message: ScreenHostMessage) {
        let cb = lock.withLock { closed ? nil : onReceive }
        cb?(message.encoded())
    }
}
#endif
