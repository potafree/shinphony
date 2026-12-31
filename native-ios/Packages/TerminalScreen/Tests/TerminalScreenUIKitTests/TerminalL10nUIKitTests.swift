#if canImport(UIKit)
import AppCore
import HostRender
import Sessions
import ShinDesign
import ShinL10n
import ShinModels
import UIKit
import XCTest
@testable import TerminalScreen

/// #906 PR 2 (criterion 2.4): a language switch relabels an open terminal page (top bar, ⋯ menu, helpers pill,
/// composer, voice sheet, helpers sheet) in place. The live terminal buffer and the #913 / #909 top-bar budgets on
/// a 393 pt iPhone and the 455.5 pt Duo pane are untouched.
@MainActor
private final class RefreshableToolContent: UIViewController, ShinLanguageRefreshing {
    private(set) var applied = 0
    func applyLanguage() { applied += 1 }
}

@MainActor
private final class RefreshableToolProvider: TerminalToolProvider {
    let tools: [TerminalTool] = [.files, .git]
    private(set) var made: [TerminalTool: RefreshableToolContent] = [:]

    func makeContent(for tool: TerminalTool, theme: ShinTheme) -> UIViewController {
        let content = RefreshableToolContent()
        made[tool] = content
        return content
    }
}

@MainActor
final class TerminalL10nUIKitTests: XCTestCase {
    private var retained: [UIViewController] = []

    override func setUp() async throws {
        try await super.setUp()
        ShinL10n.setLanguage(.english, notify: false)
    }

    override func tearDown() async throws {
        ShinL10n.setLanguage(.english, notify: false)
        retained.removeAll()
        try await super.tearDown()
    }

    private func hostedPage(width: CGFloat, regular: Bool) throws -> TerminalPageViewController {
        let page = try PageFixtures.page(
            theme: .appDark, session: HerdrHelpersFixtures.session(manager: .hc), tools: HelpersBarTools())
        page.apply(header: HerdrHelpersFixtures.longHeader)
        HostRender.host(page, size: CGSize(width: width, height: regular ? 669 : 852), theme: .dark)
        if regular {
            page.traitOverrides.horizontalSizeClass = .regular
            page.updateTraitsIfNeeded()
        }
        page.setHelpers(.parent(subtree: HerdrHelpersFixtures.subtree))
        PageFixtures.settle(page.view)
        retained.append(page)
        return page
    }

    private func assertBudget(_ page: TerminalPageViewController, _ name: String, minTitle: CGFloat,
                              file: StaticString = #filePath, line: UInt = #line) throws {
        page.view.setNeedsLayout()
        PageFixtures.settle(page.view)
        let bar = page.topBar
        let pill = try XCTUnwrap(bar.toolPill, name, file: file, line: line)
        XCTAssertFalse(bar.helpersButton.isHidden, name, file: file, line: line)
        XCTAssertGreaterThanOrEqual(bar.helpersButton.bounds.width, 48, "\(name): helpers pill squeezed", file: file, line: line)
        XCTAssertGreaterThan(pill.bounds.width, 50, "\(name): tool pill crushed", file: file, line: line)
        XCTAssertGreaterThanOrEqual(pill.bounds.width, bar.toolMenuButton.intrinsicContentSize.width - 0.5,
                                    "\(name): tool pill compressed", file: file, line: line)
        XCTAssertGreaterThanOrEqual(bar.backButton.bounds.width, 44, name, file: file, line: line)
        XCTAssertGreaterThanOrEqual(bar.moreButton.bounds.width, 44, name, file: file, line: line)
        XCTAssertGreaterThanOrEqual(bar.titleButton.bounds.width, minTitle, "\(name): title room", file: file, line: line)
        let row: [UIView] = [bar.backButton, bar.titleButton, bar.helpersButton, pill, bar.moreButton]
        let frames = row.map { $0.convert($0.bounds, to: bar) }
        for index in 1..<frames.count {
            XCTAssertLessThanOrEqual(frames[index - 1].maxX, frames[index].minX + 0.5,
                                     "\(name): \(index - 1) overlaps \(index)", file: file, line: line)
        }
        XCTAssertLessThanOrEqual(frames[frames.count - 1].maxX, bar.bounds.maxX + 0.5, name, file: file, line: line)
        let barInPage = bar.convert(bar.bounds, to: page.view)
        XCTAssertLessThanOrEqual(barInPage.maxX, page.view.bounds.maxX + 0.5, "\(name): crosses the hinge", file: file, line: line)
    }

