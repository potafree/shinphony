#if canImport(UIKit)
import CoreText
import HostRender
import TerminalCore
import TerminalRenderer
@testable import TerminalUI
import UIKit
import XCTest

/// NR-49a host renders (tier A): selection with the edit menu, the paste
/// confirmation, a selected link with its menu, and pinyin marked text, in
/// Dark and Light, on an iPhone. The terminal rows come from the view's
/// own renderer (`renderOffscreen`; `CALayer.render` cannot capture Metal);
/// handles and link underlines are the view's own subviews. The system edit
/// menu only exists in a live window, so the renders draw a stand-in bar
/// whose items are the titles of the real `UIMenu` the view returns;
/// placement and look are checked in tier B.
@MainActor
final class TerminalWiringRenderTests: XCTestCase {
    static let solarizedLight = TerminalTheme(
        foreground: 0xFF4C_6168, background: 0xFFFD_F6E3, cursor: 0xFF20_6889, selection: 0x4720_6889,
        ansi: [0xFF07_3642, 0xFFDC_322F, 0xFF64_7500, 0xFF91_6D00, 0xFF26_8BD2, 0xFFD3_3682, 0xFF16_877E, 0xFF65_7B83,
               0xFF58_6E75, 0xFFCB_4B16, 0xFF64_7500, 0xFF91_6D00, 0xFF26_7CA3, 0xFF6C_71C4, 0xFF16_877E, 0xFF07_3642])

    static let themes: [(name: String, terminal: TerminalTheme, host: HostRender.Theme)] = [
        ("dark", .shinphonyDark, .dark),
        ("light", solarizedLight, .light)
    ]

    static let topInset: CGFloat = 59
    static let bottomInset: CGFloat = 34

    static let sampleOutput: String = [
        "\u{1b}[1;32malex@mac-mini\u{1b}[0m:\u{1b}[1;34m~/code/web-app\u{1b}[0m$ git status",
        "On branch fix/login-redirect",
        "Changes not staged for commit:",
        "  \u{1b}[31mmodified:   src/auth/redirect.ts\u{1b}[0m",
        "  \u{1b}[31mmodified:   src/auth/session.ts\u{1b}[0m",
        "",
        "\u{1b}[1;32malex@mac-mini\u{1b}[0m:\u{1b}[1;34m~/code/web-app\u{1b}[0m$ npm run dev",
        "  Local:   http://localhost:5173/login",
        "  ready in 412 ms",
        "",
        "\u{1b}[1;32malex@mac-mini\u{1b}[0m:\u{1b}[1;34m~/code/web-app\u{1b}[0m$ "
    ].joined(separator: "\r\n")

    final class Host: UIViewController {
        let terminalView: TerminalView
        init(terminalView: TerminalView) {
            self.terminalView = terminalView
            super.init(nibName: nil, bundle: nil)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            let bounds = view.bounds
            terminalView.frame = CGRect(x: 0, y: TerminalWiringRenderTests.topInset, width: bounds.width,
                                        height: bounds.height - TerminalWiringRenderTests.topInset
                                            - TerminalWiringRenderTests.bottomInset)
        }
    }

    private func makeHost(theme: TerminalTheme, host: HostRender.Theme) throws -> Host {
        let fonts = FontSet(font: CTFontCreateWithName("Menlo" as CFString, 26, nil))
        let terminal = try Terminal(cols: 40, rows: 20, cellWidth: fonts.metrics.cellWidth,
                                    cellHeight: fonts.metrics.cellHeight, scrollbackLines: 200)
        let view = try TerminalView(terminal: terminal, renderer: try TerminalRenderer(fonts: fonts, theme: theme), scale: 2)
        view.overrideUserInterfaceStyle = host == .dark ? .dark : .light
        var services = TerminalViewServices.system
        services.pasteboardHasStrings = { true }
        services.readPasteboard = { "make build\nmake test\nmake deploy" }
        view.services = services
        let controller = Host(terminalView: view)
        controller.loadViewIfNeeded()
        controller.view.backgroundColor = UIColor(argb: theme.background)
        controller.view.addSubview(view)
        HostRender.host(controller, size: HostRender.Device.iPhone.size, theme: host)
        view.feed(Data(Self.sampleOutput.utf8))
        view.layoutIfNeeded()
        return controller
    }

