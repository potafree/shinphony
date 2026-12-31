import Foundation
import TerminalCore
import XCTest

final class EngineEscapePortTests: XCTestCase {
    private var opened: [Terminal] = []

    override func tearDown() {
        opened.forEach { $0.close() }
        opened = []
        super.tearDown()
    }

    private func terminal(cols: Int = 80, rows: Int = 24) throws -> Terminal {
        let terminal = try Terminal(cols: cols, rows: rows)
        opened.append(terminal)
        return terminal
    }

    private func cells(_ terminal: Terminal, row: Int) throws -> String {
        let state = terminal.renderState
        _ = try state.update(terminal)
        let line = state.readRows()[row]
        return line.prefix(terminal.cols).map { $0.graphemes.isEmpty ? " " : $0.graphemes }.joined()
    }

    private func cell(_ terminal: Terminal, _ col: Int) throws -> CellInfo {
        try XCTUnwrap(terminal.cellAt(col: col, row: Int(terminal.cursorY)))
    }

    func testEraseLineLeftAtColumnZeroKeepsTheFollowingOutput() throws {
        let terminal = try terminal(cols: 8, rows: 3)
        terminal.writeString("abcdefgh\r\u{1B}[1K\u{1B}[2;1Hsurvived")
        XCTAssertEqual(try cells(terminal, row: 0), " bcdefgh")
        XCTAssertEqual(try cells(terminal, row: 1), "survived")
    }

    func testEraseLineLeftErasesThroughTheCursorAtEveryColumn() throws {
        for column in 0 ..< 8 {
            let terminal = try terminal(cols: 8, rows: 3)
            terminal.writeString("abcdefgh\u{1B}[1;\(column + 1)H\u{1B}[1K")
            let expected = String(repeating: " ", count: column + 1) + String("abcdefgh".dropFirst(column + 1))
            XCTAssertEqual(try cells(terminal, row: 0), expected, "cursor column \(column)")
        }
    }

    func testEraseDisplayAboveAtOriginKeepsTheRestOfTheDisplay() throws {
        let terminal = try terminal(cols: 8, rows: 3)
        terminal.writeString("abcdefgh\r\n12345678\u{1B}[H\u{1B}[1J")
        XCTAssertEqual(try cells(terminal, row: 0), " bcdefgh")
        XCTAssertEqual(try cells(terminal, row: 1), "12345678")
    }

    func testErasingHalfOfAWideCharacterClearsBothHalves() throws {
        for column in [1, 2] {
            let terminal = try terminal(cols: 8, rows: 3)
            terminal.writeString("中A\u{1B}[1;\(column)H\u{1B}[1K")
            XCTAssertTrue(try cells(terminal, row: 0).hasPrefix("  "), "column \(column)")
            XCTAssertEqual(terminal.cellAt(col: 2, row: 0)?.codepoints, [0x41], "column \(column)")
        }
    }

    func testFragmentedRepeatedRedrawsLeaveTheParserUsable() throws {
        let terminal = try terminal()
        terminal.writeString("\u{1B}[?1049h")
        for index in 0 ..< 3000 {
            terminal.writeString("\u{1B}[H\u{1B}[")
            terminal.writeString("1K\u{1B}[36mstream-\(index) 中\u{1B}[0m\r\n")
            terminal.writeString("\u{1B}[1J\u{1B}[2K")
        }
        terminal.writeString("\u{1B}[HSURVIVED")
        XCTAssertTrue(try cells(terminal, row: 0).hasPrefix("SURVIVED"))
    }

    func testModifyOtherKeysIsNotUnderlineAndFaint() throws {
        let terminal = try terminal()
        terminal.writeString("\u{1B}[>4;2mabc")
        XCTAssertEqual(try cell(terminal, 0).underline, 0)
        XCTAssertFalse(try cell(terminal, 0).faint)
        terminal.writeString("\u{1B}[?4mdef")
        XCTAssertEqual(try cell(terminal, 3).underline, 0)
    }

    func testColonSubParametersSetUnderlineStylesAndFourColonZeroTurnsItOff() throws {
        let terminal = try terminal()
        terminal.writeString("\u{1B}[4:3ma\u{1B}[4:0mb\u{1B}[4mc\u{1B}[24md")
        XCTAssertNotEqual(try cell(terminal, 0).underline, 0)
        XCTAssertEqual(try cell(terminal, 1).underline, 0)
        XCTAssertEqual(try cell(terminal, 1).background, 0)
        XCTAssertNotEqual(try cell(terminal, 2).underline, 0)
        XCTAssertEqual(try cell(terminal, 3).underline, 0)
    }

    func testColonSubParametersCarryTruecolorAndPaletteColours() throws {
        let terminal = try terminal()
        terminal.writeString("\u{1B}[38:2::10:20:30ma\u{1B}[48:2:40:50:60mb\u{1B}[0;38:5:196mc")
        terminal.writeString("\u{1B}[0;38;2;10;20;30mA\u{1B}[48;2;40;50;60mB\u{1B}[0;38;5;196mC")
        let colon = try (0 ..< 3).map { try cell(terminal, $0) }
        let semi = try (3 ..< 6).map { try cell(terminal, $0) }
        XCTAssertNotEqual(colon[0].foreground, 0)
        XCTAssertEqual(colon[0].foreground, semi[0].foreground)
        XCTAssertNotEqual(colon[1].background, 0)
        XCTAssertEqual(colon[1].background, semi[1].background)
        XCTAssertEqual(colon[2].foreground, semi[2].foreground)
        XCTAssertNotEqual(colon[2].foreground, colon[0].foreground)
        terminal.writeString("\u{1B}[0;58:2::1:2:3md")
        XCTAssertEqual(try cell(terminal, 6).underline, 0)
    }

    func testATruncatedSGRLeavesTheParserWorking() throws {
        let terminal = try terminal()
        terminal.writeString("\u{1B}[38;2;1;2;3ma")
        XCTAssertNotEqual(try cell(terminal, 0).foreground, 0)
        terminal.writeString("\u{1B}[38;2;1mb\u{1B}[48mc")
        XCTAssertEqual(try cell(terminal, 2).codepoints, [0x63])
    }
}
