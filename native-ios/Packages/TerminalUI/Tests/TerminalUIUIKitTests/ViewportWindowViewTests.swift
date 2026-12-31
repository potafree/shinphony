#if canImport(UIKit)
import CoreGraphics
import CoreText
import TerminalCore
import TerminalRenderer
@testable import TerminalUI
import UIKit
import XCTest

/// TF-239 §1.5 d/d′: the viewport window's whole-row shift must reach every
/// coordinate site (hit tests, selection, handles, IME caret, accessibility,
/// scroll routing) through the one funnel, `contentOriginY`.
///
/// P1-1 lands only the plumbing: the seams force a shifted window before P1-2
/// turns on the grid latch.
@MainActor
final class ViewportWindowViewTests: XCTestCase {
    private let gridRows = 20
    private let cols = 40
    /// The window used by the shifted cases: grid rows 3 ... 19.
    private let windowTop = 3
    private let visibleRows = 17

    private func makeView() throws -> (TerminalView, Terminal) {
        let fonts = FontSet(font: CTFontCreateWithName("Menlo" as CFString, 26, nil))
        let terminal = try Terminal(cols: cols, rows: gridRows, cellWidth: fonts.metrics.cellWidth,
                                    cellHeight: fonts.metrics.cellHeight, scrollbackLines: 200)
        let view = try TerminalView(terminal: terminal, renderer: try TerminalRenderer(fonts: fonts), scale: 2)
        let size = CGSize(width: 16 + CGFloat(cols) * view.controller.cellSize.width,
                          height: CGFloat(gridRows) * view.controller.cellSize.height)
        view.frame = CGRect(origin: .zero, size: size)
        view.layoutIfNeeded()
        return (view, terminal)
    }

    /// Forces a grid taller than the view: `visibleRows` whole rows, shifted
    /// down by `windowTop` active rows.
    private func shift(_ view: TerminalView) {
        view.controller.visibleRowsOverrideForTesting = visibleRows
        view.controller.forcedWindowTopForTesting = windowTop
    }

    /// Fills the buffer and returns to the bottom, so `windowShiftRows == windowTop`.
    private func fill(_ view: TerminalView, lines: Int = 40) {
        view.feed(Data((0 ..< lines).map { "word \($0)" }.joined(separator: "\r\n").utf8))
    }

    private func gridRect(_ view: TerminalView, col: Int, gridRow: Int, span: Int = 1) -> CGRect {
        let cell = view.controller.cellSize
        return view.viewRect(CGRect(x: CGFloat(col) * cell.width, y: CGFloat(gridRow) * cell.height,
                                    width: CGFloat(span) * cell.width, height: cell.height))
    }

    func testCoordinateFunnelRoundTripsWithWindowShift() throws {
        let (view, _) = try makeView()
        shift(view)
        fill(view)
        XCTAssertEqual(view.controller.windowShiftRows, windowTop)
        XCTAssertEqual(view.controller.shownRows, visibleRows)

        let cell = view.controller.cellSize
        let rowH = cell.height
        for (col, localRow) in [(0, 0), (5, 7), (12, 10), (20, 16)] {
            let point = CGPoint(x: CGFloat(col) * cell.width + cell.width / 2,
                                y: CGFloat(localRow) * rowH + rowH / 2)
            let grid = view.gridPoint(point)
            let back = view.viewRect(point: grid)
            XCTAssertEqual(back.x, point.x, accuracy: 0.5, "col \(col)")
            XCTAssertEqual(back.y, point.y, accuracy: 0.5, "local row \(localRow)")
            XCTAssertEqual(grid.y / rowH, CGFloat(windowTop + localRow) + 0.5, accuracy: 0.01,
                           "the funnel maps into the window band, not the raw view row")
        }
    }

