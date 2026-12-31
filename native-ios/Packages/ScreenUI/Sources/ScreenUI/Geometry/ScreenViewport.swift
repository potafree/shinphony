import CoreGraphics
import Foundation

/// Host cursor shape metadata in remote framebuffer pixels.
public struct ScreenCursorShape: Sendable, Equatable {
    public let pngData: Data
    public let hotX: Int
    public let hotY: Int
    public let width: Int
    public let height: Int

    public init(pngData: Data, hotX: Int, hotY: Int, width: Int, height: Int) {
        self.pngData = pngData
        self.hotX = hotX
        self.hotY = hotY
        self.width = width
        self.height = height
    }
}

/// Remote cursor coordinates (framebuffer pixels), visibility, and optional custom cursor shape.
public struct ScreenCursorState: Sendable, Equatable {
    public var x: Int
    public var y: Int
    public var isVisible: Bool
    public var shape: ScreenCursorShape?

    public init(x: Int = 0, y: Int = 0, isVisible: Bool = false, shape: ScreenCursorShape? = nil) {
        self.x = x
        self.y = y
        self.isVisible = isVisible
        self.shape = shape
    }
}

/// Remote text caret rectangle in framebuffer pixels.
public struct ScreenCaretState: Sendable, Equatable {
    public var rect: CGRect
    public var source: Int

    public init(rect: CGRect, source: Int) {
        self.rect = rect
        self.source = source
    }
}

/// Coordinate mapper between UIKit view points and remote framebuffer pixels (aspect-fit, 1–5x zoom, pan, overscroll).
public struct ScreenViewport: Sendable, Equatable {
    public static let maxZoom: CGFloat = 5.0
    public static let rubberBand: CGFloat = 0.35
    public static let maxOverscroll: CGFloat = 56.0

    public private(set) var viewSize: CGSize
    public private(set) var frameSize: CGSize
    public private(set) var zoom: CGFloat = 1.0
    public private(set) var origin: CGPoint = .zero
    public private(set) var overscroll: CGPoint = .zero

    public init(viewSize: CGSize, frameSize: CGSize) {
        self.viewSize = viewSize
        self.frameSize = frameSize
        clampOrigin()
    }

    public var fitScale: CGFloat {
        guard frameSize.width > 0, frameSize.height > 0, viewSize.width > 0, viewSize.height > 0 else {
            return 1.0
        }
        return min(viewSize.width / frameSize.width, viewSize.height / frameSize.height)
    }

    public var scale: CGFloat {
        fitScale * zoom
    }

    public var isOverscrolled: Bool {
        overscroll != .zero
    }

    public var frameRect: CGRect {
        let s = scale
        return CGRect(
            x: origin.x + overscroll.x,
            y: origin.y + overscroll.y,
            width: frameSize.width * s,
            height: frameSize.height * s
        )
    }

    public var visibleFrameRect: CGRect {
        guard frameSize.width > 0, frameSize.height > 0, viewSize.width > 0, viewSize.height > 0 else {
            return .zero
        }
        let topLeft = toFrame(.zero)
        let bottomRight = toFrame(CGPoint(x: viewSize.width, y: viewSize.height))
        let raw = CGRect(
            x: topLeft.x,
            y: topLeft.y,
            width: max(0, bottomRight.x - topLeft.x),
            height: max(0, bottomRight.y - topLeft.y)
        )
        return raw.intersection(CGRect(origin: .zero, size: frameSize))
    }

    public mutating func resize(view: CGSize? = nil, frame: CGSize? = nil) {
        if let view { viewSize = view }
        if let frame { frameSize = frame }
        clampOrigin()
    }

    public func toFrame(_ viewPoint: CGPoint) -> CGPoint {
        let s = scale
        guard s > 0 else { return .zero }
        return CGPoint(
            x: (viewPoint.x - origin.x - overscroll.x) / s,
            y: (viewPoint.y - origin.y - overscroll.y) / s
        )
    }

    public func toView(_ framePoint: CGPoint) -> CGPoint {
        let s = scale
        return CGPoint(
            x: origin.x + overscroll.x + framePoint.x * s,
            y: origin.y + overscroll.y + framePoint.y * s
        )
    }

    public func clampedFramePixel(for viewPoint: CGPoint) -> (x: Int, y: Int)? {
        guard frameSize.width >= 1, frameSize.height >= 1 else { return nil }
        let framePoint = toFrame(viewPoint)
        let maxX = max(0, Int(frameSize.width.rounded(.down)) - 1)
        let maxY = max(0, Int(frameSize.height.rounded(.down)) - 1)
        let x = min(maxX, max(0, Int(framePoint.x.rounded())))
        let y = min(maxY, max(0, Int(framePoint.y.rounded())))
        return (x, y)
    }

