#if canImport(UIKit)
import AppCore
import CoreText
import HostRender
import ShinDesign
import ShinModels
import TerminalCore
import TerminalRenderer
import TerminalScreen
import TerminalUI
import UIKit

@MainActor
enum PageFixtures {
    static let themes: [(name: String, theme: ShinTheme, terminal: TerminalTheme, host: HostRender.Theme)] = [
        ("dark", .shinphonyDark, .builtIn(.shinphonyDark), .dark),
        ("light", .solarizedLight, .builtIn(.solarizedLight), .light)
    ]

    static let iPhoneSafeArea = UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0)
    static let iPadSafeArea = UIEdgeInsets(top: 24, left: 0, bottom: 20, right: 0)

    static func safeArea(_ device: HostRender.Device) -> UIEdgeInsets {
        device == .iPad ? iPadSafeArea : iPhoneSafeArea
    }

    /// The page as the system lays it out with the keyboard down: the keyboard layout guide on the bottom safe area.
    static func keyboardDown(_ device: HostRender.Device) -> TerminalPageEdges {
        let insets = safeArea(device)
        return .fixed(top: Double(insets.top), bottom: Double(insets.bottom))
    }

    static let header = TerminalPageHeader(title: "Fix login redirect", space: "shinphony", computer: "Mac mini")

    static func session(_ status: SessionStatus = .connected, failure: SessionFailure? = nil) -> OpenSession {
        OpenSession(id: "session-1", serverID: "server-1", title: header.title, status: status, failure: failure)
    }

    static func page(
        theme: ShinTheme = .shinphonyDark, terminalTheme: TerminalTheme = .builtIn(.shinphonyDark),
        session: OpenSession = session(), traits: TerminalSourceTraits = TerminalSourceTraits(manager: .hc),
        tools: TerminalToolProvider = PlaceholderToolProvider(), device: HostRender.Device = .iPhone,
        edges: TerminalPageEdges? = nil, keyBarActions: [TerminalAccessoryAction] = TerminalAccessoryAction.defaultActions,
        customActions: [TerminalCustomAction] = [],
        keyBarPinnedActions: [TerminalAccessoryAction] = TerminalAccessoryAction.defaultPinnedActions
    ) throws -> TerminalPageViewController {
        let fonts = FontSet(font: CTFontCreateWithName("Menlo" as CFString, 26, nil))
        let renderer = try TerminalRenderer(fonts: fonts, theme: terminalTheme)
        let terminal = try Terminal(cols: 80, rows: 24, cellWidth: fonts.metrics.cellWidth,
                                    cellHeight: fonts.metrics.cellHeight, scrollbackLines: 1000)
        return try TerminalPageViewController(
            theme: theme, terminal: terminal, renderer: renderer, session: session, header: header, traits: traits,
            tools: tools, keyBarActions: keyBarActions, customActions: customActions,
            keyBarPinnedActions: keyBarPinnedActions, edges: edges ?? keyboardDown(device))
    }

    @discardableResult
    static func host(_ page: TerminalPageViewController, device: HostRender.Device, theme: HostRender.Theme = .dark,
                     category: UIContentSizeCategory = .large) -> TerminalPageViewController {
        HostRender.host(page, size: device.size, theme: theme, contentSizeCategory: category)
        settle(page.view)
        return page
    }

    static func settle(_ view: UIView) {
        view.layoutIfNeeded()
        for case let button as UIButton in view.allSubviews {
            button.updateConfiguration()
            button.setNeedsLayout()
            button.layoutIfNeeded()
        }
        view.setNeedsLayout()
        view.layoutIfNeeded()
    }

    static func frame(of view: UIView, in page: UIViewController) -> CGRect {
        view.convert(view.bounds, to: page.view)
    }

    static let sampleOutput: String = [
        "\u{1b}[1;32malex@mac-mini\u{1b}[0m:\u{1b}[1;34m~/code/web-app\u{1b}[0m$ git status",
        "On branch fix/login-redirect",
        "Changes not staged for commit:",
        "  \u{1b}[31mmodified:   src/auth/redirect.ts\u{1b}[0m",
        "  \u{1b}[31mmodified:   src/auth/session.ts\u{1b}[0m",
        "",
        "\u{1b}[1;32malex@mac-mini\u{1b}[0m:\u{1b}[1;34m~/code/web-app\u{1b}[0m$ npm test -- auth",
        "\u{1b}[32m PASS \u{1b}[0m src/auth/redirect.test.ts",
        "\u{1b}[32m PASS \u{1b}[0m src/auth/session.test.ts",
        "",
        "Tests:       \u{1b}[1;32m14 passed\u{1b}[0m, 14 total",
        "\u{1b}[1;32malex@mac-mini\u{1b}[0m:\u{1b}[1;34m~/code/web-app\u{1b}[0m$ "
    ].joined(separator: "\r\n")

    /// Draws the terminal's current rows over its Metal layer, which `CALayer.render(in:)` cannot capture.
    static func overlayTerminal(_ page: TerminalPageViewController) throws -> UIView {
        let view = page.terminalView
        let controller = view.controller
        let renderer = view.renderer
        _ = renderer.apply(try controller.captureFrame(full: true))
        let scale = 2.0
        let width = Int((Double(view.bounds.width) * scale).rounded())
        let height = Int((Double(view.bounds.height) * scale).rounded())
        let image = try renderer.renderOffscreen(width: max(width, 1), height: max(height, 1))
        let png = try image.pngData()
        let overlay = UIImageView(image: UIImage(data: png, scale: CGFloat(scale)))
        overlay.backgroundColor = UIColor(argb: renderer.theme.background)
        overlay.contentMode = .topLeft
        overlay.frame = frame(of: view, in: page).offsetBy(dx: CGFloat(TerminalContentInsets.minimumHorizontal), dy: 0)
        overlay.frame.size.width -= CGFloat(TerminalContentInsets.minimumHorizontal)
        overlay.clipsToBounds = true
        page.view.addSubview(overlay)
        return overlay
    }

    static func freeze(_ page: TerminalPageViewController) -> UIView {
        settle(page.view)
        let format = UIGraphicsImageRendererFormat(for: page.traitCollection)
        format.scale = 2
        format.opaque = true
        let image = UIGraphicsImageRenderer(bounds: page.view.bounds, format: format).image { context in
            page.traitCollection.performAsCurrent {
                (page.view.backgroundColor ?? .black).setFill()
                context.fill(page.view.bounds)
                page.view.layer.render(in: context.cgContext)
            }
        }
        let frozen = UIImageView(image: image)
        frozen.frame = page.view.bounds
        page.view.addSubview(frozen)
        return frozen
    }
}

extension UIColor {
    convenience init(argb: UInt32) {
        self.init(red: CGFloat((argb >> 16) & 0xFF) / 255, green: CGFloat((argb >> 8) & 0xFF) / 255,
                  blue: CGFloat(argb & 0xFF) / 255, alpha: 1)
    }
}
extension UIView {
    var allSubviews: [UIView] { subviews + subviews.flatMap(\.allSubviews) }
}
#endif
