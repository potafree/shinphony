import Foundation

/// What the view does after new output or when a gesture ends.
public enum FollowAction: Equatable {
    case none
    /// Set the scroll offset to the (new) laid-out end now.
    case snapToBottom
    /// A finger or a spring is moving the view; snap when it settles.
    case afterSettling
}

/// "Follow output" (stick to the bottom), M102.
///
/// The scroll view's physics move the offset; this only decides whether new
/// output should keep the bottom in view. Rules:
/// - Only user scrolling (finger, fling, spring back) changes following;
///   offsets the view sets itself (layout, resize) do not.
/// - "At the bottom" is measured against the range that was laid out, with a
///   tolerance of one device pixel (bouncing physics rests within it).
/// - A fling or spring back started by a finger whose target is the end keeps
///   following until it settles, even if output arrives meanwhile and the
///   end moves.
public final class FollowTracker {
    public let tolerance: Double
    private var followIntent = true
    public var isFollowing: Bool { followIntent && !selectionPaused }
    var selectionPaused = false
    public private(set) var laidOutMaxOffset: Double = 0

    private var dragging = false
    private var decelerating = false
    private var settlingToBottom = false
    private var pendingOutput = false

    public init(tolerance: Double) {
        self.tolerance = max(0, tolerance)
    }

    /// A finger or its fling moves the view (from the drag's start until
    /// the deceleration ends). Output and link scans wait for it (NR-HITCH).
    public var isUserScrolling: Bool { dragging || decelerating }

    private func atBottom(_ offset: Double) -> Bool {
        offset >= laidOutMaxOffset - tolerance
    }

    /// The scroll view laid out a new content size.
    public func didLayout(maxOffset: Double) {
        laidOutMaxOffset = max(0, maxOffset)
    }

    public func userBeganDragging() {
        dragging = true
        decelerating = false
        settlingToBottom = false
    }

    /// Any offset change. Ignored unless a finger or its fling moves the view.
    public func didScroll(offset: Double) {
        if dragging {
            followIntent = atBottom(offset)
        } else if decelerating && !settlingToBottom {
            followIntent = atBottom(offset)
        }
    }

    /// `targetOffset` is where the deceleration will rest (UIKit's
    /// `targetContentOffset`), clamped to the range by the scroll view.
    @discardableResult
    public func userEndedDragging(offset: Double, willDecelerate: Bool, targetOffset: Double) -> FollowAction {
        dragging = false
        if willDecelerate {
            decelerating = true
            settlingToBottom = atBottom(targetOffset)
            followIntent = settlingToBottom
            return .none
        }
        // No newer offset than the last scroll tick: keep what that tick
        // decided. Re-measuring here would compare a finger resting at the
        // old end with an end that output (and layout) moved meanwhile.
        return settle()
    }

    @discardableResult
    public func didEndDecelerating(offset: Double) -> FollowAction {
        decelerating = false
        if settlingToBottom {
            settlingToBottom = false
            followIntent = true
        } else {
            followIntent = atBottom(offset)
        }
        return settle()
    }

    private func settle() -> FollowAction {
        defer { pendingOutput = false }
        return isFollowing && pendingOutput ? .snapToBottom : .none
    }

    /// New output was written. Returns what to do with the offset once the
    /// new content size is laid out.
    public func outputArrived() -> FollowAction {
        guard isFollowing else { return .none }
        if dragging || decelerating {
            pendingOutput = true
            return .afterSettling
        }
        return .snapToBottom
    }

    /// Status-bar tap or "scroll to top".
    public func didScrollToTop() {
        followIntent = false
        settlingToBottom = false
        pendingOutput = false
    }

    /// "Scroll to bottom" (button, typing, accessibility).
    public func didRequestBottom() {
        followIntent = true
        settlingToBottom = false
    }
}

/// Converts between the invisible scroll view's offset and the terminal's
/// viewport: content height = total rows x row height; the top visible row
/// and the pixel offset inside it come from the offset.
public struct ScrollGeometry: Equatable {
    public var rowHeight: Double
    public var totalRows: Int
    public var visibleRows: Int
    public var viewportHeight: Double
    /// Device pixels per point; 0 when unknown. With a scale, offsets are
    /// split into rows on whole device pixels (FU-JITTER).
    public var pixelScale: Double

    public init(rowHeight: Double, totalRows: Int, visibleRows: Int, viewportHeight: Double, pixelScale: Double = 0) {
        self.rowHeight = max(rowHeight, 0.0001)
        self.totalRows = max(totalRows, 0)
        self.visibleRows = max(visibleRows, 1)
        self.viewportHeight = max(viewportHeight, 0)
        self.pixelScale = max(pixelScale, 0)
    }

    public var contentHeight: Double { max(Double(totalRows) * rowHeight, 0) }

    /// The offset at which the last row sits at the bottom of the grid.
    public var maxOffset: Double { Double(max(totalRows - visibleRows, 0)) * rowHeight }

    public var maxTopRow: Int { max(totalRows - visibleRows, 0) }

    /// The top visible row (in scrollback row space) and how far into it the
    /// offset is, in points. Rubber-band offsets clamp to the range.
    ///
    /// The row height is a fraction of a point (50 px / 3 = 16.67 pt), so
    /// `offset / rowHeight` at an exact row boundary can land just below the
    /// whole number. Flooring that showed the row above, shifted up by a
    /// full row, on some output chunks while following: the text jumped a
    /// row and back (FU-JITTER, #466). The split is done on whole device
    /// pixels when the scale is known, else with a tolerance at boundaries.
    public func topRow(forOffset offset: Double) -> (row: Int, pixelOffset: Double) {
        let clamped = min(max(offset, 0), maxOffset)
        let rowPixels = (rowHeight * pixelScale).rounded()
        if pixelScale > 0, rowPixels >= 1, abs(rowPixels - rowHeight * pixelScale) < 1e-6 {
            let pixels = (clamped * pixelScale).rounded()
            let row = min(Int((pixels / rowPixels).rounded(.down)), maxTopRow)
            return (row, min(max(clamped - Double(row) * rowHeight, 0), rowHeight))
        }
        let rows = clamped / rowHeight
        let nearest = rows.rounded()
        let whole = abs(rows - nearest) < 1e-9 ? nearest : rows.rounded(.down)
        let row = min(Int(whole), maxTopRow)
        return (row, max(clamped - Double(row) * rowHeight, 0))
    }

    public func offset(forTopRow row: Int) -> Double {
        Double(min(max(row, 0), maxTopRow)) * rowHeight
    }
}
