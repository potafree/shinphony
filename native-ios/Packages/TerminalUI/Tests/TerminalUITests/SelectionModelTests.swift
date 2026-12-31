import CoreGraphics
import TerminalCore
import XCTest
@testable import TerminalUI

/// Selection in grid space: point <-> cell, word on long press, handle
/// drags that may cross, per-row highlight rects, and handle placement
/// that never traps on tiny viewports (M64).
final class SelectionModelTests: XCTestCase {
    // 10 x 20 pt cells, 40 x 10 grid, 100 rows of scrollback above.
    private func model(rows: Int = 10, top: Int = 100) -> SelectionModel {
        SelectionModel(geometry: GridGeometry(cellWidth: 10, cellHeight: 20, cols: 40, rows: rows),
                       viewportTopRow: top)
    }

    private func word(_ pos: CellPos) -> SelectionRange? {
        // Words are 5 cells wide, starting at multiples of 6; col 5, 11 ... are spaces.
        if pos.col % 6 == 5 { return nil }
        let start = pos.col - pos.col % 6
        return SelectionRange(start: CellPos(col: start, row: pos.row), end: CellPos(col: start + 4, row: pos.row))
    }

    func testPointMapsToTheCellUnderIt() {
        let m = model()
        XCTAssertEqual(m.cell(at: CGPoint(x: 0, y: 0)), CellPos(col: 0, row: 100))
        XCTAssertEqual(m.cell(at: CGPoint(x: 35, y: 45)), CellPos(col: 3, row: 102))
        XCTAssertEqual(m.cell(at: CGPoint(x: 9.99, y: 19.99)), CellPos(col: 0, row: 100))
    }

    func testPointsOutsideTheGridClampToIt() {
        let m = model()
        XCTAssertEqual(m.cell(at: CGPoint(x: -30, y: -5)), CellPos(col: 0, row: 100))
        XCTAssertEqual(m.cell(at: CGPoint(x: 9999, y: 9999)), CellPos(col: 39, row: 109))
    }

    func testScrollingMovesTheMappingIntoScrollback() {
        let m = model()
        m.viewportTopRow = 3
        XCTAssertEqual(m.cell(at: CGPoint(x: 15, y: 25)), CellPos(col: 1, row: 4))
    }

    func testLongPressSelectsTheWord() {
        let m = model()
        XCTAssertTrue(m.selectWord(at: CGPoint(x: 72, y: 30), word: word))
        XCTAssertEqual(m.range, SelectionRange(start: CellPos(col: 6, row: 101), end: CellPos(col: 10, row: 101)))
    }

    func testLongPressOnBlankSelectsNothing() {
        let m = model()
        XCTAssertFalse(m.selectWord(at: CGPoint(x: 55, y: 30), word: word))
        XCTAssertNil(m.range)
    }

    func testDraggingTheEndHandleExtendsTheSelection() {
        let m = model()
        _ = m.selectWord(at: CGPoint(x: 72, y: 30), word: word)
        m.drag(.end, to: CGPoint(x: 255, y: 75))
        XCTAssertEqual(m.range, SelectionRange(start: CellPos(col: 6, row: 101), end: CellPos(col: 25, row: 103)))
    }

    func testDraggingTheEndHandleAboveTheStartSwapsTheEnds() {
        let m = model()
        _ = m.selectWord(at: CGPoint(x: 72, y: 30), word: word)
        m.drag(.end, to: CGPoint(x: 15, y: 5))
        XCTAssertEqual(m.range, SelectionRange(start: CellPos(col: 1, row: 100), end: CellPos(col: 6, row: 101)))
        // The finger now holds what became the start handle.
        m.drag(.start, to: CGPoint(x: 22, y: 5))
        XCTAssertEqual(m.range?.start, CellPos(col: 2, row: 100))
    }

    func testDraggingTheStartHandle() {
        let m = model()
        _ = m.selectWord(at: CGPoint(x: 72, y: 30), word: word)
        m.drag(.start, to: CGPoint(x: 2, y: 30))
        XCTAssertEqual(m.range, SelectionRange(start: CellPos(col: 0, row: 101), end: CellPos(col: 10, row: 101)))
    }

