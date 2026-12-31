import CoreGraphics
import Foundation
import TerminalCore
import XCTest
@testable import TerminalUI

/// The glue between a TerminalCore session and the view, on the Mac host:
/// output -> follow -> viewport, layout -> resize, input -> bytes,
/// selection -> terminal.
final class TerminalControllerTests: XCTestCase {
    // 8 x 17 pt cells at 2x = 16 x 34 px.
    private func make(cols: Int = 20, rows: Int = 5) throws -> (TerminalController, Terminal, Box) {
        let terminal = try Terminal(cols: cols, rows: rows, cellWidth: 16, cellHeight: 34, scrollbackLines: 1000)
        let controller = try TerminalController(terminal: terminal, cellPixelWidth: 16, cellPixelHeight: 34, scale: 2)
        let box = Box()
        controller.onSend = { box.sent.append(contentsOf: $0) }
        controller.onResize = { box.resizes.append(($0, $1)) }
        _ = controller.layout(viewSize: CGSize(width: Double(cols) * 8, height: Double(rows) * 17))
        box.resizes.removeAll()
        return (controller, terminal, box)
    }

    final class Box {
        var sent: [UInt8] = []
        var resizes: [(Int, Int)] = []
    }

    private func lines(_ range: ClosedRange<Int>) -> Data {
        Data(range.map { "line \($0)\r\n" }.joined().utf8)
    }

    func testOutputWhileFollowingKeepsTheViewportAtTheBottom() throws {
        let (c, t, _) = try make()
        XCTAssertEqual(c.feed(lines(1 ... 30)), .snapToBottom)
        XCTAssertTrue(t.viewportAtBottom)
        XCTAssertEqual(c.scrollGeometry.totalRows, t.totalRows)
        XCTAssertEqual(c.contentOffsetForCurrentViewport(), c.scrollGeometry.maxOffset)
    }

    func testStreamingFeedPreservesAnchorWhileSelected() throws {
        let (c, t, _) = try make()
        _ = c.feed(lines(1 ... 30))
        XCTAssertTrue(c.selectWord(at: CGPoint(x: 4, y: 8)))
        let selected = try XCTUnwrap(c.copySelection())
        let top = try t.rowText(t.scrollbar().offset)
        XCTAssertEqual(c.feed(lines(31 ... 40)), .none)
        XCTAssertEqual(try t.rowText(t.scrollbar().offset), top)
        XCTAssertEqual(c.copySelection(), selected)
        c.clearSelection()
        XCTAssertEqual(c.feed(lines(41 ... 45)), .snapToBottom)
    }

    func testSelectionClearsOnAlternateBufferAndHistoryEviction() throws {
        let (c, t, _) = try make()
        _ = c.feed(lines(1 ... 30))
        XCTAssertTrue(c.selectWord(at: CGPoint(x: 4, y: 8)))
        _ = c.feed(Data("\u{1b}[?1049h".utf8))
        XCTAssertFalse(c.hasSelection)
        _ = c.feed(Data("\u{1b}[?1049l".utf8))
        XCTAssertTrue(c.selectWord(at: CGPoint(x: 4, y: 8)))
        _ = c.feed(lines(31 ... 40))
        XCTAssertGreaterThan(t.scrollbackRows, 0)
        _ = c.feed(Data("\u{1b}[3J".utf8))
        XCTAssertEqual(t.scrollbackRows, 0, "fixture must actually evict history")
        XCTAssertFalse(c.hasSelection)
        XCTAssertTrue(c.follow.isFollowing)
    }

    func testSelectionFollowIntentRespectsUserScroll() throws {
        let (c, _, _) = try make()
        _ = c.feed(lines(1 ... 30))
        XCTAssertTrue(c.selectWord(at: CGPoint(x: 4, y: 8)))
        c.contentLaidOut()
        c.follow.userBeganDragging()
        c.follow.didScroll(offset: 0)
        _ = c.applyScroll(offset: 0)
        c.follow.userEndedDragging(offset: 0, willDecelerate: false, targetOffset: 0)
        c.clearSelection()
        XCTAssertEqual(c.feed(lines(31 ... 40)), .none)
        XCTAssertFalse(c.follow.isFollowing)
    }

    func testTransitionFreezeDropsTransientResizeAndReconcilesFinalGrid() throws {
        let (c, _, box) = try make()
        c.setInteractiveTransitionFrozen(true)
        _ = c.layout(viewSize: CGSize(width: 400, height: 170))
        c.flushPendingResizeReport()
        XCTAssertTrue(box.resizes.isEmpty)
        _ = c.layout(viewSize: CGSize(width: 160, height: 85))
        c.setInteractiveTransitionFrozen(false)
        XCTAssertTrue(box.resizes.isEmpty)
        c.setInteractiveTransitionFrozen(true)
        _ = c.layout(viewSize: CGSize(width: 400, height: 170))
        c.setInteractiveTransitionFrozen(false)
        XCTAssertEqual(box.resizes.map { $0.0 }, [50])
        XCTAssertEqual(box.resizes.map { $0.1 }, [10])
    }