    func testTerminalTopBarComposerHelpersAndVoiceSwitchWithoutResettingTerminalBuffer() throws {
        let phone = try hostedPage(width: 393, regular: false)
        let duo = try hostedPage(width: 455.5, regular: true)
        phone.terminalView.feed(Data("hello-pty\r\n".utf8))
        let terminal = phone.terminalView.terminal
        XCTAssertEqual(try terminal.rowText(0), "hello-pty")
        XCTAssertEqual(phone.composerView.placeholderLabel.text, "Write a prompt…")
        XCTAssertEqual(phone.composerView.sendButton.accessibilityLabel, "Send")
        XCTAssertEqual(phone.topBar.helpersButton.accessibilityLabel, "Helpers")
        XCTAssertTrue(HerdrHelpersFixtures.menuTitles(phone.topBar.moreButton.menu).contains("Helpers (6)"))
        try assertBudget(phone, "iphone-393-en", minTitle: 160)
        try assertBudget(duo, "duo-455.5-en", minTitle: 220)

        let helpers = HerdrHelpersFixtures.controller()
        HostRender.host(helpers, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertEqual(helpers.titleLabel.text, "Helpers")

        let expected: [(AppLanguage, String, String, String, String, String)] = [
            (.simplifiedChinese, "输入提示词…", "发送", "助手", "助手 (6)", "粘贴"),
            (.traditionalChinese, "輸入提示詞…", "傳送", "助手", "助手 (6)", "貼上"),
            (.english, "Write a prompt…", "Send", "Helpers", "Helpers (6)", "Paste"),
        ]
        for (language, placeholder, send, helpersTitle, helpersMenu, paste) in expected {
            ShinL10n.setLanguage(language, notify: false)
            phone.applyLanguage()
            duo.applyLanguage()
            helpers.applyLanguage()
            let name = language.rawValue
            XCTAssertTrue(phone.terminalView.terminal === terminal, "\(name): the live Terminal is kept")
            XCTAssertEqual(try phone.terminalView.terminal.rowText(0), "hello-pty", "\(name): buffer line 0")
            XCTAssertEqual(phone.composerView.placeholderLabel.text, placeholder, name)
            XCTAssertEqual(phone.composerView.sendButton.accessibilityLabel, send, name)
            XCTAssertEqual(phone.topBar.helpersButton.accessibilityLabel, helpersTitle, name)
            let menu = HerdrHelpersFixtures.menuTitles(phone.topBar.moreButton.menu)
            XCTAssertTrue(menu.contains(helpersMenu), "\(name): ⋯ \(menu)")
            XCTAssertTrue(menu.contains(paste), "\(name): ⋯ \(menu)")
            XCTAssertEqual(helpers.titleLabel.text, helpersTitle, name)
            try assertBudget(phone, "iphone-393-\(name)", minTitle: 160)
            try assertBudget(duo, "duo-455.5-\(name)", minTitle: 220)
        }

        ShinL10n.setLanguage(.traditionalChinese, notify: false)
        let voice = VoicePreviewSheetViewController(
            theme: .appDark,
            result: VoiceFixtures.result(
                original: "git status", text: "git status", style: VoiceSettings.builtInStyles[1],
                settings: VoiceFixtures.settings(post: true)),
            service: FakeVoiceService(), target: "Mac mini", onInsert: { _, _ in nil })
        voice.loadViewIfNeeded()
        XCTAssertEqual(voice.title, "語音輸入")
    }

    /// Tier A evidence (2.7): Terminal + Composer and the Helpers sheet in zh-Hans Dark, zh-Hant Light and
    /// zh-Hans at AX3 (`HOSTRENDER_OUT`).
    func testHostRendersTerminalComposerAndHelpersInChinese() throws {
        var written = 0
        let variants: [(String, AppLanguage, ShinTheme, HostRender.Theme, UIContentSizeCategory)] = [
            ("zh-Hans-dark", .simplifiedChinese, .appDark, .dark, .large),
            ("zh-Hant-light", .traditionalChinese, .appLight, .light, .large),
            ("zh-Hans-ax3", .simplifiedChinese, .appDark, .dark, .accessibilityExtraLarge),
        ]
        for (variant, language, theme, host, category) in variants {
            ShinL10n.setLanguage(language, notify: false)
            let page = try PageFixtures.page(
                theme: theme, terminalTheme: theme.isDark ? .builtIn(.shinphonyDark) : .builtIn(.solarizedLight),
                session: HerdrHelpersFixtures.session(manager: .hc), tools: HelpersBarTools())
            page.setHelpers(.parent(subtree: HerdrHelpersFixtures.subtree))
            page.terminalView.feed(Data(PageFixtures.sampleOutput.utf8))
            page.showComposer()
            let rig = ComposerRenderRig.make(page: page, device: .iPhone)
            let composer = try HostRender.png(of: rig, size: HostRender.Device.iPhone.size, theme: host,
                                              contentSizeCategory: category)
            let sheet = try HostRender.png(of: HerdrHelpersFixtures.controller(theme: theme),
                                           size: HostRender.Device.iPhone.size, theme: host, contentSizeCategory: category)
            for (name, data) in [("terminal-composer", composer), ("herdr-helpers", sheet)] {
                XCTAssertGreaterThan(data.count, 5_000)
                if let directory = HostRender.outputDirectory {
                    try HostRender.write(data, name: "i18n-\(name)-\(variant)", to: directory)
                }
                written += 1
            }
        }
        XCTAssertEqual(written, 6)
    }

    /// #952 PR 3 Tier A: the terminal page (TopBar + Composer) and the Herdr Helpers sheet in de, fr, es, ja, ko and
    /// zh-Hans at 393 pt Dark. The top bar keeps its #913 / #909 budgets on a 393 pt iPhone and the 455.5 pt Duo
    /// pane, and the top bar and the Helpers sheet show zero truncation (Helpers also at 320 pt AX3).
    func testHostRendersTopBarAndHelpersInNewLanguagesWithinBudget() throws {
        let languages: [AppLanguage] = [.german, .french, .spanish, .japanese, .korean, .simplifiedChinese]
        var written = 0
        var truncations: [String] = []
        // The long-header fixture's title and computer · space truncate by design (user data, the same in every
        // language): only a top-bar truncation English does not have counts.
        func topBarTruncations(_ page: TerminalPageViewController, _ screen: String) -> Set<String> {
            Set(AccessibilityAudit.analyze(page.topBar, screen: screen).truncations)
        }
        let english = [
            ("iphone-393", topBarTruncations(try hostedPage(width: 393, regular: false), "en-iphone")),
            ("duo-455.5", topBarTruncations(try hostedPage(width: 455.5, regular: true), "en-duo")),
        ]
        XCTAssertFalse(english[0].1.isEmpty, "the baseline sees the long-header fixture")
        for language in languages {
            ShinL10n.setLanguage(language, notify: false)
            let name = language.rawValue
            let phone = try hostedPage(width: 393, regular: false)
            let duo = try hostedPage(width: 455.5, regular: true)
            try assertBudget(phone, "iphone-393-\(name)", minTitle: 160)
            try assertBudget(duo, "duo-455.5-\(name)", minTitle: 220)
            for ((device, page), (_, baseline)) in zip([("iphone-393", phone), ("duo-455.5", duo)], english) {
                truncations += topBarTruncations(page, "l10n8-topbar-\(device)-\(name)").subtracting(baseline)
                    .sorted().map { "\(name) topbar \(device): \($0)" }
            }

            let page = try PageFixtures.page(
                theme: .appDark, terminalTheme: .builtIn(.shinphonyDark),
                session: HerdrHelpersFixtures.session(manager: .hc), tools: HelpersBarTools())
            page.setHelpers(.parent(subtree: HerdrHelpersFixtures.subtree))
            page.terminalView.feed(Data(PageFixtures.sampleOutput.utf8))
            page.showComposer()
            let rig = ComposerRenderRig.make(page: page, device: .iPhone)
            let composer = try HostRender.png(of: rig, size: HostRender.Device.iPhone.size, theme: .dark)
            var shots: [(String, Data)] = [("terminal-composer-\(name)-dark-393", composer)]
            for (variant, size, category) in [
                ("dark-393", HostRender.Device.iPhone.size, UIContentSizeCategory.large),
                ("dark-320-ax3", CGSize(width: 320, height: 852), .accessibilityExtraLarge),
            ] {
                let sheet = HerdrHelpersFixtures.controller(theme: .appDark)
                shots.append(("herdr-helpers-\(name)-\(variant)",
                              try HostRender.png(of: sheet, size: size, theme: .dark, contentSizeCategory: category)))
                truncations += AccessibilityAudit.run(
                    HerdrHelpersFixtures.controller(theme: .appDark), screen: "l10n8-helpers-\(name)-\(variant)",
                    size: size, category: category).truncations.map { "\(name) helpers \(variant): \($0)" }
            }
            for (shot, data) in shots {
                XCTAssertGreaterThan(data.count, 5_000)
                if let directory = HostRender.outputDirectory {
                    try HostRender.write(data, name: "l10n8-\(shot)", to: directory)
                }
                written += 1
            }
        }
        XCTAssertEqual(truncations, [])
        XCTAssertEqual(written, 18)
    }

    /// #906 PR 3: the Files and Git tool pages a terminal page holds relabel with the page, without reconnecting.
    func testPageForwardsTheLanguageSwitchToTheToolPagesItHolds() throws {
        let provider = RefreshableToolProvider()
        let page = try PageFixtures.page(tools: provider)
        PageFixtures.host(page, device: .iPhone)
        page.selectTool(.files)
        page.selectTool(.git)
        XCTAssertEqual(provider.made.count, 2)
        ShinL10n.setLanguage(.traditionalChinese, notify: false)
        page.applyLanguage()
        XCTAssertEqual(provider.made.values.map(\.applied), [1, 1])
    }
}
#endif
