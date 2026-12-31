import Foundation
import XCTest
@testable import Sessions

final class TmuxStatusLineTests: XCTestCase {
    func testDetectsTmuxWindowStatusTokensByTappedColumn() {
        let line = "[0:bash] 1:zsh* | 2:logs-"
        XCTAssertEqual(TmuxStatusLine.windowIndex(in: line, atColumn: 1), "0")
        XCTAssertEqual(TmuxStatusLine.windowIndex(in: line, atColumn: 4), "0")
        XCTAssertEqual(TmuxStatusLine.windowIndex(in: line, atColumn: 9), "1")
        XCTAssertEqual(TmuxStatusLine.windowIndex(in: line, atColumn: 13), "1")
        XCTAssertEqual(TmuxStatusLine.windowIndex(in: line, atColumn: 19), "2")
        XCTAssertEqual(TmuxStatusLine.windowIndex(in: line, atColumn: 24), "2")
        XCTAssertEqual(
            TmuxStatusLine.windowTokens(in: line), ["0:bash]", "1:zsh*", "2:logs-"])
        XCTAssertNil(TmuxStatusLine.windowIndex(in: line, atColumn: 25))
        XCTAssertNil(TmuxStatusLine.windowIndex(in: line, atColumn: -1))
    }

    func testIgnoresNonTmuxNumbersInStatusLine() {
        let line = "cpu 12% | x1:zsh | [abc] | 3 no marker"
        XCTAssertNil(TmuxStatusLine.windowIndex(in: line, atColumn: 4))
        XCTAssertNil(TmuxStatusLine.windowIndex(in: line, atColumn: 12))
        XCTAssertNil(TmuxStatusLine.windowIndex(in: line, atColumn: 29))
    }

    func testBuildsTmuxPrefixPlusWindowIndexFromTerminalBottomRow() {
        let lines = ["work", "[0:bash] 1:zsh*"]
        let tap = TmuxStatusLine.tap(
            lines: lines, tappedRow: 1, column: 11, bottomRow: 1, prefix: nil)
        XCTAssertEqual(tap?.windowIndex, "1")
        XCTAssertEqual(tap?.sequence, "\u{02}1")
    }

    func testRespectsCustomTmuxPrefixAndIgnoresNonBottomRows() {
        let lines = ["[0:top]", "[1:bottom]"]
        XCTAssertNil(TmuxStatusLine.tap(
            lines: lines, tappedRow: 0, column: 1, bottomRow: 1, prefix: "ctrl+a"))
        let tap = TmuxStatusLine.tap(
            lines: lines, tappedRow: 1, column: 1, bottomRow: 1, prefix: "ctrl+a")
        XCTAssertEqual(tap?.windowIndex, "1")
        XCTAssertEqual(tap?.sequence, "\u{01}1")
        // A disabled prefix never fabricates a select-window sequence.
        XCTAssertNil(TmuxStatusLine.tap(
            lines: lines, tappedRow: 1, column: 1, bottomRow: 1, prefix: "none"))
        // The gap between tokens selects nothing.
        XCTAssertNil(TmuxStatusLine.tap(
            lines: ["work", "[0:bash] 1:zsh*"], tappedRow: 1, column: 8,
            bottomRow: 1, prefix: nil))
    }

    func testParsesBracketedTmuxWindowNamesFromStatusLines() {
        let context = TmuxStatusLine.context(
            fromLine: "[shinphony0:[tmux]*      \"demo-host\" 12:19 25- 6月-26")
        XCTAssertEqual(context?.sessionPrefix, "shinphony")
        XCTAssertEqual(context?.windowIndex, "0")
        XCTAssertEqual(context?.windowName, "[tmux]")
    }

    func testStatusContextAndSessionNameForms() {
        XCTAssertEqual(
            TmuxStatusLine.context(fromLine: "[work] 0:bash* 1:zsh-"),
            TmuxStatusContext(sessionPrefix: "work", windowIndex: "0", windowName: "bash"))
        XCTAssertEqual(
            TmuxStatusLine.context(fromLine: "[work0:bash*]"),
            TmuxStatusContext(sessionPrefix: "work", windowIndex: "0", windowName: "bash"))
        XCTAssertEqual(TmuxStatusLine.sessionName(in: "[work0:bash*]"), "work0") // Dart parity: name runs to ':'
        XCTAssertNil(TmuxStatusLine.sessionName(in: "plain shell"))
        XCTAssertNil(TmuxStatusLine.context(fromLine: "plain shell prompt $"))
        // Context lookup checks the bottom edge before the top edge.
        XCTAssertEqual(
            TmuxStatusLine.context(bottomLine: "[b0:bot*]", topLine: "[t0:top*]")?.sessionPrefix,
            "b")
        XCTAssertEqual(
            TmuxStatusLine.context(bottomLine: "nope", topLine: "[t0:top*]")?.sessionPrefix,
            "t")
    }