    func testOutputWhileScrolledUpKeepsTheRowsInView() throws {
        let (c, t, _) = try make()
        _ = c.feed(lines(1 ... 30))
        c.contentLaidOut()
        c.follow.userBeganDragging()
        c.follow.didScroll(offset: 17 * 3)
        _ = c.applyScroll(offset: 17 * 3)
        c.follow.userEndedDragging(offset: 17 * 3, willDecelerate: false, targetOffset: 17 * 3)
        XCTAssertFalse(c.follow.isFollowing)
        let top = try t.rowText(t.scrollbar().offset)
        XCTAssertEqual(c.feed(lines(31 ... 40)), .none)
        XCTAssertEqual(try t.rowText(t.scrollbar().offset), top)
        XCTAssertEqual(c.contentOffsetForCurrentViewport(), Double(t.scrollbar().offset) * 17)
    }

    func testApplyScrollMovesTheTerminalViewportAndReturnsTheInRowOffset() throws {
        let (c, t, _) = try make()
        _ = c.feed(lines(1 ... 30))
        let inRow = c.applyScroll(offset: 17 * 4 + 6)
        XCTAssertEqual(t.scrollbar().offset, 4)
        XCTAssertEqual(inRow, 6, accuracy: 1e-9)
        _ = c.applyScroll(offset: 1e9)
        XCTAssertTrue(t.viewportAtBottom)
    }

    func testLayoutResizesTheGridAndReportsOnlyChanges() throws {
        let (c, t, box) = try make()
        XCTAssertTrue(c.layout(viewSize: CGSize(width: 400, height: 170)))
        XCTAssertEqual(t.cols, 50)
        XCTAssertEqual(t.rows, 10)
        XCTAssertFalse(c.layout(viewSize: CGSize(width: 401, height: 171)))
        XCTAssertEqual(box.resizes.map { $0.0 }, [50])
        XCTAssertEqual(box.resizes.map { $0.1 }, [10])
        XCTAssertEqual(c.selection.geometry, GridGeometry(cellWidth: 8, cellHeight: 17, cols: 50, rows: 10))
    }

    func testTinyLayoutKeepsAOneCellGrid() throws {
        let (c, t, _) = try make()
        XCTAssertFalse(c.layout(viewSize: CGSize(width: 3, height: 0)))
        XCTAssertEqual([t.cols, t.rows], [20, 5])
        XCTAssertTrue(c.layout(viewSize: CGSize(width: 3, height: 3)))
        XCTAssertEqual(t.cols, 1)
        XCTAssertEqual(t.rows, 1)
        XCTAssertNoThrow(try c.captureFrame())
    }

    func testTypingSendsBytesAndReturnsToTheBottom() throws {
        let (c, _, box) = try make()
        _ = c.feed(lines(1 ... 30))
        c.follow.didScrollToTop()
        XCTAssertTrue(c.insertText("ls\n"))
        XCTAssertEqual(box.sent, Array("ls\n".utf8))
        XCTAssertTrue(c.follow.isFollowing)
    }

    /// #740: Return on the system keyboard reaches the program as LF (a new line in an agent's prompt).
    func testSoftReturnSendsLF() throws {
        let (c, _, box) = try make()
        XCTAssertTrue(c.insertText("\n"))
        XCTAssertEqual(box.sent, [0x0A])
    }

    func testKeyBarReturnStillSendsCR() throws {
        let (c, _, box) = try make()
        c.pressKeyBar(.enter)
        XCTAssertEqual(box.sent, [0x0D])
    }

