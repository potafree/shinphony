import CoreGraphics
import TerminalCore
import XCTest
@testable import TerminalUI

final class SelectionMenuTests: XCTestCase {
    func testInsideEdgeBandClampsBothEndsAndShortViewport() {
        XCTAssertEqual(SelectionHandleScroll.edgeBandRequest(pointY: 1, viewportHeight: 200, viewportTopRow: 1, maxTopRow: 10), -1)
        XCTAssertEqual(SelectionHandleScroll.edgeBandRequest(pointY: 199, viewportHeight: 200, viewportTopRow: 9, maxTopRow: 10), 1)
        XCTAssertEqual(SelectionHandleScroll.edgeBandRequest(pointY: 199, viewportHeight: 200, viewportTopRow: 10, maxTopRow: 10), 0)
        XCTAssertEqual(SelectionHandleScroll.edgeBandRequest(pointY: 10, viewportHeight: 20, viewportTopRow: 5, maxTopRow: 10), 0)
    }

    func testMenuShowsCopySelectAllPasteAndCleanUpNoOpenOnText() {
        let items = SelectionMenu.items(for: SelectionMenuContext(hasSelection: true, selectionIsMultiRow: false, clipboardHasText: true, hasLink: false))
        XCTAssertEqual(items, [.copy, .selectAll, .paste, .cleanUpAndCopy])
        XCTAssertEqual(items.last, .cleanUpAndCopy)
    }

    func testMenuCopyAsOneLineOnlyForMultiRowSelections() {
        let single = SelectionMenu.items(for: SelectionMenuContext(hasSelection: true, selectionIsMultiRow: false, clipboardHasText: false, hasLink: false))
        XCTAssertFalse(single.contains(.copyAsOneLine))
        XCTAssertFalse(single.contains(.paste))
        let multi = SelectionMenu.items(for: SelectionMenuContext(hasSelection: true, selectionIsMultiRow: true, clipboardHasText: true, hasLink: false))
        XCTAssertEqual(multi, [.copy, .copyAsOneLine, .selectAll, .paste, .cleanUpAndCopy])
    }

    func testMenuOffersOpenForLinkAndPathOnlySelectionHasNone() {
        let linked = SelectionMenu.items(for: SelectionMenuContext(hasSelection: true, selectionIsMultiRow: false, clipboardHasText: false, hasLink: true))
        XCTAssertTrue(linked.contains(.open))
        let pathOnly = SelectionMenu.items(for: SelectionMenuContext(hasSelection: true, selectionIsMultiRow: false, clipboardHasText: false, hasLink: false))
        XCTAssertFalse(pathOnly.contains(.open))
    }

    /// F1 (#751): without a selection (a long press on blank space) the menu is Paste and Select All.
    func testMenuWithoutSelectionOffersPasteAndSelectAll() {
        XCTAssertEqual(SelectionMenu.items(for: SelectionMenuContext(hasSelection: false, selectionIsMultiRow: false, clipboardHasText: true, hasLink: false)), [.paste, .selectAll])
        XCTAssertEqual(SelectionMenu.items(for: SelectionMenuContext(hasSelection: false, selectionIsMultiRow: false, clipboardHasText: false, hasLink: false)), [.selectAll])
    }

    func testMenuWaitsForLiftAndHidesDuringHandleDrag() {
        var presentation = SelectionPresentation()
        presentation.fingerDown()
        XCTAssertEqual(presentation.visibility, .loupe)
        presentation.fingerUp(hasSelection: true)
        XCTAssertEqual(presentation.visibility, .menu)
        presentation.handleDragBegan()
        XCTAssertEqual(presentation.visibility, .loupe)
        presentation.handleDragEnded(hasSelection: true)
        XCTAssertEqual(presentation.visibility, .menu)
        presentation.selectionCleared()
        XCTAssertEqual(presentation.visibility, .hidden)
        presentation.fingerDown()
        presentation.fingerUp(hasSelection: false)
        XCTAssertEqual(presentation.visibility, .hidden)
    }

