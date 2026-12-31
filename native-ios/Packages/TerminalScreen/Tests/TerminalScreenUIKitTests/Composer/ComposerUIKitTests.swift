#if canImport(UIKit)
import AppCore
import AppCoreTesting
import HostRender
import ShinDesign
import TerminalCore
import TerminalUI
import UIKit
import XCTest
@testable import TerminalScreen

@MainActor
final class ComposerUIKitTests: XCTestCase {
    func testComposerDisablesSmartPunctuationAndInsertsLiteralText() {
        let view = ComposerView(theme: .shinphonyDark)
        XCTAssertEqual(view.textView.autocorrectionType, .no)
        XCTAssertEqual(view.textView.spellCheckingType, .no)
        XCTAssertEqual(view.textView.smartQuotesType, .no)
        XCTAssertEqual(view.textView.smartDashesType, .no)
        XCTAssertEqual(view.textView.smartInsertDeleteType, .no)
        view.setText("codex --no-daemon \"literal\" — “intentional Unicode”")
        XCTAssertEqual(view.text, "codex --no-daemon \"literal\" — “intentional Unicode”")
        XCTAssertFalse(view.hasMarkedText)
        XCTAssertEqual(view.sendButton.tintColor, view.componentTheme.accent.uiColor)
        XCTAssertEqual(view.sendButton.configuration?.title, "Send")
        XCTAssertNil(view.dismissButton.currentTitle)
        XCTAssertNotNil(view.dismissButton.configuration?.image)
        let menuConfig = view.contextMenuInteraction(
            UIContextMenuInteraction(delegate: view), configurationForMenuAtLocation: .zero)
        XCTAssertNotNil(menuConfig)
    }

    func testComposerMarkedTextIsNotSendable() throws {
        let view = ComposerView(theme: .shinphonyDark)
        view.textView.setMarkedText("ni hao", selectedRange: NSRange(location: 6, length: 0))
        XCTAssertTrue(view.hasMarkedText)
        let page = PageFixtures.host(try PageFixtures.page(), device: .iPhone)
        page.showComposer()
        page.composerView.textView.setMarkedText("ni hao", selectedRange: NSRange(location: 6, length: 0))
        page.performComposerSend()
        XCTAssertNotNil(page.composerView.errorLabel.text)
        XCTAssertFalse(page.composerView.errorLabel.text?.isEmpty ?? true)
        XCTAssertEqual(page.composerDrafts.draft(forSessionID: page.session.id), "ni hao")
    }

    func testSmallViewportAndKeyboardAtAccessibilitySizesKeepsComposerUsable() throws {
        for category in [UIContentSizeCategory.accessibilityExtraExtraLarge, UIContentSizeCategory.accessibilityExtraExtraExtraLarge] {
            let page = try PageFixtures.page()
            page.view.frame = CGRect(x: 0, y: 0, width: 320, height: 288)
            HostRender.host(PageFixturesShim.wrap(page), size: CGSize(width: 320, height: 568), theme: .dark, contentSizeCategory: category)
            page.view.frame = CGRect(x: 0, y: 0, width: 320, height: 288)
            page.showComposer()
            page.composerView.setText("draft")
            PageFixtures.settle(page.view)
            let composer = PageFixtures.frame(of: page.composerView, in: page)
            let send = page.composerView.sendButton.convert(page.composerView.sendButton.bounds, to: page.view)
            let editor = page.composerView.textView.convert(page.composerView.textView.bounds, to: page.view)
            XCTAssertTrue(CGRect(x: 0, y: 0, width: 320, height: 288).contains(send), "\(category) send \(send)")
            XCTAssertGreaterThanOrEqual(send.minY, composer.minY, "\(category)")
            XCTAssertLessThanOrEqual(send.maxY, composer.maxY + 0.5, "\(category) send clipped \(send) in \(composer)")
            XCTAssertGreaterThan(editor.height, 40, "\(category) editor \(editor)")
            XCTAssertLessThanOrEqual(editor.maxY, 288, "\(category)")
            XCTAssertGreaterThanOrEqual(page.composerView.sendButton.bounds.width, 44)
            XCTAssertGreaterThanOrEqual(page.composerView.sendButton.bounds.height, 32)
            page.hideComposer()
        }
    }

    func testPageSendWithAndWithoutReturn() async throws {
        for appendReturn in [false, true] {
            let page = PageFixtures.host(try PageFixtures.page(), device: .iPhone)
            let recorder = RecordingSessionTerminal()
            page.attach(recorder)
            await page.bridge.flush()
            page.showComposer()
            page.composerView.setText("ls -la")
            page.composerView.appendReturn = appendReturn
            page.performComposerSend()
            await page.bridge.flush()
            let sent = await recorder.sent
            let controls = await recorder.controls
            XCTAssertEqual(sent.joined() + controls.map { String(decoding: $0, as: UTF8.self) }.joined(),
                           appendReturn ? "ls -la\r" : "ls -la", "appendReturn \(appendReturn)")
            XCTAssertEqual(page.composerDrafts.draft(forSessionID: page.session.id), "")
            XCTAssertTrue(page.composerView.isHidden)
        }
    }

