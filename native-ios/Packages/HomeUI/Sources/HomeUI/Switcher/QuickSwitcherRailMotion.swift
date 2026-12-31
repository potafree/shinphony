import Foundation

public enum QuickSwitcherRailMotion {
    public static func allowsPerspective(reduceMotion: Bool, reduceTransparency: Bool,
                                         accessible: Bool, constrained: Bool) -> Bool {
        !reduceMotion && !reduceTransparency && !accessible && !constrained
    }
}

#if canImport(UIKit)
import UIKit

extension QuickSwitcherRailMotion {
    /// Button-anchored 2D affine pivot transform (S1+): keeps `glassView.layer.anchorPoint == (0.5, 0.5)` invariant
    /// (#1007 safe) while scaling 0.88 -> 1.0 and translating +14 -> 0 pt around `anchorCenter` relative to `glassCenter`.
    public static func buttonPivotTransform(
        progress: CGFloat,
        glassCenter: CGPoint,
        anchorCenter: CGPoint,
        reduceMotion: Bool
    ) -> CGAffineTransform {
        guard !reduceMotion, progress < 1 else { return .identity }
        let t = max(0, min(1, progress))
        let scale = 0.88 + 0.12 * t
        let translateY = (1 - t) * 14
        let dx = anchorCenter.x - glassCenter.x
        let dy = anchorCenter.y - glassCenter.y
        return CGAffineTransform(translationX: dx, y: dy + translateY)
            .scaledBy(x: scale, y: scale)
            .translatedBy(x: -dx, y: -dy)
    }

    /// Restrained scrub focus lift (1.025x + 4 deg X-pitch, m34 = -1/900) applied strictly to an inner card surface.
    /// Sheds to `CATransform3DIdentity` whenever `enabled` is false (Reduce Motion, Reduce Transparency, LPM, thermal, AX).
    public static func focusLift(focused: Bool, enabled: Bool) -> CATransform3D {
        guard focused, enabled else { return CATransform3DIdentity }
        var transform = CATransform3DIdentity
        transform.m34 = -1 / 900
        transform = CATransform3DScale(transform, 1.025, 1.025, 1)
        transform = CATransform3DRotate(transform, 4 * .pi / 180, 1, 0, 0)
        return transform
    }
}
#endif
