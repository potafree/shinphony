#if canImport(UIKit)
import Foundation
import HostRender
import ShinDesign
import ShinL10n
import ShinModels
import ShinStore
import UIKit
import XCTest
@testable import SettingsUI

/// #906 PR 2 (criterion 2.5): Host Monitor, Shinphony Pro, Voice input and the Settings sidebar render in
/// zh-Hans and zh-Hant, relabel in place where they can be on screen during a switch, and pass the audit.
@MainActor
final class SettingsL10nUIKitTests: XCTestCase {
    private let gib: UInt64 = 1 << 30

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

    private func descendants(of view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    /// Label texts, button titles and accessibility labels under `view`.
    private func texts(in view: UIView) -> [String] {
        descendants(of: view).flatMap { view -> [String] in
            var found: [String] = []
            if let label = view as? UILabel, let text = label.text { found.append(text) }
            if let button = view as? UIButton {
                if let title = button.configuration?.title { found.append(title) }
                if let title = button.title(for: .normal) { found.append(title) }
            }
            if let segment = view as? UISegmentedControl {
                found += (0..<segment.numberOfSegments).compactMap { segment.titleForSegment(at: $0) }
            }
            if let label = view.accessibilityLabel { found.append(label) }
            return found
        }
    }

    private func snapshot() -> HostMonitorSnapshot {
        let total = 32 * gib
        return HostMonitorSnapshot(
            platform: .linux, hostname: "prod", platformDescription: "Linux 6.8 arm64", cores: 8,
            uptimeSeconds: 14 * 86_400, load: HostMonitorLoad(one: 1.42, five: 1.18, fifteen: 0.94), cpuPercent: 38,
            memory: HostMonitorMemory(totalBytes: total, usedBytes: total / 2, swapTotalBytes: 0, swapUsedBytes: 0),
            network: HostMonitorNetwork(interfaceName: "eth0", rxBytesPerSecond: 12_400_000, txBytesPerSecond: 1_800_000),
            disks: [HostMonitorDisk(mount: "/", totalBytes: 480 * gib, usedBytes: 342 * gib, availableBytes: 138 * gib)],
            processes: [HostMonitorProcess(pid: 101, user: "deploy", command: "vitest", cpuPercent: 64.5,
                                           residentBytes: 612 << 20)])
    }

    private struct IdleClock: HostMonitorClock {
        func sleep(seconds: Double) async throws { try await Task.sleep(nanoseconds: 3_600 * 1_000_000_000) }
    }

    private final class Collector: HostMonitorCollecting {
        func collectSample(for target: ServerInfoTarget, allowAuthorization: Bool) async throws -> HostMonitorRawSample {
            HostMonitorRawSample(platform: .linux, hostname: "prod", platformDescription: "Linux", cores: 8, receivedAt: 0)
        }
    }

    private func hostMonitor(theme: ShinTheme = .appDark) -> HostMonitorViewController {
        let target = ServerInfoTarget(id: "prod", name: "Production", address: "example@example.invalid")
        let poller = HostMonitorPoller(target: target, collector: Collector(), clock: IdleClock())
        let vc = HostMonitorViewController(theme: theme, poller: poller, liveModel: nil, copyText: { _ in })
        vc.loadViewIfNeeded()
        vc.apply(snapshot: snapshot())
        return vc
    }

    private func root(theme: ShinTheme = .appDark) -> SettingsRootViewController {
        let appearance = AppearanceSettingsModel(
            store: DefaultsAppearanceStore(store: DefaultsStore(backend: InMemoryDefaultsBackend())))
        let terminal = TerminalAppearanceSettingsModel(
            store: DefaultsTerminalAppearanceStore(store: DefaultsStore(backend: InMemoryDefaultsBackend())))
        return SettingsRootViewController(
            theme: theme, model: appearance, appVersion: "1.3.0", appBuild: "243", terminal: terminal,
            terminalFonts: TerminalFontProvider(fontDirectory: nil))
    }

    func testHostMonitorProVoiceAndSidebarRenderInZhHansAndZhHantAndPassAX3Audit() async throws {
        let monitor = hostMonitor()
        HostRender.host(UINavigationController(rootViewController: monitor), size: HostRender.Device.iPhone.size,
                        theme: .dark)
        XCTAssertTrue(texts(in: monitor.view).contains("Memory"))
        XCTAssertTrue(texts(in: monitor.view).contains("Top Processes"))

        let settings = root()
        let wide = UINavigationController(rootViewController: settings)
        HostRender.host(wide, size: CGSize(width: 1032, height: 1376), theme: .dark)
        let sidebar = try XCTUnwrap(settings.sidebarView)
        XCTAssertTrue(texts(in: sidebar).contains("General"))
        XCTAssertTrue(texts(in: sidebar).contains("Categories"))

        let (voiceModel, _) = await VoiceSettingsFixtures.model(advanced: true)
        let expected: [(AppLanguage, String, String, String, String, String, String)] = [
            (.simplifiedChinese, "内存", "高占用进程", "通用", "分类", "源代码", "语音输入"),
            (.traditionalChinese, "記憶體", "高耗用行程", "一般", "類別", "原始碼", "語音輸入"),
        ]
        for (language, memory, top, general, categories, sourceCode, voiceTitle) in expected {
            ShinL10n.setLanguage(language, notify: false)
            let name = language.rawValue
            settings.applyLanguage()
            XCTAssertTrue(texts(in: sidebar).contains(general), "\(name): sidebar \(texts(in: sidebar))")
            XCTAssertTrue(texts(in: sidebar).contains(categories), name)
            XCTAssertEqual(settings.title, L10n.Settings.title, name)

            let page = hostMonitor()
            HostRender.host(UINavigationController(rootViewController: page), size: HostRender.Device.iPhone.size,
                            theme: .dark)
            XCTAssertTrue(texts(in: page.view).contains(memory), "\(name): \(texts(in: page.view))")
            XCTAssertTrue(texts(in: page.view).contains(top), name)
            XCTAssertTrue(texts(in: page.view).contains("CPU"), "\(name): CPU stays CPU")

            let help = HelpAndPrivacyViewController(theme: .appDark, appVersion: "1.3.0", appBuild: "243")
            HostRender.host(help, size: HostRender.Device.iPhone.size, theme: .dark)
            XCTAssertTrue(texts(in: help.view).contains(sourceCode), "\(name): \(texts(in: help.view))")

            let voice = VoiceSettingsViewController(theme: .appDark, model: voiceModel)
            HostRender.host(VoiceSettingsFixtures.nav(voice), size: HostRender.Device.iPhone.size, theme: .dark)
            XCTAssertEqual(voice.title, voiceTitle, name)

            let sizes = [CGSize(width: 320, height: 852), HostRender.Device.iPhone.size]
            let categoriesAX: [UIContentSizeCategory] = [.large, .accessibilityExtraLarge]
            assertClean(AccessibilityAudit.matrix("settings-l10n-host-monitor-\(name)", sizes: sizes, categories: categoriesAX) {
                UINavigationController(rootViewController: self.hostMonitor())
            })
            assertClean(AccessibilityAudit.matrix("settings-l10n-voice-\(name)", sizes: sizes, categories: categoriesAX) {
                VoiceSettingsFixtures.nav(VoiceSettingsViewController(theme: .appDark, model: voiceModel))
            })
        }
    }

    /// Carry-over A (#906 PR 2): the root's version footer is the themed footnote (`theme.textSecondary`) in Dark,
    /// localized after a switch, and the system footer label is hidden under it.
    func testRootVersionFooterIsThemedAndFollowsTheLanguage() throws {
        let settings = root(theme: .appDark)
        HostRender.host(UINavigationController(rootViewController: settings), size: HostRender.Device.iPhone.size,
                        theme: .dark)
        let table = settings.tableView
        let last = table.numberOfSections - 1
        table.scrollToRow(at: IndexPath(row: table.numberOfRows(inSection: last) - 1, section: last), at: .bottom,
                          animated: false)
        table.layoutIfNeeded()
        let label = try XCTUnwrap(
            descendants(of: table).compactMap { $0 as? UILabel }
                .first { $0.accessibilityIdentifier == "settings.version.footer.\(last)" })
        XCTAssertEqual(label.text, "Shinphony 1.3.0 (243)")
        XCTAssertEqual(label.textColor, ShinTheme.appDark.textSecondary.uiColor)
        let systemLabels = descendants(of: table).compactMap { $0 as? UILabel }
            .filter { $0.text == "Shinphony 1.3.0 (243)" && $0 !== label && !$0.isHidden }
        XCTAssertEqual(systemLabels, [], "the system footer label stays hidden")
    }

    /// Tier A evidence (2.7): Host Monitor in zh-Hans Dark, zh-Hant Light and zh-Hans at AX3 (`HOSTRENDER_OUT`).
    func testHostRendersHostMonitorInChinese() throws {
        var written = 0
        let variants: [(String, AppLanguage, ShinTheme, HostRender.Theme, UIContentSizeCategory)] = [
            ("zh-Hans-dark", .simplifiedChinese, .appDark, .dark, .large),
            ("zh-Hant-light", .traditionalChinese, .appLight, .light, .large),
            ("zh-Hans-ax3", .simplifiedChinese, .appDark, .dark, .accessibilityExtraLarge),
        ]
        for (variant, language, theme, host, category) in variants {
            ShinL10n.setLanguage(language, notify: false)
            let data = try HostRender.png(
                of: UINavigationController(rootViewController: hostMonitor(theme: theme)),
                size: HostRender.Device.iPhone.size, theme: host, contentSizeCategory: category)
            XCTAssertGreaterThan(data.count, 5_000)
            if let directory = HostRender.outputDirectory {
                try HostRender.write(data, name: "i18n-host-monitor-\(variant)", to: directory)
            }
            written += 1
        }
        XCTAssertEqual(written, 3)
    }

    /// #952 PR 3 / #1206 Tier A: Help & privacy (including Source Code) across all 8 languages at 393 pt Dark
    /// and 320 pt AX3, with native translations and zero truncation in the audit (`HOSTRENDER_OUT`).
    func testHostRendersHelpAndSourceCodeInAllLanguagesWithZeroTruncation() throws {
        let languages: [(AppLanguage, String)] = [
            (.english, "Source Code"),
            (.simplifiedChinese, "源代码"),
            (.traditionalChinese, "原始碼"),
            (.japanese, "ソースコード"),
            (.korean, "소스 코드"),
            (.german, "Quellcode"),
            (.french, "Code source"),
            (.spanish, "Código fuente"),
        ]
        let variants: [(String, CGSize, UIContentSizeCategory)] = [
            ("dark-393", HostRender.Device.iPhone.size, .large),
            ("dark-320-ax3", CGSize(width: 320, height: 852), .accessibilityExtraLarge),
        ]
        var written = 0
        for (language, expectedSourceCode) in languages {
            ShinL10n.setLanguage(language, notify: false)
            for (variant, size, category) in variants {
                let page = HelpAndPrivacyViewController(theme: .appDark, appVersion: "1.3.5", appBuild: "223")
                HostRender.host(page, size: size, theme: .dark, contentSizeCategory: category)
                XCTAssertTrue(texts(in: page.view).contains(expectedSourceCode), "\(language.rawValue): \(texts(in: page.view))")
                let data = try HostRender.png(of: page, size: size, theme: .dark, contentSizeCategory: category)
                XCTAssertGreaterThan(data.count, 5_000)
                if let directory = HostRender.outputDirectory {
                    try HostRender.write(data, name: "l10n8-help-\(language.rawValue)-\(variant)", to: directory)
                }
                written += 1
            }
            let reports = AccessibilityAudit.matrix(
                "l10n8-help-\(language.rawValue)", sizes: [CGSize(width: 320, height: 852), HostRender.Device.iPhone.size],
                categories: [.large, .accessibilityExtraLarge]) {
                    HelpAndPrivacyViewController(theme: .appDark, appVersion: "1.3.5", appBuild: "223")
                }
            XCTAssertEqual(reports.flatMap(\.truncations), [], language.rawValue)
        }
        XCTAssertEqual(written, 16)
    }
}
#endif
