import Foundation
#if canImport(UIKit)
import HostRender
import ShinDesign
import ShinL10n
import ShinModels
import ShinStore
import UIKit
import XCTest
@testable import SettingsUI

/// #906 PR 1 (criteria 1.4, 1.6): Settings › General › Language pushes the picker; a pick relabels the open
/// Settings stack on the same turn, with no relaunch.
@MainActor
final class LanguageSettingsUIKitTests: XCTestCase {
    override func setUp() async throws {
        try await super.setUp()
        ShinL10n.setLanguage(.english, notify: false)
    }

    override func tearDown() async throws {
        ShinL10n.setLanguage(.english, notify: false)
        try await super.tearDown()
    }

    private func languageModel(system: AppLanguage = .english) -> LanguageSettingsModel {
        LanguageSettingsModel(store: DefaultsAppLanguageStore(
            store: DefaultsStore(backend: InMemoryDefaultsBackend()), preferences: InMemoryAppLanguagePreferences()),
            launchArguments: [], systemLanguage: { system })
    }

    private func root(theme: ShinTheme = .appLight, language: LanguageSettingsModel?) -> SettingsRootViewController {
        let appearance = AppearanceSettingsModel(
            store: DefaultsAppearanceStore(store: DefaultsStore(backend: InMemoryDefaultsBackend())))
        let terminal = TerminalAppearanceSettingsModel(
            store: DefaultsTerminalAppearanceStore(store: DefaultsStore(backend: InMemoryDefaultsBackend())))
        let vc = SettingsRootViewController(
            theme: theme, model: appearance, appVersion: "1.3.0", appBuild: "243", terminal: terminal,
            terminalFonts: TerminalFontProvider(fontDirectory: nil))
        vc.homeLayout = HomeLayoutSettingsModel(
            store: DefaultsHomeLayoutStore(store: DefaultsStore(backend: InMemoryDefaultsBackend())))
        vc.language = language
        return vc
    }

    private func assertClean(_ reports: [AccessibilityAuditReport], file: StaticString = #filePath, line: UInt = #line) {
        for report in reports where !report.isClean {
            XCTFail(report.detail(), file: file, line: line)
        }
    }

    private func content(of cell: UITableViewCell) -> UIListContentConfiguration? {
        cell.contentConfiguration as? UIListContentConfiguration
    }