    private func cellCenter(_ view: TerminalView, col: Int, row: Int) -> CGPoint {
        let cell = view.controller.cellSize
        let rect = view.viewRect(CGRect(x: CGFloat(col) * cell.width, y: CGFloat(row) * cell.height,
                                        width: cell.width, height: cell.height))
        return CGPoint(x: rect.midX, y: rect.midY)
    }

    private func titles(_ menu: UIMenu) -> [String] {
        menu.children.flatMap { element -> [String] in
            if let sub = element as? UIMenu, sub.options.contains(.displayInline) { return titles(sub) }
            return [element.title]
        }
    }

    // MARK: Rendering

    /// Runs the main run loop (the display link ticks there) until the
    /// render loop is idle.
    private func drain(_ view: TerminalView, timeout: TimeInterval = 5) throws -> Bool {
        let loop = try XCTUnwrap(view.renderLoop)
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if loop.waitUntilIdle(timeout: 0.001) { return true }
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        return false
    }

    /// The terminal's rows drawn over its Metal layer, plus the view's own
    /// overlays (handles, link underlines) on top.
    private func overlayTerminal(_ host: Host) throws -> [UIView] {
        let view = host.terminalView
        // The render loop owns the renderer: let it finish (marked text goes
        // through it) before drawing here.
        XCTAssertTrue(try drain(view))
        view.renderer.apply(try view.controller.captureFrame(full: true))
        let scale = 2.0
        let metal = view.metalView
        let image = try view.renderer.renderOffscreen(width: Int((Double(metal.bounds.width) * scale).rounded()),
                                                      height: Int((Double(metal.bounds.height) * scale).rounded()))
        let grid = UIImageView(image: UIImage(data: try image.pngData(), scale: CGFloat(scale)))
        grid.frame = metal.convert(metal.bounds, to: host.view)
        host.view.addSubview(grid)
        var added: [UIView] = [grid]
        for overlay in [view.linkUnderlines, view.startHandle, view.endHandle] where !overlay.isHidden {
            let snapshot = overlay.snapshotImage()
            let copy = UIImageView(image: snapshot)
            copy.frame = overlay.convert(overlay.bounds, to: host.view)
            host.view.addSubview(copy)
            added.append(copy)
        }
        return added
    }