    func testSelectWordInShiftedWindowSelectsTappedRow() throws {
        let (view, terminal) = try makeView()
        shift(view)
        fill(view)
        // "word 39" is the last active row, window rows 3 ... 19.
        let bufferRow = terminal.scrollbackRows + gridRows - 1
        let tapped = gridRect(view, col: 0, gridRow: gridRows - 1, span: 5)
        view.handleLongPress(at: CGPoint(x: tapped.midX, y: tapped.midY))
        let range = try XCTUnwrap(view.controller.selection.range)
        XCTAssertEqual(range.start.row, bufferRow, "selection lands on the tapped shifted row")
        XCTAssertEqual(range.end.row, bufferRow)
    }

    func testHandlesAndUnderlinesFollowWindowShift() throws {
        let (view, terminal) = try makeView()
        shift(view)
        fill(view)
        let cell = view.controller.cellSize
        let bufferRow = terminal.scrollbackRows + 8
        let range = SelectionRange(start: CellPos(col: 0, row: bufferRow), end: CellPos(col: 3, row: bufferRow))
        view.controller.selection.range = range
        try terminal.setSelection(range)
        view.updateHandles()

        XCTAssertFalse(view.startHandle.isHidden)
        XCTAssertFalse(view.endHandle.isHidden)
        // The start anchor sits on the row's top edge, the end anchor on its
        // bottom edge; both move up by the window shift.
        let startMidY = CGFloat(8 - windowTop) * cell.height + CGFloat(view.currentInsets.top)
        let endMidY = CGFloat(9 - windowTop) * cell.height + CGFloat(view.currentInsets.top)
        let anchor = try XCTUnwrap(view.controller.selection.handleAnchor(.start))
        XCTAssertEqual(anchor.y, 8 * cell.height, accuracy: 0.5, "the selection stays in grid space")
        XCTAssertEqual(view.viewRect(point: anchor).y, startMidY, accuracy: 0.5)
        XCTAssertEqual(view.startHandle.frame.midY, startMidY, accuracy: 1)
        XCTAssertEqual(view.endHandle.frame.midY, endMidY, accuracy: 1)

        // A URL on the last window row gets its underline on the shifted row.
        let (urlView, urlTerminal) = try makeView()
        shift(urlView)
        let text = (0 ..< 20).map { "line \($0)" }.joined(separator: "\r\n") + "\r\nhttps://example.com/ii-infr"
        urlView.feed(Data(text.utf8))
        XCTAssertEqual(urlView.controller.windowShiftRows, windowTop)
        urlView.refreshLinkUnderlines()
        XCTAssertFalse(urlView.linkUnderlines.underlineRects.isEmpty)
        let urlGridRow = urlTerminal.rows - 1
        let expectedMinY = CGFloat(urlGridRow - windowTop) * cell.height + CGFloat(urlView.currentInsets.top)
        let rect = try XCTUnwrap(urlView.linkUnderlines.underlineRects.first)
        XCTAssertGreaterThanOrEqual(rect.minY, expectedMinY - 1)
        XCTAssertLessThanOrEqual(rect.minY, expectedMinY + cell.height)
    }

    func testImeCaretRectUsesWindowShift() throws {
        let (view, terminal) = try makeView()
        shift(view)
        fill(view)
        XCTAssertEqual(view.controller.windowShiftRows, windowTop)
        let cell = view.controller.cellSize
        let cursorRow = terminal.cursorScreenRow - terminal.scrollbackRows
        XCTAssertEqual(cursorRow, gridRows - 1)
        let caret = view.caretRectInView()
        XCTAssertEqual(caret.minY, CGFloat(cursorRow - windowTop) * cell.height + CGFloat(view.currentInsets.top),
                       accuracy: 0.5)
        XCTAssertEqual(caret.minX, CGFloat(terminal.cursorX) * cell.width + CGFloat(view.currentInsets.left),
                       accuracy: 0.5)

        // The cursor moves above the window: no geometry, no stale cell.
        view.feed(Data("\u{1B}[H".utf8))
        XCTAssertEqual(view.caretRectInView(), .zero)
    }

