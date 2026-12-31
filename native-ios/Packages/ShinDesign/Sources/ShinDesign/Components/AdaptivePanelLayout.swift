import CoreGraphics
import Foundation

/// The four safe-area insets a panel layout avoids, in points.
public struct ShinEdgeInsets: Sendable, Hashable {
    public var top: Double
    public var left: Double
    public var bottom: Double
    public var right: Double

    public init(top: Double, left: Double, bottom: Double, right: Double) {
        self.top = top
        self.left = left
        self.bottom = bottom
        self.right = right
    }
}

/// Pure geometry of the wide-screen floating panel (`lib/src/ui/adaptive_panel.dart`).
public enum ShinAdaptivePanelLayout {
    public static func frame(
        container: CGRect,
        safeArea: ShinEdgeInsets,
        keyboardHeight: Double,
        anchor: CGRect?,
        avoid: CGRect?,
        maxWidth: Double = 440
    ) -> CGRect {
        let keyboard: CGFloat = keyboardHeight.isFinite && container.height.isFinite
            ? min(max(CGFloat(keyboardHeight), 0), container.height)
            : 0
        let left0 = container.minX + CGFloat(safeArea.left) + 16
        let top0 = container.minY + CGFloat(safeArea.top) + 16
        let areaLeft = left0
        let areaTop = top0
        let areaRight = max(left0, container.maxX - CGFloat(safeArea.right) - 16)
        let areaBottom = max(top0, container.maxY - max(CGFloat(safeArea.bottom), keyboard) - 16)
        let areaWidth = max(0, areaRight - areaLeft)
        let areaHeight = max(0, areaBottom - areaTop)
        let width = min(CGFloat(maxWidth), areaWidth)
        let maxHeight = min(680, areaHeight * 0.85)
        guard let anchor else {
            let height = maxHeight
            return CGRect(
                x: areaLeft + (areaWidth - width) / 2,
                y: areaTop + (areaHeight - height) / 2,
                width: width,
                height: height
            )
        }
        let zoneMinY = min(anchor.minY, avoid?.minY ?? anchor.minY)
        let zoneMaxY = max(anchor.maxY, avoid?.maxY ?? anchor.maxY)
        let below = areaBottom - zoneMaxY >= maxHeight * 0.6
            || areaBottom - zoneMaxY >= zoneMinY - areaTop
        let left = min(max(anchor.maxX - width, areaLeft), max(areaLeft, areaRight - width))
        let height = maxHeight
        if below {
            return CGRect(x: left, y: zoneMaxY + 8, width: width, height: height)
        }
        return CGRect(x: left, y: zoneMinY - 8 - height, width: width, height: height)
    }
}