    public func regionRectInView(_ region: CGRect) -> CGRect {
        let topLeft = toView(region.origin)
        let bottomRight = toView(CGPoint(x: region.maxX, y: region.maxY))
        return CGRect(
            x: topLeft.x,
            y: topLeft.y,
            width: bottomRight.x - topLeft.x,
            height: bottomRight.y - topLeft.y
        )
    }

    public func cursorFrameInView(
        cursor: ScreenCursorState,
        defaultSize: CGSize = CGSize(width: 14, height: 21),
        pointerScale: CGFloat = 1.0
    ) -> CGRect {
        let tip = toView(CGPoint(x: CGFloat(cursor.x), y: CGFloat(cursor.y)))
        if let shape = cursor.shape, shape.width > 0, shape.height > 0 {
            let s = scale
            return CGRect(
                x: tip.x - CGFloat(shape.hotX) * s,
                y: tip.y - CGFloat(shape.hotY) * s,
                width: CGFloat(shape.width) * s,
                height: CGFloat(shape.height) * s
            )
        }
        return CGRect(
            x: tip.x,
            y: tip.y,
            width: defaultSize.width * pointerScale,
            height: defaultSize.height * pointerScale
        )
    }

    public mutating func zoomTo(_ newZoom: CGFloat, anchor: CGPoint, at viewPoint: CGPoint) {
        zoom = min(Self.maxZoom, max(1.0, newZoom))
        overscroll = .zero
        let s = scale
        origin = CGPoint(x: viewPoint.x - anchor.x * s, y: viewPoint.y - anchor.y * s)
        clampOrigin()
    }

    public mutating func pinch(factor: CGFloat, focal: CGPoint) {
        zoomTo(zoom * factor, anchor: toFrame(focal), at: focal)
    }

    public mutating func toggleZoom(focal: CGPoint) {
        if zoom > 1.01 {
            zoomTo(1.0, anchor: toFrame(focal), at: focal)
        } else {
            zoomTo(2.0, anchor: toFrame(focal), at: focal)
        }
    }

    public mutating func pan(_ delta: CGPoint, elastic: Bool = false) {
        if !elastic {
            overscroll = .zero
            origin = CGPoint(x: origin.x + delta.x, y: origin.y + delta.y)
            clampOrigin()
            return
        }
        let s = scale
        let contentW = frameSize.width * s
        let contentH = frameSize.height * s
        let x = Self.elasticAxis(
            origin: origin.x,
            over: overscroll.x,
            delta: delta.x,
            content: contentW,
            view: viewSize.width
        )
        let y = Self.elasticAxis(
            origin: origin.y,
            over: overscroll.y,
            delta: delta.y,
            content: contentH,
            view: viewSize.height
        )
        origin = CGPoint(x: x.origin, y: y.origin)
        overscroll = CGPoint(x: x.over, y: y.over)
        clampOrigin()
    }

    @discardableResult
    public mutating func settle(seconds: Double) -> Bool {
        guard overscroll != .zero else { return false }
        let keep = CGFloat(exp(-seconds / 0.06))
        let next = CGPoint(x: overscroll.x * keep, y: overscroll.y * keep)
        let distance = hypot(next.x, next.y)
        overscroll = distance < 0.5 ? .zero : next
        return overscroll != .zero
    }

    public mutating func follow(_ framePoint: CGPoint, margin: CGFloat = 24) {
        let p = toView(framePoint)
        var dx: CGFloat = 0
        var dy: CGFloat = 0
        if p.x < margin { dx = margin - p.x }
        if p.x > viewSize.width - margin { dx = viewSize.width - margin - p.x }
        if p.y < margin { dy = margin - p.y }
        if p.y > viewSize.height - margin { dy = viewSize.height - margin - p.y }
        pan(CGPoint(x: dx, y: dy))
    }

    private mutating func clampOrigin() {
        let s = scale
        let contentW = frameSize.width * s
        let contentH = frameSize.height * s
        origin = CGPoint(
            x: Self.clampAxis(origin.x, content: contentW, view: viewSize.width),
            y: Self.clampAxis(origin.y, content: contentH, view: viewSize.height)
        )
    }

    private static func clampAxis(_ current: CGFloat, content: CGFloat, view: CGFloat) -> CGFloat {
        if content <= view {
            return (view - content) / 2.0
        }
        return min(0, max(view - content, current))
    }