    /// #941 PR A (final-plan §2.1): with the cursor outside the shifted
    /// window, `caretRect(for:)` returns `.zero` again (Build 248, before
    /// bedfb569) and the IME anchor (`firstRect`) stays empty (TF-239 §1.4.5).
    func testCaretRectForReturnsZeroWhenCursorOutsideWindow() throws {
        let (view, _) = try makeView()
        shift(view)
        fill(view)
        view.feed(Data("\u{1B}[H".utf8))
        XCTAssertEqual(view.caretRectInView(), .zero)
        XCTAssertEqual(view.caretRect(for: view.endOfDocument), .zero)
        XCTAssertEqual(view.firstRect(for: view.textRange(from: view.endOfDocument, to: view.endOfDocument)!), .zero)
    }

    func testRowAccessibilityExcludesHiddenWindowRows() throws {
        let (view, terminal) = try makeView()
        shift(view)
        fill(view)
        view.outputAnnouncer.isVoiceOverRunning = { true }
        view.refreshRowAccessibility(dirtyBufferRows: [])

        let scrollback = terminal.scrollbackRows
        let shown = view.controller.shownRows
        XCTAssertEqual(shown, visibleRows)
        XCTAssertEqual(view.rowAccessibilityElements.count, shown, "only the window's rows are elements")
        let specs = view.rowAccessibilityCache.specs
        XCTAssertEqual(specs.count, terminal.rows)
        let visible = specs.filter { $0.viewRow >= windowTop && $0.viewRow < windowTop + shown }
        XCTAssertEqual(visible.count, shown)
        XCTAssertEqual(visible.first?.bufferRow, scrollback + windowTop)
        XCTAssertEqual(visible.last?.bufferRow, scrollback + windowTop + shown - 1)
        XCTAssertEqual(Double(try XCTUnwrap(visible.first).frame.minY), Double(view.currentInsets.top), accuracy: 0.5,
                       "the first window row sits at the top of the grid")
    }

    func testScrollThroughWindowZoneThenHistoryThenBottom() throws {
        let (view, terminal) = try makeView()
        shift(view)
        fill(view)
        let controller = view.controller
        let scrollback = terminal.scrollbackRows
        XCTAssertGreaterThan(scrollback, 5)
        let rowHeight = controller.scrollGeometry.rowHeight
        let maxTopRow = scrollback + windowTop
        XCTAssertEqual(controller.scrollGeometry.maxTopRow, maxTopRow)

        // Window zone: A from maxTopRow down to scrollback. Ghostty stays at
        // the bottom and the window shift falls one row at a time.
        for a in stride(from: maxTopRow, through: scrollback, by: -1) {
            _ = controller.applyScroll(offset: Double(a) * rowHeight)
            XCTAssertEqual(terminal.scrollbar().offset, scrollback, "A=\(a): ghostty stays at the bottom")
            XCTAssertEqual(controller.windowShiftRows, a - scrollback, "A=\(a)")
            XCTAssertEqual(controller.displayTop, a, "A=\(a)")
        }

        // History: below the window zone the ghostty offset follows A, no shift.
        for a in stride(from: scrollback - 1, through: max(scrollback - 3, 0), by: -1) {
            _ = controller.applyScroll(offset: Double(a) * rowHeight)
            XCTAssertEqual(terminal.scrollbar().offset, a, "A=\(a)")
            XCTAssertEqual(controller.windowShiftRows, 0, "A=\(a)")
            XCTAssertEqual(controller.displayTop, a, "A=\(a)")
        }

        controller.scrollToBottom()
        XCTAssertEqual(controller.displayTop, maxTopRow)
        XCTAssertEqual(controller.windowShiftRows, windowTop)
        XCTAssertEqual(controller.inRowOffset, 0)
    }
}
#endif