    func testGeneralLanguageRowPushesPickerSwitchesLiveAndPassesAX3AccessibilityAudit() throws {
        let language = languageModel()
        let vc = root(language: language)
        let navigation = UINavigationController(rootViewController: vc)
        HostRender.host(navigation, size: HostRender.Device.iPhone.size, theme: .light)
        let done = UIBarButtonItem(title: L10n.Common.done, style: .done, target: nil, action: nil)
        vc.navigationItem.rightBarButtonItem = done
        XCTAssertEqual(vc.title, "Settings")
        XCTAssertEqual(Array(vc.mainRows.prefix(4)), [.appearance, .language, .homeLayout, .terminal])
        XCTAssertEqual(vc.groupedRows.first, [.appearance, .language, .homeLayout, .terminal])

        let row = vc.tableView(vc.tableView, cellForRowAt: IndexPath(row: 1, section: 0))
        XCTAssertEqual(row.accessibilityIdentifier, "settings.row.language")
        XCTAssertEqual(row.imageView?.accessibilityIdentifier, "settings.badge.language")
        XCTAssertEqual(row.imageView?.image?.size, CGSize(width: 28, height: 28))
        XCTAssertEqual(row.textLabel?.text, "Language")
        XCTAssertEqual(row.detailTextLabel?.text, "English")
        XCTAssertEqual(row.accessibilityLabel, "Language, Follow System, English")
        XCTAssertEqual(row.accessoryType, .disclosureIndicator)

        vc.tableView(vc.tableView, didSelectRowAt: IndexPath(row: 1, section: 0))
        let page = try XCTUnwrap(navigation.topViewController as? LanguageSettingsViewController)
        page.loadViewIfNeeded()
        XCTAssertEqual(page.title, "Language")
        XCTAssertEqual(page.navigationItem.largeTitleDisplayMode, .never)
        XCTAssertEqual(page.tableView.numberOfRows(inSection: 0), 9)
        let system = page.tableView(page.tableView, cellForRowAt: IndexPath(row: 0, section: 0))
        let english = page.tableView(page.tableView, cellForRowAt: IndexPath(row: 1, section: 0))
        let simplified = page.tableView(page.tableView, cellForRowAt: IndexPath(row: 2, section: 0))
        let traditional = page.tableView(page.tableView, cellForRowAt: IndexPath(row: 3, section: 0))
        XCTAssertEqual([system, english, simplified, traditional].map(\.accessibilityIdentifier),
                       ["settings.language.system", "settings.language.en", "settings.language.zh-Hans",
                        "settings.language.zh-Hant"])
        let added = (4..<9).map { page.tableView(page.tableView, cellForRowAt: IndexPath(row: $0, section: 0)) }
        XCTAssertEqual(added.map(\.accessibilityIdentifier),
                       ["settings.language.ja", "settings.language.ko", "settings.language.de", "settings.language.fr",
                        "settings.language.es"])
        XCTAssertEqual(added.map { content(of: $0)?.text }, ["日本語", "한국어", "Deutsch", "Français", "Español"])
        XCTAssertEqual(added.map { content(of: $0)?.secondaryText },
                       ["Japanese", "Korean", "German", "French", "Spanish"])
        XCTAssertEqual(system.accessoryType, .checkmark)
        XCTAssertEqual(english.accessoryType, .none)
        XCTAssertEqual(content(of: system)?.text, "Follow System")
        XCTAssertEqual(content(of: system)?.secondaryText, "English")
        XCTAssertEqual(system.accessibilityLabel, "Follow System, English, Selected")
        XCTAssertEqual(content(of: english)?.text, "English")
        XCTAssertNil(content(of: english)?.secondaryText)
        XCTAssertEqual(content(of: simplified)?.text, "简体中文")
        XCTAssertEqual(content(of: simplified)?.secondaryText, "Simplified Chinese")
        XCTAssertEqual(system.accessibilityTraits, [.button, .selected])
        XCTAssertEqual(english.accessibilityTraits, [.button])
        XCTAssertEqual(english.accessibilityLabel, "English")
        XCTAssertEqual(simplified.accessibilityLabel, "简体中文, Simplified Chinese")
        _ = traditional
        XCTAssertEqual(page.footerText, "Updates the app interface immediately. Active terminal sessions and remote shells stay connected.")

        page.selectRow(at: 1)
        XCTAssertEqual(language.selection, .explicit(.english))
        XCTAssertEqual(vc.tableView(vc.tableView, cellForRowAt: IndexPath(row: 1, section: 0)).detailTextLabel?.text,
                       "English")
        XCTAssertEqual(page.tableView(page.tableView, cellForRowAt: IndexPath(row: 1, section: 0)).accessoryType,
                       .checkmark)
        XCTAssertEqual(page.tableView(page.tableView, cellForRowAt: IndexPath(row: 0, section: 0)).accessoryType,
                       .none)

        page.selectRow(at: 2)
        XCTAssertEqual(ShinL10n.currentLanguage, .simplifiedChinese)
        XCTAssertEqual(language.current, .simplifiedChinese)
        XCTAssertEqual(page.title, "语言")
        XCTAssertEqual(vc.title, "设置")
        XCTAssertEqual(done.title, "完成")
        let zhRow = vc.tableView(vc.tableView, cellForRowAt: IndexPath(row: 1, section: 0))
        XCTAssertEqual(zhRow.textLabel?.text, "语言")
        XCTAssertEqual(zhRow.detailTextLabel?.text, "简体中文")
        let zhSimplified = page.tableView(page.tableView, cellForRowAt: IndexPath(row: 2, section: 0))
        XCTAssertEqual(zhSimplified.accessoryType, .checkmark)
        XCTAssertNil(content(of: zhSimplified)?.secondaryText)
        XCTAssertEqual(content(of: page.tableView(page.tableView, cellForRowAt: IndexPath(row: 1, section: 0)))?.secondaryText, "英语")
        let zhSystem = page.tableView(page.tableView, cellForRowAt: IndexPath(row: 0, section: 0))
        XCTAssertEqual(content(of: zhSystem)?.text, "跟随系统")
        XCTAssertEqual(content(of: zhSystem)?.secondaryText, "English")

        page.selectRow(at: 3)
        XCTAssertEqual(page.title, "語言")
        XCTAssertEqual(vc.title, "設定")
        XCTAssertEqual(vc.tableView(vc.tableView, cellForRowAt: IndexPath(row: 1, section: 0)).detailTextLabel?.text, "繁體中文")

        page.selectRow(at: 3)
        XCTAssertEqual(language.current, .traditionalChinese)
        page.selectRow(at: 0)
        XCTAssertEqual(language.selection, .system)
        XCTAssertEqual(page.title, "Language")
        XCTAssertEqual(vc.title, "Settings")
        XCTAssertEqual(done.title, "Done")
        XCTAssertEqual(vc.tableView(vc.tableView, cellForRowAt: IndexPath(row: 1, section: 0)).detailTextLabel?.text,
                       "English")
        XCTAssertEqual(page.tableView(page.tableView, cellForRowAt: IndexPath(row: 0, section: 0)).accessoryType,
                       .checkmark)

        // Follow System on a Chinese device: the subtitle and the root value name the detected language.
        let detected = languageModel(system: .simplifiedChinese)
        let zhRoot = root(language: detected)
        XCTAssertTrue(detected.select(.system) == false)
        let zhPage = LanguageSettingsViewController(theme: .appLight, model: detected)
        zhPage.loadViewIfNeeded()
        XCTAssertEqual(content(of: zhPage.tableView(zhPage.tableView, cellForRowAt: IndexPath(row: 0, section: 0)))?
            .secondaryText, "简体中文")
        XCTAssertEqual(zhRoot.tableView(zhRoot.tableView, cellForRowAt: IndexPath(row: 1, section: 0))
            .detailTextLabel?.text, "简体中文")
        XCTAssertEqual(zhRoot.tableView(zhRoot.tableView, cellForRowAt: IndexPath(row: 1, section: 0))
            .accessibilityLabel, "Language, Follow System, 简体中文")

        XCTAssertFalse(root(language: nil).mainRows.contains(.language))

        let sizes = [CGSize(width: 320, height: 852), HostRender.Device.iPhone.size,
                     CGSize(width: 1032, height: 1376), CGSize(width: 951, height: 669)]
        for option in AppLanguage.allCases {
            ShinL10n.setLanguage(option, notify: false)
            for (theme, host) in [(ShinTheme.appLight, HostRender.Theme.light), (.appDark, .dark)] {
                assertClean(AccessibilityAudit.matrix(
                    "settings-language-\(option.rawValue)-\(host)", sizes: sizes,
                    categories: [.large, .accessibilityExtraLarge], theme: host) {
                    LanguageSettingsViewController(theme: theme, model: self.languageModel())
                })
                let wired = AccessibilityAudit.matrix(
                    "settings-root-language-\(option.rawValue)-\(host)", sizes: sizes,
                    categories: [.large, .accessibilityExtraLarge], theme: host) {
                    UINavigationController(rootViewController: self.root(theme: theme, language: self.languageModel()))
                }
                let unwired = AccessibilityAudit.matrix(
                    "settings-root-unwired-\(option.rawValue)-\(host)", sizes: sizes,
                    categories: [.large, .accessibilityExtraLarge], theme: host) {
                    UINavigationController(rootViewController: self.root(theme: theme, language: nil))
                }
                XCTAssertEqual(wired.map(\.totalViolations), unwired.map(\.totalViolations),
                               "the Language row adds root violations: \(wired.filter { !$0.isClean }.map { $0.detail() })")
            }
        }
    }