    func testStatusLineLooksActiveAndShowsStatusLine() {
        XCTAssertTrue(TmuxStatusLine.looksActive("[0:zsh*]"))
        XCTAssertTrue(TmuxStatusLine.looksActive("[shinphony0:[tmux]* \"host\" 12:19"))
        XCTAssertFalse(TmuxStatusLine.looksActive("user@host:~$ ls"))
        XCTAssertFalse(TmuxStatusLine.looksActive("12:19:01 up 3 days"))
        XCTAssertTrue(TmuxStatusLine.showsStatusLine(
            lines: ["one", "two", "[0:zsh*]"], firstVisibleRow: 0, lastVisibleRow: 2))
        XCTAssertTrue(TmuxStatusLine.showsStatusLine(
            lines: ["[0:zsh*]", "one"], firstVisibleRow: 0, lastVisibleRow: 1))
        XCTAssertFalse(TmuxStatusLine.showsStatusLine(
            lines: ["one", "two"], firstVisibleRow: 0, lastVisibleRow: 1))
        XCTAssertFalse(TmuxStatusLine.showsStatusLine(
            lines: [], firstVisibleRow: 0, lastVisibleRow: 0))
    }

    // NR-34 r2: the window a tap selects is the index printed by tmux in the
    // status line, never an assumed base-index (H failed with "can't find
    // window: 2" when a script assumed one).
    func testStatusTapUsesTmuxWindowIndexesWithBaseIndexZero() {
        let line = "[nr34] 0:zsh* 1:second-"
        XCTAssertEqual(TmuxStatusLine.windowIndex(in: line, atColumn: 7), "0")
        XCTAssertEqual(TmuxStatusLine.windowIndex(in: line, atColumn: 14), "1")
        let tap = TmuxStatusLine.tap(
            lines: ["$ ", line], tappedRow: 1, column: 14, bottomRow: 1, prefix: nil)
        XCTAssertEqual(tap, TmuxStatusTap(windowIndex: "1", sequence: "\u{02}1"))
        XCTAssertEqual(
            TmuxStatusLine.context(fromLine: "[nr0:zsh*]"),
            TmuxStatusContext(sessionPrefix: "nr", windowIndex: "0", windowName: "zsh"))
        let command = TmuxSideband.scrollCommand(
            currentTty: nil, statusContext: TmuxStatusLine.context(fromLine: "[nr0:zsh*]"),
            scrollUp: true, steps: 1)
        XCTAssertTrue(command!.contains("-v win_index='0'"), command!)
    }

    func testStatusTapUsesTmuxWindowIndexesWithBaseIndexOne() {
        let line = "[nr34] 1:zsh* 2:second-"
        XCTAssertEqual(TmuxStatusLine.windowIndex(in: line, atColumn: 7), "1")
        XCTAssertEqual(TmuxStatusLine.windowIndex(in: line, atColumn: 14), "2")
        XCTAssertEqual(TmuxStatusLine.windowTokens(in: line), ["1:zsh*", "2:second-"])
        let first = TmuxStatusLine.tap(
            lines: ["$ ", line], tappedRow: 1, column: 7, bottomRow: 1, prefix: "ctrl+a")
        XCTAssertEqual(first, TmuxStatusTap(windowIndex: "1", sequence: "\u{01}1"))
        let second = TmuxStatusLine.tap(
            lines: ["$ ", line], tappedRow: 1, column: 14, bottomRow: 1, prefix: "ctrl+a")
        XCTAssertEqual(second, TmuxStatusTap(windowIndex: "2", sequence: "\u{01}2"))
        // No window 0 exists, so nothing may select or look up index 0.
        XCTAssertNil(TmuxStatusLine.windowIndex(in: line, atColumn: 0))
        let context = TmuxStatusLine.context(fromLine: "[nr1:zsh*]")
        XCTAssertEqual(
            context,
            TmuxStatusContext(sessionPrefix: "nr", windowIndex: "1", windowName: "zsh"))
        let command = TmuxSideband.scrollCommand(
            currentTty: nil, statusContext: context, scrollUp: true, steps: 1)
        XCTAssertTrue(command!.contains("-v win_index='1'"), command!)
        XCTAssertFalse(command!.contains("win_index='0'"), command!)
    }
}
