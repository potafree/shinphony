#if canImport(UIKit)
import AppCore
import HostRender
import ShinDesign
import UIKit
import XCTest
@testable import TerminalScreen

@MainActor
private final class ThreeToolProvider: TerminalToolProvider {
    let tools: [TerminalTool] = [.files, .git]
    func makeContent(for tool: TerminalTool, theme: ShinTheme) -> UIViewController { UIViewController() }
}

/// R3a (#686): the terminal page chrome. One compact header row (headline title, status dot + host · path subtitle
/// that opens the switcher, a glass tool pill and ⋯); a keyboard-accessory key bar (raised caps, inverse locked
/// modifiers, mic + return fixed on the right, centred groups on regular width).
@MainActor
final class TerminalR3aUIKitTests: XCTestCase {
    static let header = TerminalPageHeader(title: "Fix login redirect", space: "shinphony", computer: "Mac mini",
                                           path: "~/code/web-app")

    private func page(_ device: HostRender.Device = .iPhone, status: SessionStatus = .connected,
                      theme: ShinTheme = .appDark, category: UIContentSizeCategory = .large,
                      size: CGSize? = nil) throws -> TerminalPageViewController {
        let page = try PageFixtures.page(theme: theme, session: PageFixtures.session(status), tools: ThreeToolProvider(),
                                         device: device)
        page.apply(header: Self.header)
        HostRender.host(page, size: size ?? device.size, theme: theme.isDark ? .dark : .light, contentSizeCategory: category)
        PageFixtures.settle(page.view)
        return page
    }

    // MARK: - Header

    func testHeaderIsOneRowWithTitleSubtitleToolPillAndMore() throws {
        let page = try page()
        let bar = page.topBar
        // Below 430pt the pill is one current-tool menu button (icon + chevron).
        XCTAssertEqual(bar.style, .menu)
        let pill = try XCTUnwrap(bar.toolPill)
        XCTAssertTrue(bar.toolMenuButton.isDescendant(of: pill), "the tool switch sits in the glass pill")
        XCTAssertEqual(bar.toolMenuButton.configuration?.indicator, .popup)
        XCTAssertEqual(bar.toolMenuButton.menu?.children.map(\.title), ["Terminal", "Files", "Git"])
        XCTAssertGreaterThanOrEqual(PageFixtures.frame(of: bar.titleButton, in: page).width, 200,
                                    "the title gets the room on a 393pt phone")
        XCTAssertFalse(bar.titleButton.titleLabel.isTruncatedForTesting, "'Fix login redirect' fits")
        // One row: every control's vertical span overlaps the title's centre line; no second toolbar row.
        let title = PageFixtures.frame(of: bar.titleButton, in: page)
        for control in [bar.backButton, pill, bar.moreButton] as [UIView] {
            let frame = PageFixtures.frame(of: control, in: page)
            XCTAssertTrue(frame.minY <= title.midY && title.midY <= frame.maxY, control.accessibilityIdentifier ?? "")
            XCTAssertGreaterThanOrEqual(frame.height, 44, control.accessibilityIdentifier ?? "")
        }
        XCTAssertLessThanOrEqual(PageFixtures.frame(of: bar, in: page).height, 64, "compact header")
        XCTAssertEqual(bar.titleButton.titleLabel.font.pointSize,
                       ShinTypography.font(for: .headline, category: .large).pointSize, accuracy: 0.5)
        // ⋯ is a system menu.
        XCTAssertTrue(bar.moreButton.showsMenuAsPrimaryAction)
        XCTAssertNotNil(bar.moreButton.menu)
    }

    func testRegularWidthPillShowsLabels() throws {
        let page = try page(.iPad)
        XCTAssertEqual(page.topBar.style, .labels)
        XCTAssertTrue(page.topBar.toolSegment.showsLabels)
    }

