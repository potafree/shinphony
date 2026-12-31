#if canImport(UIKit)
import HostRender
import ShinDesign
import UIKit
import XCTest
@testable import TerminalScreen

/// #876: the tool pill is one interactive Liquid Glass capsule. Its corners come from `cornerConfiguration` (never a
/// layer radius written before the stack has laid the pill out: that clobbered 12 → 0 on static renders), the glass
/// halo is not clipped, and the selected segment sits concentrically inside (36pt r=18 in 44pt r=22: 4pt inset).
@MainActor
final class TerminalTopBarLiquidGlassTests: XCTestCase {

    func testNameFirstHeaderRenders() throws {
        guard let output = HostRender.outputDirectory else { return }
        for (fixture, title, harness) in [("primary", "Project", "Codex"), ("manual", "Pi — 研发", "Pi"), ("address", "peer/t4", "Antigravity")] {
            for appearance in HostRender.Theme.allCases {
                let theme: ShinTheme = appearance == .dark ? .appDark : .appLight
                for (type, category) in [("default", UIContentSizeCategory.large), ("ax3", .accessibilityExtraLarge), ("ax5", .accessibilityExtraExtraExtraLarge)] {
                    let bar = TerminalTopBar(theme: theme, header: .init(title: title, space: title, computer: "Studio", harness: harness),
                                             tools: [.terminal, .files, .git], glassEnvironment: noGlass)
                    bar.setStyle(.menu)
                    let controller = UIViewController()
                    controller.view.backgroundColor = theme.frame.uiColor
                    controller.view.addSubview(bar)
                    NSLayoutConstraint.activate([
                        bar.leadingAnchor.constraint(equalTo: controller.view.leadingAnchor),
                        bar.trailingAnchor.constraint(equalTo: controller.view.trailingAnchor),
                        bar.topAnchor.constraint(equalTo: controller.view.topAnchor, constant: 8),
                    ])
                    let data = try HostRender.png(of: controller, size: CGSize(width: 393, height: 230), theme: appearance, contentSizeCategory: category)
                    try HostRender.write(data, name: "pr2-header-\(fixture)-\(appearance.rawValue)-\(type)", to: output)
                }
            }
        }
    }



    func testRemoteNameAndLineageRefreshWithoutRegistryTitleChange() {
        let initial = TerminalPageHeader(title: "Project", space: "Project", computer: "Desk")
        let bar = bar(header: initial, env: noGlass)
        XCTAssertEqual(bar.titleButton.subtitleLabel.text, "Desk")
        bar.setHeader(.init(title: "Renamed", space: "Renamed", computer: "Desk"))
        XCTAssertEqual(bar.titleButton.titleLabel.text, "Renamed")
        XCTAssertEqual(bar.titleButton.subtitleLabel.text, "Desk")
        bar.setLineage(.init(parentTitle: "Parent", rootTitle: nil, hostTitle: "Studio"))
        XCTAssertTrue(bar.titleButton.subtitleLabel.text?.contains("Parent") == true)
        XCTAssertTrue(bar.titleButton.subtitleLabel.text?.contains("Studio") == true)
    }


    private let header = TerminalPageHeader(title: "Fix login redirect", space: "shinphony", computer: "Mac mini",
                                            path: "~/code/web-app")
    private let glass = ShinGlassEnvironment(glassAvailable: true, reduceTransparency: false, increaseContrast: false)
    private let noGlass = ShinGlassEnvironment(glassAvailable: false, reduceTransparency: false, increaseContrast: false)

    private func bar(_ env: ShinGlassEnvironment, style: ToolSwitchStyle = .icons, width: CGFloat = 744) -> TerminalTopBar {
        bar(header: header, env: env, style: style, width: width)
    }

