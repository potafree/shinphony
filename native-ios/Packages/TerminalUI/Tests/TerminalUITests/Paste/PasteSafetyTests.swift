import TerminalCore
import XCTest
@testable import TerminalUI

final class PasteSafetyTests: XCTestCase {
    func testUnprotectedMultilinePasteRequiresConfirmation() {
        XCTAssertEqual(PasteSafety.decide(text: "echo preview\n", bracketed: false), .needsConfirmation)
        XCTAssertEqual(PasteSafety.decide(text: "one\ntwo", bracketed: false), .needsConfirmation)
        XCTAssertEqual(PasteSafety.decide(text: "one\rtwo", bracketed: false), .needsConfirmation)
    }

    func testCRLFMultilinePasteRequiresConfirmation() {
        XCTAssertEqual(PasteSafety.decide(text: "one\r\ntwo", bracketed: false), .needsConfirmation)
        XCTAssertEqual(PasteSafety.decide(text: "echo preview\r\n", bracketed: false), .needsConfirmation)
    }

    func testSingleLinePasteSendsWithoutConfirmation() {
        XCTAssertEqual(PasteSafety.decide(text: "echo hi", bracketed: false), .send)
        XCTAssertEqual(PasteSafety.decide(text: "", bracketed: false), .empty)
    }

    func testBracketedPasteSendsWithoutConfirmation() throws {
        XCTAssertEqual(PasteSafety.decide(text: "echo SAFE_FIXTURE\n", bracketed: true), .send)
        let bytes = try PasteSafety.bytes(text: "echo SAFE_FIXTURE\n", bracketed: true)
        XCTAssertEqual(String(decoding: bytes, as: UTF8.self), "\u{1b}[200~echo SAFE_FIXTURE\n\u{1b}[201~")
    }

    func testUnprotectedPasteBytesSendLineBreaksAsEnter() throws {
        let bytes = try PasteSafety.bytes(text: "one\ntwo\r\nthree", bracketed: false)
        XCTAssertEqual(String(decoding: bytes, as: UTF8.self), "one\rtwo\rthree")
    }

    func testPastePreservesOrdinaryInputAndStripsForgedBracketTerminators() throws {
        let plain = try PasteSafety.bytes(text: "plain\n", bracketed: false)
        XCTAssertEqual(String(decoding: plain, as: UTF8.self), "plain\r")
        let forged = try PasteSafety.bytes(text: "hello\u{1b}[201~\n\u{fffd}201~world", bracketed: true)
        let decoded = String(decoding: forged, as: UTF8.self)
        XCTAssertTrue(decoded.hasPrefix("\u{1b}[200~hello"))
        XCTAssertTrue(decoded.hasSuffix("world\u{1b}[201~"))
        XCTAssertEqual(decoded.components(separatedBy: "\u{1b}[201~").count, 2)
    }

    func testCopyBlankCellsSkippedByCursorMovementCopyAsSpaces() throws {
        let terminal = try Terminal(cols: 40, rows: 5, scrollbackLines: 100)
        terminal.writeString("S\u{1b}[1Cdone\u{1b}[1C'Done';\u{1b}[1CStart-Sleep\u{1b}[1C5")
        XCTAssertEqual(try terminal.text().split(separator: "\n", omittingEmptySubsequences: false).first.map(String.init),
                       "S done 'Done'; Start-Sleep 5")
    }

    func testCopySoftWrappedLineCopiesAsOneLineWithSpaces() throws {
        let terminal = try Terminal(cols: 12, rows: 5, scrollbackLines: 100)
        terminal.writeString("Start-Sleep 20; S done")
        XCTAssertEqual(try terminal.text().split(separator: "\n").first.map(String.init), "Start-Sleep 20; S done")
    }

    func testCopyWideCharactersAndTrailingBlanksUnchanged() throws {
        let terminal = try Terminal(cols: 20, rows: 5, scrollbackLines: 100)
        terminal.writeString("中文 x\r\nab")
        XCTAssertEqual(try terminal.text().split(separator: "\n", omittingEmptySubsequences: false).prefix(2).map(String.init),
                       ["中文 x", "ab"])
    }

    func testCopyWideCharacterSplitAtRightEdgeCopiesWholeAfterWidening() throws {
        let terminal = try Terminal(cols: 24, rows: 5, scrollbackLines: 100)
        terminal.writeString("中文内容 第 11 行，用来测试宽字符\r\n")
        try terminal.resize(cols: 127, rows: 5)
        XCTAssertEqual(try terminal.text().split(separator: "\n").first.map(String.init),
                       "中文内容 第 11 行，用来测试宽字符")
    }

    func testCopySelectionEndingInsideGapKeepsTextBeforeIt() throws {
        let terminal = try Terminal(cols: 20, rows: 5, scrollbackLines: 100)
        terminal.writeString("ab\u{1b}[3Ccd")
        let range = SelectionRange(start: CellPos(col: 0, row: 0), end: CellPos(col: 4, row: 0))
        XCTAssertEqual(try terminal.text(range), "ab")
    }
}
