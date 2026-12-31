import Foundation

/// The cursor-anchored window of a taller grid shown inside a shorter view
/// (TF-239 §1.4.3). A pure value type: `TerminalController` builds it from the
/// terminal and the number of whole rows the view can show, and maps the
/// invisible scroll view's offset through it.
///
/// Identity (P4): when `gridRows <= visibleRows`, `windowTop == 0`, so the
/// pre-occlusion behaviour is unchanged.
public struct ViewportWindow: Equatable {
    /// The PTY grid height (`terminal.rows`).
    public var gridRows: Int
    /// The whole rows that fit the uncovered view.
    public var visibleRows: Int
    /// Rows above the viewport (the invisible scroll view's history).
    public var scrollbackRows: Int
    /// The cursor's active-screen row, `0 ..< gridRows`.
    public var cursorRow: Int
    /// `max(cursorRow, lastNonBlankActiveRow)`: the bottom of the content the
    /// window must keep visible.
    public var contentBottomRow: Int

    public init(gridRows: Int, visibleRows: Int, scrollbackRows: Int, cursorRow: Int, contentBottomRow: Int) {
        self.gridRows = max(gridRows, 1)
        self.visibleRows = max(visibleRows, 1)
        self.scrollbackRows = max(scrollbackRows, 0)
        self.cursorRow = cursorRow
        self.contentBottomRow = max(contentBottomRow, cursorRow)
    }

    /// The first active-screen row shown at the top of the view. Bottom-aligns
    /// the content, keeps the cursor visible, and is `0` when unoccluded.
    public var windowTop: Int {
        guard gridRows > visibleRows else { return 0 }
        let span = gridRows - visibleRows
        let desired = Self.clamp(contentBottomRow + 1 - visibleRows, 0, span)
        let lo = max(0, cursorRow - visibleRows + 1)
        let hi = min(cursorRow, span)
        return Self.clamp(desired, lo, hi)
    }

    /// The whole active-screen rows in the window (never more than the grid).
    public var shownRows: Int { min(visibleRows, gridRows) }

    /// The absolute display row shown at the top when following the bottom
    /// (`scrollbackRows + windowTop`).
    public var maxTopRow: Int { scrollbackRows + windowTop }

    /// Splits an absolute display row into the ghostty scrollback offset and
    /// the whole-row shift of the window. Rows above `scrollbackRows` scroll
    /// ghostty; rows inside `[scrollbackRows, maxTopRow]` move the window only,
    /// so the remote never learns about the occlusion.
    public func map(displayTop a: Int) -> (ghosttyOffset: Int, shiftRows: Int) {
        let g = min(max(a, 0), scrollbackRows)
        let shift = max(0, min(a - g, windowTop))
        return (g, shift)
    }

    private static func clamp(_ value: Int, _ lower: Int, _ upper: Int) -> Int {
        min(max(value, lower), max(upper, lower))
    }
}