    func testSubtitleIsStatusDotAndHostPathInMonoMeta() throws {
        let page = try page()
        let subtitle = page.topBar.titleButton.subtitleLabel
        XCTAssertEqual(subtitle.text, "Mac mini · ~/code/web-app")
        XCTAssertEqual(subtitle.font.pointSize, ShinTypography.font(for: .monoMeta, category: .large).pointSize, accuracy: 0.5)
        XCTAssertTrue(subtitle.font.fontDescriptor.symbolicTraits.contains(.traitMonoSpace))
        let dot = page.topBar.titleButton.statusDot
        XCTAssertEqual(dot.backgroundColor, ShinTheme.appDark.success.uiColor)
        XCTAssertFalse(dot.isHidden)
        XCTAssertEqual(page.topBar.titleButton.accessibilityValue, "Connected, Mac mini · ~/code/web-app")

        page.apply(session: PageFixtures.session(.reconnecting))
        XCTAssertEqual(dot.backgroundColor, ShinTheme.appDark.warning.uiColor)
        XCTAssertEqual(page.topBar.titleButton.accessibilityValue, "Reconnecting, Mac mini · ~/code/web-app")
    }

    func testSubtitleFallsBackToSpaceWithoutAPath() {
        XCTAssertEqual(TerminalPageHeader(title: "t", space: "shinphony", computer: "Mac mini").subtitle,
                       "Mac mini · shinphony")
        XCTAssertEqual(TerminalPageHeader(title: "t", space: nil, computer: "Mac mini").subtitle, "Mac mini")
    }

    func testTitleTapOpensTheSwitcher() throws {
        let page = try page()
        var opened = 0
        page.onTitle = { opened += 1 }
        page.topBar.titleButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(opened, 1)
    }

    func testSmallestPhoneAtAX3KeepsOneRowWithAToolMenuAndWrapsTheTitle() throws {
        let page = try page(category: .accessibilityExtraExtraExtraLarge, size: CGSize(width: 320, height: 568))
        let bar = page.topBar
        XCTAssertEqual(bar.style, .menu)
        XCTAssertEqual(bar.titleButton.titleLabel.numberOfLines, 0)
        XCTAssertEqual(bar.titleButton.subtitleLabel.numberOfLines, 0)
        var previous = -CGFloat.infinity
        for control in [bar.backButton, bar.titleButton, try XCTUnwrap(bar.toolPill), bar.moreButton] as [UIView] {
            let frame = PageFixtures.frame(of: control, in: page)
            XCTAssertGreaterThanOrEqual(frame.minX + 0.5, previous)
            XCTAssertLessThanOrEqual(frame.maxX, 320.5)
            XCTAssertGreaterThanOrEqual(frame.width, 44)
            previous = frame.maxX
        }
        XCTAssertNotNil(bar.toolMenuButton.superview)
        XCTAssertTrue(bar.toolMenuButton.isDescendant(of: try XCTUnwrap(bar.toolPill)))
    }

    func testToolPillIsGlassWithTheOpaqueFallback() throws {
        let page = try page()
        let pill = try XCTUnwrap(page.topBar.toolPill)
        if ShinGlassEnvironment.current.usesGlass {
            XCTAssertNotNil(pill.effect)
        } else {
            XCTAssertTrue(ShinGlass.isOpaqueFallback(pill))
            XCTAssertEqual(pill.contentView.backgroundColor, ShinTheme.appDark.raised.uiColor)
        }
        let fallback = TerminalTopBar(theme: .appLight, header: Self.header, tools: [.terminal, .files],
                                      glassEnvironment: ShinGlassEnvironment(glassAvailable: false, reduceTransparency: false, increaseContrast: false))
        XCTAssertTrue(ShinGlass.isOpaqueFallback(try XCTUnwrap(fallback.toolPill)))
    }

    // MARK: - Key bar

