import CoreGraphics

public enum PointerKind: Equatable {
    /// A finger.
    case touch
    /// Mouse, trackpad or pencil hover: may focus on press.
    case pointer
}

public enum TouchAction: Equatable {
    case requestKeyboard
    case clearSelection
    case selectWord
    case reportClick
}

/// What a gesture may do, and when (M65, M101): a finger touch-down changes
/// nothing that moves the layout or the selection; the keyboard comes up
/// and a selection is dismissed only on a confirmed tap. Long press,
/// drags and scrolls keep the layout still.
public enum TouchPolicy {
    public static func onTouchDown(_ kind: PointerKind, hasSelection: Bool) -> [TouchAction] {
        kind == .pointer ? [.requestKeyboard] : []
    }

    public static func onTap(_ kind: PointerKind, hasSelection: Bool, reportsMouse: Bool = false) -> [TouchAction] {
        if hasSelection { return [.clearSelection] }
        return reportsMouse ? [.reportClick, .requestKeyboard] : [.requestKeyboard]
    }

    public static func onLongPressBegan(_ kind: PointerKind) -> [TouchAction] {
        [.selectWord]
    }
}

/// Horizontal/vertical padding between the view edge and the terminal
/// grid (SP-16 item 4): text and selection handles must never touch
/// the screen edge. The horizontal inset follows the safe area (the
/// landscape notch) and keeps a minimum in portrait, where the safe
/// area is 0 but the edge is still the screen edge.
public struct TerminalContentInsets: Equatable {
    public var left: Double
    public var right: Double
    public var top: Double
    public var bottom: Double

    public init(left: Double = 0, right: Double = 0, top: Double = 0, bottom: Double = 0) {
        self.left = max(left, 0)
        self.right = max(right, 0)
        self.top = max(top, 0)
        self.bottom = max(bottom, 0)
    }

    public static let zero = TerminalContentInsets()
    /// Smallest side padding, one character cell at spike font sizes.
    public static let minimumHorizontal: Double = 8

    public static func followingSafeArea(safeLeft: Double, safeRight: Double,
                                         minimum: Double = minimumHorizontal) -> TerminalContentInsets {
        TerminalContentInsets(left: max(safeLeft, minimum), right: max(safeRight, minimum))
    }

    public var horizontalTotal: Double { left + right }
    public var verticalTotal: Double { top + bottom }

    /// The size left for the grid after subtracting the insets.
    public func gridSize(in size: CGSize) -> CGSize {
        CGSize(width: max(Double(size.width) - horizontalTotal, 0),
               height: max(Double(size.height) - verticalTotal, 0))
    }
}

/// Grid size from the view size: whole cells only, never below 1 x 1.
public enum GridSizer {
    /// `cellWidth`/`cellHeight` are device pixels (the renderer's metrics).
    /// `insets` shrink the area the grid fits into (SP-16 item 4).
    public static func grid(for size: CGSize, scale: Double, cellWidth: Int, cellHeight: Int,
                            insets: TerminalContentInsets = .zero) -> (cols: Int, rows: Int) {
        guard scale > 0, cellWidth > 0, cellHeight > 0 else { return (1, 1) }
        let grid = insets.gridSize(in: size)
        let widthPx = max(Double(grid.width), 0) * scale
        let heightPx = max(Double(grid.height), 0) * scale
        // Slack for float error when the size is an exact multiple of the cell.
        let cols = Int((widthPx / Double(cellWidth) + 1e-9).rounded(.down))
        let rows = Int((heightPx / Double(cellHeight) + 1e-9).rounded(.down))
        return (max(cols, 1), max(rows, 1))
    }

    public static func cellSizeInPoints(cellWidth: Int, cellHeight: Int, scale: Double) -> CGSize {
        guard scale > 0 else { return CGSize(width: cellWidth, height: cellHeight) }
        return CGSize(width: Double(cellWidth) / scale, height: Double(cellHeight) / scale)
    }
}