    func testSlowFingerDragOnTheEndHandleExtendsFrameByFrame() {
        // M101 gesture shape: down on the handle, rest, then many small
        // moves. Touch-down alone must not touch the selection.
        let m = model()
        _ = m.selectWord(at: CGPoint(x: 72, y: 30), word: word)
        let before = m.range
        let handle = m.handleHit(at: m.handleAnchor(.end)!)
        XCTAssertEqual(handle, .end)
        XCTAssertEqual(m.range, before)
        var p = m.handleAnchor(.end)!
        for _ in 0 ..< 60 {
            p.x += 2
            m.drag(.end, to: CGPoint(x: p.x, y: p.y - 10))
        }
        XCTAssertEqual(m.range?.start, CellPos(col: 6, row: 101))
        XCTAssertEqual(m.range?.end, CellPos(col: 22, row: 101)) // anchor x 110 + 120 pt = boundary 23
    }

    func testHighlightRectsSpanRowsAndClipToTheViewport() {
        let m = model()
        m.range = SelectionRange(start: CellPos(col: 30, row: 98), end: CellPos(col: 4, row: 102))
        let rects = m.highlightRects()
        XCTAssertEqual(rects, [
            CGRect(x: 0, y: 0, width: 400, height: 20),  // row 100: continues from scrollback
            CGRect(x: 0, y: 20, width: 400, height: 20), // row 101
            CGRect(x: 0, y: 40, width: 50, height: 20)   // row 102: up to col 4 inclusive
        ])
        m.range = SelectionRange(start: CellPos(col: 2, row: 101), end: CellPos(col: 4, row: 101))
        XCTAssertEqual(m.highlightRects(), [CGRect(x: 20, y: 20, width: 30, height: 20)])
        m.range = SelectionRange(start: CellPos(col: 2, row: 10), end: CellPos(col: 4, row: 11))
        XCTAssertEqual(m.highlightRects(), [])
    }

    func testHandleAnchorsAndHitTargetsAreAtLeast44Points() {
        let m = model()
        m.range = SelectionRange(start: CellPos(col: 2, row: 101), end: CellPos(col: 4, row: 101))
        XCTAssertEqual(m.handleAnchor(.start), CGPoint(x: 20, y: 20))
        XCTAssertEqual(m.handleAnchor(.end), CGPoint(x: 50, y: 40))
        XCTAssertEqual(m.handleHit(at: CGPoint(x: 20 - 21, y: 20 + 21)), .start)
        XCTAssertEqual(m.handleHit(at: CGPoint(x: 50 + 21, y: 40 - 21)), .end)
        XCTAssertNil(m.handleHit(at: CGPoint(x: 200, y: 150)))
        m.range = nil
        XCTAssertNil(m.handleAnchor(.start))
        XCTAssertNil(m.handleHit(at: CGPoint(x: 20, y: 20)))
    }

    func testHandleOutsideTheViewportHasNoAnchor() {
        let m = model()
        m.range = SelectionRange(start: CellPos(col: 2, row: 50), end: CellPos(col: 4, row: 101))
        XCTAssertNil(m.handleAnchor(.start))
        XCTAssertNotNil(m.handleAnchor(.end))
    }

    func testHandleFrameInAViewportSmallerThanItsHitTargetDoesNotTrap() {
        // M64: landscape + keyboard can leave a terminal under 44 pt tall.
        let m = model(rows: 1)
        m.range = SelectionRange(start: CellPos(col: 2, row: 100), end: CellPos(col: 4, row: 100))
        let tiny = CGSize(width: 400, height: 20)
        let start = m.handleFrame(.start, in: tiny)
        let end = m.handleFrame(.end, in: tiny)
        XCTAssertNotNil(start)
        XCTAssertNotNil(end)
        XCTAssertEqual(start?.size, CGSize(width: 44, height: 44))
        XCTAssertEqual(start?.midY, 10) // centred in the too-short axis
        XCTAssertEqual(end?.midY, 10)
        let zero = m.handleFrame(.end, in: .zero)
        XCTAssertEqual(zero?.midX, 0)
        XCTAssertEqual(zero?.midY, 0)
        XCTAssertEqual(SelectionModel.safeClamp(5, min: 22, max: -2), 10)
        XCTAssertEqual(SelectionModel.safeClamp(5, min: 22, max: 100), 22)
    }

    func testGeometryUpdatesReclampExistingSelections() {
        let m = model()
        m.range = SelectionRange(start: CellPos(col: 30, row: 101), end: CellPos(col: 39, row: 101))
        m.geometry = GridGeometry(cellWidth: 10, cellHeight: 20, cols: 20, rows: 10)
        XCTAssertEqual(m.highlightRects(), [CGRect(x: 190, y: 20, width: 10, height: 20)])
        XCTAssertEqual(m.handleAnchor(.end), CGPoint(x: 200, y: 40))
    }
}