    func testPageSendUsesBracketedPasteWhenProgramEnabledIt() async throws {
        let page = PageFixtures.host(try PageFixtures.page(), device: .iPhone)
        let recorder = RecordingSessionTerminal()
        page.attach(recorder)
        await page.bridge.flush()
        page.terminalView.terminal.writeString("\u{1B}[?2004h")
        page.showComposer()
        page.composerView.setText("hello\nworld")
        page.performComposerSend()
        await page.bridge.flush()
        let controls = await recorder.controls
        XCTAssertEqual(controls.map { String(decoding: $0, as: UTF8.self) }.joined(),
                       "\u{1B}[200~hello\nworld\u{1B}[201~")
    }

    func testPageDraftSurvivesDismissAndSessionSwitch() throws {
        let page = PageFixtures.host(try PageFixtures.page(), device: .iPhone)
        page.showComposer()
        page.composerView.setText("first draft")
        page.hideComposer()
        page.showComposer()
        XCTAssertEqual(page.composerView.text, "first draft")
        page.hideComposer()
        var second = PageFixtures.session()
        second = OpenSession(id: "session-2", serverID: "server-1", title: "Second", status: .connected)
        page.apply(session: second)
        page.showComposer()
        XCTAssertEqual(page.composerView.text, "")
        page.composerView.setText("second draft")
        page.hideComposer()
        page.apply(session: PageFixtures.session())
        page.showComposer()
        XCTAssertEqual(page.composerView.text, "first draft")
        XCTAssertEqual(page.composerDrafts.draft(forSessionID: "session-2"), "second draft")
    }

    func testPageCopyLastOutputAndBufferThroughClipboard() throws {
        let page = PageFixtures.host(try PageFixtures.page(), device: .iPhone)
        var clipboard: [String] = []
        page.setClipboardForTesting { clipboard.append($0) }
        page.terminalView.feed(Data("\u{1B}]133;C\u{7}first line\r\n\u{1B}]133;D;0\u{7}".utf8))
        let outcome = page.copyLastCommandOutput()
        XCTAssertEqual(outcome, .copiedLast("first line"))
        let buffer = page.copyWholeBuffer()
        if case .copiedBuffer(let text) = buffer {
            XCTAssertTrue(text.contains("first line"))
        } else {
            XCTFail("buffer outcome \(buffer)")
        }
        XCTAssertEqual(clipboard.first, "first line")
    }

    func testHostRendersComposerAboveKeyboardDarkAndLight() throws {
        var names: [String] = []
        for (name, theme, terminalTheme, host) in PageFixtures.themes {
            let page = PageFixtures.host(
                try PageFixtures.page(theme: theme, terminalTheme: terminalTheme, device: .iPhone),
                device: .iPhone, theme: host)
            page.showComposer()
            page.composerView.setText("git status --short")
            PageFixtures.settle(page.view)
            let render = ComposerRenderRig.make(page: page, device: .iPhone)
            let data = try HostRender.png(of: render, size: HostRender.Device.iPhone.size, theme: host)
            names.append(try write(data, name: "nr51-composer-\(name)"))
        }
        XCTAssertEqual(names.count, 2)
    }

    func testHostRendersNoOsc133ExplanationDark() throws {
        var copied: [String] = []
        let controller = CommandOutputSetupViewController(theme: .shinphonyDark) { copied.append($0) }
        controller.loadViewIfNeeded()
        XCTAssertEqual(controller.title, "Command Output Shortcuts")
        XCTAssertEqual(controller.navigationItem.title, "Command Output Shortcuts")
        XCTAssertNotNil(controller.navigationItem.rightBarButtonItem)
        XCTAssertEqual(controller.navigationItem.rightBarButtonItem?.tintColor, controller.componentTheme.accent.uiColor)
        XCTAssertEqual(controller.copyBashButton.tintColor, controller.componentTheme.accent.uiColor)
        XCTAssertEqual(controller.copyZshButton.tintColor, controller.componentTheme.accent.uiColor)
        let container = SetupRenderRig.wrapInNavigationChrome(controller, theme: .shinphonyDark, device: .iPhone)
        HostRender.host(container, size: HostRender.Device.iPhone.size, theme: .dark)
        PageFixtures.settle(container.view)
        if let scroll = container.view.allSubviews.first(where: { $0.accessibilityIdentifier == "command-output-setup-code-Bash" }) as? UIScrollView {
            XCTAssertGreaterThan(scroll.contentSize.width, scroll.bounds.width, "code block scrolls sideways instead of wrapping")
        } else {
            XCTFail("Bash code scroll view not found")
        }
        let data = try HostRender.png(of: container, size: HostRender.Device.iPhone.size, theme: .dark)
        let name = try write(data, name: "nr51-no-osc133-dark")
        XCTAssertEqual(name, "nr51-no-osc133-dark")
        controller.copyBashForTesting()
        XCTAssertTrue(copied.first?.contains("# Add to ~/.bashrc") ?? false)
        XCTAssertTrue(copied.first?.contains("133;C") ?? false)
    }