    func testKeysAreRaisedContinuousCapsInFootnoteType() throws {
        let page = try page(theme: .appLight)
        let key = try XCTUnwrap(page.keyBar.key(.action(.escape)))
        XCTAssertEqual(key.capView.backgroundColor, ShinTheme.appLight.surfaceRaised.uiColor)
        XCTAssertEqual(key.capView.layer.cornerRadius, CGFloat(ShinRadius.controlContinuous))
        XCTAssertEqual(key.capView.layer.cornerCurve, .continuous)
        XCTAssertEqual(key.titleLabel.font.pointSize, ShinTypography.font(for: .footnote, category: .large).pointSize, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(PageFixtures.frame(of: key, in: page).height, 44)
    }

    func testModifierStatesOffOnceLocked() throws {
        let page = try page(theme: .appLight)
        let theme = ShinTheme.appLight
        let ctrl = try XCTUnwrap(page.keyBar.key(.modifier(.control)))
        XCTAssertEqual(ctrl.capView.backgroundColor, theme.surfaceRaised.uiColor)
        XCTAssertTrue(ctrl.lockDot.isHidden)

        ctrl.hold = .once
        XCTAssertEqual(ctrl.capView.backgroundColor, theme.surfaceRaised.uiColor)
        XCTAssertEqual(ctrl.capView.layer.borderWidth, 1.5)
        XCTAssertEqual(ctrl.capView.layer.borderColor, theme.accent.uiColor.cgColor)
        XCTAssertEqual(ctrl.titleLabel.textColor, theme.text.uiColor)
        XCTAssertTrue(ctrl.lockDot.isHidden)

        ctrl.hold = .locked
        XCTAssertEqual(ctrl.capView.backgroundColor, theme.accent.uiColor, "locked = inverse fill")
        XCTAssertEqual(ctrl.titleLabel.textColor, theme.onAccent.uiColor)
        XCTAssertFalse(ctrl.lockDot.isHidden)
        XCTAssertEqual(ctrl.lockDot.backgroundColor, theme.onAccent.uiColor)
        XCTAssertEqual(ctrl.accessibilityValue, "Locked")
    }

    // MARK: - Keyboard key (#740)

    func testKeyboardKeyIsFirstInTheScrollingRow() throws {
        let page = try page()
        let bar = page.keyBar
        let key = try XCTUnwrap(bar.keyboardButton)
        XCTAssertTrue(bar.stack.arrangedSubviews.first === key, "DESIGN.md Key Bar: the keyboard key leads the scrolling row")
        XCTAssertEqual(key.accessibilityIdentifier, "terminal-key-keyboard")
        let frame = PageFixtures.frame(of: key, in: page)
        XCTAssertGreaterThanOrEqual(frame.width, 44)
        XCTAssertGreaterThanOrEqual(frame.height, 44)
        XCTAssertGreaterThanOrEqual(frame.minX, 0)
        let firstKey = try XCTUnwrap(bar.keys.first)
        XCTAssertLessThanOrEqual(frame.maxX, PageFixtures.frame(of: firstKey, in: page).minX + 0.5)
        XCTAssertEqual(key.configuration?.baseForegroundColor, ShinTheme.appDark.textSecondary.uiColor, "a quiet icon, like Customize")
    }

    func testKeyboardKeyShowsHideWhileTerminalHasFocusAndShowAfter() throws {
        let page = try page()
        let bar = page.keyBar
        let key = try XCTUnwrap(bar.keyboardButton)
        // Keyboard down (nothing has focus yet).
        XCTAssertFalse(bar.isKeyboardVisible)
        XCTAssertEqual(key.accessibilityLabel, "Show keyboard")
        XCTAssertEqual(key.configuration?.image, UIImage(systemName: "keyboard"))
        XCTAssertEqual(key.largeContentTitle, "Show keyboard")
        // The terminal reports its focus; the page passes it to the bar.
        page.terminalView.onInputFocusChange?(true)
        XCTAssertTrue(bar.isKeyboardVisible)
        XCTAssertEqual(key.accessibilityLabel, "Hide keyboard")
        XCTAssertEqual(key.configuration?.image, UIImage(systemName: "keyboard.chevron.compact.down"))
        XCTAssertEqual(key.largeContentTitle, "Hide keyboard")
        page.terminalView.onInputFocusChange?(false)
        XCTAssertFalse(bar.isKeyboardVisible)
        XCTAssertEqual(key.accessibilityLabel, "Show keyboard")
    }

    func testReturnAndMicStayFixedOnTheRight() throws {
        let page = try page()
        let bar = page.keyBar
        let mic = UIButton(type: .system)
        mic.accessibilityIdentifier = "voice.mic"
        bar.setVoiceButton(mic)
        PageFixtures.settle(page.view)
        let returnKey = bar.returnKey
        XCTAssertTrue(returnKey.isDescendant(of: bar.trailingStack))
        XCTAssertFalse(returnKey.isDescendant(of: bar.scrollView))
        XCTAssertNil(bar.keys.first { $0.item == .action(.enter) }, "Return is not also in the scrolling row")
        XCTAssertEqual(bar.trailingStack.arrangedSubviews.last, returnKey, "Return is the outermost key")
        let before = PageFixtures.frame(of: returnKey, in: page)
        bar.scrollView.setContentOffset(CGPoint(x: 200, y: 0), animated: false)
        PageFixtures.settle(page.view)
        XCTAssertEqual(PageFixtures.frame(of: returnKey, in: page), before)
        var pressed: [KeyBarItem] = []
        bar.onPress = { pressed.append($0) }
        returnKey.sendActions(for: .touchUpInside)
        XCTAssertEqual(pressed, [.action(.enter)])
    }

    func testRegularWidthCentresTheKeyGroups() throws {
        let page = try page(.iPad)
        let bar = page.keyBar
        bar.setItems([.action(.escape), .modifier(.control), .modifier(.alt), .action(.tab),
                      .action(.arrowLeft), .action(.arrowDown), .action(.arrowUp), .action(.arrowRight)])
        PageFixtures.settle(page.view)
        bar.setNeedsLayout()
        bar.layoutIfNeeded()
        let scroll = bar.scrollView
        let content = scroll.contentSize.width
        XCTAssertLessThan(content, scroll.bounds.width, "the iPad bar fits")
        let leading = scroll.contentInset.left
        let trailing = scroll.bounds.width - content - leading
        XCTAssertEqual(leading, trailing, accuracy: 1, "groups centred, not left-stranded")
    }

    func testCompactWidthKeepsTheKeysLeading() throws {
        let page = try page()
        XCTAssertEqual(page.keyBar.scrollView.contentInset.left, 0)
    }

    func testOverflowingKeysScrollFromTheLeadingEdgeWithATrailingFade() throws {
        let page = try page(.iPad)
        let bar = page.keyBar
        bar.setNeedsLayout()
        bar.layoutIfNeeded()
        let scroll = bar.scrollView
        XCTAssertGreaterThan(scroll.contentSize.width, scroll.bounds.width, "the full set overflows the iPad bar")
        XCTAssertEqual(scroll.contentInset.left, 0, "centre only when the keys fit")
        XCTAssertFalse(bar.trailingFade.isHidden, "a fade shows there is more to scroll")
        XCTAssertEqual(PageFixtures.frame(of: bar.trailingFade, in: page).maxX,
                       PageFixtures.frame(of: scroll, in: page).maxX, accuracy: 0.5, "the fade ends at the fixed group")
        scroll.setContentOffset(CGPoint(x: scroll.contentSize.width - scroll.bounds.width, y: 0), animated: false)
        bar.layoutIfNeeded()
        XCTAssertTrue(bar.trailingFade.isHidden, "no fade at the end")
        bar.setItems([.action(.escape), .modifier(.control)])
        bar.setNeedsLayout()
        bar.layoutIfNeeded()
        XCTAssertTrue(bar.trailingFade.isHidden, "no fade when everything fits")
    }

    func testCustomizeIsAMonochromeIconAndComposeIsNotTinted() throws {
        let page = try page(.iPad, theme: .appLight)
        let customize = try XCTUnwrap(page.keyBar.customizeButton)
        XCTAssertEqual(customize.configuration?.image, UIImage(systemName: "slider.horizontal.3"))
        XCTAssertNil(customize.configuration?.title)
        XCTAssertEqual(customize.configuration?.baseForegroundColor, ShinTheme.appLight.textSecondary.uiColor)
        let frame = PageFixtures.frame(of: customize, in: page)
        XCTAssertGreaterThanOrEqual(frame.width, 44)
        XCTAssertGreaterThanOrEqual(frame.height, 44)
        let compose = try XCTUnwrap(page.keyBar.composeButton)
        XCTAssertEqual(compose.configuration?.baseForegroundColor, ShinTheme.appLight.textSecondary.uiColor,
                       "no system-blue text in the key bar")
    }

    func testMicAndReturnAreTheFixedRightGroupOnEveryWidth() throws {
        for device in [HostRender.Device.iPhone, .iPad] {
            let page = try page(device)
            let mic = UIButton(type: .system)
            page.keyBar.setVoiceButton(mic)
            PageFixtures.settle(page.view)
            XCTAssertEqual(Array(page.keyBar.trailingStack.arrangedSubviews.suffix(2)), [mic, page.keyBar.returnKey] as [UIView])
            XCTAssertFalse(mic.isDescendant(of: page.keyBar.scrollView))
        }
    }
}
private extension UILabel {
    var isTruncatedForTesting: Bool {
        guard let text, let font else { return false }
        return (text as NSString).size(withAttributes: [.font: font]).width > bounds.width + 0.5
    }
}
#endif
