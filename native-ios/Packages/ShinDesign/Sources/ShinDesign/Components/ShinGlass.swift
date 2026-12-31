#if canImport(UIKit)
import UIKit

/// What the function layer may draw (DESIGN.md "Native iOS 2026" D2): system Liquid Glass needs iOS 26+ and is
/// replaced by an opaque semantic surface when Reduce Transparency is on; Increase Contrast darkens the edge.
public struct ShinGlassEnvironment: Sendable, Hashable {
    public var glassAvailable: Bool
    public var reduceTransparency: Bool
    public var increaseContrast: Bool

    public init(glassAvailable: Bool, reduceTransparency: Bool, increaseContrast: Bool) {
        self.glassAvailable = glassAvailable
        self.reduceTransparency = reduceTransparency
        self.increaseContrast = increaseContrast
    }

    /// The running OS and the current accessibility settings.
    @MainActor
    public static var current: ShinGlassEnvironment {
        let available: Bool
        if #available(iOS 26, *) { available = true } else { available = false }
        return ShinGlassEnvironment(
            glassAvailable: available,
            reduceTransparency: UIAccessibility.isReduceTransparencyEnabled,
            increaseContrast: UIAccessibility.isDarkerSystemColorsEnabled)
    }

    /// True when system glass is drawn; false means the opaque fallback.
    public var usesGlass: Bool { glassAvailable && !reduceTransparency }
}

/// The glass material style (`UIGlassEffect.Style`).
public enum ShinGlassStyle: Sendable {
    case regular
    case clear
}

/// The outline of a glass surface. On iOS 26+ it feeds `UIView.cornerConfiguration`, which is what Liquid Glass
/// draws its waterdrop refraction, rim and halo from (the default is a 0pt sharp square); the legacy layer radius is
/// only used by the opaque fallback.
public enum ShinGlassShape: Sendable, Hashable {
    /// A fixed continuous corner radius (cards, bars).
    case rounded(Double)
    /// Half the height, whatever the height becomes (pills, segmented tool switches).
    case capsule
    /// Half the height, clamped to a maximum (a capsule that becomes a card when it grows tall).
    case capsuleMax(Double)

    /// The legacy layer radius for a surface of `height` (the opaque fallback).
    public func radius(forHeight height: Double) -> Double {
        switch self {
        case .rounded(let radius): return radius
        case .capsule: return height / 2
        case .capsuleMax(let maximum): return min(maximum, height / 2)
        }
    }
}

/// D2 function-layer primitives: glass surfaces with the opaque fallback, and continuous corners.
@MainActor
public enum ShinGlass {
    private static let fallbackIdentifier = "shin.glass.opaqueFallback"

    /// A function-layer surface. iOS 26+: a `UIVisualEffectView` with `UIGlassEffect` (optionally tinted, e.g. the
    /// accent for a primary action). Otherwise, or with Reduce Transparency: the same view type with no effect and an
    /// opaque app-surface `contentView` plus a 0.5pt hairline (`border` under Increase Contrast).
    /// Add content to `contentView` in both cases. `shape` defaults to `.rounded(radius)` (control 12).
    ///
    /// Glass: the outline is `cornerConfiguration` (tracks the bounds, no layout code) and the view never clips, so
    /// the system rim and halo are not cut off. `interactive` lets the glass react to touch (controls, not bars).
    /// Fallback: continuous layer corners of `radius` (callers refine capsules in layout through `updateShape`),
    /// clipped.
    public static func makeGlassView(
        style: ShinGlassStyle = .regular,
        tint: UIColor? = nil,
        theme: ShinTheme,
        radius: Double = ShinRadius.controlContinuous,
        shape: ShinGlassShape? = nil,
        interactive: Bool = false,
        environment: ShinGlassEnvironment? = nil
    ) -> UIVisualEffectView {
        let env = environment ?? .current
        let view = UIVisualEffectView(effect: nil)
        view.translatesAutoresizingMaskIntoConstraints = false
        if env.usesGlass, #available(iOS 26, *) {
            let effect = UIGlassEffect(style: style == .clear ? .clear : .regular)
            effect.tintColor = tint
            effect.isInteractive = interactive
            view.effect = effect
            applyGlassShape(shape ?? .rounded(radius), to: view)
            return view
        }
        applyContinuousCorners(to: view, radius: radius)
        view.accessibilityHint = nil
        view.contentView.backgroundColor = theme.raised.uiColor
        view.layer.borderWidth = 0.5
        view.layer.borderColor = (env.increaseContrast ? theme.border : theme.hairline).uiColor.cgColor
        view.contentView.layer.setValue(true, forKey: fallbackIdentifier)
        return view
    }

    /// Re-shape a surface from `makeGlassView` (for example a capsule that becomes a card). Glass: sets the native
    /// corner configuration and keeps the view unclipped. Fallback: sets the layer radius for the current bounds.
    public static func updateShape(_ shape: ShinGlassShape, of view: UIVisualEffectView) {
        if !isOpaqueFallback(view), #available(iOS 26, *), view.effect is UIGlassEffect {
            applyGlassShape(shape, to: view)
        } else if isOpaqueFallback(view) {
            applyContinuousCorners(to: view, radius: shape.radius(forHeight: Double(view.bounds.height)))
        }
    }

    @available(iOS 26, *)
    private static func applyGlassShape(_ shape: ShinGlassShape, to view: UIVisualEffectView) {
        switch shape {
        case .rounded(let radius): view.cornerConfiguration = .corners(radius: .fixed(CGFloat(radius)))
        case .capsule: view.cornerConfiguration = .capsule()
        case .capsuleMax(let maximum): view.cornerConfiguration = .capsule(maximumRadius: CGFloat(maximum))
        }
        view.clipsToBounds = false
    }

    /// The corner radius actually drawn: the native effective radius on glass, the layer radius on the fallback.
    public static func effectiveCornerRadius(of view: UIVisualEffectView) -> CGFloat {
        if !isOpaqueFallback(view), #available(iOS 26, *) {
            return view.effectiveRadius(corner: .allCorners)
        }
        return view.layer.cornerRadius
    }

    /// True when `view` was built as the opaque fallback.
    public static func isOpaqueFallback(_ view: UIVisualEffectView) -> Bool {
        (view.contentView.layer.value(forKey: fallbackIdentifier) as? Bool) ?? false
    }

    /// Continuous (squircle) corners: 16 for cards and groups, 12 for controls (D2).
    public static func applyContinuousCorners(to view: UIView, radius: Double) {
        view.layer.cornerCurve = .continuous
        view.layer.cornerRadius = radius
        view.clipsToBounds = true
    }
}
#endif
