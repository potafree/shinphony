import TerminalCore
import XCTest
@testable import TerminalUI

/// TF-239 §2.3 / §3.1 P2-2: tap-to-move step math. Every move is a run of
/// horizontal arrow steps on the cursor's logical (wrapped) line, clamped so
/// the tap can never run right past the end of the text (which would accept a
/// zsh autosuggestion) and never step into scrollback.
final class PromptClickPlannerTests: XCTestCase {
    private func makeTerminal(cols: Int, rows: Int, scrollback: Int? = 100) throws -> Terminal {
        try Terminal(cols: cols, rows: rows, cellWidth: 8, cellHeight: 16, scrollbackLines: scrollback)
    }

    private func steps(_ terminal: Terminal, col: Int, row: Int) -> Int? {
        PromptClickPlanner.cursorSteps(forTapAt: CellPos(col: col, row: row), in: terminal)
    }

    func testAsciiSameRowTapLeftFive() throws {
        let terminal = try makeTerminal(cols: 20, rows: 4)
        defer { terminal.close() }
        terminal.writeString("abcdef")
        XCTAssertEqual(terminal.cursorX, 6, "cursor at the end of the typed text")
        XCTAssertEqual(steps(terminal, col: 1, row: 0), -5)
    }

    func testCjkCountsOneCharPerWideCell() throws {
        let terminal = try makeTerminal(cols: 20, rows: 4)
        defer { terminal.close() }
        terminal.writeString("你好abc")
        XCTAssertEqual(terminal.cursorX, 7)
        // Tap the spacer tail of 好 (col 3): it snaps to 好's head cell (idx 1),
        // four characters left of the cursor (你好abc -> 5 characters).
        XCTAssertEqual(steps(terminal, col: 3, row: 0), -4)
    }

    func testWrappedShellLineCountsAcrossRows() throws {
        let terminal = try makeTerminal(cols: 80, rows: 4)
        defer { terminal.close() }
        terminal.writeString(String(repeating: "x", count: 90))
        XCTAssertEqual(terminal.cursorY, 1)
        XCTAssertEqual(terminal.cursorX, 10)
        XCTAssertTrue(terminal.rowWraps(0))
        // 90 characters over two rows; tap row 0, col 79 -> 11 steps left.
        XCTAssertEqual(steps(terminal, col: 79, row: 0), -11)
    }

    func testSpacerHeadCountsZero() throws {
        let terminal = try makeTerminal(cols: 5, rows: 3)
        defer { terminal.close() }
        // Four narrow cells fill row 0; 你 needs two columns, so ghostty puts a
        // spacer head in the last cell and wraps the wide character to row 1.
        terminal.writeString("abcd你")
        let spacerHead = try XCTUnwrap(terminal.cellAt(col: 4, row: 0))
        XCTAssertTrue(spacerHead.isSpacerHead, "the wrapped wide character leaves a spacer head")
        // The spacer head carries no character: its index is 4 and the cursor
        // is at 5 (abcd + 你), so the tap moves exactly one step left. Counting
        // it as a character would make the tap move two.
        XCTAssertEqual(steps(terminal, col: 4, row: 0), -1)
    }

    func testTapBeyondTextEndClampsNoRightOvershoot() throws {
        let terminal = try makeTerminal(cols: 20, rows: 4)
        defer { terminal.close() }
        terminal.writeString("abc")
        XCTAssertNil(steps(terminal, col: 15, row: 0), "tapping past the text end must not move right")
        XCTAssertEqual(steps(terminal, col: 0, row: 0), -3, "taps inside the text still move left")
    }

    func testAutosuggestionGhostTextIsNotContent() throws {
        let terminal = try makeTerminal(cols: 20, rows: 4)
        defer { terminal.close() }
        // "abc" typed, then a fg=8 suggestion drawn after the cursor.
        terminal.writeString("abc\u{1B}[38;5;8mdefg\u{1B}[m")
        terminal.writeString("\u{1B}[4D")
        XCTAssertEqual(terminal.cursorX, 3)
        XCTAssertNil(steps(terminal, col: 6, row: 0),
                     "the ghost text is not content, so a right tap is clamped to the cursor")
        XCTAssertEqual(steps(terminal, col: 0, row: 0), -3, "the typed text is still content")
    }

    func testInkBoxRightBorderClamps() throws {
        let terminal = try makeTerminal(cols: 20, rows: 4)
        defer { terminal.close() }
        // An Ink-style box: the border is box-drawing, not content. Put the
        // cursor back on 'a' (col 2), five columns left of the end.
        terminal.writeString("│ abc │")
        terminal.writeString("\u{1B}[5D")
        XCTAssertEqual(terminal.cursorX, 2)
        // Tapping the right border (col 6) clamps to the end of "abc" (idx 5),
        // so from 'a' (idx 2) the move is 3 steps, not 4.
        XCTAssertEqual(steps(terminal, col: 6, row: 0), 3)
    }

    func testOsc133InputStartBoundsLeft() throws {
        let terminal = try makeTerminal(cols: 20, rows: 4)
        defer { terminal.close() }
        // OSC 133 A (prompt) then B (input start) after "$ ".
        terminal.writeString("\u{1B}]133;A\u{7}$ \u{1B}]133;B\u{7}abc")
        XCTAssertEqual(terminal.cursorX, 5)
        // A tap on "$" (idx 0) clamps to the input start (idx 2), not the
        // row start: 3 steps left instead of 5.
        XCTAssertEqual(steps(terminal, col: 0, row: 0), -3)
    }

    func testOsc133InputStartDoesNotWidenAcrossUnwrappedMultilinePrompt() throws {
        let terminal = try makeTerminal(cols: 40, rows: 4)
        defer { terminal.close() }
        // A hard-newline (PS2) multiline command: the input start is on the
        // prompt row, the cursor on the last line. The transition is not a
        // soft wrap, so the editable region stays the cursor row only (§2.3).
        terminal.writeString("\u{1B}]133;A\u{7}$ \u{1B}]133;B\u{7}abc\r\n> xyz")
        XCTAssertEqual(terminal.cursorScreenRow, 1)
        XCTAssertFalse(terminal.rowIsWrapContinuation(1), "a hard newline is not a soft wrap")
        // The prompt row is outside the cursor's row: it plans nothing. If the
        // input start widened the region, its 40 cells would shift the index
        // and the tap would send ~43 left arrows.
        XCTAssertNil(steps(terminal, col: 2, row: 0))
        // The cursor row is still reachable: tapping 'x' is 3 steps left.
        XCTAssertEqual(steps(terminal, col: 2, row: 1), -3)
    }

    func testScrollbackRowTapPlansNothing() throws {
        let terminal = try makeTerminal(cols: 20, rows: 5)
        defer { terminal.close() }
        terminal.writeString((0 ..< 30).map { "history-\($0)\r\n" }.joined())
        XCTAssertGreaterThan(terminal.scrollbackRows, 0, "the transcript scrolled into scrollback")
        XCTAssertNil(steps(terminal, col: 0, row: 0), "taps in scrollback never plan a move")
    }

    func testOverMaxStepsPlansNothing() throws {
        let terminal = try makeTerminal(cols: 300, rows: 4)
        defer { terminal.close() }
        terminal.writeString(String(repeating: "a", count: 520))
        XCTAssertEqual(terminal.cursorScreenRow, 1)
        XCTAssertEqual(terminal.cursorX, 220)
        XCTAssertNil(steps(terminal, col: 0, row: 0), "more than 512 steps is not a plan")
    }
}
