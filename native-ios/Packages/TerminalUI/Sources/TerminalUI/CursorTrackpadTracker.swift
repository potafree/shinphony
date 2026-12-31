import CoreGraphics

/// The arrow-key steps a spacebar-trackpad gesture asks for. `h > 0` is
/// right; `v > 0` is up (the previous line).
public struct CursorSteps: Equatable {
    public var h: Int
    public var v: Int
    public init(h: Int, v: Int) { self.h = h; self.v = v }
    public static let zero = CursorSteps(h: 0, v: 0)
}

/// Turns the 2D drag of the iOS spacebar trackpad into per-axis arrow
/// steps (P2-1). A port of SwiftTerm's `FloatingCursorTracker`:
///
/// - per-axis fractional remainders, reset when the direction reverses;
/// - a cross-axis move below half a step is wobble and is ignored once the
///   other axis dominates by 2× (a horizontal scrub never scrolls history);
/// - in the primary screen vertical movement starts only after the net
///   vertical travel reaches 2× the largest net horizontal travel seen in
///   the gesture, and then stays enabled for the rest of it (the alternate
///   screen moves freely);
/// - at most `maxStepsPerUpdate` steps per axis per update;
/// - non-finite points are ignored.
public struct CursorTrackpadTracker {
    /// At most this many steps per axis per `update` call.
    public static let maxStepsPerUpdate = 8
    /// Vertical starts at this multiple of the gesture's largest net dx.
    public static let verticalDominanceRatio = 2.0
    /// Cross-axis travel below this fraction of a step is wobble.
    private static let wobbleFraction = 0.5

    private var origin: CGPoint?
    private var last: CGPoint?
    private var remainderX = 0.0
    private var remainderY = 0.0
    private var directionX = 0
    private var directionY = 0
    private var maxNetDx = 0.0
    private var verticalUnlocked = false

    public init() {}

    /// Starts a gesture at `point` (UIKit's begin value).
    public mutating func begin(_ point: CGPoint) {
        guard point.x.isFinite, point.y.isFinite else {
            origin = nil
            last = nil
            remainderX = 0
            remainderY = 0
            directionX = 0
            directionY = 0
            maxNetDx = 0
            verticalUnlocked = false
            return
        }
        origin = point
        last = point
        remainderX = 0
        remainderY = 0
        directionX = 0
        directionY = 0
        maxNetDx = 0
        verticalUnlocked = false
    }

    /// The steps since the last `update`. `hStep`/`vStep` are one cell/row of
    /// travel in points.
    public mutating func update(_ point: CGPoint, hStep: Double, vStep: Double,
                                requireVerticalDominance: Bool) -> CursorSteps {
        guard point.x.isFinite, point.y.isFinite, let origin, let previous = last,
              hStep > 0, vStep > 0 else { return .zero }
        let netDx = point.x - origin.x
        let netDy = point.y - origin.y
        maxNetDx = max(maxNetDx, abs(netDx))
        // A full row of vertical travel is required before dominance can
        // unlock: a 1-2 pt wobble at maxNetDx == 0 must not defeat the 2×
        // horizontal-scrub guard for the rest of the gesture.
        if !verticalUnlocked, abs(netDy) >= vStep,
           abs(netDy) >= Self.verticalDominanceRatio * maxNetDx {
            verticalUnlocked = true
        }
        last = point

        var dx = point.x - previous.x
        // Screen y grows down; a positive step means "up".
        var dy = -(point.y - previous.y)

        // Cross-axis wobble suppression while the primary axis is 2× larger.
        if abs(netDx) >= Self.verticalDominanceRatio * abs(netDy), abs(dy) < Self.wobbleFraction * vStep {
            dy = 0
        }
        if abs(netDy) >= Self.verticalDominanceRatio * abs(netDx), abs(dx) < Self.wobbleFraction * hStep {
            dx = 0
        }

        let verticalEnabled = !requireVerticalDominance || verticalUnlocked
        if !verticalEnabled { dy = 0 }

        if dx != 0 {
            let sign = dx > 0 ? 1 : -1
            if directionX != 0, sign != directionX { remainderX = 0 }
            directionX = sign
        }
        if dy != 0 {
            let sign = dy > 0 ? 1 : -1
            if directionY != 0, sign != directionY { remainderY = 0 }
            directionY = sign
        }
        remainderX += dx
        remainderY += dy

        var h = steps(remainderX, hStep)
        var v = verticalEnabled ? steps(remainderY, vStep) : 0

        // Drop the backlog beyond the cap rather than repaying it next update.
        if abs(h) > Self.maxStepsPerUpdate {
            h = h > 0 ? Self.maxStepsPerUpdate : -Self.maxStepsPerUpdate
            remainderX = 0
        } else {
            remainderX -= Double(h) * hStep
        }
        if abs(v) > Self.maxStepsPerUpdate {
            v = v > 0 ? Self.maxStepsPerUpdate : -Self.maxStepsPerUpdate
            remainderY = 0
        } else {
            remainderY -= Double(v) * vStep
        }
        // Steps on one axis clear the other axis's fractional remainder.
        if h != 0 { remainderY = 0 }
        if v != 0 { remainderX = 0 }
        return CursorSteps(h: h, v: v)
    }

    /// Truncate toward zero, with a small tolerance so accumulated float
    /// error does not cost a step. Only guards `Int` overflow; the caller
    /// caps and drops the backlog.
    private func steps(_ remainder: Double, _ step: Double) -> Int {
        let value = (remainder + (remainder >= 0 ? 1e-9 : -1e-9)) / step
        guard value.isFinite else { return 0 }
        let magnitude = min(abs(value), 1e15)
        return Int(value < 0 ? -magnitude : magnitude)
    }
}