    func testHostRendersComposerWithThreeLineDraftDark() throws {
        let page = PageFixtures.host(try PageFixtures.page(), device: .iPhone)
        page.showComposer()
        page.composerView.setText("git status --short\ngit diff --stat\nmake test")
        PageFixtures.settle(page.view)
        let render = ComposerRenderRig.make(page: page, device: .iPhone)
        let data = try HostRender.png(of: render, size: HostRender.Device.iPhone.size, theme: .dark)
        let name = try write(data, name: "nr51-composer-3line-dark")
        XCTAssertEqual(name, "nr51-composer-3line-dark")
        XCTAssertGreaterThan(page.composerView.textView.bounds.height, 60)
    }

    private func write(_ data: Data, name: String) throws -> String {
        XCTAssertGreaterThan(data.count, 5000, name)
        if let directory = HostRender.outputDirectory {
            try HostRender.write(data, name: name, to: directory)
        }
        return name
    }
}

/// Hosts a page returned by `PageFixtures.page` under a plain container controller.
enum PageFixturesShim {
    @MainActor static func wrap(_ page: TerminalPageViewController) -> UIViewController { page }
}

enum ComposerRenderRig {
    /// The terminal page fills the area above a stand-in keyboard; the
    /// composer's bottom edge is the keyboard's top edge.
    @MainActor static func make(page: TerminalPageViewController, device: HostRender.Device) -> UIViewController {
        let host = UIViewController()
        let size = device.size
        let keyboardHeight: CGFloat = 260
        host.view.frame = CGRect(origin: .zero, size: size)
        host.view.backgroundColor = page.theme.canvas.uiColor
        page.view.frame = CGRect(x: 0, y: 0, width: size.width, height: size.height - keyboardHeight)
        host.addChild(page)
        host.view.addSubview(page.view)
        page.didMove(toParent: host)
        let keyboard = UIView(frame: CGRect(x: 0, y: size.height - keyboardHeight, width: size.width, height: keyboardHeight))
        keyboard.backgroundColor = page.theme.isDark ? .darkGray : .lightGray
        keyboard.accessibilityIdentifier = "keyboard-stand-in"
        host.view.addSubview(keyboard)
        host.view.bringSubviewToFront(page.view)
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        page.view.layoutIfNeeded()
        return host
    }
}

/// Stand-in navigation chrome for the setup sheet, as in NR-50: a hairline
/// bar with the VC's real navigationItem title and bar buttons.
enum SetupRenderRig {
    @MainActor static func wrapInNavigationChrome(
        _ vc: UIViewController, theme: ShinTheme, device: HostRender.Device
    ) -> UIViewController {
        vc.loadViewIfNeeded()
        let container = UIViewController()
        container.view.backgroundColor = theme.canvas.uiColor
        let safeTop = PageFixtures.safeArea(device).top
        let header = UIView()
        header.backgroundColor = theme.frame.uiColor
        header.translatesAutoresizingMaskIntoConstraints = false
        header.accessibilityIdentifier = "render.navbar"
        container.view.addSubview(header)
        let title = UILabel()
        title.text = vc.navigationItem.title ?? vc.title
        title.textColor = theme.text.uiColor
        title.font = ShinTypography.font(for: .body)
        title.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(title)
        let done = UIButton(type: .system)
        done.setTitle(vc.navigationItem.rightBarButtonItem?.title ?? "Done", for: .normal)
        done.setTitleColor(theme.accent.uiColor, for: .normal)
        done.titleLabel?.font = ShinTypography.font(for: .body)
        done.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(done)
        let hairline = UIView()
        hairline.backgroundColor = theme.textSecondary.withAlpha(0.25).uiColor
        hairline.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(hairline)
        container.addChild(vc)
        vc.view.translatesAutoresizingMaskIntoConstraints = false
        container.view.addSubview(vc.view)
        vc.didMove(toParent: container)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: container.view.topAnchor),
            header.leadingAnchor.constraint(equalTo: container.view.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: container.view.trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: safeTop + 44),
            title.centerXAnchor.constraint(equalTo: header.centerXAnchor),
            title.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            done.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -16),
            done.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            hairline.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            hairline.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            hairline.bottomAnchor.constraint(equalTo: header.bottomAnchor),
            hairline.heightAnchor.constraint(equalToConstant: 1),
            vc.view.topAnchor.constraint(equalTo: header.bottomAnchor),
            vc.view.bottomAnchor.constraint(equalTo: container.view.bottomAnchor),
            vc.view.leadingAnchor.constraint(equalTo: container.view.leadingAnchor),
            vc.view.trailingAnchor.constraint(equalTo: container.view.trailingAnchor),
        ])
        return container
    }
}
#endif
