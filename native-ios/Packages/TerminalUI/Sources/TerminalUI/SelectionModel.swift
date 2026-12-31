import CoreGraphics
import TerminalCore

/// The visible grid in points.
public struct GridGeometry: Equatable {
    public var cellWidth: Double
    public var cellHeight: Double
    public var cols: Int
    public var rows: Int

    public init(cellWidth: Double, cellHeight: Double, cols: Int, rows: Int) {
        self.cellWidth = max(cellWidth, 0.0001)
        self.cellHeight = max(cellHeight, 0.0001)
        self.cols = max(cols, 1)
        self.rows = max(rows, 1)
    }
}

public enum SelectionHandle: Equatable {
    case start, end
}

/// Selection in grid space for the self-drawn handles path (research §1.2
/// fallback; the terminal keeps the authoritative range via
/// `Terminal.setSelection`). Coordinates are points in the grid view; rows
/// are screen rows counted from the oldest scrollback row, so a selection
/// survives scrolling.
public final class SelectionModel {
    /// Minimum touch target (DESIGN.md, HIG).
    public static let handleHitSize: Double = 44

    public var geometry: GridGeometry {
        didSet { clampRange() }
    }

    /// Screen row shown at the top of the grid.
    public var viewportTopRow: Int

    /// Always ordered (start before end).
    public var range: SelectionRange? {
        didSet {
            if let range, Self.less(range.end, range.start) {
                self.range = SelectionRange(start: range.end, end: range.start, rectangle: range.rectangle)
            }
        }
    }

    public init(geometry: GridGeometry, viewportTopRow: Int = 0) {
        self.geometry = geometry
        self.viewportTopRow = viewportTopRow
    }

    static func less(_ a: CellPos, _ b: CellPos) -> Bool {
        a.row < b.row || (a.row == b.row && a.col < b.col)
    }

    private var lastCol: Int { geometry.cols - 1 }

    private func row(atY y: Double) -> Int {
        let local = min(max(Int((y / geometry.cellHeight).rounded(.down)), 0), geometry.rows - 1)
        return viewportTopRow + local
    }

    /// The cell under a point, clamped into the grid.
    public func cell(at point: CGPoint) -> CellPos {
        let col = min(max(Int((Double(point.x) / geometry.cellWidth).rounded(.down)), 0), lastCol)
        return CellPos(col: col, row: row(atY: Double(point.y)))
    }

    /// Long press: select the word under the point. Returns false (and
    /// clears) on blank cells.
    @discardableResult
    public func selectWord(at point: CGPoint, word: (CellPos) -> SelectionRange?) -> Bool {
        range = word(cell(at: point))
        return range != nil
    }

    /// Moves one end to the cell boundary nearest the finger. Ends that
    /// cross swap; the return value is the handle the finger holds now.
    @discardableResult
    public func drag(_ handle: SelectionHandle, to point: CGPoint) -> SelectionHandle {
        guard let current = range else { return handle }
        let boundary = Int((Double(point.x) / geometry.cellWidth).rounded(.toNearestOrAwayFromZero))
        let row = row(atY: Double(point.y))
        switch handle {
        case .start:
            let moved = CellPos(col: min(max(boundary, 0), lastCol), row: row)
            if Self.less(current.end, moved) {
                range = SelectionRange(start: current.end, end: moved, rectangle: current.rectangle)
                return .end
            }
            range = SelectionRange(start: moved, end: current.end, rectangle: current.rectangle)
            return .start
        case .end:
            let moved = CellPos(col: min(max(boundary - 1, 0), lastCol), row: row)
            if Self.less(moved, current.start) {
                range = SelectionRange(start: moved, end: current.start, rectangle: current.rectangle)
                return .start
            }
            range = SelectionRange(start: current.start, end: moved, rectangle: current.rectangle)
            return .end
        }
    }