    /// Tier A evidence (1.6): Settings root and the Language page (Follow System and an explicit pick, #952) in each language; Light at Large on a 393 pt
    /// iPhone and Dark at AX3 on a 320 pt phone. Written as `i18n-*` only when `HOSTRENDER_OUT` is set.
    func testHostRendersSettingsRootAndLanguagePickerInEightLanguages() throws {
        var written = 0
        let variants: [(String, ShinTheme, HostRender.Theme, CGSize, UIContentSizeCategory)] = [
            ("light-large", .appLight, .light, HostRender.Device.iPhone.size, .large),
            ("dark-320-ax3", .appDark, .dark, CGSize(width: 320, height: 852), .accessibilityExtraLarge),
        ]
        for option in AppLanguage.allCases {
            ShinL10n.setLanguage(option, notify: false)
            for (variant, theme, host, size, category) in variants {
                let model = languageModel(system: option)
                let explicit = languageModel(system: .english)
                explicit.select(.explicit(option))
                let screens: [(String, UIViewController)] = [
                    ("settings-root", UINavigationController(rootViewController: root(theme: theme, language: model))),
                    ("settings-language", UINavigationController(
                        rootViewController: LanguageSettingsViewController(theme: theme, model: model))),
                    ("settings-language-explicit", UINavigationController(
                        rootViewController: LanguageSettingsViewController(theme: theme, model: explicit))),
                ]
                for (screen, controller) in screens {
                    let data = try HostRender.png(of: controller, size: size, theme: host, contentSizeCategory: category)
                    XCTAssertGreaterThan(data.count, 5_000)
                    if let directory = HostRender.outputDirectory {
                        try HostRender.write(data, name: "i18n-\(screen)-\(option.rawValue)-\(variant)", to: directory)
                    }
                    written += 1
                }
            }
        }
        XCTAssertEqual(written, 48)
    }
}
#endif
