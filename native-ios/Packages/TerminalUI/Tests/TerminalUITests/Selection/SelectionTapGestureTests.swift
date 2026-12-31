import CoreGraphics
import TerminalCore
import XCTest
@testable import TerminalUI

final class SelectionTapGestureTests: XCTestCase {
    private func model(top: Int = 100) -> SelectionModel {
        SelectionModel(geometry: GridGeometry(cellWidth: 10, cellHeight: 20, cols: 40, rows: 10), viewportTopRow: top)
    }

    func testLongPressSelectsPathWord() {
        let row = "/srv/app/x.png and more"
        XCTAssertEqual(SelectionTapGestures.wordRange(rowText: row, column: 6, row: 0),
                       SelectionRange(start: CellPos(col: 0, row: 0), end: CellPos(col: 13, row: 0)))
        XCTAssertNil(SelectionTapGestures.wordRange(rowText: row, column: 14, row: 0))
    }

    func testDoubleTapSelectsWord() {
        let m = model()
        let selected = m.selectWord(at: CGPoint(x: 72, y: 30)) { pos in
            SelectionTapGestures.wordRange(rowText: "alpha beta gamma", column: pos.col, row: pos.row)
        }
        XCTAssertTrue(selected)
        XCTAssertEqual(m.range, SelectionRange(start: CellPos(col: 6, row: 101), end: CellPos(col: 9, row: 101)))
    }

    func testTripleTapSelectsLogicalLineAcrossWrappedRows() {
        let rows = ["abcdefghij", "klmnopqrst", "uvwx", "next line"]
        XCTAssertEqual(SelectionTapGestures.logicalLineRange(rows: rows, tappedRow: 1, cols: 10),
                       SelectionRange(start: CellPos(col: 0, row: 0), end: CellPos(col: 3, row: 2)))
        XCTAssertEqual(SelectionTapGestures.logicalLineRange(rows: rows, tappedRow: 3, cols: 10),
                       SelectionRange(start: CellPos(col: 0, row: 3), end: CellPos(col: 8, row: 3)))
    }

    func testLongPressDragExtendsByCharacterFromAnchorWord() {
        let m = model()
        _ = m.selectWord(at: CGPoint(x: 72, y: 30)) { pos in
            SelectionTapGestures.wordRange(rowText: "alpha beta gamma", column: pos.col, row: pos.row)
        }
        XCTAssertEqual(m.range, SelectionRange(start: CellPos(col: 6, row: 101), end: CellPos(col: 9, row: 101)))
        m.drag(.end, to: CGPoint(x: 155, y: 35))
        XCTAssertEqual(m.range?.start, CellPos(col: 6, row: 101))
        XCTAssertEqual(m.range?.end.col, 15)
    }

    func testLoupeFollowsSelectionEndThroughPressDrag() {
        var presentation = SelectionPresentation()
        let m = model()
        _ = m.selectWord(at: CGPoint(x: 72, y: 30)) { pos in
            SelectionTapGestures.wordRange(rowText: "alpha beta gamma", column: pos.col, row: pos.row)
        }
        presentation.fingerDown()
        XCTAssertEqual(presentation.visibility, .loupe)
        presentation.handleDragBegan()
        m.drag(.end, to: CGPoint(x: 205, y: 55))
        XCTAssertEqual(presentation.visibility, .loupe)
        XCTAssertEqual(m.handleAnchor(.end), CGPoint(x: 210, y: 60))
        presentation.handleDragEnded(hasSelection: true)
        XCTAssertEqual(presentation.visibility, .menu)
    }

    func testLoupeIsShownWhileFingerDownThenFades() {
        var presentation = SelectionPresentation()
        presentation.fingerDown()
        XCTAssertEqual(presentation.visibility, .loupe)
        presentation.fingerUp(hasSelection: true)
        XCTAssertNotEqual(presentation.visibility, .loupe)
        XCTAssertEqual(presentation.visibility, .menu)
    }

    func testDraggingStartHandleAboveTopEdgeScrollsIntoHistory() {
        let m = model()
        m.range = SelectionRange(start: CellPos(col: 0, row: 101), end: CellPos(col: 4, row: 101))
        XCTAssertEqual(SelectionHandleScroll.scrollRequest(pointY: -45, viewportHeight: 200, viewportTopRow: 100), -3)
        m.drag(.start, to: CGPoint(x: 5, y: -45))
        XCTAssertEqual(m.range?.start.row, 100)
    }

    func testStreamingOutputDoesNotMoveViewportWhileSelected() throws {
        let terminal = try Terminal(cols: 40, rows: 10, scrollbackLines: 100)
        terminal.writeString("alpha beta\r\n")
        let m = model()
        _ = m.selectWord(at: CGPoint(x: 72, y: 30)) { pos in
            SelectionTapGestures.wordRange(rowText: "alpha beta gamma", column: pos.col, row: pos.row)
        }
        let topBefore = m.viewportTopRow
        let cellBefore = m.cell(at: CGPoint(x: 72, y: 30))
        terminal.writeString("streamed output line\r\nanother\r\n")
        XCTAssertEqual(m.viewportTopRow, topBefore)
        XCTAssertEqual(m.cell(at: CGPoint(x: 72, y: 30)), cellBefore)
        XCTAssertEqual(m.range?.start, CellPos(col: 6, row: 101))
    }

    func testDeactivationAndAppSuspensionCancelSelectionExactlyOnce() {
        var tracker = SelectionDismissalTracker()
        tracker.selectionBecameActive()
        XCTAssertEqual(tracker.cancel(), [1])
        XCTAssertEqual(tracker.endSelection(), [])
        XCTAssertEqual(tracker.cancel(), [])
        tracker.selectionBecameActive()
        XCTAssertEqual(tracker.cancel(), [1])
        XCTAssertFalse(tracker.hasSelection)
    }
}