    private static func elasticAxis(
        origin: CGFloat,
        over: CGFloat,
        delta: CGFloat,
        content: CGFloat,
        view: CGFloat
    ) -> (origin: CGFloat, over: CGFloat) {
        guard content > view else { return (origin, 0) }
        var remainingDelta = delta
        var currentOver = over
        if currentOver != 0 && ((remainingDelta > 0) != (currentOver > 0)) {
            let next = currentOver + remainingDelta * rubberBand
            if next == 0 || ((next > 0) == (currentOver > 0)) {
                return (origin, next)
            }
            remainingDelta = next / rubberBand
            currentOver = 0
        }
        let low = view - content
        let moved = origin + remainingDelta
        let clamped = min(0, max(low, moved))
        let pulled = min(maxOverscroll, max(-maxOverscroll, currentOver + (moved - clamped) * rubberBand))
        return (clamped, pulled)
    }
}

/// Hysteresis and alignment policy for zoomed native-resolution region requests.
public enum ScreenRegionPolicy {
    public static let regionZoomThreshold: CGFloat = 1.5

    public static func wantedRegion(
        zoom: CGFloat,
        visible: CGRect,
        frame: CGSize,
        current: CGRect? = nil
    ) -> CGRect? {
        guard zoom > regionZoomThreshold,
              frame.width > 0, frame.height > 0,
              visible.width > 0, visible.height > 0 else {
            return nil
        }
        if let current,
           current.minX <= visible.minX,
           current.minY <= visible.minY,
           current.maxX >= visible.maxX,
           current.maxY >= visible.maxY,
           visible.width * visible.height >= 0.4 * current.width * current.height {
            return current
        }

        let marginX = visible.width * 0.25
        let marginY = visible.height * 0.25
        func roundDownEven(_ v: CGFloat) -> CGFloat { floor(v / 2.0) * 2.0 }
        func roundUpEven(_ v: CGFloat) -> CGFloat { ceil(v / 2.0) * 2.0 }

        let left = max(0, roundDownEven(visible.minX - marginX))
        let top = max(0, roundDownEven(visible.minY - marginY))
        let right = min(frame.width, roundUpEven(visible.maxX + marginX))
        let bottom = min(frame.height, roundUpEven(visible.maxY + marginY))
        guard right > left, bottom > top else { return nil }
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }
}

/// HUD pill placement helper keeping floating overlays clear of the remote menu bar.
public enum ScreenHUDPlacement {
    public static let macMenuBarShare: CGFloat = 0.04

    /// The horizontal span floating overlays (HUD pill, banners, toolbar, key strip) may use: the whole view, or the
    /// widest strip beside a vertical fold (Duo hinge). Horizontal folds never narrow it. Folds are view-local.
    public static func slot(viewWidth: CGFloat, folds: [CGRect]) -> Range<CGFloat> {
        let blocked = folds
            .filter { $0.height > $0.width && $0.maxX > 0 && $0.minX < viewWidth }
            .sorted { $0.minX < $1.minX }
        var best: Range<CGFloat> = 0..<viewWidth
        guard !blocked.isEmpty else { return best }
        var cursor: CGFloat = 0
        var widest: CGFloat = -1
        func consider(_ lower: CGFloat, _ upper: CGFloat) {
            guard upper > lower, upper - lower > widest else { return }
            widest = upper - lower
            best = lower..<upper
        }
        for fold in blocked {
            consider(cursor, max(cursor, fold.minX))
            cursor = max(cursor, fold.maxX)
        }
        consider(cursor, viewWidth)
        return best
    }

    public static func position(
        viewSize: CGSize,
        pictureRect: CGRect,
        pillSize: CGSize,
        gap: CGFloat = 8
    ) -> (origin: CGPoint, overPicture: Bool) {
        let viewBounds = CGRect(origin: .zero, size: viewSize)
        let visible = pictureRect.intersection(viewBounds)
        let effectiveVisible = visible.isNull ? viewBounds : visible
        func clampX(_ x: CGFloat) -> CGFloat {
            let maxX = max(gap, viewSize.width - pillSize.width - gap)
            return min(maxX, max(gap, x))
        }
        if viewSize.width > viewSize.height {
            if effectiveVisible.minX >= pillSize.width + 2 * gap {
                return (CGPoint(x: gap, y: gap), false)
            }
        } else if effectiveVisible.minY >= pillSize.height + 2 * gap {
            return (
                CGPoint(
                    x: clampX(effectiveVisible.midX - pillSize.width / 2.0),
                    y: effectiveVisible.minY - gap - pillSize.height
                ),
                false
            )
        }
        let menuBarBottom = pictureRect.minY + pictureRect.height * macMenuBarShare
        return (
            CGPoint(
                x: clampX(effectiveVisible.maxX - gap - pillSize.width),
                y: max(effectiveVisible.minY, menuBarBottom) + gap
            ),
            true
        )
    }
}
