#if canImport(UIKit)
import AppCore
import HostRender
import ShinDesign
import ShinVoice
import TerminalRenderer
import TerminalUI
import UIKit
import XCTest
@testable import TerminalScreen

/// R3a renders (#686): iPhone, iPad landscape and portrait, Duo unfolded × appLight/appDark × default/AX3, plus the
/// key bar with the keyboard up (Ctrl locked, Alt held once). Glass is not drawn by layer rendering, so the renders
/// use the opaque fallback (glass pending B).
@MainActor
final class TerminalR3aRenderTests: XCTestCase {
    private final class Tools: TerminalToolProvider {
        let tools: [TerminalTool] = [.files, .git]
        func makeContent(for tool: TerminalTool, theme: ShinTheme) -> UIViewController { UIViewController() }
    }

    static let devices: [(String, CGSize, UIEdgeInsets)] = [
        ("iphone", CGSize(width: 393, height: 852), UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0)),
        ("ipad-1366x1024", CGSize(width: 1366, height: 1024), UIEdgeInsets(top: 24, left: 0, bottom: 20, right: 0)),
        ("ipad-834x1194", CGSize(width: 834, height: 1194), UIEdgeInsets(top: 24, left: 0, bottom: 20, right: 0)),
        // Surface Duo unfolded (two 540pt panes and a 34pt hinge), spanned landscape.
        ("duo-unfolded", CGSize(width: 1114, height: 720), UIEdgeInsets(top: 24, left: 0, bottom: 0, right: 0)),
    ]
    static let themes: [(String, ShinTheme, TerminalTheme, HostRender.Theme)] = [
        ("light", .appLight, .builtIn(.solarizedLight), .light),
        ("dark", .appDark, .builtIn(.shinphonyDark), .dark),
    ]

    private func render(size: CGSize, insets: UIEdgeInsets, keyboard: CGFloat = 0, theme: (String, ShinTheme, TerminalTheme, HostRender.Theme),
                        category: UIContentSizeCategory, configure: ((TerminalPageViewController) -> Void)? = nil) throws -> Data {
        let edges = TerminalPageEdges.fixed(top: Double(insets.top), bottom: Double(max(insets.bottom, keyboard)))
        let page = try PageFixtures.page(theme: theme.1, terminalTheme: theme.2, session: PageFixtures.session(),
                                         tools: Tools(), edges: edges)
        page.apply(header: TerminalR3aUIKitTests.header)
        HostRender.host(page, size: size, theme: theme.3, contentSizeCategory: category)
        PageFixtures.settle(page.view)
        // The app mounts the mic on every width (TerminalVoiceFlow.install); the renders do too.
        page.keyBar.setVoiceButton(VoiceMicButton(theme: theme.1, controller: VoiceFixtures.controller(recorder: FakeVoiceRecorder()),
                                                  prominent: true))
        configure?(page)
        page.terminalView.feed(Data(PageFixtures.sampleOutput.utf8))
        PageFixtures.settle(page.view)
        var extras: [UIView] = []
        if keyboard > 0 {
            // A stand-in for the system keyboard below the key bar.
            let board = UIView(frame: CGRect(x: 0, y: size.height - keyboard, width: size.width, height: keyboard))
            board.backgroundColor = theme.1.isDark ? UIColor(white: 0.17, alpha: 1) : UIColor(white: 0.82, alpha: 1)
            let label = UILabel()
            label.text = "keyboard"
            label.textColor = .secondaryLabel
            label.sizeToFit()
            label.center = CGPoint(x: board.bounds.midX, y: board.bounds.midY)
            board.addSubview(label)
            page.view.addSubview(board)
            extras.append(board)
        }
        let overlay = try PageFixtures.overlayTerminal(page)
        let frozen = PageFixtures.freeze(page)
        defer { ([overlay, frozen] + extras).forEach { $0.removeFromSuperview() } }
        return try HostRender.png(of: page, size: size, theme: theme.3, contentSizeCategory: category)
    }

    private func write(_ data: Data, _ name: String) throws {
        XCTAssertGreaterThan(data.count, 5000, name)
        if let directory = HostRender.outputDirectory { try HostRender.write(data, name: name, to: directory) }
    }

    func testPageChromeRenders() throws {
        for (device, size, insets) in Self.devices {
            for theme in Self.themes {
                for (label, category) in [("default", UIContentSizeCategory.large), ("ax3", .accessibilityExtraExtraExtraLarge)] {
                    try write(try render(size: size, insets: insets, theme: theme, category: category),
                              "r3a-terminal-\(device)-\(theme.0)-\(label)")
                }
            }
        }
    }

    func testKeyboardUpKeyBarRenders() throws {
        for theme in Self.themes {
            for (device, size, insets, keyboard) in [
                ("iphone", CGSize(width: 393, height: 852), UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0), CGFloat(336)),
                ("ipad-1366x1024", CGSize(width: 1366, height: 1024), UIEdgeInsets(top: 24, left: 0, bottom: 20, right: 0), CGFloat(398)),
            ] {
                let data = try render(size: size, insets: insets, keyboard: keyboard, theme: theme, category: .large) { page in
                    page.keyBar.key(.modifier(.control))?.hold = .locked
                    page.keyBar.key(.modifier(.alt))?.hold = .once
                    // #740: with the keyboard up the leading key offers "Hide keyboard".
                    page.keyBar.setKeyboardVisible(true)
                }
                try write(data, "r3a-terminal-\(device)-keyboard-\(theme.0)")
            }
        }
    }

    /// #740: the keyboard key at AX3 on the phone, keyboard up (Hide) and down (Show); it leads the row and is not cut.
    func testKeyboardKeyAX3Renders() throws {
        let size = CGSize(width: 393, height: 852)
        let insets = UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0)
        for theme in Self.themes {
            for (label, keyboard) in [("up", CGFloat(336)), ("down", CGFloat(0))] {
                let data = try render(size: size, insets: insets, keyboard: keyboard, theme: theme,
                                      category: .accessibilityExtraExtraExtraLarge) { page in
                    page.keyBar.setKeyboardVisible(keyboard > 0)
                    let key = page.keyBar.keyboardButton
                    XCTAssertNotNil(key)
                    if let key {
                        let frame = PageFixtures.frame(of: key, in: page)
                        XCTAssertGreaterThanOrEqual(frame.width, 44)
                        XCTAssertGreaterThanOrEqual(frame.height, 44)
                        XCTAssertGreaterThanOrEqual(frame.minX, 0)
                    }
                }
                try write(data, "fb740-keyboard-key-iphone-\(label)-\(theme.0)-ax3")
            }
        }
    }
}
#endif