    /// A stand-in for the system edit menu: the real item titles in a bar
    /// above the selection (`SelectionMenuGeometry`), paged with a chevron
    /// when they do not fit, like the system's.
    private func menuStandIn(_ host: Host, items: [String]) -> UIView {
        let view = host.terminalView
        let dark = host.traitCollection.userInterfaceStyle == .dark
        let bar = UIView()
        bar.backgroundColor = dark ? UIColor(white: 0.17, alpha: 1) : .white
        // review-lint: allow NR02 test stand-in drawing the system edit menu, which has its own radius
        bar.layer.cornerRadius = 10
        bar.layer.shadowColor = UIColor.black.cgColor
        bar.layer.shadowOpacity = dark ? 0 : 0.18
        bar.layer.shadowRadius = 12
        bar.layer.shadowOffset = CGSize(width: 0, height: 4)
        let font = UIFont.systemFont(ofSize: 15)
        let padding: CGFloat = 13, maxWidth = host.view.bounds.width - 16
        var x: CGFloat = 0
        var labels: [UILabel] = []
        for (index, title) in items.enumerated() {
            let width = ceil((title as NSString).size(withAttributes: [.font: font]).width) + 2 * padding
            let needsChevron = index < items.count - 1
            if x + width + (needsChevron ? 36 : 0) > maxWidth, !labels.isEmpty {
                let chevron = UILabel()
                chevron.text = "›"
                chevron.font = .systemFont(ofSize: 20, weight: .semibold)
                chevron.textAlignment = .center
                chevron.textColor = dark ? .white : .black
                chevron.frame = CGRect(x: x, y: 0, width: 36, height: 38)
                labels.append(chevron)
                x += 36
                break
            }
            let label = UILabel()
            label.text = title
            label.font = font
            label.textAlignment = .center
            label.textColor = dark ? .white : .black
            label.frame = CGRect(x: x, y: 0, width: width, height: 38)
            labels.append(label)
            x += width
        }
        for (index, label) in labels.enumerated() {
            bar.addSubview(label)
            guard index > 0 else { continue }
            let separator = UIView(frame: CGRect(x: label.frame.minX, y: 0, width: 0.5, height: 38))
            separator.backgroundColor = dark ? UIColor(white: 1, alpha: 0.18) : UIColor(white: 0, alpha: 0.15)
            bar.addSubview(separator)
        }
        let selection = view.controller.selection.highlightRects().reduce(CGRect.null) { $0.union(view.viewRect($1)) }
        let selectionInHost = view.convert(selection, to: host.view)
        bar.frame = SelectionMenuGeometry.menuFrame(menuSize: CGSize(width: x, height: 38), selectionRect: selectionInHost,
                                                    containerSize: host.view.bounds.size)
        host.view.addSubview(bar)
        return bar
    }

    private func alertStandIn(_ host: Host, alert: UIAlertController) -> [UIView] {
        let dark = host.traitCollection.userInterfaceStyle == .dark
        let dim = UIView(frame: host.view.bounds)
        dim.backgroundColor = UIColor(white: 0, alpha: dark ? 0.48 : 0.2)
        let card = UIView()
        card.backgroundColor = dark ? UIColor(white: 0.17, alpha: 1) : UIColor(white: 0.97, alpha: 1)
        // review-lint: allow NR02 test stand-in drawing the system alert, which has its own radius
        card.layer.cornerRadius = 14
        card.clipsToBounds = true
        let width: CGFloat = 270
        let title = UILabel()
        title.text = alert.title
        title.font = .systemFont(ofSize: 17, weight: .semibold)
        title.textAlignment = .center
        title.textColor = dark ? .white : .black
        title.frame = CGRect(x: 16, y: 20, width: width - 32, height: 22)
        let message = UILabel()
        message.text = alert.message
        message.font = .systemFont(ofSize: 13)
        message.numberOfLines = 0
        message.textAlignment = .center
        message.textColor = dark ? .white : .black
        message.frame = CGRect(x: 16, y: 46, width: width - 32, height: 36)
        card.addSubview(title)
        card.addSubview(message)
        let buttonTop: CGFloat = 96
        let line = UIView(frame: CGRect(x: 0, y: buttonTop, width: width, height: 0.5))
        line.backgroundColor = dark ? UIColor(white: 1, alpha: 0.2) : UIColor(white: 0, alpha: 0.2)
        card.addSubview(line)
        for (index, action) in alert.actions.enumerated() {
            let button = UILabel()
            button.text = action.title
            button.textAlignment = .center
            button.font = .systemFont(ofSize: 17, weight: action.style == .cancel ? .regular : .semibold)
            button.textColor = .systemBlue
            button.frame = CGRect(x: CGFloat(index) * width / 2, y: buttonTop, width: width / 2, height: 44)
            card.addSubview(button)
            if index > 0 {
                let divider = UIView(frame: CGRect(x: width / 2, y: buttonTop, width: 0.5, height: 44))
                divider.backgroundColor = line.backgroundColor
                card.addSubview(divider)
            }
        }
        card.frame = CGRect(x: (host.view.bounds.width - width) / 2, y: (host.view.bounds.height - 140) / 2,
                            width: width, height: 140)
        host.view.addSubview(dim)
        host.view.addSubview(card)
        return [dim, card]
    }

