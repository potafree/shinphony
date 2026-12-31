#if canImport(UIKit)
import UIKit

/// Frame and canvas (DESIGN.md Frame & Canvas Rule): the canvas fills the
/// frame and its top two corners are rounded on a separate 12pt lip strip;
/// the content below the lip is never clipped.
public final class ShinFrameCanvasView: UIView {
    public let componentTheme: ShinTheme
    public let canvasView = UIView()
    public let lipView = UIView()

    public init(theme: ShinTheme) {
        componentTheme = theme
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        backgroundColor = theme.frame.uiColor

        canvasView.translatesAutoresizingMaskIntoConstraints = false
        canvasView.backgroundColor = theme.canvas.uiColor
        canvasView.layer.cornerRadius = ShinRadius.canvas
        canvasView.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        addSubview(canvasView)

        lipView.translatesAutoresizingMaskIntoConstraints = false
        lipView.backgroundColor = theme.canvas.uiColor
        lipView.layer.cornerRadius = ShinRadius.canvas
        lipView.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        canvasView.addSubview(lipView)

        NSLayoutConstraint.activate([
            canvasView.leadingAnchor.constraint(equalTo: leadingAnchor),
            canvasView.trailingAnchor.constraint(equalTo: trailingAnchor),
            canvasView.topAnchor.constraint(equalTo: topAnchor),
            canvasView.bottomAnchor.constraint(equalTo: bottomAnchor),
            lipView.leadingAnchor.constraint(equalTo: canvasView.leadingAnchor),
            lipView.trailingAnchor.constraint(equalTo: canvasView.trailingAnchor),
            lipView.topAnchor.constraint(equalTo: canvasView.topAnchor),
            lipView.heightAnchor.constraint(equalToConstant: ShinRadius.canvas),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Adds a content view inside the canvas, below the lip.
    public func addCanvasSubview(_ view: UIView) {
        canvasView.addSubview(view)
    }
}

/// The floating capsule surface (D2 function layer, R3a): one glass capsule shared by Needs You, voice and upload.
/// iOS 26+: `UIGlassEffect` via `ShinGlass`; iOS 17–25 or Reduce Transparency: the opaque raised fill with a 0.5pt
/// hairline (border under Increase Contrast) and a soft shadow. Pill corners (half the height, at most the sheet
/// radius for taller capsules), continuous; at least 44pt tall. Content goes on top of `glassView` (add it to this
/// view, inset by `contentInsets`).
@MainActor
public final class ShinCapsuleSurface: UIView {
    public static let minimumHeight: CGFloat = 44
    public static let contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14)
    public static let maxWidth: CGFloat = 360
    /// The gap between a capsule and the bar it floats above (key bar).
    public static let barSpacing: CGFloat = 8

    public let componentTheme: ShinTheme
    public let glassView: UIVisualEffectView
    public let isOpaqueFallback: Bool

    public init(theme: ShinTheme, environment: ShinGlassEnvironment? = nil) {
        componentTheme = theme
        glassView = ShinGlass.makeGlassView(
            theme: theme, radius: ShinRadius.controlContinuous, shape: .capsuleMax(ShinRadius.sheet), environment: environment)
        isOpaqueFallback = ShinGlass.isOpaqueFallback(glassView)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        backgroundColor = .clear
        glassView.translatesAutoresizingMaskIntoConstraints = true
        glassView.isUserInteractionEnabled = false
        insertSubview(glassView, at: 0)
        heightAnchor.constraint(greaterThanOrEqualToConstant: Self.minimumHeight).isActive = true
        if isOpaqueFallback {
            layer.shadowColor = ShinColor.black.withAlpha(0.2).uiColor.cgColor
            layer.shadowOpacity = theme.isDark ? 0 : 0.6
            layer.shadowRadius = 16
            layer.shadowOffset = CGSize(width: 0, height: 6)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Show/hide fades only when Reduce Motion is off.
    public static func animatesTransitions(reduceMotion: Bool = UIAccessibility.isReduceMotionEnabled) -> Bool {
        !reduceMotion
    }

    override public func layoutSubviews() {
        super.layoutSubviews()
        glassView.frame = bounds
        // Glass: `cornerConfiguration` (capsuleMax) tracks the bounds; only the opaque fallback needs layer geometry.
        if isOpaqueFallback {
            let radius = min(CGFloat(ShinRadius.sheet), bounds.height / 2)
            glassView.layer.cornerRadius = radius
            glassView.layer.cornerCurve = .continuous
            layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: radius).cgPath
        }
    }
}
#endif
