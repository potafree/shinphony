#if canImport(UIKit)
import AppCore
import CoreText
import HostRender
import ShinDesign
import TerminalCore
import TerminalRenderer
import UIKit
import XCTest
@testable import TerminalScreen

/// A helpers sheet or popover in place over a frozen page, for Tier A host renders.
@MainActor
private final class HerdrHelpersScene: UIViewController {
    let backdrop: UIImage
    let panel: UIViewController
    let panelFrame: (CGSize) -> CGRect
    let isSheet: Bool
    let fold: CGRect?
    let leftPane: UIColor?

    init(backdrop: UIImage, panel: UIViewController, isSheet: Bool, fold: CGRect? = nil, leftPane: UIColor? = nil,
         frame: @escaping (CGSize) -> CGRect) {
        self.backdrop = backdrop
        self.panel = panel
        self.isSheet = isSheet
        self.fold = fold
        self.leftPane = leftPane
        panelFrame = frame
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private let backdropView = UIImageView()
    private let foldView = UIView()
    private let leftView = UIView()
    private let dim = UIView()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        leftView.backgroundColor = leftPane
        leftView.isHidden = leftPane == nil
        view.addSubview(leftView)
        backdropView.image = backdrop
        backdropView.contentMode = .topLeft
        view.addSubview(backdropView)
        foldView.backgroundColor = .black
        foldView.isHidden = fold == nil
        view.addSubview(foldView)
        dim.backgroundColor = UIColor.black.withAlphaComponent(isSheet ? 0.28 : 0.0)
        view.addSubview(dim)
        addChild(panel)
        panel.view.layer.cornerCurve = .continuous
        panel.view.layer.cornerRadius = isSheet ? ShinRadius.sheet : ShinRadius.cardContinuous
        panel.view.layer.maskedCorners = isSheet
            ? [.layerMinXMinYCorner, .layerMaxXMinYCorner]
            : [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        panel.view.layer.masksToBounds = true
        panel.view.layer.borderWidth = isSheet ? 0 : 0.5
        view.addSubview(panel.view)
        panel.didMove(toParent: self)
        panel.beginAppearanceTransition(true, animated: false)
        panel.endAppearanceTransition()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let size = view.bounds.size
        dim.frame = view.bounds
        if let fold {
            leftView.frame = CGRect(x: 0, y: 0, width: fold.minX, height: size.height)
            foldView.frame = fold
            backdropView.frame = CGRect(x: fold.maxX, y: 0, width: size.width - fold.maxX, height: size.height)
        } else {
            backdropView.frame = view.bounds
        }
        panel.view.frame = panelFrame(size)
        panel.view.layer.borderColor = UIColor.separator.cgColor
        panel.view.layoutIfNeeded()
    }
}

/// #913 PR 2 criterion 5: 12 Tier A PNGs (6 scenes × App Dark / App Light) into `HOSTRENDER_OUT`.
@MainActor
final class HerdrHelpersRenderTests: XCTestCase {
    private typealias F = HerdrHelpersFixtures
    private let parentOutput = [
        "\u{1b}[1;32m●\u{1b}[0m [21:56:40] Spawned 6 helpers (topbar-pill-909, carbon-plan,",
        "  card-a-contracts, track-testing, seed-fixtures …)",
        "Waiting on children (hc wait --children)...",
        ""
    ].joined(separator: "\r\n")

