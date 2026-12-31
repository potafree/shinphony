import CoreGraphics
import Foundation
import TerminalCore
import XCTest
@testable import TerminalUI

/// SP-15: the first paint of `hc attach` is only right when the PTY hc
/// attached at has the grid the view shows. The fixtures are real hc
/// output (`HcAttachPaintFixtures`); the view is an iPhone-like 44 x 40.
final class HcAttachFirstPaintTests: XCTestCase {
    private let cellPoints = CGSize(width: 8, height: 17)

    /// A terminal created at 80 x 24 (as the app does) and laid out to `cols` x `rows`.
    private func makeLaidOut(cols: Int, rows: Int) throws -> (TerminalController, Terminal, [(Int, Int)]) {
        let terminal = try Terminal(cols: 80, rows: 24, cellWidth: 16, cellHeight: 34, scrollbackLines: 1000)
        let controller = try TerminalController(terminal: terminal, cellPixelWidth: 16, cellPixelHeight: 34, scale: 2)
        var reported: [(Int, Int)] = []
        controller.onResize = { reported.append(($0, $1)) }
        controller.layout(viewSize: size(cols: cols, rows: rows))
        return (controller, terminal, reported)
    }

    private func size(cols: Int, rows: Int) -> CGSize {
        CGSize(width: CGFloat(cols) * cellPoints.width, height: CGFloat(rows) * cellPoints.height)
    }

    /// Text of each row of the active area.
    private func activeRows(_ t: Terminal) throws -> [String] {
        let top = t.totalRows - t.rows
        return try (0 ..< t.rows).map { try t.rowText(top + $0) }
    }

    /// The bug (tier B 2026-12-11): hc attached at 80 x 24 while the grid
    /// is 44 x 40. Its 76-column rows wrap, the absolute CUP lands on a
    /// wrapped row in the middle, the prompt is redrawn there, and the
    /// rows below it are stale.
    func testPaintForAnotherSizeLeavesAStaleRowBelowTheCursor() throws {
        let (c, t, _) = try makeLaidOut(cols: 44, rows: 40)
        XCTAssertEqual(t.cols, 44)
        c.feed(HcAttachPaintFixtures.paint80x24)
        let rows = try activeRows(t)
        XCTAssertEqual(t.cursorY, 7, "CUP row 8 from the 80-column paint")
        XCTAssertEqual(rows[7], "sp15$ ")
        let below = rows[(t.cursorY + 1)...].filter { !$0.isEmpty }
        XCTAssertFalse(below.isEmpty, "stale rows remain below the prompt: \(rows)")
    }

    /// The fix: hc attached at the grid size paints rows that fit, and the
    /// cursor ends on the prompt, the last row with text.
    func testPaintForTheGridSizeLeavesTheCursorOnThePrompt() throws {
        let (c, t, _) = try makeLaidOut(cols: 44, rows: 40)
        c.feed(HcAttachPaintFixtures.paint44x40)
        let rows = try activeRows(t)
        XCTAssertEqual(t.cursorY, 13)
        XCTAssertEqual(t.cursorX, 6)
        XCTAssertEqual(rows[13], "sp15$ ")
        XCTAssertEqual(rows[12], "t to be wider than forty columns")
        XCTAssertEqual(rows.lastIndex { !$0.isEmpty }, 13, "nothing below the prompt: \(rows)")
    }

    /// A source that opens at the reported grid needs a report even when
    /// the first layout happens to match the terminal's initial size.
    func testFirstLayoutReportsTheGridEvenWhenItMatchesTheTerminal() throws {
        let (c, _, first) = try makeLaidOut(cols: 80, rows: 24)
        XCTAssertEqual(first.map { [$0.0, $0.1] }, [[80, 24]])
        var again: [(Int, Int)] = []
        c.onResize = { again.append(($0, $1)) }
        c.layout(viewSize: size(cols: 80, rows: 24))
        XCTAssertTrue(again.isEmpty, "an unchanged grid is reported once")
        c.layout(viewSize: size(cols: 44, rows: 40))
        XCTAssertEqual(again.map { [$0.0, $0.1] }, [[44, 40]])
    }

    /// A layout pass with no size yet reports nothing and keeps the grid.
    func testLayoutWithoutASizeReportsNothing() throws {
        let terminal = try Terminal(cols: 80, rows: 24, cellWidth: 16, cellHeight: 34, scrollbackLines: 1000)
        let c = try TerminalController(terminal: terminal, cellPixelWidth: 16, cellPixelHeight: 34, scale: 2)
        var reported: [(Int, Int)] = []
        c.onResize = { reported.append(($0, $1)) }
        XCTAssertFalse(c.layout(viewSize: .zero))
        XCTAssertFalse(c.layout(viewSize: CGSize(width: 352, height: 0)))
        XCTAssertTrue(reported.isEmpty)
        XCTAssertNil(c.reportedGrid)
        XCTAssertEqual([terminal.cols, terminal.rows], [80, 24])
    }

    /// A grid the view reported is what `reportedGrid` returns, so a
    /// source created after the first layout can open at it.
    func testReportedGridIsTheLastGridSentToOnResize() throws {
        let (c, _, _) = try makeLaidOut(cols: 44, rows: 40)
        XCTAssertEqual(c.reportedGrid.map { [$0.cols, $0.rows] }, [44, 40])
    }
}
