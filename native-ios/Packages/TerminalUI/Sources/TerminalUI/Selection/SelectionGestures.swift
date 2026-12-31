import Foundation
import TerminalCore

public enum SelectionTapGestures {
    /// Ghostty maps graphemes, wide cells and wrap continuation in cell coordinates.
    public static func wordRange(in terminal: Terminal, at cell: CellPos) -> SelectionRange? {
        guard let info = terminal.cellAt(col: cell.col, row: cell.row),
              info.width == 0 || (info.hasText && !info.text.trimmingCharacters(in: .whitespaces).isEmpty)
        else { return nil }
        return terminal.wordAt(col: cell.col, row: cell.row)
    }

    public static func logicalLineRange(in terminal: Terminal, at row: Int) -> SelectionRange? {
        guard row >= 0, row < terminal.totalRows else { return nil }
        var first = row
        while first > 0, terminal.rowIsWrapContinuation(first) { first -= 1 }
        var last = row
        while last + 1 < terminal.totalRows, terminal.rowIsWrapContinuation(last + 1) { last += 1 }
        var lastCol = terminal.cols - 1
        while lastCol > 0, let cell = terminal.cellAt(col: lastCol, row: last),
              cell.width != 0, !cell.hasText { lastCol -= 1 }
        return SelectionRange(start: CellPos(col: 0, row: first), end: CellPos(col: lastCol, row: last))
    }

    public static func wordRange(rowText: String, column: Int, row: Int, separators: Set<Character> = [" "]) -> SelectionRange? {
        let characters = Array(rowText)
        guard column >= 0, column < characters.count, !separators.contains(characters[column]) else { return nil }
        var start = column
        while start > 0, !separators.contains(characters[start - 1]) { start -= 1 }
        var end = column
        while end + 1 < characters.count, !separators.contains(characters[end + 1]) { end += 1 }
        return SelectionRange(start: CellPos(col: start, row: row), end: CellPos(col: end, row: row))
    }

    public static func logicalLineRange(rows: [String], tappedRow: Int, cols: Int) -> SelectionRange? {
        guard tappedRow >= 0, tappedRow < rows.count, cols > 0 else { return nil }
        var first = tappedRow
        while first > 0, CanvasCopy.columns(rows[first - 1]) >= cols { first -= 1 }
        var last = tappedRow
        while last + 1 < rows.count, CanvasCopy.columns(rows[last]) >= cols { last += 1 }
        let lastCol = max(min(CanvasCopy.columns(rows[last]) - 1, cols - 1), 0)
        return SelectionRange(start: CellPos(col: 0, row: first), end: CellPos(col: lastCol, row: last))
    }
}