    func testCompositionSendsNothingAndBackspaceOnEmptyLineSendsDelete() throws {
        let (c, _, box) = try make()
        XCTAssertFalse(c.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0)))
        XCTAssertEqual(box.sent, [])
        _ = c.insertText("你")
        _ = c.deleteBackward()
        XCTAssertEqual(box.sent, Array("你".utf8) + [0x7F])
    }

    func testQueryRepliesAreForwardedOnlyWhenTheSourceDoesNotAnswerThem() throws {
        let (c, _, box) = try make()
        _ = c.feed(Data("\u{1B}[6n".utf8)) // CPR
        XCTAssertEqual(String(decoding: box.sent, as: UTF8.self), "\u{1B}[1;1R")
        box.sent.removeAll()
        c.forwardsQueryReplies = false // Rex answers itself (M96)
        _ = c.feed(Data("\u{1B}[6n".utf8))
        XCTAssertEqual(box.sent, [])
    }

    func testPasteIsBracketedWhenEnabled() throws {
        let (c, _, box) = try make()
        _ = c.feed(Data("\u{1B}[?2004h".utf8))
        c.paste("echo hi")
        XCTAssertEqual(String(decoding: box.sent, as: UTF8.self), "\u{1B}[200~echo hi\u{1B}[201~")
    }

    func testKeyBarCtrlThenTypedLetterSendsControlCode() throws {
        let (c, _, box) = try make()
        c.pressKeyBar(.ctrl)
        XCTAssertEqual(c.latchedModifiers, .control)
        _ = c.insertText("c")
        XCTAssertEqual(box.sent, [0x03])
    }

    func testLongPressSelectsTheWordInTheTerminalAndCopiesIt() throws {
        let (c, t, _) = try make()
        _ = c.feed(Data("hello brave world".utf8))
        let top = t.scrollbar().offset
        XCTAssertTrue(c.selectWord(at: CGPoint(x: 8 * 7 + 2, y: 5)))
        XCTAssertEqual(t.selection.map(t.ordered), SelectionRange(start: CellPos(col: 6, row: top), end: CellPos(col: 10, row: top)))
        XCTAssertEqual(c.copySelection(), "brave")
        let frame = try c.captureFrame()
        XCTAssertEqual(frame.selection.first?.startCol, 6)
        c.clearSelection()
        XCTAssertNil(t.selection)
    }

    func testFullCaptureSendsEveryRowEvenWhenNothingIsDirty() throws {
        let (c, _, _) = try make()
        _ = c.feed(Data("abc".utf8))
        _ = try c.captureFrame()
        XCTAssertEqual(try c.captureFrame().dirtyRows.count, 0)
        let full = try c.captureFrame(full: true)
        XCTAssertEqual(full.dirty, .full)
        XCTAssertEqual(full.dirtyRows.map(\.viewportRow), Array(0 ..< 5))
        XCTAssertEqual(full.dirtyRows[0].cells.count, 20)
    }

    /// Item 5 (SP-16): after a resize the prompt row must be in the very
    /// next capture (partial or full), with no further output needed.
    func testCaptureAfterResizeIncludesThePromptRowWithoutNewOutput() throws {
        let (c, t, _) = try make()
        _ = c.feed(Data("old line\r\n$ prompt$ ".utf8))
        _ = try c.captureFrame()
        // Landscape: wider and shorter (20x5 -> 50x2 at 8x17 pt cells).
        XCTAssertTrue(c.layout(viewSize: CGSize(width: 400, height: 34)))
        let cursorRow = t.rows - 1
        for full in [false, true] {
            let frame = try c.captureFrame(full: full)
            XCTAssertEqual(frame.cols, 50)
            XCTAssertEqual(frame.rows, 2)
            let promptRow = frame.dirtyRows.first { $0.viewportRow == cursorRow }
            XCTAssertNotNil(promptRow, "full=\(full): prompt row missing after resize")
            let text = promptRow?.cells.map(\.graphemes).joined() ?? ""
            XCTAssertTrue(text.contains("prompt"), "full=\(full): row text was \(text.debugDescription)")
            // Re-capture so the second pass starts from a clean state too.
            _ = try c.captureFrame(full: full)
        }
    }

    /// Item 5 (SP-16), scrolled variant: with scrollback above the
    /// prompt, the full capture after resize must still map every row
    /// to its true viewport row (prompt row = last row, not dropped).
    func testFullCaptureAfterResizeWithScrollbackMapsThePromptRow() throws {
        let (c, t, _) = try make()
        _ = c.feed(lines(1 ... 30))
        _ = c.feed(Data("$ prompt$ ".utf8))
        _ = try c.captureFrame()
        XCTAssertTrue(c.layout(viewSize: CGSize(width: 400, height: 34)))
        let frame = try c.captureFrame(full: true)
        XCTAssertEqual(frame.dirtyRows.map(\.viewportRow), Array(0 ..< t.rows))
        let promptRow = frame.dirtyRows.first { $0.viewportRow == t.rows - 1 }
        let text = promptRow?.cells.map(\.graphemes).joined() ?? ""
        XCTAssertTrue(text.contains("prompt"), "prompt row text was \(text.debugDescription)")
    }

    /// Item 4 (SP-16): layout with horizontal insets shrinks the grid by
    /// the inset width and records the insets for the view.
    func testLayoutWithInsetsFitsTheGridInsideTheInsets() throws {
        let (c, t, _) = try make()
        let insets = TerminalContentInsets.followingSafeArea(safeLeft: 0, safeRight: 0)
        // 184 pt wide with 8 pt insets each side leaves 168 pt = 21 cols.
        XCTAssertTrue(c.layout(viewSize: CGSize(width: 184, height: 85), insets: insets))
        XCTAssertEqual(t.cols, 21)
        XCTAssertEqual(c.contentInsets, insets)
        // Same size again with the same insets: no resize.
        XCTAssertFalse(c.layout(viewSize: CGSize(width: 184, height: 85), insets: insets))
    }

    func testCaretRectFollowsTheCursorCell() throws {
        let (c, _, _) = try make()
        _ = c.feed(Data("abc\r\nde".utf8))
        XCTAssertEqual(c.caretRect(), CGRect(x: 16, y: 17, width: 8, height: 17))
    }
}