    func testMenuSitsSixPointsAboveSelectionClampedToMargin() {
        let container = CGSize(width: 390, height: 844)
        let selection = CGRect(x: 100, y: 300, width: 160, height: 20)
        let frame = SelectionMenuGeometry.menuFrame(menuSize: CGSize(width: 320, height: 44), selectionRect: selection, containerSize: container)
        XCTAssertEqual(frame.maxY, selection.minY - 6, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(frame.minX, 8)
        XCTAssertLessThanOrEqual(frame.maxX, container.width - 8)

        let nearTop = CGRect(x: 10, y: 20, width: 80, height: 20)
        let below = SelectionMenuGeometry.menuFrame(menuSize: CGSize(width: 200, height: 44), selectionRect: nearTop, containerSize: container)
        XCTAssertEqual(below.minY, nearTop.maxY + 6, accuracy: 0.001)
        XCTAssertEqual(below.minX, 8, accuracy: 0.001)
    }

    func testLoupeShownWhileFingerDown() {
        var presentation = SelectionPresentation()
        XCTAssertEqual(presentation.visibility, .hidden)
        presentation.fingerDown()
        XCTAssertEqual(presentation.visibility, .loupe)
        presentation.fingerUp(hasSelection: false)
        XCTAssertEqual(presentation.visibility, .hidden)
    }

    func testDraggingHandleAboveTopEdgeRequestsScrollIntoHistory() {
        let model = SelectionModel(geometry: GridGeometry(cellWidth: 10, cellHeight: 20, cols: 40, rows: 6), viewportTopRow: 100)
        model.range = SelectionRange(start: CellPos(col: 0, row: 101), end: CellPos(col: 4, row: 101))
        let scroll = SelectionHandleScroll.scrollRequest(pointY: -30, viewportHeight: 120, viewportTopRow: 100)
        XCTAssertEqual(scroll, -2)
        XCTAssertEqual(SelectionHandleScroll.scrollRequest(pointY: 60, viewportHeight: 120, viewportTopRow: 100), 0)
        model.drag(.start, to: CGPoint(x: 5, y: -30))
        XCTAssertEqual(model.range?.start.row, 100)
    }

    func testLongPressSelectsLocallyEvenWhenAppReportsMouse() {
        XCTAssertTrue(SelectionGesturePolicy.longPressIsLocal(mouseReportingEnabled: true))
        XCTAssertTrue(SelectionGesturePolicy.longPressIsLocal(mouseReportingEnabled: false))
    }

    func testGhosttyLongPressSelectsAndTintsWord() throws {
        let terminal = try Terminal(cols: 40, rows: 5, scrollbackLines: 100)
        terminal.writeString("/srv/app/x.png and more\r\n")
        let model = SelectionModel(geometry: GridGeometry(cellWidth: 10, cellHeight: 20, cols: 40, rows: 5), viewportTopRow: 0)
        let selected = model.selectWord(at: CGPoint(x: 65, y: 10)) { pos in
            guard pos.row == 0 else { return nil }
            return SelectionRange(start: CellPos(col: 0, row: 0), end: CellPos(col: 13, row: 0))
        }
        XCTAssertTrue(selected)
        XCTAssertEqual(try terminal.text(model.range), "/srv/app/x.png")
        try terminal.setSelection(model.range)
        XCTAssertEqual(model.highlightRects().count, 1)
    }

    func testTapDismissalConsumesTapThenNextTapActsAndCancelExactlyOnce() {
        var tracker = SelectionDismissalTracker()
        tracker.selectionBecameActive()
        XCTAssertEqual(tracker.tap(), .consumedDismissingSelection)
        XCTAssertFalse(tracker.hasSelection)
        XCTAssertEqual(tracker.tap(), .act)
        tracker.selectionBecameActive()
        XCTAssertEqual(tracker.cancel(), [1])
        XCTAssertEqual(tracker.cancel(), [])
        XCTAssertEqual(tracker.endSelection(), [])
    }

    func testWheelBreaksDoubleClickSequence() {
        var tracker = SelectionDismissalTracker()
        XCTAssertEqual(tracker.tap(), .act)
        tracker.wheelScrolled()
        XCTAssertEqual(tracker.tap(), .act)
        XCTAssertTrue(tracker.doubleClickPending)
        XCTAssertEqual(tracker.tap(), .selectWord)
    }

    func testTinyViewportHandlesRenderWithoutThrowing() {
        for size in [CGSize(width: 30, height: 10), CGSize(width: 30, height: 30), CGSize(width: 43, height: 43), CGSize(width: 400, height: 800)] {
            let model = SelectionModel(geometry: GridGeometry(cellWidth: 10, cellHeight: 20, cols: 40, rows: 1), viewportTopRow: 0)
            model.range = SelectionRange(start: CellPos(col: 1, row: 0), end: CellPos(col: 4, row: 0))
            XCTAssertNotNil(model.handleFrame(.start, in: size), "\(size)")
            XCTAssertNotNil(model.handleFrame(.end, in: size), "\(size)")
        }
    }

    func testRotatingWithSelectionToShortViewportDoesNotThrow() {
        let model = SelectionModel(geometry: GridGeometry(cellWidth: 10, cellHeight: 20, cols: 80, rows: 24), viewportTopRow: 0)
        model.range = SelectionRange(start: CellPos(col: 1, row: 2), end: CellPos(col: 4, row: 2))
        model.geometry = GridGeometry(cellWidth: 10, cellHeight: 20, cols: 80, rows: 3)
        XCTAssertNotNil(model.handleFrame(.start, in: CGSize(width: 800, height: 30)))
        model.geometry = GridGeometry(cellWidth: 10, cellHeight: 20, cols: 40, rows: 24)
        XCTAssertNotNil(model.handleFrame(.end, in: CGSize(width: 400, height: 800)))
    }

    func testZeroHeightTerminalKeepsHandlesCentredWithoutThrowing() {
        let model = SelectionModel(geometry: GridGeometry(cellWidth: 10, cellHeight: 20, cols: 40, rows: 1), viewportTopRow: 0)
        model.range = SelectionRange(start: CellPos(col: 1, row: 0), end: CellPos(col: 4, row: 0))
        let frame = model.handleFrame(.start, in: CGSize(width: 20, height: 1))
        XCTAssertNotNil(frame)
        XCTAssertEqual(model.handleFrame(.start, in: .zero)?.midY, 0)
    }

    func testLongPressAfterResizeSelectsWordUnderFinger() {
        let model = SelectionModel(geometry: GridGeometry(cellWidth: 10, cellHeight: 20, cols: 33, rows: 26), viewportTopRow: 60)
        func word(_ pos: CellPos) -> SelectionRange? {
            SelectionRange(start: CellPos(col: 6, row: pos.row), end: CellPos(col: 12, row: pos.row))
        }
        model.geometry = GridGeometry(cellWidth: 10, cellHeight: 20, cols: 53, rows: 16)
        model.viewportTopRow = 70
        XCTAssertTrue(model.selectWord(at: CGPoint(x: 95, y: 30), word: word))
        XCTAssertEqual(model.range?.start, CellPos(col: 6, row: 71))
        XCTAssertEqual(model.cell(at: CGPoint(x: 95, y: 30)), CellPos(col: 9, row: 71))
    }

    func testHandlesFollowSelectionThroughHeightChange() {
        let model = SelectionModel(geometry: GridGeometry(cellWidth: 10, cellHeight: 20, cols: 33, rows: 26), viewportTopRow: 0)
        model.range = SelectionRange(start: CellPos(col: 6, row: 18), end: CellPos(col: 12, row: 18))
        XCTAssertEqual(model.handleAnchor(.start), CGPoint(x: 60, y: 360))
        model.geometry = GridGeometry(cellWidth: 10, cellHeight: 20, cols: 33, rows: 16)
        model.viewportTopRow = 10
        XCTAssertEqual(model.handleAnchor(.start), CGPoint(x: 60, y: 160))
        XCTAssertEqual(model.handleAnchor(.end), CGPoint(x: 130, y: 180))
        model.geometry = GridGeometry(cellWidth: 10, cellHeight: 20, cols: 33, rows: 26)
        model.viewportTopRow = 0
        XCTAssertEqual(model.handleAnchor(.start), CGPoint(x: 60, y: 360))
    }
}
