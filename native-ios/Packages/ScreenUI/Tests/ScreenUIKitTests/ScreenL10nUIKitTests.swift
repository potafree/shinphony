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

/// #906 PR 2 (criterion 2.5): the remote screen page, its controls and the Hook App status sheet render in zh-Hans
/// and zh-Hant; an open screen relabels in place through `applyLanguage()` without dropping the session.
@MainActor
final class ScreenL10nUIKitTests: XCTestCase {
    private let opaqueGlass = ShinGlassEnvironment(glassAvailable: false, reduceTransparency: false, increaseContrast: false)

    override func setUp() async throws {
        try await super.setUp()
        ShinL10n.setLanguage(.english, notify: false)
    }

    override func tearDown() async throws {
        ShinL10n.setLanguage(.english, notify: false)
        try await super.tearDown()
    }

    private func assertClean(_ reports: [AccessibilityAuditReport], file: StaticString = #filePath, line: UInt = #line) {
        for report in reports where !report.isClean {
            XCTFail(report.detail(), file: file, line: line)
        }
    }

    private func allViews(_ root: UIView) -> [UIView] {
        [root] + root.subviews.flatMap { allViews($0) }
    }

    private func texts(in view: UIView) -> [String] {
        allViews(view).flatMap { view -> [String] in
            var found: [String] = []
            if let label = view as? UILabel, let text = label.text { found.append(text) }
            if let button = view as? UIButton, let title = button.configuration?.title { found.append(title) }
            if let label = view.accessibilityLabel { found.append(label) }
            return found
        }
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

    private func controller(transport: L10nFakeTransport) -> ScreenSessionController {
        ScreenSessionController(
            serverName: "Studio Mac", hostPlatform: "Darwin", maxScreenSidePixels: 1704, autoReconnect: .disabled,
            networkMonitor: ManualScreenNetworkMonitor(),
            dialer: { ScreenDialEndpoint(transport: transport, token: "tok-l10n") })
    }

    private func live(theme: ShinTheme) async throws -> (L10nFakeTransport, ScreenSessionController, ScreenViewController) {
        let transport = L10nFakeTransport()
        let session = controller(transport: transport)
        let vc = ScreenViewController(controller: session, theme: theme, glassEnvironment: opaqueGlass)
        session.connect()
        try await waitUntil { !transport.sent.isEmpty }
        transport.push(.welcome(version: 1, width: 1440, height: 900, codec: .hevc))
        try await waitUntil { session.state == .connected }
        if let frame = ScreenPixelFrame.makeSyntheticDesktop(width: 1440, height: 900) {
            session.presentSyntheticFrame(frame, cursor: ScreenCursorState(x: 720, y: 450, isVisible: true))
        }
        return (transport, session, vc)
    }

    private func statusSheet(theme: ShinTheme = .appDark) -> ScreenHostStatusViewController {
        let status = HookScreenStatus(
            installed: true, running: true, enabled: true, screenPermission: true, inputPermission: true,
            desktop: "active", ports: [47310])
        return ScreenHostStatusViewController(
            hostName: "kubuntu", platform: .linux,
            status: HookAppStatus(state: .ready, version: "1.1.0+12", screenStatus: status), theme: theme)
    }

    func testScreenControlsAndHostStatusRenderInZhHansAndZhHantAndSwitchLive() async throws {
        let closed = ScreenViewController(
            controller: controller(transport: L10nFakeTransport()), theme: .appDark, glassEnvironment: opaqueGlass)
        HostRender.host(closed, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertTrue(texts(in: closed.view).contains("Remote screen"))
        XCTAssertTrue(texts(in: closed.view).contains("Connect"))

        let (transport, session, screen) = try await live(theme: .appDark)
        HostRender.host(screen, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertEqual(session.state, .connected)

        let expected: [(AppLanguage, String, String, String)] = [
            (.simplifiedChinese, "远程屏幕", "连接", "检查 Hook App"),
            (.traditionalChinese, "遠端畫面", "連線", "檢查 Hook App"),
        ]
        for (language, title, connect, _) in expected {
            ShinL10n.setLanguage(language, notify: false)
            let name = language.rawValue
            closed.applyLanguage()
            screen.applyLanguage()
            XCTAssertTrue(texts(in: closed.view).contains(title), "\(name): \(texts(in: closed.view))")
            XCTAssertTrue(texts(in: closed.view).contains(connect), name)
            XCTAssertEqual(session.state, .connected, "\(name): the session stays connected")
            XCTAssertFalse(transport.isClosed, "\(name): no reconnect")

            let sheet = statusSheet()
            HostRender.host(UINavigationController(rootViewController: sheet), size: HostRender.Device.iPhone.size,
                            theme: .dark)
            XCTAssertEqual(sheet.title, title, name)
            XCTAssertTrue(texts(in: sheet.view).contains { $0.hasPrefix("Hook App") }, "\(name): proper noun kept")

            let sizes = [CGSize(width: 320, height: 852), HostRender.Device.iPhone.size]
            assertClean(AccessibilityAudit.matrix(
                "screen-l10n-status-\(name)", sizes: sizes, categories: [.large, .accessibilityExtraLarge]) {
                UINavigationController(rootViewController: self.statusSheet())
            })
            assertClean(AccessibilityAudit.matrix(
                "screen-l10n-closed-\(name)", sizes: sizes, categories: [.large, .accessibilityExtraLarge]) {
                ScreenViewController(
                    controller: self.controller(transport: L10nFakeTransport()), theme: .appDark,
                    glassEnvironment: self.opaqueGlass)
            })
        }
        withExtendedLifetime((transport, session)) {}
    }

    /// Tier A evidence (2.7): the live remote screen with its controls in zh-Hans Dark, zh-Hant Light and zh-Hans
    /// at AX3 (`HOSTRENDER_OUT`).
    func testHostRendersRemoteScreenControlsInChinese() async throws {
        var written = 0
        let variants: [(String, AppLanguage, ShinTheme, HostRender.Theme, UIContentSizeCategory)] = [
            ("zh-Hans-dark", .simplifiedChinese, .appDark, .dark, .large),
            ("zh-Hant-light", .traditionalChinese, .appLight, .light, .large),
            ("zh-Hans-ax3", .simplifiedChinese, .appDark, .dark, .accessibilityExtraLarge),
        ]
        for (variant, language, theme, host, category) in variants {
            ShinL10n.setLanguage(language, notify: false)
            let (transport, session, vc) = try await live(theme: theme)
            HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: host, contentSizeCategory: category)
            vc.view.layoutIfNeeded()
            if let stack = allViews(vc.view).first(where: { $0.accessibilityIdentifier == "screen.controlsStack" }),
               !stack.isHidden, stack.frame.maxY <= 0 {
                let size = HostRender.Device.iPhone.size
                stack.transform = CGAffineTransform(translationX: 0, y: size.height - vc.view.safeAreaInsets.bottom - 8 - stack.frame.maxY)
            }
            let data = try HostRender.png(of: vc, size: HostRender.Device.iPhone.size, theme: host,
                                          contentSizeCategory: category)
            XCTAssertGreaterThan(data.count, 5_000)
            if let directory = HostRender.outputDirectory {
                try HostRender.write(data, name: "i18n-remote-screen-controls-\(variant)", to: directory)
            }
            written += 1
            withExtendedLifetime((transport, session)) {}
        }
        XCTAssertEqual(written, 3)
    }

    /// #952 PR 3 Tier A: the Remote Screen status sheet (ready and needs-grants) in de, fr, es, ja, ko and zh-Hans
    /// at 393 pt Dark and 320 pt AX3, with zero truncation in the audit.
    func testHostRendersStatusSheetInNewLanguagesWithZeroTruncation() throws {
        let languages: [AppLanguage] = [.german, .french, .spanish, .japanese, .korean, .simplifiedChinese]
        let grants = { ScreenHostStatusViewController(
            hostName: "Studio Mac", platform: .macOS, status: HookAppStatus(state: .needsGrants), theme: .appDark) }
        var written = 0
        for language in languages {
            ShinL10n.setLanguage(language, notify: false)
            for (scene, make) in [("ready", { self.statusSheet() }), ("needs-grants", grants)] {
                for (variant, size, category) in [
                    ("dark-393", HostRender.Device.iPhone.size, UIContentSizeCategory.large),
                    ("dark-320-ax3", CGSize(width: 320, height: 852), .accessibilityExtraLarge),
                ] {
                    let data = try HostRender.png(of: UINavigationController(rootViewController: make()), size: size,
                                                  theme: .dark, contentSizeCategory: category)
                    XCTAssertGreaterThan(data.count, 5_000)
                    if let directory = HostRender.outputDirectory {
                        try HostRender.write(
                            data, name: "l10n8-screen-status-\(scene)-\(language.rawValue)-\(variant)", to: directory)
                    }
                    written += 1
                }
                let reports = AccessibilityAudit.matrix(
                    "l10n8-screen-status-\(scene)-\(language.rawValue)",
                    sizes: [CGSize(width: 320, height: 852), HostRender.Device.iPhone.size],
                    categories: [.large, .accessibilityExtraLarge]) { UINavigationController(rootViewController: make()) }
                XCTAssertEqual(reports.flatMap(\.truncations), [], "\(language.rawValue) \(scene)")
            }
        }
        XCTAssertEqual(written, 24)
    }
}

private final class L10nFakeTransport: ScreenByteTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var onReceive: (@Sendable (Data) -> Void)?
    private let reader = ScreenHostReader()
    private var decoded: [ScreenHostMessage] = []
    private var closed = false

    var sent: [ScreenHostMessage] { lock.withLock { decoded } }
    var isClosed: Bool { lock.withLock { closed } }

    func start(onReceive: @escaping @Sendable (Data) -> Void, onClose: @escaping @Sendable (String?) -> Void) {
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
