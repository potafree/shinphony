#if canImport(UIKit)
import AppCore
import AppCoreTesting
import HostRender
import ShinDesign
import ShinModels
import ShinVoice
import TerminalUI
import UIKit
import XCTest
@testable import TerminalScreen

@MainActor
private final class F1Tools: TerminalToolProvider {
    let tools: [TerminalTool] = [.files, .git]
    func makeContent(for tool: TerminalTool, theme: ShinTheme) -> UIViewController { UIViewController() }
}

/// F1 (#751): where Paste can be found on the terminal page (key bar first screen, long-press menu, ⋯ menu), the
/// key bar and composer leaving with the terminal tool, and the composer and command-output setup fixes.
@MainActor
final class F1WorkspaceChromeUIKitTests: XCTestCase {
    private func page(theme: ShinTheme = .appDark, status: SessionStatus = .connected,
                      keyBarActions: [TerminalAccessoryAction] = TerminalAccessoryAction.defaultActions,
                      category: UIContentSizeCategory = .large
    ) throws -> TerminalPageViewController {
        let page = try PageFixtures.page(theme: theme, session: PageFixtures.session(status), tools: F1Tools(),
                                         keyBarActions: keyBarActions)
        // The app mounts the microphone (TerminalVoiceFlow.install) and the attach button (AppM5) in the fixed
        // group on every width; so does this page.
        page.loadViewIfNeeded()
        page.keyBar.setVoiceButton(VoiceMicButton(
            theme: theme, controller: VoiceFixtures.controller(recorder: FakeVoiceRecorder()), prominent: true))
        page.keyBar.setSwitcherButton(KeyBarSwitcherButton(theme: theme))
        let attach = UIButton(type: .system)
        attach.setImage(UIImage(systemName: "paperclip"), for: .normal)
        attach.tintColor = theme.textSecondary.uiColor
        attach.accessibilityIdentifier = "terminal.attach"
        attach.translatesAutoresizingMaskIntoConstraints = false
        attach.widthAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch).isActive = true
        attach.heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch).isActive = true
        page.keyBar.setAttachButton(attach)
        return PageFixtures.host(page, device: .iPhone, theme: theme.isDark ? .dark : .light, category: category)
    }

    private func titles(_ menu: UIMenu?) -> [[String]] {
        (menu?.children ?? []).map { element in
            (element as? UIMenu).map { $0.children.map(\.title) } ?? [element.title]
        }
    }

    private func action(_ title: String, in menu: UIMenu?) -> UIAction? {
        for element in menu?.children ?? [] {
            if let action = element as? UIAction, action.title == title { return action }
            if let found = action(title, in: element as? UIMenu) { return found }
        }
        return nil
    }

    // MARK: Key bar

    func testPasteIsOnTheFirstScreenOfA393ptPhoneWithTheDefaultKeys() throws {
        let page = try page()
        XCTAssertEqual(page.view.bounds.width, 393)
        let bar = page.keyBar
        let row = bar.stack.arrangedSubviews.prefix(6).map { $0.accessibilityIdentifier ?? "" }
        XCTAssertEqual(row, ["terminal-key-keyboard", "terminal-key-escape", "terminal-key-tab", "terminal-key-paste",
                             "terminal-key-control", "terminal-key-alt"])
        let paste = try XCTUnwrap(bar.key(.action(.paste)))
        XCTAssertEqual(bar.scrollView.contentOffset.x, 0, "nothing was scrolled")
        let frame = paste.convert(paste.bounds, to: bar)
        XCTAssertGreaterThanOrEqual(frame.minX, bar.scrollView.frame.minX)
        XCTAssertFalse(bar.trailingFade.isHidden, "more keys lie beyond the row")
        XCTAssertLessThanOrEqual(frame.maxX, bar.trailingFade.frame.minX,
                                 "Paste is inside the row's visible part and clear of the fade at its end")
        XCTAssertGreaterThanOrEqual(frame.width, 44)
    }

    func testASavedOrderIsShownAsSaved() throws {
        let saved: [TerminalAccessoryAction] = [.tmux, .pageUp, .pageDown, .ctrlC, .paste, .tab, .escape, .arrowUp]
        let page = try page(keyBarActions: saved)
        let shown = page.keyBar.items.compactMap { item -> TerminalAccessoryAction? in
            if case let .action(action) = item { return action }
            return nil
        }
        XCTAssertEqual(shown, saved)
    }

    // MARK: Menus

    func testTheLongPressMenuLeadsWithPasteAndSelectAll() async throws {
        let page = try page()
        var clipboard: String? = "ls -la"
        var services = page.terminalView.services
        services.readPasteboard = { clipboard }
        services.pasteboardHasStrings = { clipboard != nil }
        page.terminalView.services = services
        let terminal = RecordingSessionTerminal()
        page.attach(terminal)

        let interaction = try XCTUnwrap(page.terminalView.interactions.compactMap { $0 as? UIEditMenuInteraction }.first)
        func editMenu() -> UIMenu? {
            page.terminalView.editMenuInteraction(interaction,
                menuFor: UIEditMenuConfiguration(identifier: nil, sourcePoint: .zero), suggestedActions: [])
        }
        let menu = try XCTUnwrap(editMenu())
        XCTAssertEqual(menu.children.prefix(2).map(\.title), ["Paste", "Select All"])
        XCTAssertEqual(titles(menu).last, [
            "Copy last command output", "Previous command output", "Next command output", "Copy whole buffer",
            "Command output setup…"
        ])
        XCTAssertFalse(page.terminalView.interactions.compactMap { $0 as? UIContextMenuInteraction }.contains {
            ($0.delegate as AnyObject?) === page
        }, "the page has no independent context-menu interaction")

        try XCTUnwrap(action("Paste", in: menu)).performWithSender(nil, target: nil)
        await page.bridge.flush()
        let sent = await terminal.sent
        XCTAssertEqual(sent, ["ls -la"])

        page.terminalView.feed(Data("alpha beta".utf8))
        try XCTUnwrap(action("Select All", in: menu)).performWithSender(nil, target: nil)
        XCTAssertTrue(page.terminalView.controller.hasSelection)

        page.terminalView.controller.clearSelection()
        clipboard = nil
        XCTAssertEqual(titles(editMenu()).first, ["Select All"], "no Paste with an empty clipboard")
        clipboard = "x"
        page.apply(session: PageFixtures.session(.disconnected))
        XCTAssertEqual(titles(editMenu()).first, ["Select All"], "no Paste while not connected")
    }

    func testBlankReleasePreservesPasteAndOutput() throws {
        let page = try page()
        XCTAssertFalse(page.terminalView.interactions.compactMap { $0 as? UIContextMenuInteraction }.contains {
            ($0.delegate as AnyObject?) === page
        }, "the page has no independent context-menu interaction")
        XCTAssertEqual(page.terminalView.interactions.filter { $0 is UIEditMenuInteraction }.count, 1)
        let output = try XCTUnwrap(page.topBar.moreButton.menu?.children.last as? UIMenu)
        XCTAssertEqual(output.title, "Command output")
        XCTAssertEqual(output.children.compactMap { $0 as? UIDeferredMenuElement }.count, 1)
        XCTAssertNotNil(action("Copy last command output", in: page.topBar.outputMenuBuilder?()))
        XCTAssertNotNil(action("Command output setup…", in: page.topBar.outputMenuBuilder?()))
        page.terminalView.feed(Data("\u{1b}]133;A\u{7}prompt ".utf8))
        XCTAssertNil(action("Command output setup…", in: page.topBar.outputMenuBuilder?()))
    }

    func testTheMoreMenuLeadsWithPasteAndCustomizeKeyBar() async throws {
        let page = try page()
        var services = page.terminalView.services
        services.readPasteboard = { "whoami" }
        services.pasteboardHasStrings = { true }
        page.terminalView.services = services
        let terminal = RecordingSessionTerminal()
        page.attach(terminal)
        var customized = 0
        var forwarded: [TerminalSessionAction] = []
        page.onCustomizeKeyBar = { customized += 1 }
        page.onSessionAction = { action, _ in forwarded.append(action) }

        let menu = page.topBar.moreButton.menu
        XCTAssertEqual(titles(menu).first, ["Paste", "Customize Key Bar"])
        XCTAssertEqual(titles(menu).dropFirst().dropLast().map { $0 }, [
            ["Rename", "Session Details", "Terminal Appearance"], ["Disconnect"], ["Close Session"]
        ])
        XCTAssertEqual((menu?.children.last as? UIMenu)?.title, "Command output")
        XCTAssertEqual(page.topBar.outputMenuBuilder?()?.children.map(\.title), [
            "Copy last command output", "Previous command output", "Next command output", "Copy whole buffer",
            "Command output setup…"
        ])
        XCTAssertEqual(action("Paste", in: menu)?.image, UIImage(systemName: "doc.on.clipboard"))
        XCTAssertEqual(action("Customize Key Bar", in: menu)?.image, UIImage(systemName: "slider.horizontal.3"))

        try XCTUnwrap(action("Paste", in: menu)).performWithSender(nil, target: nil)
        await page.bridge.flush()
        let sent = await terminal.sent
        XCTAssertEqual(sent, ["whoami"])
        try XCTUnwrap(action("Customize Key Bar", in: menu)).performWithSender(nil, target: nil)
        XCTAssertEqual(customized, 1)
        XCTAssertEqual(forwarded, [], "the page handles both itself")
        try XCTUnwrap(action("Rename", in: menu)).performWithSender(nil, target: nil)
        XCTAssertEqual(forwarded, [.rename])
        try XCTUnwrap(action("Terminal Appearance", in: menu)).performWithSender(nil, target: nil)
        XCTAssertEqual(forwarded, [.rename, .appearance])
    }

    // MARK: Tools

    func testTheKeyBarAndComposerLeaveWithTheTerminalTool() throws {
        let page = try page()
        XCTAssertFalse(page.keyBar.isHidden)
        for tool in [TerminalTool.files, .git] {
            page.selectTool(tool)
            XCTAssertTrue(page.keyBar.isHidden, "\(tool)")
            XCTAssertTrue(page.composerView.isHidden, "\(tool)")
        }
        page.selectTool(.terminal)
        XCTAssertFalse(page.keyBar.isHidden)
        XCTAssertTrue(page.composerView.isHidden)

        // An open composer comes back with its draft.
        page.showComposer()
        page.composerView.setText("draft")
        page.composerView.onTextChanged?("draft")
        page.selectTool(.git)
        XCTAssertTrue(page.keyBar.isHidden)
        XCTAssertTrue(page.composerView.isHidden)
        page.selectTool(.terminal)
        XCTAssertTrue(page.isComposerVisible)
        XCTAssertTrue(page.keyBar.isHidden, "the composer replaces the key bar")
        XCTAssertEqual(page.composerView.text, "draft")
        page.hideComposer()
        XCTAssertFalse(page.keyBar.isHidden)
    }

    func testAToolPageUsesTheHeightTheKeyBarLeftAndTheSessionGridIsNotResized() async throws {
        let page = try page()
        let terminal = RecordingSessionTerminal()
        page.attach(terminal)
        PageFixtures.settle(page.view)
        await page.bridge.flush()
        let sizes = await terminal.sizes
        let canvasHeight = PageFixtures.frame(of: page.canvas, in: page).height
        let terminalFrame = PageFixtures.frame(of: page.terminalView, in: page)

        page.selectTool(.files)
        PageFixtures.settle(page.view)
        XCTAssertGreaterThanOrEqual(PageFixtures.frame(of: page.canvas, in: page).height,
                                    canvasHeight + TerminalKeyBarView.minimumHeight - 1)
        XCTAssertEqual(PageFixtures.frame(of: page.terminalView, in: page), terminalFrame,
                       "the hidden terminal keeps its size")
        page.selectTool(.terminal)
        PageFixtures.settle(page.view)
        await page.bridge.flush()
        XCTAssertEqual(PageFixtures.frame(of: page.terminalView, in: page), terminalFrame)
        let after = await terminal.sizes
        XCTAssertEqual(after, sizes, "a round trip through Files sends the session no resize")
    }

    // MARK: Composer and setup

    func testTheComposerPlaceholderIsDrawnOverTheEditorAndErrorsUseTheErrorColour() throws {
        for theme in [ShinTheme.appLight, .appDark] {
            let composer = ComposerView(theme: theme)
            var ancestor: UIView = composer.textView
            while let parent = ancestor.superview, parent !== composer { ancestor = parent }
            let editorIndex = try XCTUnwrap(composer.subviews.firstIndex(of: ancestor))
            let placeholderIndex = try XCTUnwrap(composer.subviews.firstIndex(of: composer.placeholderLabel))
            XCTAssertGreaterThan(placeholderIndex, editorIndex, "the opaque editor must not cover the placeholder")
            XCTAssertFalse(composer.placeholderLabel.isHidden)
            composer.showError("The session is not connected.")
            XCTAssertEqual(composer.errorLabel.textColor, theme.error.uiColor)
            XCTAssertNotEqual(theme.error.uiColor, theme.accent.uiColor)
        }
    }

    /// The placeholder is whole at the default size and wraps, inside an editor that grew to hold it, at AX3.
    func testTheComposerPlaceholderIsNeverCutOnAPhone() throws {
        for category in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
            let page = try page(category: category)
            page.showComposer()
            PageFixtures.settle(page.view)
            PageFixtures.settle(page.view)
            let composer = page.composerView
            let label = composer.placeholderLabel
            XCTAssertFalse(label.isHidden)
            let needed = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude))
            XCTAssertGreaterThanOrEqual(label.bounds.height, needed.height - 0.5, "\(category.rawValue): not cut")
            XCTAssertTrue(composer.textView.frame.insetBy(dx: 0, dy: -0.5).contains(
                label.convert(label.bounds, to: composer.textView.superview)), "\(category.rawValue): inside the editor")
            XCTAssertEqual(label.font.pointSize, ShinTypography.font(for: .body, category: category).pointSize, accuracy: 0.5)
        }
    }

    func testCommandOutputSetupOpensInANavigationControllerWithItsTitleAndDone() throws {
        let page = try page()
        var presented: [UIViewController] = []
        page.presentForTesting = { presented.append($0) }
        page.showCommandOutputSetup()
        let navigation = try XCTUnwrap(presented.first as? UINavigationController)
        let setup = try XCTUnwrap(navigation.viewControllers.first as? CommandOutputSetupViewController)
        setup.loadViewIfNeeded()
        XCTAssertEqual(setup.title, "Command Output Shortcuts")
        XCTAssertEqual(setup.navigationItem.rightBarButtonItem?.accessibilityIdentifier, "command-output-setup-done")
        XCTAssertEqual(navigation.modalPresentationStyle, .formSheet)
        XCTAssertGreaterThanOrEqual(navigation.preferredContentSize.width, 480)
        XCTAssertLessThanOrEqual(navigation.preferredContentSize.width, 560)
        XCTAssertGreaterThanOrEqual(navigation.preferredContentSize.height, 440)
        XCTAssertLessThanOrEqual(navigation.preferredContentSize.height, 600)
        let sheet = try XCTUnwrap(navigation.sheetPresentationController)
        XCTAssertNotEqual(sheet.detents.first?.identifier, .medium)
        XCTAssertEqual(sheet.detents.last?.identifier, .large)
    }
}
#endif