    private func render(_ host: Host, theme: HostRender.Theme, stage: (Host) -> [UIView]) throws -> Data {
        let terminal = try overlayTerminal(host)
        let staged = stage(host)
        defer { (terminal + staged).forEach { $0.removeFromSuperview() } }
        host.terminalView.isHidden = true
        defer { host.terminalView.isHidden = false }
        return try HostRender.png(of: host, size: HostRender.Device.iPhone.size, theme: theme)
    }

    // MARK: Scenes

    func testHostRendersEightWiringScenes() throws {
        var written: [String] = []
        for (name, terminalTheme, theme) in Self.themes {
            // Selection with the edit menu: two rows, so "Copy as One Line" shows.
            var host = try makeHost(theme: terminalTheme, host: theme)
            host.terminalView.applySelection(SelectionRange(start: CellPos(col: 2, row: 3), end: CellPos(col: 34, row: 4)))
            var items = titles(host.terminalView.selectionEditMenu())
            XCTAssertEqual(items, ["Copy", "Copy as One Line", "Select All", "Paste", "Clean Up & Copy"])
            let selection = try render(host, theme: theme) { [items] in [self.menuStandIn($0, items: items)] }
            written.append(try write(selection, name: "nr49a-selection-menu-\(name)"))

            // Paste confirmation: three lines, no bracketed paste.
            host = try makeHost(theme: terminalTheme, host: theme)
            var asked: String?
            host.terminalView.services.confirmPaste = { text, _, _ in asked = text }
            host.terminalView.pasteFromPasteboard()
            XCTAssertEqual(asked, "make build\nmake test\nmake deploy")
            let alert = TerminalViewServices.pasteConfirmationAlert(text: asked ?? "") { _ in }
            let paste = try render(host, theme: theme) { self.alertStandIn($0, alert: alert) }
            written.append(try write(paste, name: "nr49a-paste-confirm-\(name)"))

            // A long-pressed link: selected, underlined, with the link actions.
            host = try makeHost(theme: terminalTheme, host: theme)
            host.terminalView.refreshLinkUnderlines()
            // Only the URL; the prompt directories are file links, not underlined.
            XCTAssertEqual(host.terminalView.linkUnderlines.underlineRects.count, 1)
            host.terminalView.handleLongPress(at: cellCenter(host.terminalView, col: 14, row: 7))
            XCTAssertEqual(try host.terminalView.terminal.selectedText(), "http://localhost:5173/login")
            items = titles(host.terminalView.selectionEditMenu())
            XCTAssertEqual(items, ["Copy", "Preview via SSH", "Open in Browser", "Copy link", "Select All", "Paste",
                                   "Clean Up & Copy"])
            let link = try render(host, theme: theme) { [items] in [self.menuStandIn($0, items: items)] }
            written.append(try write(link, name: "nr49a-link-menu-\(name)"))

            // Pinyin composition after a committed Chinese word.
            host = try makeHost(theme: terminalTheme, host: theme)
            host.terminalView.feed(Data("echo 你好 ".utf8))
            host.terminalView.setMarkedText("shi'jie", selectedRange: NSRange(location: 7, length: 0))
            XCTAssertTrue(try drain(host.terminalView))
            XCTAssertNotNil(host.terminalView.renderer.markedTextFrame)
            let marked = try render(host, theme: theme) { _ in [] }
            written.append(try write(marked, name: "nr49a-marked-pinyin-\(name)"))
        }
        XCTAssertEqual(written.count, 8)
    }

    private func write(_ data: Data, name: String) throws -> String {
        XCTAssertGreaterThan(data.count, 5000, name)
        if let directory = HostRender.outputDirectory {
            try HostRender.write(data, name: name, to: directory)
        }
        return name
    }
}

private extension UIView {
    func snapshotImage() -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = false
        return UIGraphicsImageRenderer(bounds: bounds, format: format).image { context in
            layer.render(in: context.cgContext)
        }
    }
}
#endif
