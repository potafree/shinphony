import XCTest
@testable import TerminalCore

final class TerminalCloseSafetyTests: XCTestCase {
    private func makeTerminal() throws -> Terminal {
        let terminal = try Terminal(cols: 20, rows: 5, kittyImageStorageBytes: 1 << 20)
        terminal.writeString("\u{1b}]133;A\u{7}$ \u{1b}]133;C\u{7}\u{1b}]2;title\u{7}\u{1b}]7;file:///tmp\u{7}hello world\r\nsecond line")
        try terminal.setSelection(SelectionRange(start: CellPos(col: 0, row: 0), end: CellPos(col: 4, row: 0)))
        return terminal
    }

    /// Calls every public Terminal entry point; returns how many ran.
    @discardableResult
    private func exerciseEveryEntryPoint(_ terminal: Terminal, file: StaticString = #filePath,
                                         line: UInt = #line) -> Int {
        var calls = 0
        func call(_ body: () throws -> Void) {
            calls += 1
            XCTAssertNoThrow(try body(), file: file, line: line)
        }
        call { terminal.write(Array("late output".utf8)) }
        call { terminal.writeString("late output") }
        call { try terminal.resize(cols: 90, rows: 30) }
        call { try terminal.resize(cols: 90, rows: 30, cellWidth: 9, cellHeight: 18) }
        call { try terminal.setCellSize(width: 10, height: 20) }
        call { try terminal.setDefaultColors(foreground: 0xFFFFFFFF, background: 0xFF000000, cursor: 0xFF00FF00,
                                             palette: [UInt32](repeating: 0xFF112233, count: 256)) }
        call { try terminal.setKittyStorageLimit(1 << 20) }
        call { terminal.setWritePty { _ in } }
        call { terminal.setSizeReport(true) }
        call { try terminal.setDeviceAttributes(conformanceLevel: 62, features: [22]) }
        call { terminal.scrollDelta(-3) }
        call { terminal.scrollToRow(1) }
        call { terminal.scrollViewportToRow(1) }
        call { terminal.scrollToTop() }
        call { terminal.scrollToBottom() }
        call { _ = terminal.scrollbar() }
        call { _ = terminal.totalRows }
        call { _ = terminal.cursorX }
        call { _ = terminal.cursorY }
        call { _ = terminal.mode(DecMode.cursorVisible) }
        call { try terminal.setMode(DecMode.bracketedPaste, true) }
        call { _ = terminal.isAltScreen }
        call { _ = terminal.bracketedPaste }
        call { _ = terminal.mouseTracking }
        call { _ = terminal.mouseFormat }
        call { _ = terminal.cursorVisibleMode }
        call { _ = terminal.cursorPendingWrap }
        call { _ = terminal.cursorScreenRow }
        call { _ = terminal.cursorAtPrompt }
        call { _ = terminal.scrollbackRows }
        call { _ = terminal.viewportAtBottom }
        call { _ = terminal.scrollbackLineLimit }
        call { terminal.scrollbackLineLimit = 100 }
        call { _ = terminal.pwd }
        call { _ = terminal.title }
        call { _ = terminal.wordAt(col: 1, row: 0) }
        call { _ = terminal.lineAt(col: 1, row: 0) }
        call { _ = terminal.outputAt(col: 1, row: 0) }
        call { _ = terminal.selectAllRange() }
        call { _ = terminal.selection }
        call { try terminal.setSelection(SelectionRange(start: CellPos(col: 0, row: 0), end: CellPos(col: 2, row: 0))) }
        call { try terminal.setSelection(nil) }
        call { terminal.clearSelection() }
        call { _ = terminal.ordered(SelectionRange(start: CellPos(col: 2, row: 0), end: CellPos(col: 0, row: 0))) }
        call { _ = terminal.rangeContains(SelectionRange(start: CellPos(col: 0, row: 0), end: CellPos(col: 2, row: 0)),
                                          col: 1, row: 0) }
        call { _ = try terminal.text() }
        call { _ = try terminal.text(SelectionRange(start: CellPos(col: 0, row: 0), end: CellPos(col: 2, row: 0))) }
        call { _ = try terminal.selectedText() }
        call { _ = try terminal.rowText(0) }
        call { _ = terminal.rowIsWrapContinuation(0) }
        call { _ = terminal.rowWraps(0) }
        call { _ = terminal.cellAt(col: 0, row: 0) }
        call { _ = terminal.hyperlinkAt(col: 0, row: 0) }
        call { _ = terminal.kittyGeneration }
        call { _ = terminal.kittyImage(1) }
        call { _ = terminal.renderState }
        call { _ = terminal.synchronizedOutput }
        call { _ = try terminal.visibleRowText(0) }
        call { _ = try terminal.logicalLineText(row: 0) }
        call { _ = try? terminal.visibleKittyPlacements() }
        call { _ = try terminal.promptToPromptText(fromPrompt: 0) }
        call { _ = try terminal.lastCommandOutputText() }
        call { terminal.close() }
        return calls
    }