    /// One rect per visible selected row, in grid points.
    public func highlightRects() -> [CGRect] {
        guard let range else { return [] }
        var rects: [CGRect] = []
        let first = max(range.start.row, viewportTopRow)
        let last = min(range.end.row, viewportTopRow + geometry.rows - 1)
        guard first <= last else { return [] }
        for row in first ... last {
            let startCol = min(row == range.start.row ? range.start.col : 0, lastCol)
            let endCol = min(row == range.end.row ? range.end.col : lastCol, lastCol)
            guard endCol >= startCol else { continue }
            rects.append(CGRect(x: Double(startCol) * geometry.cellWidth,
                                y: Double(row - viewportTopRow) * geometry.cellHeight,
                                width: Double(endCol - startCol + 1) * geometry.cellWidth,
                                height: geometry.cellHeight))
        }
        return rects
    }

    private func isVisible(row: Int) -> Bool {
        row >= viewportTopRow && row < viewportTopRow + geometry.rows
    }

    /// Start: the top-left corner of the first cell. End: the bottom-right
    /// corner of the last cell. Nil when that row is scrolled out of view.
    public func handleAnchor(_ handle: SelectionHandle) -> CGPoint? {
        guard let range else { return nil }
        switch handle {
        case .start:
            guard isVisible(row: range.start.row) else { return nil }
            return CGPoint(x: Double(min(range.start.col, lastCol)) * geometry.cellWidth,
                           y: Double(range.start.row - viewportTopRow) * geometry.cellHeight)
        case .end:
            guard isVisible(row: range.end.row) else { return nil }
            return CGPoint(x: Double(min(range.end.col, lastCol) + 1) * geometry.cellWidth,
                           y: Double(range.end.row - viewportTopRow + 1) * geometry.cellHeight)
        }
    }

    /// The handle whose 44 pt target contains the point (nearest wins when
    /// targets overlap on short rows). Pure: never changes the selection
    /// (M101: a touch-down on a handle changes nothing).
    public func handleHit(at point: CGPoint) -> SelectionHandle? {
        let half = Self.handleHitSize / 2
        var best: (SelectionHandle, Double)?
        for handle in [SelectionHandle.start, .end] {
            guard let anchor = handleAnchor(handle) else { continue }
            let dx = abs(Double(point.x - anchor.x)), dy = abs(Double(point.y - anchor.y))
            guard dx <= half, dy <= half else { continue }
            let distance = dx * dx + dy * dy
            if best == nil || distance < best!.1 { best = (handle, distance) }
        }
        return best?.0
    }

    /// The handle's 44 x 44 pt frame, centred on its anchor and kept inside
    /// `size`. A view shorter or narrower than the target centres the
    /// handle on that axis instead of trapping (M64).
    public func handleFrame(_ handle: SelectionHandle, in size: CGSize) -> CGRect? {
        guard let anchor = handleAnchor(handle) else { return nil }
        let half = Self.handleHitSize / 2
        let x = Self.safeClamp(Double(anchor.x), min: half, max: Double(size.width) - half)
        let y = Self.safeClamp(Double(anchor.y), min: half, max: Double(size.height) - half)
        return CGRect(x: x - half, y: y - half, width: Self.handleHitSize, height: Self.handleHitSize)
    }

    /// `clamp` whose bounds come from a size: when `max < min` the size is
    /// too small for the target, and the midpoint of the two is the answer.
    public static func safeClamp(_ value: Double, min lower: Double, max upper: Double) -> Double {
        if upper < lower { return (lower + upper) / 2 }
        return Swift.min(Swift.max(value, lower), upper)
    }

    private func clampRange() {
        guard let current = range else { return }
        let clamped = SelectionRange(
            start: CellPos(col: min(current.start.col, lastCol), row: current.start.row),
            end: CellPos(col: min(current.end.col, lastCol), row: current.end.row),
            rectangle: current.rectangle)
        if clamped != current { range = clamped }
    }
}
