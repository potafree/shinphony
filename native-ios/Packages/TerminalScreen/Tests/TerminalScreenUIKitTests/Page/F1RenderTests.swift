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

/// F1 (#751) tier A renders: iPhone and iPad × appLight/appDark × default/AX3 for every page the wave changes —
/// the terminal with the new key order, a tool page without the key bar, the composer (placeholder, error) and
/// the command-output setup sheet. System menus (edit menu, long-press menu, ⋯) and the sheet's navigation bar
/// (Mac Catalyst moves it out of the view) are not drawn by layer rendering: pending B.
@MainActor
final class F1RenderTests: XCTestCase {
    private final class Tools: TerminalToolProvider {
        let tools: [TerminalTool] = [.files, .git]
        func makeContent(for tool: TerminalTool, theme: ShinTheme) -> UIViewController {
            let controller = UIViewController()
            controller.view.backgroundColor = theme.canvas.uiColor
            let label = UILabel()
            label.text = "\(tool.label) content"
            label.font = ShinTypography.font(for: .body)
            label.textColor = theme.textSecondary.uiColor
            label.translatesAutoresizingMaskIntoConstraints = false
            controller.view.addSubview(label)
            // At the bottom edge, to show the tool reaches where the key bar was.
            NSLayoutConstraint.activate([
                label.centerXAnchor.constraint(equalTo: controller.view.centerXAnchor),
                label.bottomAnchor.constraint(equalTo: controller.view.bottomAnchor, constant: -8)
            ])
            return controller
        }
    }

    static let devices: [(String, CGSize, UIEdgeInsets)] = [
        ("iphone", CGSize(width: 393, height: 852), UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0)),
        ("ipad", CGSize(width: 834, height: 1194), UIEdgeInsets(top: 24, left: 0, bottom: 20, right: 0)),
    ]
    static let themes: [(String, ShinTheme, TerminalTheme, HostRender.Theme)] = [
        ("light", .appLight, .builtIn(.solarizedLight), .light),
        ("dark", .appDark, .builtIn(.shinphonyDark), .dark),
    ]
    static let categories: [(String, UIContentSizeCategory)] = [
        ("default", .large), ("ax3", .accessibilityExtraExtraExtraLarge)
    ]

    private func page(size: CGSize, insets: UIEdgeInsets, theme: (String, ShinTheme, TerminalTheme, HostRender.Theme),
                      category: UIContentSizeCategory) throws -> TerminalPageViewController {
        let edges = TerminalPageEdges.fixed(top: Double(insets.top), bottom: Double(insets.bottom))
        let page = try PageFixtures.page(theme: theme.1, terminalTheme: theme.2, tools: Tools(), edges: edges)
        page.apply(header: TerminalR3aUIKitTests.header)
        HostRender.host(page, size: size, theme: theme.3, contentSizeCategory: category)
        page.keyBar.setVoiceButton(VoiceMicButton(
            theme: theme.1, controller: VoiceFixtures.controller(recorder: FakeVoiceRecorder()), prominent: true))
        page.keyBar.setSwitcherButton(KeyBarSwitcherButton(theme: theme.1))
        let attach = UIButton(type: .system)
        attach.setImage(UIImage(systemName: "paperclip"), for: .normal)
        attach.tintColor = theme.1.textSecondary.uiColor
        attach.accessibilityIdentifier = "terminal.attach"
        attach.translatesAutoresizingMaskIntoConstraints = false
        attach.widthAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch).isActive = true
        attach.heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch).isActive = true
        page.keyBar.setAttachButton(attach)
        page.terminalView.feed(Data(PageFixtures.sampleOutput.utf8))
        PageFixtures.settle(page.view)
        return page
    }

    private func png(_ page: TerminalPageViewController, size: CGSize, theme: HostRender.Theme,
                     category: UIContentSizeCategory) throws -> Data {
        PageFixtures.settle(page.view)
        var extras: [UIView] = []
        if !page.terminalView.isHidden { extras.append(try PageFixtures.overlayTerminal(page)) }
        extras.append(PageFixtures.freeze(page))
        defer { extras.forEach { $0.removeFromSuperview() } }
        return try HostRender.png(of: page, size: size, theme: theme, contentSizeCategory: category)
    }

    private func write(_ data: Data, _ name: String) throws {
        XCTAssertGreaterThan(data.count, 5000, name)
        if let directory = HostRender.outputDirectory { try HostRender.write(data, name: name, to: directory) }
    }

    func testF1PageRenders() throws {
        for (device, size, insets) in Self.devices {
            for theme in Self.themes {
                for (label, category) in Self.categories {
                    let suffix = "\(device)-\(theme.0)-\(label)"
                    let terminal = try page(size: size, insets: insets, theme: theme, category: category)
                    try write(try png(terminal, size: size, theme: theme.3, category: category), "f1-terminal-\(suffix)")

                    let files = try page(size: size, insets: insets, theme: theme, category: category)
                    files.selectTool(.files)
                    try write(try png(files, size: size, theme: theme.3, category: category), "f1-files-tool-\(suffix)")

                    let composer = try page(size: size, insets: insets, theme: theme, category: category)
                    composer.showComposer()
                    try write(try png(composer, size: size, theme: theme.3, category: category), "f1-composer-empty-\(suffix)")
                    composer.composerView.setText("git commit -m \"wire paste\"")
                    composer.composerView.showError("The session is not connected. Your text is still here.")
                    try write(try png(composer, size: size, theme: theme.3, category: category), "f1-composer-error-\(suffix)")
                }
            }
        }
    }

    func testF1CommandOutputSetupRenders() throws {
        for (device, size, _) in Self.devices {
            for theme in Self.themes {
                for (label, category) in Self.categories {
                    let page = try PageFixtures.page(theme: theme.1, terminalTheme: theme.2)
                    var presented: UIViewController?
                    page.presentForTesting = { presented = $0 }
                    page.showCommandOutputSetup()
                    let navigation = try XCTUnwrap(presented as? UINavigationController)
                    navigation.overrideUserInterfaceStyle = theme.1.isDark ? .dark : .light
                    // A sheet at the medium detent is about this tall on a phone; the iPad form sheet is 540 wide.
                    let sheet = device == "ipad" ? CGSize(width: 540, height: 620) : CGSize(width: size.width, height: 640)
                    let data = try HostRender.png(of: navigation, size: sheet, theme: theme.3, contentSizeCategory: category)
                    try write(data, "f1-command-output-setup-\(device)-\(theme.0)-\(label)")
                }
            }
        }
    }
}
#endif
