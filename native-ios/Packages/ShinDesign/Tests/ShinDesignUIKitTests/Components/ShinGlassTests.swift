#if canImport(UIKit)
import HostRender
import ShinDesign
import UIKit
import XCTest

/// D2: the function layer uses system Liquid Glass on iOS 26+ and an opaque semantic surface otherwise
/// (iOS 17–25, Reduce Transparency). Both paths are tested on the host.
@MainActor
final class ShinGlassTests: XCTestCase {
    private let glass = ShinGlassEnvironment(glassAvailable: true, reduceTransparency: false, increaseContrast: false)
    private let noGlass = ShinGlassEnvironment(glassAvailable: false, reduceTransparency: false, increaseContrast: false)
    private let reduced = ShinGlassEnvironment(glassAvailable: true, reduceTransparency: true, increaseContrast: false)

    func testCurrentEnvironmentFollowsOSAndAccessibility() {
        let current = ShinGlassEnvironment.current
        if #available(iOS 26, *) {
            XCTAssertTrue(current.glassAvailable)
        } else {
            XCTAssertFalse(current.glassAvailable)
        }
        XCTAssertEqual(current.reduceTransparency, UIAccessibility.isReduceTransparencyEnabled)
        XCTAssertEqual(current.increaseContrast, UIAccessibility.isDarkerSystemColorsEnabled)
    }

    func testGlassViewUsesSystemGlassEffectOnIOS26() throws {
        guard #available(iOS 26, *) else { throw XCTSkip("UIGlassEffect needs iOS 26") }
        let tint = ShinTheme.appLight.accent.uiColor
        let view = ShinGlass.makeGlassView(style: .regular, tint: tint, theme: .appLight, environment: glass)
        let effect = try XCTUnwrap(view.effect as? UIGlassEffect)
        XCTAssertEqual(effect.tintColor, tint)
        XCTAssertFalse(ShinGlass.isOpaqueFallback(view))
        XCTAssertNil(view.contentView.backgroundColor)
        // #876: native corner configuration (not layer corners) and no clipping of the glass halo.
        XCTAssertFalse(view.clipsToBounds)
        let clear = ShinGlass.makeGlassView(style: .clear, tint: nil, theme: .appDark, environment: glass)
        XCTAssertNotNil(clear.effect as? UIGlassEffect)
    }

    func testGlassFallsBackToOpaqueSurfaceBeforeIOS26() {
        for theme in [ShinTheme.appLight, .appDark] {
            let view = ShinGlass.makeGlassView(style: .regular, tint: nil, theme: theme, environment: noGlass)
            XCTAssertNil(view.effect)
            XCTAssertTrue(ShinGlass.isOpaqueFallback(view))
            XCTAssertEqual(view.contentView.backgroundColor, theme.raised.uiColor)
            XCTAssertEqual(view.layer.borderWidth, 0.5)
            XCTAssertEqual(view.layer.borderColor, theme.hairline.uiColor.cgColor)
            XCTAssertEqual(view.layer.cornerCurve, .continuous)
        }
    }

    func testReduceTransparencyFallsBackEvenWithGlass() {
        let view = ShinGlass.makeGlassView(style: .regular, tint: nil, theme: .appDark, environment: reduced)
        XCTAssertNil(view.effect)
        XCTAssertTrue(ShinGlass.isOpaqueFallback(view))
        XCTAssertEqual(view.contentView.backgroundColor, ShinTheme.appDark.raised.uiColor)
    }

    func testIncreaseContrastDarkensTheFallbackEdge() {
        let env = ShinGlassEnvironment(glassAvailable: false, reduceTransparency: false, increaseContrast: true)
        let view = ShinGlass.makeGlassView(style: .regular, tint: nil, theme: .appLight, environment: env)
        XCTAssertEqual(view.layer.borderColor, ShinTheme.appLight.border.uiColor.cgColor)
    }

    func testGlassButtonsUseSystemGlassConfigurationsOnIOS26() throws {
        guard #available(iOS 26, *) else { throw XCTSkip("glass button configurations need iOS 26") }
        let primary = ShinGlassButton(theme: .appLight, title: "Pair a Computer", prominent: true, environment: glass)
        XCTAssertEqual(primary.rendering, .systemProminentGlass)
        // D3 monochrome: the prominent glass carries the neutral inverse (black/white), never a hue.
        let tint = try XCTUnwrap(primary.configuration?.baseBackgroundColor)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        tint.getRed(&r, green: &g, blue: &b, alpha: &a)
        XCTAssertEqual(r, g, accuracy: 0.001)
        XCTAssertEqual(g, b, accuracy: 0.001)
        XCTAssertEqual(primary.configuration?.background.cornerRadius, CGFloat(ShinRadius.controlContinuous))
        let secondary = ShinGlassButton(theme: .appLight, title: "How it works", prominent: false, environment: glass)
        XCTAssertEqual(secondary.rendering, .systemGlass)
        XCTAssertGreaterThanOrEqual(primary.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).height, 44)
    }

    /// #868/#870 P1: the disabled surface is a `background.backgroundColor` fill. On iOS 26/27 the system glass
    /// background carries its own default fill (a dark translucent surface with a hairline stroke), so re-enabling
    /// must put that pristine `.glass()` / `.prominentGlass()` background back instead of clearing the fill to
    /// `nil` — the button otherwise drew an opaque fill under its label (VoicePreviewSheetViewController
    /// "Insert & Enter", Dark Mode).
    func testGlassButtonsRestoreSystemGlassBackgroundWhenReEnabled() throws {
        guard #available(iOS 26, *) else { throw XCTSkip("glass button configurations need iOS 26") }
        for theme in [ShinTheme.appLight, .appDark] {
            for prominent in [true, false] {
                let label = "prominent=\(prominent) theme=\(theme.isDark ? "dark" : "light")"
                let button = ShinGlassButton(theme: theme, title: prominent ? "Insert" : "Cancel",
                                             prominent: prominent, environment: glass)
                XCTAssertEqual(button.rendering, prominent ? .systemProminentGlass : .systemGlass)
                let pristine = try XCTUnwrap(button.configuration?.background, label)
                let pristineFill = pristine.backgroundColor
                let pristineStroke = pristine.strokeColor
                let pristineStrokeWidth = pristine.strokeWidth
                XCTAssertNotNil(pristineFill, "\(label): the system glass config carries a default fill")
                XCTAssertEqual(pristine.cornerRadius, CGFloat(ShinRadius.controlContinuous), label)
                button.isEnabled = false
                XCTAssertNotNil(button.configuration?.background.backgroundColor,
                                "\(label): the disabled state sets a surface")
                XCTAssertNotEqual(button.configuration?.background.backgroundColor, pristineFill,
                                  "\(label): the disabled surface differs from the glass fill")
                button.isEnabled = true
                let restored = try XCTUnwrap(button.configuration?.background, label)
                XCTAssertEqual(restored.backgroundColor, pristineFill,
                               "\(label): the glass default fill is restored, not cleared to nil")
                XCTAssertEqual(restored.strokeColor, pristineStroke, "\(label): glass hairline stroke restored")
                XCTAssertEqual(restored.strokeWidth, pristineStrokeWidth, label)
                XCTAssertEqual(restored.cornerRadius, CGFloat(ShinRadius.controlContinuous), label)
                XCTAssertEqual(button.configuration?.baseForegroundColor,
                               prominent ? theme.onAccent.uiColor : theme.text.uiColor, label)
            }
        }
    }

    func testGlassButtonsFallBackToOpaqueFills() {
        for theme in [ShinTheme.appLight, .appDark] {
            for env in [noGlass, reduced] {
                let primary = ShinGlassButton(theme: theme, title: "Pair a Computer", prominent: true, environment: env)
                XCTAssertEqual(primary.rendering, .opaqueFilled)
                XCTAssertEqual(primary.configuration?.background.backgroundColor, theme.accent.uiColor)
                XCTAssertEqual(primary.configuration?.baseForegroundColor, theme.onAccent.uiColor)
                XCTAssertEqual(primary.configuration?.background.cornerRadius, CGFloat(ShinRadius.controlContinuous))
                let secondary = ShinGlassButton(theme: theme, title: "Cancel", prominent: false, environment: env)
                XCTAssertEqual(secondary.rendering, .opaqueSurface)
                XCTAssertEqual(secondary.configuration?.background.backgroundColor, theme.raised.uiColor)
                XCTAssertEqual(secondary.layer.borderWidth, 0.5)
                XCTAssertEqual(secondary.layer.borderColor, theme.hairline.uiColor.cgColor)
                // Visible on the page: a different fill, or (D3 Light, white on white) the hairline outline.
                if theme.raised == theme.canvas {
                    XCTAssertGreaterThan(theme.hairline.composited(over: theme.canvas).contrast(with: theme.canvas), 1.2)
                } else {
                    XCTAssertNotEqual(secondary.configuration?.background.backgroundColor, theme.canvas.uiColor)
                }
                XCTAssertEqual(secondary.configuration?.baseForegroundColor, theme.text.uiColor)
            }
        }
    }

    /// #776 P2: a disabled primary button keeps a legible neutral surface and label in both App appearances; the
    /// old 38% fade left a white label on a white page in Light (the "Import key" button).
    func testDisabledPrimaryButtonIsLegibleInLightAndDark() {
        for theme in [ShinTheme.appLight, .appDark] {
            let name = theme.isDark ? "appDark" : "appLight"
            let button = ShinGlassButton(theme: theme, title: "Import key", prominent: true, environment: noGlass)
            button.isEnabled = false
            XCTAssertEqual(button.alpha, 1, "\(name): a primary button does not fade")
            XCTAssertEqual(button.configuration?.background.backgroundColor, theme.disabledSurface.uiColor, name)
            XCTAssertEqual(button.configuration?.baseForegroundColor, theme.disabledLabel.uiColor, name)
            XCTAssertGreaterThanOrEqual(
                theme.disabledLabel.composited(over: theme.disabledSurface).contrast(with: theme.disabledSurface), 3.0,
                "\(name): disabled label on its surface")
            // Re-enabling restores the accent fill.
            button.isEnabled = true
            XCTAssertEqual(button.configuration?.background.backgroundColor, theme.accent.uiColor, name)
            XCTAssertEqual(button.configuration?.baseForegroundColor, theme.onAccent.uiColor, name)
        }
    }

    func testGlassButtonTapsAndAccessibility() {
        var taps = 0
        let button = ShinGlassButton(theme: .appDark, title: "Continue", prominent: true, environment: noGlass) { taps += 1 }
        button.tapForTesting()
        XCTAssertEqual(taps, 1)
        XCTAssertEqual(button.accessibilityLabel, "Continue")
        XCTAssertTrue(button.accessibilityTraits.contains(.button))
    }

    /// R6 (#699): the glass button label follows Dynamic Type — prominent = headline, secondary = body — capped at
    /// accessibilityMedium, and the button grows to max(50, line height + 16).
    func testGlassButtonLabelFollowsDynamicTypeCappedAtAccessibilityMedium() throws {
        for prominent in [true, false] {
            let role: ShinTextRole = prominent ? .headline : .body
            func hosted(_ category: UIContentSizeCategory) -> ShinGlassButton {
                let button = ShinGlassButton(theme: .appLight, title: "Start", prominent: prominent, environment: noGlass)
                let controller = UIViewController()
                controller.view.addSubview(button)
                button.translatesAutoresizingMaskIntoConstraints = false
                NSLayoutConstraint.activate([
                    button.leadingAnchor.constraint(equalTo: controller.view.leadingAnchor, constant: 16),
                    button.trailingAnchor.constraint(equalTo: controller.view.trailingAnchor, constant: -16),
                    button.topAnchor.constraint(equalTo: controller.view.topAnchor, constant: 16),
                ])
                HostRender.host(controller, size: CGSize(width: 393, height: 852), theme: .light, contentSizeCategory: category)
                controller.view.layoutIfNeeded()
                return button
            }
            let large = hosted(.large)
            let ax3 = hosted(.accessibilityExtraExtraExtraLarge)
            let largeFont = try XCTUnwrap(large.titleLabel?.font)
            let ax3Font = try XCTUnwrap(ax3.titleLabel?.font)
            XCTAssertEqual(largeFont.pointSize, ShinTypography.font(for: role, category: .large).pointSize, "prominent=\(prominent)")
            XCTAssertGreaterThan(ax3Font.pointSize, largeFont.pointSize, "prominent=\(prominent)")
            let capped = ShinTypography.font(for: role, category: .accessibilityMedium)
            XCTAssertEqual(ax3Font.pointSize, capped.pointSize, "capped at accessibilityMedium, prominent=\(prominent)")
            XCTAssertEqual(ax3.buttonFont().pointSize, capped.pointSize)
            XCTAssertGreaterThanOrEqual(large.bounds.height, 50)
            XCTAssertGreaterThanOrEqual(ax3.bounds.height, max(50, ceil(capped.lineHeight + 16)) - 0.5)
        }
    }

    /// R6 (#699): grouped section headers use the footnote role and grow with Dynamic Type, wrapping at AX sizes.
    func testGroupedHeaderViewScalesFootnoteRoleAndWraps() throws {
        func hosted(_ category: UIContentSizeCategory) -> ShinGroupedHeaderView {
            let header = ShinGroupedHeaderView(reuseIdentifier: ShinGroupedHeaderView.reuseIdentifier)
            header.configure(text: "Run with a long section header that has to wrap", theme: .appLight, id: "header")
            let controller = UIViewController()
            header.frame = CGRect(x: 0, y: 0, width: 320, height: 40)
            controller.view.addSubview(header)
            HostRender.host(controller, size: CGSize(width: 320, height: 600), theme: .light, contentSizeCategory: category)
            header.layoutIfNeeded()
            return header
        }
        let large = hosted(.large)
        let ax3 = hosted(.accessibilityExtraExtraExtraLarge)
        XCTAssertEqual(large.label.font.pointSize, ShinTypography.font(for: .footnote, category: .large).pointSize)
        XCTAssertGreaterThan(ax3.label.font.pointSize, large.label.font.pointSize)
        XCTAssertEqual(ax3.label.font.pointSize, ShinTypography.font(for: .footnote, category: .accessibilityExtraExtraExtraLarge).pointSize)
        XCTAssertEqual(ax3.label.numberOfLines, 0)
        XCTAssertEqual(ax3.label.textColor, ShinTheme.appLight.textSecondary.uiColor)
        XCTAssertTrue(ax3.label.accessibilityTraits.contains(.header))
        let fitted = ax3.systemLayoutSizeFitting(
            CGSize(width: 320, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
        XCTAssertGreaterThan(fitted.height, ax3.label.font.lineHeight * 2, "wraps to more than one line at AX3")
    }

    /// R6 (M125): a component reports the AX3 size right after one Large → AX3 trait change (the handler gets the
    /// previous traits; reading them left every ShinDesign component one change behind).
    func testTextFieldReportsAX3AfterOneTraitChange() {
        let field = ShinTextField(theme: .appDark, label: "Name", placeholder: "Optional")
        let host = UIViewController()
        host.view.addSubview(field)
        field.frame = CGRect(x: 0, y: 0, width: 360, height: 120)
        HostRender.host(host, size: CGSize(width: 393, height: 852), theme: .dark, contentSizeCategory: .large)
        let large = field.textField.font?.pointSize ?? 0
        host.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        host.updateTraitsIfNeeded()
        field.updateTraitsIfNeeded()
        XCTAssertGreaterThan(field.textField.font?.pointSize ?? 0, large + 4)
    }

    func testContinuousCornerHelper() {
        let view = UIView()
        ShinGlass.applyContinuousCorners(to: view, radius: ShinRadius.cardContinuous)
        XCTAssertEqual(view.layer.cornerCurve, .continuous)
        XCTAssertEqual(view.layer.cornerRadius, 16)
    }

    /// #876: iOS 26/27 Liquid Glass draws its waterdrop rim and halo from `cornerConfiguration` (default 0pt =
    /// sharp square), and a clipping ancestor cuts the halo. Glass: native corner configuration + `clipsToBounds
    /// == false`; opaque fallback: legacy layer corners + clip.
    func testGlassViewUsesNativeCornerConfigurationAndDoesNotClipHaloOnIOS26() throws {
        guard #available(iOS 26, *) else { throw XCTSkip("cornerConfiguration needs iOS 26") }
        func laidOut(_ view: UIVisualEffectView, width: CGFloat, height: CGFloat) -> UIVisualEffectView {
            let host = UIView(frame: CGRect(x: 0, y: 0, width: 400, height: 200))
            view.translatesAutoresizingMaskIntoConstraints = true
            view.frame = CGRect(x: 10, y: 10, width: width, height: height)
            host.addSubview(view)
            host.layoutIfNeeded()
            return view
        }
        // Default (shape == nil) is `.rounded(radius)`.
        let rounded = laidOut(ShinGlass.makeGlassView(theme: .appLight, radius: 12, environment: glass), width: 200, height: 60)
        XCTAssertEqual(rounded.effectiveRadius(corner: .allCorners), 12, accuracy: 0.5)
        XCTAssertFalse(rounded.clipsToBounds, "glass halo must not be clipped")
        XCTAssertFalse(ShinGlass.isOpaqueFallback(rounded))
        let explicitRounded = laidOut(ShinGlass.makeGlassView(theme: .appLight, shape: .rounded(16), environment: glass), width: 200, height: 60)
        XCTAssertEqual(explicitRounded.effectiveRadius(corner: .allCorners), 16, accuracy: 0.5)

        let capsule = laidOut(ShinGlass.makeGlassView(theme: .appLight, shape: .capsule, environment: glass), width: 200, height: 44)
        XCTAssertEqual(capsule.effectiveRadius(corner: .allCorners), 22, accuracy: 0.5)
        XCTAssertFalse(capsule.clipsToBounds)
        // The capsule follows the bounds without any layout code.
        capsule.frame.size.height = 60
        capsule.setNeedsLayout()
        capsule.layoutIfNeeded()
        capsule.superview?.layoutIfNeeded()
        XCTAssertEqual(capsule.effectiveRadius(corner: .allCorners), 30, accuracy: 0.5)

        let capped = laidOut(ShinGlass.makeGlassView(theme: .appLight, shape: .capsuleMax(28), environment: glass), width: 200, height: 100)
        XCTAssertEqual(capped.effectiveRadius(corner: .allCorners), 28, accuracy: 0.5, "clamped to the maximum")
        let short = laidOut(ShinGlass.makeGlassView(theme: .appLight, shape: .capsuleMax(28), environment: glass), width: 200, height: 44)
        XCTAssertEqual(short.effectiveRadius(corner: .allCorners), 22, accuracy: 0.5, "half the height below the maximum")
        XCTAssertFalse(short.clipsToBounds)

        // `interactive` reaches the system effect.
        let interactive = ShinGlass.makeGlassView(theme: .appLight, shape: .capsule, interactive: true, environment: glass)
        XCTAssertTrue(try XCTUnwrap(interactive.effect as? UIGlassEffect).isInteractive)
        let passive = ShinGlass.makeGlassView(theme: .appLight, shape: .capsule, interactive: false, environment: glass)
        XCTAssertFalse(try XCTUnwrap(passive.effect as? UIGlassEffect).isInteractive)
        let defaulted = ShinGlass.makeGlassView(theme: .appLight, environment: glass)
        XCTAssertFalse(try XCTUnwrap(defaulted.effect as? UIGlassEffect).isInteractive)

        // Opaque fallback: legacy continuous corners, clipped, hairline, `raised` fill.
        for env in [noGlass, reduced] {
            let fallback = ShinGlass.makeGlassView(theme: .appDark, radius: 20, shape: .capsuleMax(20), interactive: true, environment: env)
            XCTAssertTrue(ShinGlass.isOpaqueFallback(fallback))
            XCTAssertTrue(fallback.clipsToBounds)
            XCTAssertEqual(fallback.layer.cornerCurve, .continuous)
            XCTAssertEqual(fallback.layer.borderWidth, 0.5)
            XCTAssertEqual(fallback.contentView.backgroundColor, ShinTheme.appDark.raised.uiColor)
            XCTAssertNil(fallback.effect)
        }
    }

    func testShinGlassShapeIsSendableAndHashable() {
        let shapes: Set<ShinGlassShape> = [.rounded(12), .rounded(12), .capsule, .capsuleMax(28)]
        XCTAssertEqual(shapes.count, 3)
        XCTAssertNotEqual(ShinGlassShape.capsuleMax(20), .capsuleMax(28))
    }
}

/// D1: role fonts are the iOS text style fonts, scaled by `UIFontMetrics` for the role's text style.
@MainActor
final class ShinTypographyUIKitTests: XCTestCase {
    override func setUp() {
        super.setUp()
        #if targetEnvironment(macCatalyst)
        DynamicTypeEmulation.installIfNeeded()
        #endif
    }

    func testD1RoleFontsMatchPreferredFonts() {
        let styles: [(ShinTextRole, UIFont.TextStyle)] = [
            (.largeTitle, .largeTitle), (.title1, .title1), (.title2, .title2), (.title3, .title3),
            (.headline, .headline), (.body, .body), (.callout, .callout), (.subheadline, .subheadline),
            (.footnote, .footnote), (.caption, .caption1), (.monoMeta, .footnote),
            (.pageTitle, .headline), (.title, .headline), (.secondary, .subheadline), (.sectionLabel, .footnote),
        ]
        XCTAssertEqual(styles.count, ShinTextRole.allCases.count)
        let categories: [UIContentSizeCategory] = [
            .large, .accessibilityMedium, .accessibilityExtraLarge, .accessibilityExtraExtraExtraLarge,
        ]
        for (role, style) in styles {
            XCTAssertEqual(role.uiTextStyle, style, "\(role)")
            for category in categories {
                let traits = UITraitCollection(preferredContentSizeCategory: category)
                let expected = UIFont.preferredFont(forTextStyle: style, compatibleWith: traits).pointSize
                let font = ShinTypography.font(for: role, category: category)
                XCTAssertEqual(font.pointSize, expected, accuracy: 0.5, "\(role) \(category.rawValue)")
            }
        }
    }

    func testD1RoleFontWeightsAndMonospace() {
        func weight(_ font: UIFont) -> CGFloat {
            let traits = font.fontDescriptor.object(forKey: .traits) as? [UIFontDescriptor.TraitKey: Any]
            return (traits?[.weight] as? CGFloat) ?? 0
        }
        let large = UIContentSizeCategory.large
        XCTAssertEqual(weight(ShinTypography.font(for: .largeTitle, category: large)), UIFont.Weight.bold.rawValue, accuracy: 0.01)
        XCTAssertEqual(weight(ShinTypography.font(for: .title3, category: large)), UIFont.Weight.semibold.rawValue, accuracy: 0.01)
        XCTAssertEqual(weight(ShinTypography.font(for: .headline, category: large)), UIFont.Weight.semibold.rawValue, accuracy: 0.01)
        XCTAssertEqual(weight(ShinTypography.font(for: .body, category: large)), UIFont.Weight.regular.rawValue, accuracy: 0.01)
        let mono = ShinTypography.font(for: .monoMeta, category: large)
        XCTAssertTrue(mono.fontDescriptor.symbolicTraits.contains(.traitMonoSpace))
        XCTAssertEqual(mono.pointSize, 13, accuracy: 0.5)
    }
}
#endif