    private func pageImage(session: OpenSession, size: CGSize, theme: ShinTheme, host: HostRender.Theme,
                           mode: HerdrHelpersBarMode, header: TerminalPageHeader = F.longHeader,
                           regular: Bool = false) throws -> UIImage {
        let fonts = FontSet(font: CTFontCreateWithName("Menlo" as CFString, 26, nil))
        let renderer = try TerminalRenderer(fonts: fonts, theme: TerminalTheme.builtIn(theme.isDark ? .shinphonyDark : .lightModern))
        let terminal = try Terminal(cols: 80, rows: 24, cellWidth: fonts.metrics.cellWidth,
                                    cellHeight: fonts.metrics.cellHeight, scrollbackLines: 1000)
        let edges = size.width >= 600 ? PageFixtures.keyboardDown(.iPad) : PageFixtures.keyboardDown(.iPhone)
        let page = try TerminalPageViewController(
            theme: theme, terminal: terminal, renderer: renderer, session: session, header: header,
            traits: TerminalSourceTraits(manager: .hc), tools: HelpersBarTools(), edges: regular ? .fixed(top: 0, bottom: 20) : edges)
        HostRender.host(page, size: size, theme: host)
        if regular {
            page.traitOverrides.horizontalSizeClass = .regular
            page.updateTraitsIfNeeded()
        }
        page.setHelpers(mode)
        page.terminalView.feed(Data(parentOutput.utf8))
        PageFixtures.settle(page.view)
        let overlay = try PageFixtures.overlayTerminal(page)
        defer { overlay.removeFromSuperview() }
        let format = UIGraphicsImageRendererFormat(for: page.traitCollection)
        format.scale = 2
        format.opaque = true
        return UIGraphicsImageRenderer(bounds: page.view.bounds, format: format).image { context in
            page.traitCollection.performAsCurrent {
                (page.view.backgroundColor ?? .black).setFill()
                context.fill(page.view.bounds)
                page.view.layer.render(in: context.cgContext)
            }
        }
    }

    private func write(_ scene: UIViewController, size: CGSize, host: HostRender.Theme, name: String,
                       category: UIContentSizeCategory = .large,
                       afterLayout: (() -> Void)? = nil) throws -> Bool {
        let data = try HostRender.png(of: scene, size: size, theme: host, contentSizeCategory: category)
        PageFixtures.settle(scene.view)
        afterLayout?()
        let settled = try HostRender.png(of: scene, size: size, theme: host, contentSizeCategory: category)
        XCTAssertGreaterThan(data.count, 1000, name)
        XCTAssertGreaterThan(settled.count, 1000, name)
        guard let directory = HostRender.outputDirectory else { return false }
        try HostRender.write(settled, name: name, to: directory)
        return true
    }