    /// The Dart case: hooks captured before dispose (write, resize, cell
    /// size, repaint) and a double dispose must not reach native state.
    func testCapturedEngineHooksCannotTouchFreedNativeState() throws {
        let terminal = try makeTerminal()
        let write = terminal.writeString
        let resize = { try terminal.resize(cols: $0, rows: $1) }
        terminal.close()
        terminal.close()
        write("late output")
        XCTAssertNoThrow(try resize(90, 30))
        XCTAssertNoThrow(try terminal.setCellSize(width: 8, height: 16))
        XCTAssertThrowsError(try terminal.renderState.update(terminal))
    }

    func testEveryPublicEntryPointIsNeutralAfterClose() throws {
        let terminal = try makeTerminal()
        let before = (cols: terminal.cols, rows: terminal.rows)
        terminal.close()
        terminal.close()
        let calls = exerciseEveryEntryPoint(terminal)
        XCTAssertGreaterThanOrEqual(calls, 60)
        XCTAssertEqual(terminal.cursorX, 0)
        XCTAssertEqual(terminal.cursorY, 0)
        XCTAssertEqual(terminal.title, "")
        XCTAssertEqual(terminal.pwd, "")
        XCTAssertNil(terminal.selection)
        XCTAssertNil(terminal.selectAllRange())
        XCTAssertNil(terminal.cellAt(col: 0, row: 0))
        XCTAssertEqual(try terminal.text(), "")
        XCTAssertEqual(try terminal.rowText(0), "")
        XCTAssertEqual(terminal.kittyGeneration, 0)
        XCTAssertEqual(terminal.cols, before.cols)
        XCTAssertEqual(terminal.rows, before.rows)
        XCTAssertEqual(terminal.scrollbar().length, before.rows)
    }

    /// A handler that closes the terminal from inside the VT parser (bell,
    /// title, query reply) must not free the parser under its own feet.
    func testCloseFromInsideAParserCallbackDefersTheFree() throws {
        let terminal = try makeTerminal()
        var bells = 0
        terminal.onBell = {
            bells += 1
            terminal.close()
        }
        terminal.setWritePty { _ in terminal.writeString("queued after close") }
        terminal.writeString("\u{7}more text after the bell\u{1b}[6n\u{7}")
        XCTAssertEqual(bells, 1)
        exerciseEveryEntryPoint(terminal)
        XCTAssertEqual(Terminal.liveInstanceCount, 0)
    }

    /// Positions handed out by `track` and prompt marks die with the
    /// terminal instead of reading its freed pages.
    func testTrackedPositionsOutlivingTheirTerminalReadNil() throws {
        let terminal = try makeTerminal()
        let tracked = try terminal.track(col: 1, row: 0)
        XCTAssertEqual(tracked.position, CellPos(col: 1, row: 0))
        terminal.close()
        XCTAssertNil(tracked.position)
        tracked.close()
        XCTAssertThrowsError(try terminal.track(col: 0, row: 0))
    }

    func testEncodersSyncFromAClosedTerminalWithoutANativeCall() throws {
        let terminal = try makeTerminal()
        terminal.close()
        let keys = try KeyEncoder()
        defer { keys.close() }
        let mouse = try MouseEncoder()
        defer { mouse.close() }
        XCTAssertThrowsError(try keys.sync(from: terminal))
        XCTAssertThrowsError(try mouse.sync(from: terminal))
    }
}
