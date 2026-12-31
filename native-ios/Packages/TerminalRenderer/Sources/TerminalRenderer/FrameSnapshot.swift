import TerminalCore

public struct CursorState: Equatable {
    public var x: Int
    public var y: Int
    public var style: CursorStyle
    public var visible: Bool
    /// The program's (or the appearance's) DECSCUSR shape asks for a blinking cursor.
    public var blinking: Bool

    public init(x: Int, y: Int, style: CursorStyle = .block, visible: Bool = true, blinking: Bool = false) {
        self.x = x
        self.y = y
        self.style = style
        self.visible = visible
        self.blinking = blinking
    }
}

/// Selected cells of one viewport row, both ends included.
public struct SelectionSpan: Equatable {
    public var row: Int
    public var startCol: Int
    public var endCol: Int

    public init(row: Int, startCol: Int, endCol: Int) {
        self.row = row
        self.startCol = startCol
        self.endCol = endCol
    }
}

/// Everything the renderer needs for one frame, copied out of the terminal on
/// the terminal's own serial context so the render thread never touches it.
/// Where a frame's first row sits: the top row (scrollback row space) and
/// the in-row offset in points at `scale` device pixels per point. The
/// renderer draws the rows that many whole pixels up, so the layer stays
/// put and every pixel on screen comes from one drawable (NR-16c).
public struct FramePlacement: Equatable {
    public var topRow: Int
    public var inRowOffset: Double
    public var scale: Double
    /// Whole grid rows the viewport window is shifted above its ghostty
    /// viewport (TF-239 §1.4.4). `0` when unoccluded, so every existing caller
    /// and placement keeps its identity behaviour.
    public var windowShiftRows: Int

    public init(topRow: Int, inRowOffset: Double, scale: Double = 1, windowShiftRows: Int = 0) {
        self.topRow = topRow
        self.inRowOffset = inRowOffset
        self.scale = scale
        self.windowShiftRows = windowShiftRows
    }

    public var inRowPixels: Int { Int((inRowOffset * scale).rounded()) }

    /// The whole device pixels the drawable is shifted up: the window's whole
    /// rows plus the sub-row scroll offset (TF-239 §1.4.4).
    public func drawnOffsetPixels(cellHeightPx: Int) -> Int {
        windowShiftRows * cellHeightPx + inRowPixels
    }
}

/// When and for which scroll offset a frame was captured, for the opt-in
/// frames trace (NR-16c).
public struct FrameStamp: Equatable {
    public var sequence: Int
    public var linkTime: Double
    public var targetTime: Double
    public var scrollOffset: Double
    public var layerOriginY: Double
    /// The window shift this frame was captured with (TF-239 §1.4.4).
    public var windowShiftRows: Int

    public init(sequence: Int, linkTime: Double, targetTime: Double, scrollOffset: Double, layerOriginY: Double,
                windowShiftRows: Int = 0) {
        self.sequence = sequence
        self.linkTime = linkTime
        self.targetTime = targetTime
        self.scrollOffset = scrollOffset
        self.layerOriginY = layerOriginY
        self.windowShiftRows = windowShiftRows
    }
}

public struct FrameSnapshot {
    public enum Dirty: Int, Comparable {
        case none = 0, partial = 1, full = 2
        public static func < (lhs: Dirty, rhs: Dirty) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    public var cols: Int
    public var rows: Int
    public var dirty: Dirty
    /// The rows libghostty reported dirty since the previous capture.
    public var dirtyRows: [DirtyRow]
    public var cursor: CursorState?
    public var defaultForeground: UInt32
    public var defaultBackground: UInt32
    public var selection: [SelectionSpan]
    public var placement: FramePlacement?
    public var stamp: FrameStamp?
    /// Kitty images; `nil` when they did not change since the previous capture.
    public var images: ImageFrame?

    public init(cols: Int, rows: Int, dirty: Dirty, dirtyRows: [DirtyRow], cursor: CursorState? = nil,
                defaultForeground: UInt32, defaultBackground: UInt32, selection: [SelectionSpan] = []) {
        self.cols = cols
        self.rows = rows
        self.dirty = dirty
        self.dirtyRows = dirtyRows
        self.cursor = cursor
        self.defaultForeground = defaultForeground
        self.defaultBackground = defaultBackground
        self.selection = selection
    }

    /// Updates the terminal's render state, copies the dirty rows and marks
    /// them clean. Call on the context that owns `terminal`. With a feed,
    /// the capture carries the Kitty images too.
    public static func capture(_ terminal: Terminal, images feed: KittyImageFeed? = nil) throws -> FrameSnapshot {
        let state = terminal.renderState
        let raw = try state.update(terminal)
        let dirty = Dirty(rawValue: Int(raw)) ?? .full
        let rows = dirty == .none ? [] : state.readDirtyRows()
        let images = feed?.collect(from: terminal)
        state.clean()
        let cursor = state.cursorX >= 0 && state.cursorY >= 0
            ? CursorState(x: state.cursorX, y: state.cursorY, style: state.cursorStyle, visible: state.cursorVisible,
                          blinking: state.cursorBlinking)
            : nil
        var snapshot = FrameSnapshot(
            cols: terminal.cols, rows: terminal.rows, dirty: dirty, dirtyRows: rows, cursor: cursor,
            defaultForeground: state.defaultForeground, defaultBackground: state.defaultBackground,
            selection: selectionSpans(terminal))
        snapshot.images = images
        return snapshot
    }

    /// Folds a later capture into this one, for when the terminal produced
    /// several captures before the renderer drew.
    public mutating func merge(_ newer: FrameSnapshot) {
        let olderPlacement = placement
        let olderStamp = stamp
        let olderImages = images
        defer {
            placement = newer.placement ?? olderPlacement
            stamp = newer.stamp ?? olderStamp
            images = ImageFrame.merged(olderImages, newer.images)
        }
        if newer.dirty == .full || newer.cols != cols || newer.rows != rows {
            self = newer
            return
        }
        var byRow: [Int: DirtyRow] = [:]
        for row in dirtyRows { byRow[row.viewportRow] = row }
        for row in newer.dirtyRows { byRow[row.viewportRow] = row }
        dirtyRows = byRow.keys.sorted().map { byRow[$0]! }
        dirty = max(dirty, newer.dirty)
        cursor = newer.cursor
        defaultForeground = newer.defaultForeground
        defaultBackground = newer.defaultBackground
        selection = newer.selection
    }

    private static func selectionSpans(_ terminal: Terminal) -> [SelectionSpan] {
        guard let active = terminal.selection else { return [] }
        let range = terminal.ordered(active)
        let top = terminal.scrollbar().offset
        let lastCol = terminal.cols - 1
        var spans: [SelectionSpan] = []
        for row in 0 ..< terminal.rows {
            let screenRow = top + row
            if screenRow < range.start.row || screenRow > range.end.row { continue }
            if range.rectangle {
                spans.append(SelectionSpan(
                    row: row, startCol: min(range.start.col, range.end.col),
                    endCol: max(range.start.col, range.end.col)))
            } else {
                spans.append(SelectionSpan(
                    row: row, startCol: screenRow == range.start.row ? range.start.col : 0,
                    endCol: screenRow == range.end.row ? range.end.col : lastCol))
            }
        }
        return spans
    }
}