    func testRendersTwelveHelperScenes() throws {
        var written = 0
        let phone = HostRender.Device.iPhone.size
        let parent = F.session(manager: .hc)
        let fold = CGRect(x: 455.5, y: 0, width: 40, height: 669)
        for (themeName, theme, host) in [("dark", ShinTheme.appDark, HostRender.Theme.dark),
                                         ("light", ShinTheme.appLight, HostRender.Theme.light)] {
            let mode = HerdrHelpersBarMode.parent(subtree: F.subtree)

            // iPhone .medium(): live parent above, blocked helper selected.
            let medium = HerdrHelpersScene(
                backdrop: try pageImage(session: parent, size: phone, theme: theme, host: host, mode: mode),
                panel: F.controller(theme: theme), isSheet: true) { size in
                    CGRect(x: 0, y: size.height / 2, width: size.width, height: size.height / 2)
                }
            if try write(medium, size: phone, host: host, name: "iphone-medium-blocked-\(themeName)") { written += 1 }

            // iPhone .large(): working helper streaming.
            let large = HerdrHelpersScene(
                backdrop: try pageImage(session: parent, size: phone, theme: theme, host: host, mode: mode),
                panel: F.controller(theme: theme, initial: "t36k"), isSheet: true) { size in
                    CGRect(x: 0, y: 69, width: size.width, height: size.height - 69)
                }
            if try write(large, size: phone, host: host, name: "iphone-large-working-\(themeName)") { written += 1 }

            // iPad 13" portrait split pane (1032 − 320): popover anchored under the pill, unread done selected.
            let padSize = CGSize(width: 712, height: 1032)
            let padPanel = F.controller(theme: theme, initial: "devbox/t6x")
            let padFrame = popoverFrame(container: padSize, anchorX: padSize.width - 8 - 44 - 4 - 140 - 4 - 54, folds: [])
            let pad = HerdrHelpersScene(
                backdrop: try pageImage(session: parent, size: padSize, theme: theme, host: host, mode: mode,
                                        regular: true),
                panel: padPanel, isSheet: false) { _ in padFrame }
            if try write(pad, size: padSize, host: host, name: "ipad-popover-multi-\(themeName)") { written += 1 }

            // Duo unfolded book posture: page in the right pane, popover right of the 455.5..495.5 hinge.
            let duoSize = CGSize(width: 951, height: 669)
            let pane = CGSize(width: duoSize.width - fold.maxX, height: duoSize.height)
            let duoFrame = popoverFrame(container: duoSize, anchorX: duoSize.width - 8 - 44 - 4 - 58 - 4 - 53,
                                        folds: [fold])
            XCTAssertTrue(duoFrame.intersection(fold).isNull)
            let duo = HerdrHelpersScene(
                backdrop: try pageImage(session: parent, size: pane, theme: theme, host: host, mode: mode,
                                        regular: true),
                panel: F.controller(theme: theme), isSheet: false, fold: fold,
                leftPane: theme.sidebar.uiColor) { _ in duoFrame }
            if try write(duo, size: duoSize, host: host, name: "duo-popover-hinge-\(themeName)") { written += 1 }

            // Inside a child helper: the [↩ Parent] breadcrumb in the same slot.
            let child = HerdrHelpersScene(
                backdrop: try pageImage(
                    session: F.session(manager: .hc, address: "t36k", parent: "t2sh"), size: phone, theme: theme,
                    host: host, mode: .parentBreadcrumb(parentTitle: "Shinphony / 2", parentAddress: "t2sh",
                                                        blockedSiblings: 1),
                    header: TerminalPageHeader(title: "topbar-pill-909", space: nil, computer: "Mac mini",
                                               path: "~/repos/Shinphony-topbar-909")),
                panel: UIViewController(), isSheet: true) { _ in .zero }
            if try write(child, size: phone, host: host, name: "iphone-child-breadcrumb-\(themeName)") { written += 1 }

            // AX3 large sheet: vertical header row and stacked actions, nothing truncated.
            let ax3 = HerdrHelpersScene(
                backdrop: try pageImage(session: parent, size: phone, theme: theme, host: host, mode: mode),
                panel: F.controller(theme: theme), isSheet: true) { size in
                    CGRect(x: 0, y: 69, width: size.width, height: size.height - 69)
                }
            if try write(ax3, size: phone, host: host, name: "iphone-ax3-blocked-\(themeName)",
                         category: .accessibilityExtraLarge) { written += 1 }

            // Round 2: the same AX3 sheet scrolled to the end — the whole header card and the transcript are
            // reachable above the action bar.
            let scrolledPanel = F.controller(theme: theme)
            let scrolled = HerdrHelpersScene(
                backdrop: try pageImage(session: parent, size: phone, theme: theme, host: host, mode: mode),
                panel: scrolledPanel, isSheet: true) { size in
                    CGRect(x: 0, y: 69, width: size.width, height: size.height - 69)
                }
            if try write(scrolled, size: phone, host: host, name: "iphone-ax3-blocked-scrolled-\(themeName)",
                         category: .accessibilityExtraLarge, afterLayout: {
                let scroll = scrolledPanel.scrollView
                scroll.setContentOffset(
                    CGPoint(x: 0, y: max(0, scroll.contentSize.height - scroll.bounds.height)), animated: false)
            }) { written += 1 }
        }
        if HostRender.outputDirectory != nil { XCTAssertEqual(written, 14) }
    }

    private func popoverFrame(container: CGSize, anchorX: CGFloat, folds: [CGRect]) -> CGRect {
        let anchor = CGRect(x: anchorX, y: 4, width: 54, height: 44)
        guard case let .popover(frame) = HerdrHelpersPresentation.resolve(
            containerSize: container, anchor: anchor, folds: folds, compactWidth: false) else {
            XCTFail("popover expected")
            return .zero
        }
        return frame
    }
}
#endif
