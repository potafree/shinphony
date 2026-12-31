#if canImport(UIKit)
import Foundation
import HostRender
import ShinDesign
import ShinKit
import ShinKitTesting
import ShinL10n
import UIKit
import XCTest
@testable import ScreenUI

/// PR-A1 (#939): setup gaps become an inline one-tap setup card instead of the dead-end Reconnect error card.
@MainActor
final class ScreenOnboardingUIKitTests: XCTestCase {
    private let opaqueGlass = ShinGlassEnvironment(glassAvailable: false, reduceTransparency: false, increaseContrast: false)

    private func find(_ root: UIView, _ identifier: String) -> UIView? {
        if root.accessibilityIdentifier == identifier { return root }
        for child in root.subviews {
            if let found = find(child, identifier) { return found }
        }
        return nil
    }

    private func waitUntil(_ condition: @escaping @MainActor () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(3)
        while !condition() {
            if Date() > deadline { return XCTFail("Timed out waiting for UIKit condition") }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    private func makeFailed(
        setup: ScreenSetupRequirement?,
        platform: String = "Windows",
        dialCount: OnboardingCounter = OnboardingCounter()
    ) async throws -> (ScreenSessionController, ScreenViewController) {
        let controller = ScreenSessionController(
            serverName: "Studio PC",
            hostPlatform: platform,
            maxScreenSidePixels: 1704,
            autoReconnect: .disabled,
            networkMonitor: ManualScreenNetworkMonitor(),
            dialer: {
                dialCount.bump()
                if dialCount.count == 1 {
                    throw ScreenHostHandoffError("gap", setup: setup)
                }
                try await Task.sleep(nanoseconds: 3_600_000_000_000)
                throw CancellationError()
            }
        )
        let vc = ScreenViewController(controller: controller, theme: .appDark, glassEnvironment: opaqueGlass)
        controller.connect()
        try await waitUntil {
            if case .failed = controller.state { return true }
            return false
        }
        return (controller, vc)
    }

    private func installFactory(
        on vc: ScreenViewController,
        platform: ScreenHostPlatform,
        remote: OnboardingScriptedRemote,
        clock: ManualClock = ManualClock()
    ) {
        vc.makeOnboarding = { requirement, onReady in
            ScreenOnboardingCoordinator(
                hostName: "Studio PC",
                platform: platform,
                requirement: requirement,
                clock: clock,
                remote: { remote },
                installHook: {},
                onReady: onReady
            )
        }
    }

    func testSetupGapShowsInlineSetupCardNotTheDeadEndReconnectCard() async throws {
        for requirement in [
            ScreenSetupRequirement.needsHookInstall, .needsHookUpdate, .needsAppInstall, .switchedOff, .needsPermissions(.macOS)
        ] {
            let (controller, vc) = try await makeFailed(setup: requirement)
            HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
            let card = try XCTUnwrap(find(vc.view, "screen.setup"), "\(requirement)")
            XCTAssertFalse(card.isHidden, "\(requirement)")
            XCTAssertEqual(find(vc.view, "screen.error")?.isHidden, true, "\(requirement)")
            XCTAssertLessThanOrEqual(card.bounds.width, 360.5, "card maxWidth 360 pt")
            let primary = try XCTUnwrap(find(vc.view, "screen.setup.primary") as? ShinButtonBase)
            XCTAssertGreaterThanOrEqual(primary.bounds.height, 44)
            controller.close()
        }
    }

    func testPrimaryButtonTitleFollowsRequirement() async throws {
        let cases: [(ScreenSetupRequirement, ScreenHostPlatform, String)] = [
            (.needsHookInstall, .windows, L10n.Screen.setupPrimary),
            (.needsAppInstall, .macOS, L10n.Screen.setupPrimary),
            (.switchedOff, .windows, L10n.Screen.setupPrimaryTurnOn),
            (.needsPermissions(.macOS), .macOS, L10n.Screen.setupPrimaryPermissions("Studio PC"))
        ]
        for (requirement, platform, title) in cases {
            let (controller, vc) = try await makeFailed(setup: requirement)
            vc.setupHostPlatform = platform
            HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
            XCTAssertEqual(vc.setupPrimaryTitleForTesting, title, "\(requirement)")
            controller.close()
        }
    }

    func testTransientFailureStillShowsReconnectCard() async throws {
        let (controller, vc) = try await makeFailed(setup: nil)
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertEqual(find(vc.view, "screen.error")?.isHidden, false)
        XCTAssertEqual(find(vc.view, "screen.setup")?.isHidden ?? true, true)
        controller.close()
    }

    func testNavigationBarStaysVisibleOnSetupCard() async throws {
        let (controller, vc) = try await makeFailed(setup: .needsAppInstall)
        let nav = UINavigationController(rootViewController: vc)
        HostRender.host(nav, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertFalse(nav.isNavigationBarHidden)
        controller.close()
    }

    /// L1-8 Windows through the UI: one tap, then the session dials again by itself (0 more taps).
    func testWindowsOneTapRunsSetupAndRedialsAutomatically() async throws {
        let dials = OnboardingCounter()
        let (controller, vc) = try await makeFailed(setup: .needsAppInstall, dialCount: dials)
        let remote = OnboardingScriptedRemote { cmd in
            let status = #"{"v":1,"installed":true,"running":true,"enabled":true,"permissions":{"screen":true,"input":true},"desktop":"active","ports":[47310]}"#
            return cmd == "app ensure --enable --json"
                ? #"{"installed":true,"action":"installed","version":"1","sequence":1,"path":"p","enabled":true,"screen":\#(status)}"#
                : status
        }
        installFactory(on: vc, platform: .windows, remote: remote)
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        let primary = try XCTUnwrap(find(vc.view, "screen.setup.primary") as? ShinButtonBase)
        primary.tapForTesting()
        try await waitUntil { dials.count == 2 }
        XCTAssertEqual(remote.count(prefix: "screen prompt-permissions"), 0)
        if case .failed = controller.state { XCTFail("second dial must be in flight") }
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertEqual(find(vc.view, "screen.setup")?.isHidden ?? true, true)
        controller.close()
    }

    func testMacShowsThreeChecklistRowsAndOpenSettingsAgainWhileWaitingForPermission() async throws {
        let (controller, vc) = try await makeFailed(setup: .needsAppInstall, platform: "Darwin")
        let remote = OnboardingScriptedRemote { cmd in
            cmd == "screen prompt-permissions --json"
                ? #"{"ok":true,"prompted":true}"#
                : #"{"v":1,"installed":true,"running":true,"enabled":true,"permissions":{"screen":false,"input":false},"desktop":"active","ports":[47310]}"#
        }
        installFactory(on: vc, platform: .macOS, remote: remote)
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        try XCTUnwrap(find(vc.view, "screen.setup.primary") as? ShinButtonBase).tapForTesting()
        try await waitUntil { vc.setupCoordinatorForTesting?.phase == .waitingForPermission }
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertNotNil(find(vc.view, "screen.setup.row.hook"))
        XCTAssertNotNil(find(vc.view, "screen.setup.row.app"))
        XCTAssertNotNil(find(vc.view, "screen.setup.row.permission"))
        let again = try XCTUnwrap(find(vc.view, "screen.setup.openSettings") as? ShinButtonBase)
        again.tapForTesting()
        try await waitUntil { remote.count(prefix: "screen prompt-permissions --json") == 2 }
        vc.setupCoordinatorForTesting?.cancel()
        controller.close()
    }

    func testWindowsChecklistHasNoPermissionRow() async throws {
        let (controller, vc) = try await makeFailed(setup: .needsAppInstall)
        let remote = OnboardingScriptedRemote { _ in "" }
        installFactory(on: vc, platform: .windows, remote: remote)
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        try XCTUnwrap(find(vc.view, "screen.setup.primary") as? ShinButtonBase).tapForTesting()
        try await waitUntil { vc.setupCoordinatorForTesting != nil }
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertNotNil(find(vc.view, "screen.setup.row.hook"))
        XCTAssertNil(find(vc.view, "screen.setup.row.permission"))
        controller.close()
    }

    /// Tier A: setup card scenes on iPhone / iPad / Duo x Dark / Light x default / AX3 (PNG only with HOST_RENDER_OUT).
    func testRendersSetupCardMatrix() async throws {
        let devices: [(String, CGSize)] = [
            (HostRender.Device.iPhone.name, HostRender.Device.iPhone.size),
            (HostRender.Device.iPad.name, HostRender.Device.iPad.size),
            ("duo", CGSize(width: 466, height: 678))
        ]
        var written = 0
        for (deviceName, size) in devices {
            for (themeName, hostTheme, shinTheme) in [
                ("dark", HostRender.Theme.dark, ShinTheme.appDark), ("light", HostRender.Theme.light, ShinTheme.appLight)
            ] {
                for (typeName, category) in [("default", UIContentSizeCategory.large), ("ax3", .accessibilityExtraLarge)] {
                    for scene in ["idle-windows", "idle-mac-permission", "running-mac"] {
                        let platform: ScreenHostPlatform = scene == "idle-windows" ? .windows : .macOS
                        let requirement: ScreenSetupRequirement = scene == "idle-windows"
                            ? .needsHookInstall : (scene == "idle-mac-permission" ? .needsPermissions(.macOS) : .needsAppInstall)
                        let (controller, vc) = try await makeFailed(
                            setup: requirement, platform: platform == .windows ? "Windows" : "Darwin"
                        )
                        vc.apply(theme: shinTheme)
                        vc.setupHostPlatform = platform
                        if scene == "running-mac" {
                            let remote = OnboardingScriptedRemote { cmd in
                                cmd == "screen prompt-permissions --json"
                                    ? #"{"ok":true,"prompted":true}"#
                                    : #"{"v":1,"installed":true,"running":true,"enabled":true,"permissions":{"screen":false,"input":false},"desktop":"active","ports":[47310]}"#
                            }
                            installFactory(on: vc, platform: .macOS, remote: remote)
                            HostRender.host(vc, size: size, theme: hostTheme, contentSizeCategory: category)
                            try XCTUnwrap(find(vc.view, "screen.setup.primary") as? ShinButtonBase).tapForTesting()
                            try await waitUntil { vc.setupCoordinatorForTesting?.phase == .waitingForPermission }
                        }
                        let png = try HostRender.png(of: UINavigationController(rootViewController: vc), size: size, theme: hostTheme, contentSizeCategory: category)
                        XCTAssertGreaterThan(png.count, 3_000)
                        if let directory = HostRender.outputDirectory {
                            _ = try HostRender.write(png, name: "pr-a1-setup-\(scene)-\(deviceName)-\(themeName)-\(typeName)", to: directory)
                            written += 1
                        }
                        vc.setupCoordinatorForTesting?.cancel()
                        controller.close()
                    }
                }
            }
        }
        if HostRender.outputDirectory != nil { XCTAssertEqual(written, 36) }
    }


    /// #952 PR 3 Tier A: the setup card (Windows idle, Mac permissions, Mac checklist) in de, fr, es, ja, ko and
    /// zh-Hans at 393 pt Dark, with zero truncation at 393 pt and 320 pt AX3.
    func testHostRendersSetupCardInNewLanguagesWithZeroTruncation() async throws {
        let languages: [AppLanguage] = [.german, .french, .spanish, .japanese, .korean, .simplifiedChinese]
        defer { ShinL10n.setLanguage(.english, notify: false) }
        var written = 0
        var truncations: [String] = []
        for language in languages {
            ShinL10n.setLanguage(language, notify: false)
            for scene in ["idle-windows", "idle-mac-permission", "running-mac"] {
                for (variant, size, category) in [
                    ("dark-393", HostRender.Device.iPhone.size, UIContentSizeCategory.large),
                    ("dark-320-ax3", CGSize(width: 320, height: 852), .accessibilityExtraLarge),
                ] {
                    let platform: ScreenHostPlatform = scene == "idle-windows" ? .windows : .macOS
                    let requirement: ScreenSetupRequirement = scene == "idle-windows"
                        ? .needsHookInstall : (scene == "idle-mac-permission" ? .needsPermissions(.macOS) : .needsAppInstall)
                    let (controller, vc) = try await makeFailed(
                        setup: requirement, platform: platform == .windows ? "Windows" : "Darwin")
                    vc.setupHostPlatform = platform
                    if scene == "running-mac" {
                        let remote = OnboardingScriptedRemote { cmd in
                            cmd == "screen prompt-permissions --json"
                                ? #"{"ok":true,"prompted":true}"#
                                : #"{"v":1,"installed":true,"running":true,"enabled":true,"permissions":{"screen":false,"input":false},"desktop":"active","ports":[47310]}"#
                        }
                        installFactory(on: vc, platform: .macOS, remote: remote)
                        HostRender.host(vc, size: size, theme: .dark, contentSizeCategory: category)
                        try XCTUnwrap(find(vc.view, "screen.setup.primary") as? ShinButtonBase).tapForTesting()
                        try await waitUntil { vc.setupCoordinatorForTesting?.phase == .waitingForPermission }
                    }
                    let nav = UINavigationController(rootViewController: vc)
                    let png = try HostRender.png(of: nav, size: size, theme: .dark, contentSizeCategory: category)
                    XCTAssertGreaterThan(png.count, 3_000)
                    if let directory = HostRender.outputDirectory {
                        _ = try HostRender.write(
                            png, name: "l10n8-screen-setup-\(scene)-\(language.rawValue)-\(variant)", to: directory)
                    }
                    written += 1
                    let card = try XCTUnwrap(find(vc.view, "screen.setup"))
                    let report = AccessibilityAudit.analyze(
                        card, screen: "l10n8-setup-\(scene)-\(language.rawValue)-\(variant)", width: size.width, category: category)
                    truncations += report.truncations.map { "\(language.rawValue) \(scene) \(variant): \($0)" }
                    vc.setupCoordinatorForTesting?.cancel()
                    controller.close()
                }
            }
        }
        XCTAssertEqual(truncations, [])
        XCTAssertEqual(written, 36)
    }

    func testStatusSheetOffersSetupActionsForNoHookSwitchedOffAndNeedsGrants() async throws {
        let cases: [(HookAppState, ScreenSetupAction, String)] = [
            (.noHook, .installHookAndApp, L10n.Screen.statusInstallHookAndApp),
            (.switchedOff, .turnOn, L10n.Screen.setupPrimaryTurnOn),
            (.needsGrants, .showPermissionPrompt, L10n.Screen.statusShowPermissionPrompt("Studio Mac"))
        ]
        for (state, action, title) in cases {
            var received: [ScreenSetupAction] = []
            let sheet = ScreenHostStatusViewController(
                hostName: "Studio Mac", platform: .macOS, status: HookAppStatus(state: state), theme: .appDark
            )
            sheet.onSetupAction = { chosen in
                received.append(chosen)
                return HookAppInstallOutcome(ok: true, message: "done")
            }
            sheet.onRefreshStatus = { HookAppStatus(state: .ready) }
            let nav = UINavigationController(rootViewController: sheet)
            HostRender.host(nav, size: HostRender.Device.iPhone.size, theme: .dark)
            let row = try XCTUnwrap(find(sheet.view, "screenHost.setupAction"), "\(state)")
            XCTAssertGreaterThanOrEqual(row.bounds.height, 44)
            XCTAssertEqual(row.accessibilityLabel, title)
            await sheet.performSetupAction()
            XCTAssertEqual(received, [action], "\(state)")
        }
    }

    func testStatusSheetHasNoSetupActionWhenReady() throws {
        let sheet = ScreenHostStatusViewController(
            hostName: "Studio Mac", platform: .macOS, status: HookAppStatus(state: .ready, version: "1"), theme: .appDark
        )
        HostRender.host(sheet, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertNil(find(sheet.view, "screenHost.setupAction"))
    }
}

final class OnboardingCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func bump() { lock.withLock { value += 1 } }
    var count: Int { lock.withLock { value } }
}

final class OnboardingScriptedRemote: ScreenHostRemoteTransporting, @unchecked Sendable {
    private let lock = NSLock()
    private var log: [String] = []
    private let responder: @Sendable (String) -> String

    init(_ responder: @escaping @Sendable (String) -> String) {
        self.responder = responder
    }

    func count(prefix: String) -> Int {
        lock.withLock { log.filter { $0.hasPrefix(prefix) }.count }
    }

    func runHookCommand(_ args: [String], stdin: String?) async throws -> String {
        let key = args.joined(separator: " ")
        lock.withLock { log.append(key) }
        return responder(key)
    }

    func openLoopbackForward(port: Int) async throws -> any ScreenByteTransport {
        throw ScreenHostHandoffError("unused")
    }
}
#endif