    private func bar(header: TerminalPageHeader, env: ShinGlassEnvironment, style: ToolSwitchStyle = .icons,
                     width: CGFloat = 744, theme: ShinTheme = .appDark,
                     host: HostRender.Theme = .dark) -> TerminalTopBar {
        let bar = TerminalTopBar(theme: theme, header: header, tools: [.terminal, .files, .git], glassEnvironment: env)
        bar.setStyle(style)
        let controller = UIViewController()
        controller.view.backgroundColor = theme.frame.uiColor
        controller.view.addSubview(bar)
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: controller.view.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: controller.view.trailingAnchor),
            bar.topAnchor.constraint(equalTo: controller.view.topAnchor),
        ])
        HostRender.host(controller, size: CGSize(width: width, height: 200), theme: host)
        controller.view.layoutIfNeeded()
        retained.append(controller)
        return bar
    }

    private let longHeader = TerminalPageHeader(
        title: "Quotr Agent Benchmark Review Long Session Title",
        space: "quotr-review-benchmark-workspace",
        computer: "devbox"
    )

    /// Tier A renders (#876): `.menu` iPhone, `.icons` Duo, `.labels` iPad × dark/light, glass environment (layer
    /// rendering does not draw system glass: layout and frameless icons only) and the opaque fallback (the capsule
    /// shape and concentric inset). Written to `HOSTRENDER_OUT` when set.
    func testRendersTopBarStylesOnDevices() throws {
        let cases: [(String, ToolSwitchStyle, CGFloat)] = [("menu-iphone", .menu, 393), ("icons-duo", .icons, 1114), ("labels-ipad", .labels, 1024)]
        var written = 0
        for (name, style, width) in cases {
            for (themeName, theme, host) in [("dark", ShinTheme.appDark, HostRender.Theme.dark), ("light", .appLight, .light)] {
                for (envName, env) in [("glass", glass), ("fallback", noGlass)] {
                    let bar = TerminalTopBar(theme: theme, header: header, tools: [.terminal, .files, .git], glassEnvironment: env)
                    bar.setStyle(style)
                    let controller = UIViewController()
                    controller.view.backgroundColor = theme.frame.uiColor
                    controller.view.addSubview(bar)
                    NSLayoutConstraint.activate([
                        bar.leadingAnchor.constraint(equalTo: controller.view.leadingAnchor),
                        bar.trailingAnchor.constraint(equalTo: controller.view.trailingAnchor),
                        bar.topAnchor.constraint(equalTo: controller.view.topAnchor, constant: 8),
                    ])
                    let size = CGSize(width: width, height: 76)
                    HostRender.host(controller, size: size, theme: host)
                    controller.view.layoutIfNeeded()
                    let data = try HostRender.png(of: controller, size: size, theme: host)
                    XCTAssertGreaterThan(data.count, 1000)
                    if let directory = HostRender.outputDirectory {
                        try HostRender.write(data, name: "topbar-\(name)-\(themeName)-\(envName)", to: directory)
                        written += 1
                    }
                }
            }
        }
        if HostRender.outputDirectory != nil { XCTAssertEqual(written, 12) }
    }

    private var retained: [UIViewController] = []

    func testToolPillUsesInteractiveCapsuleGlassAndNeverClobbersCornerRadiusToZero() throws {
        guard #available(iOS 26, *) else { throw XCTSkip("Liquid Glass needs iOS 26") }
        for style in [ToolSwitchStyle.icons, .labels, .menu] {
            let bar = bar(glass, style: style, width: style == .menu ? 390 : 744)
            let pill = try XCTUnwrap(bar.toolPill, "\(style)")
            XCTAssertFalse(ShinGlass.isOpaqueFallback(pill), "\(style)")
            XCTAssertTrue(try XCTUnwrap(pill.effect as? UIGlassEffect, "\(style)").isInteractive, "\(style): interactive glass")
            XCTAssertFalse(pill.clipsToBounds, "\(style): the glass halo is never clipped")
            XCTAssertGreaterThan(pill.bounds.height, 0, "\(style)")
            XCTAssertEqual(pill.effectiveRadius(corner: .allCorners), pill.bounds.height / 2, accuracy: 0.5,
                           "\(style): a capsule, not a 0pt sharp square")
        }
    }

    func testLayoutNeverMutatesTheLegacyRadiusOnGlass() throws {
        guard #available(iOS 26, *) else { throw XCTSkip("Liquid Glass needs iOS 26") }
        let bar = TerminalTopBar(theme: .appDark, header: header, tools: [.terminal, .files], glassEnvironment: glass)
        let pill = try XCTUnwrap(bar.toolPill)
        let before = pill.layer.cornerRadius
        // A fresh bar: the pill has no bounds yet (the old code wrote height / 2 = 0 here).
        XCTAssertEqual(pill.bounds.height, 0)
        bar.setNeedsLayout()
        bar.layoutSubviews()
        XCTAssertEqual(pill.layer.cornerRadius, before, "layout must not write the layer radius on glass")
        XCTAssertFalse(pill.clipsToBounds)
    }

    func testOpaqueFallbackKeepsRealCornersAndNeverZeroesThemOnAFreshFrame() throws {
        let fresh = TerminalTopBar(theme: .appDark, header: header, tools: [.terminal, .files], glassEnvironment: noGlass)
        let freshPill = try XCTUnwrap(fresh.toolPill)
        XCTAssertTrue(ShinGlass.isOpaqueFallback(freshPill))
        XCTAssertEqual(freshPill.layer.cornerRadius, CGFloat(ShinRadius.controlContinuous))
        fresh.layoutSubviews()
        // The stack is sized first, so the radius is either still the initial 12 or half the laid-out height; never 0.
        XCTAssertGreaterThan(freshPill.layer.cornerRadius, 0, "the radius is not clobbered to 0 on a fresh frame")
        XCTAssertTrue(freshPill.clipsToBounds, "the fallback clips its raised fill")

        let laidOut = bar(noGlass)
        let pill = try XCTUnwrap(laidOut.toolPill)
        XCTAssertGreaterThan(pill.bounds.height, 0)
        XCTAssertEqual(pill.layer.cornerRadius, pill.bounds.height / 2, accuracy: 0.5, "capsule once laid out")
        XCTAssertEqual(pill.layer.cornerCurve, .continuous)
        XCTAssertTrue(pill.clipsToBounds)
        XCTAssertEqual(pill.layer.borderWidth, 0.5)
    }

    func testSegmentsSitConcentricallyInsideThePill() throws {
        guard #available(iOS 26, *) else { throw XCTSkip("Liquid Glass needs iOS 26") }
        for style in [ToolSwitchStyle.icons, .labels] {
            let bar = bar(glass, style: style)
            let pill = try XCTUnwrap(bar.toolPill)
            let segment = bar.toolSegment
            XCTAssertTrue(segment.superview === pill.contentView)
            XCTAssertEqual(segment.frame.minX, 4, accuracy: 0.5, "\(style): 4pt concentric inset")
            XCTAssertEqual(pill.contentView.bounds.maxX - segment.frame.maxX, 4, accuracy: 0.5, "\(style)")
        }
        let menu = bar(glass, style: .menu, width: 390)
        let menuPill = try XCTUnwrap(menu.toolPill)
        XCTAssertEqual(menu.toolMenuButton.frame.minX, 0, accuracy: 0.5, ".menu has no inset")
        XCTAssertEqual(menuPill.contentView.bounds.maxX - menu.toolMenuButton.frame.maxX, 0, accuracy: 0.5)
    }

    /// The user confirmed < and … stay minimal frameless icons: neither is wrapped in glass.
    func testBackAndMoreStayFramelessIcons() {
        let bar = bar(glass)
        for button in [bar.backButton, bar.moreButton] as [UIView] {
            var ancestor = button.superview
            while let view = ancestor, view !== bar {
                XCTAssertFalse(view is UIVisualEffectView, "\(button) must not sit on glass")
                ancestor = view.superview
            }
        }
    }

    /// #909: a long session title on a compact iPhone (393pt, `.menu`) must never crush the tool pill to its 44pt
    /// floor, where the `>_` glyph and the popup chevron overlapped. The pill keeps (at least) the tool button's
    /// intrinsic width, the icon buttons keep their 44pt targets, and the row stays strictly ordered inside the bar.
    func testLongTitleNeverCompressesToolMenuPillOrOverlapsPopupIndicator() throws {
        for (envName, env) in [("glass", glass), ("fallback", noGlass)] {
            let bar = self.bar(header: longHeader, env: env, style: .menu, width: 393)
            let pill = try XCTUnwrap(bar.toolPill, "\(envName)")
            let button = bar.toolMenuButton
            let intrinsic = button.intrinsicContentSize.width
            XCTAssertGreaterThan(pill.bounds.width, 50,
                                 "\(envName): pill crushed to a \(pill.bounds.width)pt circle")
            XCTAssertGreaterThanOrEqual(pill.bounds.width, intrinsic - 0.5,
                                        "\(envName): pill \(pill.bounds.width) < toolMenuButton intrinsic \(intrinsic)")
            XCTAssertGreaterThanOrEqual(bar.backButton.bounds.width, 44, "\(envName): back button squeezed")
            XCTAssertGreaterThanOrEqual(bar.moreButton.bounds.width, 44, "\(envName): more button squeezed")
            XCTAssertLessThanOrEqual(bar.titleButton.frame.maxX, pill.frame.minX + 0.5,
                                     "\(envName): the title overlaps the tool pill")
            XCTAssertLessThanOrEqual(pill.frame.maxX, bar.moreButton.frame.minX + 0.5,
                                     "\(envName): the tool pill overlaps the more button")
            XCTAssertLessThanOrEqual(bar.moreButton.frame.maxX, bar.bounds.maxX,
                                     "\(envName): the more button spills past the bar")
        }
    }

    /// #909 renders: the long-title `.menu` bar on a compact iPhone (393pt), dark + light, glass + fallback.
    /// Written to `HOSTRENDER_OUT` when set so a human can confirm `>_` and its popup chevron keep clean separation.
    func testRendersLongTitleCompactMenuBar() throws {
        var written = 0
        for (themeName, theme, host) in [("dark", ShinTheme.appDark, HostRender.Theme.dark),
                                         ("light", ShinTheme.appLight, HostRender.Theme.light)] {
            for (envName, env) in [("glass", glass), ("fallback", noGlass)] {
                let bar = TerminalTopBar(theme: theme, header: longHeader, tools: [.terminal, .files, .git],
                                         glassEnvironment: env)
                bar.setStyle(.menu)
                let controller = UIViewController()
                controller.view.backgroundColor = theme.frame.uiColor
                controller.view.addSubview(bar)
                NSLayoutConstraint.activate([
                    bar.leadingAnchor.constraint(equalTo: controller.view.leadingAnchor),
                    bar.trailingAnchor.constraint(equalTo: controller.view.trailingAnchor),
                    bar.topAnchor.constraint(equalTo: controller.view.topAnchor, constant: 8),
                ])
                let size = CGSize(width: 393, height: 76)
                HostRender.host(controller, size: size, theme: host)
                controller.view.layoutIfNeeded()
                retained.append(controller)
                let data = try HostRender.png(of: controller, size: size, theme: host)
                XCTAssertGreaterThan(data.count, 1000, "\(themeName)-\(envName)")
                if let directory = HostRender.outputDirectory {
                    try HostRender.write(data, name: "topbar-longtitle-menu-iphone-\(themeName)-\(envName)", to: directory)
                    written += 1
                }
            }
        }
        if HostRender.outputDirectory != nil { XCTAssertEqual(written, 4) }
    }
}
#endif
