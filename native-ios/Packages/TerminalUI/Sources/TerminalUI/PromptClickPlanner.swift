import TerminalCore

/// TF-239 §2.3 (P2-2): tap a character on the active prompt to move the
/// cursor there. Every move is a run of `←`/`→` steps (never `↑`/`↓`), so it
/// works in readline, zle and Ink. Pure Swift and host-testable: it reads the
/// terminal grid and returns a signed step count.
public enum PromptClickPlanner {
    /// More steps than this are almost certainly a mis-mapped tap, so the tap
    /// is dropped instead of flooding the remote (zsh also accepts a
    /// suggestion at the far right).
    public static let maxSteps = 512

    /// The horizontal steps a tap at `target` plans: positive is right,
    /// negative is left. `nil` when the tap is outside the editable region or
    /// would move 0 steps or more than `maxSteps`.
    public static func cursorSteps(forTapAt target: CellPos, in terminal: Terminal) -> Int? {
        guard let region = editableRegion(in: terminal),
              contains(region, target, cols: terminal.cols) else { return nil }
        let cursorRow = terminal.cursorScreenRow
        let cursorCol = terminal.cursorX
        guard cursorRow >= region.top, cursorRow <= region.bottom else { return nil }

        let input = terminal.latestInputStartPosition()
        var running = 0
        var cursorIndex: Int?
        var targetIndex: Int?
        var inputIndex: Int?
        var endIndex = 0
        for row in region.top ... region.bottom {
            for col in 0 ..< terminal.cols {
                guard let cell = terminal.cellAt(col: col, row: row) else { continue }
                let spacerTail = cell.width == 0
                let start = running
                if row == cursorRow, col == cursorCol { cursorIndex = start }
                if let input, input.row >= region.top, input.row <= region.bottom,
                   row == input.row, col == input.col { inputIndex = start }
                if row == target.row, col == target.col {
                    // A tap on a spacer tail snaps to the wide character's head
                    // cell: the head contributes the one character, so its
                    // index is one less than the tail's.
                    targetIndex = spacerTail ? max(start - 1, 0) : start
                }
                if isContent(cell, cursorIndex: cursorIndex, start: start) { endIndex = start + 1 }
                running += (spacerTail || cell.isSpacerHead) ? 0 : 1
            }
        }

        guard let cursorIndex, let targetIndex else { return nil }
        // Right moves never pass the end of the text (an extra → accepts a zsh
        // autosuggestion); left moves never pass the OSC 133 input start (an
        // extra ← is harmless in readline, zle and Ink).
        var index = min(targetIndex, max(endIndex, cursorIndex))
        if let inputIndex { index = max(index, inputIndex) }
        let delta = index - cursorIndex
        guard delta != 0, abs(delta) <= maxSteps else { return nil }
        return delta
    }

    /// Whether `target` lies in the prompt input the cursor is editing (the
    /// cursor's wrap chain, widened to the OSC 133 input start). Taps inside
    /// it move the cursor instead of opening a link.
    public static func editableRegionContains(_ target: CellPos, in terminal: Terminal) -> Bool {
        guard let region = editableRegion(in: terminal) else { return false }
        return contains(region, target, cols: terminal.cols)
    }

    // MARK: Region

    private struct Region {
        var top: Int
        var bottom: Int
    }

    /// The editable region: strictly the cursor's wrap chain
    /// (`rowIsWrapContinuation` up, `rowWraps` down). A hard-newline
    /// multiline command (zsh PS2) has no soft wrap, so those rows stay the
    /// cursor row only (§2.3); the OSC 133 input start bounds left only when
    /// it lies on the chain.
    private static func editableRegion(in terminal: Terminal) -> Region? {
        let total = terminal.scrollbackRows + terminal.rows
        let cursorRow = terminal.cursorScreenRow
        guard cursorRow >= 0, cursorRow < total else { return nil }
        var top = cursorRow
        while top > 0, terminal.rowIsWrapContinuation(top) { top -= 1 }
        var bottom = cursorRow
        while bottom + 1 < total, terminal.rowWraps(bottom) { bottom += 1 }
        return Region(top: top, bottom: bottom)
    }

    private static func contains(_ region: Region, _ target: CellPos, cols: Int) -> Bool {
        target.row >= region.top && target.row <= region.bottom
            && target.col >= 0 && target.col < cols
    }

    // MARK: Content

    /// Whether a cell is typed input: not blank, not a box-drawing frame, and
    /// not trailing ghost text (a faint or palette-8 run after the cursor,
    /// e.g. zsh-autosuggestions) that would otherwise let a right tap accept
    /// the suggestion.
    private static func isContent(_ cell: CellInfo, cursorIndex: Int?, start: Int) -> Bool {
        guard let first = cell.codepoints.first else { return false }
        if first == 0x20 { return false }
        if (0x2500 ... 0x257F).contains(first) { return false }
        if let cursorIndex, start >= cursorIndex, isGhost(cell) { return false }
        return true
    }

    private static func isGhost(_ cell: CellInfo) -> Bool {
        if cell.faint { return true }
        let palette = cell.foreground >> 24 == 1 && (cell.foreground & 0xFF_FFFF) == 8
        return palette
    }
}
