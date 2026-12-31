import XCTest
@testable import TerminalUI

/// TF-239 §1.4.3: the cursor-anchored window of a taller grid shown inside a
/// shorter view. P1-1 lands only the plumbing, so the identity case
/// (`gridRows <= visibleRows`) must give `windowTop == 0`.
final class ViewportWindowTests: XCTestCase {
    private func window(gridRows: Int, visibleRows: Int, scrollbackRows: Int = 0,
                        cursorRow: Int, contentBottomRow: Int) -> ViewportWindow {
        ViewportWindow(gridRows: gridRows, visibleRows: visibleRows, scrollbackRows: scrollbackRows,
                       cursorRow: cursorRow, contentBottomRow: contentBottomRow)
    }

    func testWindowTopIsZeroWhenGridFitsVisible() {
        let exact = window(gridRows: 24, visibleRows: 24, cursorRow: 23, contentBottomRow: 23)
        XCTAssertEqual(exact.windowTop, 0)
        XCTAssertEqual(exact.shownRows, 24)
        XCTAssertEqual(exact.maxTopRow, 0)
        let identity = exact.map(displayTop: 0)
        XCTAssertEqual(identity.ghosttyOffset, 0)
        XCTAssertEqual(identity.shiftRows, 0, "identity: no window, so nothing is shifted")

        let shorter = window(gridRows: 12, visibleRows: 24, scrollbackRows: 5, cursorRow: 0, contentBottomRow: 5)
        XCTAssertEqual(shorter.windowTop, 0)
        XCTAssertEqual(shorter.shownRows, 12)
        XCTAssertEqual(shorter.maxTopRow, 5)

        let unoccluded = window(gridRows: 24, visibleRows: 24, scrollbackRows: 40, cursorRow: 23, contentBottomRow: 23)
        XCTAssertEqual(unoccluded.windowTop, 0)
        XCTAssertEqual(unoccluded.maxTopRow, 40, "unoccluded: the window adds nothing to the scrollback")
        let history = unoccluded.map(displayTop: 7)
        XCTAssertEqual(history.ghosttyOffset, 7, "identity: the offset scrolls ghostty, not the window")
        XCTAssertEqual(history.shiftRows, 0)
    }

    func testWindowTopKeepsCursorAndContentBottomVisible() {
        struct Row {
            let name: String
            let grid: Int
            let visible: Int
            let cursor: Int
            let bottom: Int
            let top: Int
        }
        let cases = [
            Row(name: "grid fits exactly", grid: 24, visible: 24, cursor: 10, bottom: 12, top: 0),
            Row(name: "grid smaller than the view", grid: 18, visible: 24, cursor: 17, bottom: 17, top: 0),
            Row(name: "short content stays top aligned", grid: 30, visible: 20, cursor: 5, bottom: 5, top: 0),
            Row(name: "cursor below the fold", grid: 30, visible: 20, cursor: 25, bottom: 25, top: 6),
            Row(name: "cursor at the last row", grid: 30, visible: 20, cursor: 29, bottom: 29, top: 10),
            Row(name: "content bottom beyond the cursor", grid: 30, visible: 20, cursor: 20, bottom: 24, top: 5),
            Row(name: "content bottom above the cursor", grid: 30, visible: 20, cursor: 25, bottom: 10, top: 6),
            Row(name: "cursor at the top of a full grid", grid: 30, visible: 20, cursor: 0, bottom: 29, top: 0),
            Row(name: "one hidden row", grid: 21, visible: 20, cursor: 20, bottom: 20, top: 1),
            Row(name: "cursor just below the first window", grid: 30, visible: 20, cursor: 21, bottom: 29, top: 10),
            Row(name: "cursor exactly at the visible bottom", grid: 30, visible: 20, cursor: 19, bottom: 19, top: 0),
            Row(name: "content bottom at the grid end", grid: 25, visible: 20, cursor: 22, bottom: 22, top: 3),
        ]
        XCTAssertEqual(cases.count, 12)
        for c in cases {
            let window = window(gridRows: c.grid, visibleRows: c.visible, cursorRow: c.cursor,
                                contentBottomRow: c.bottom)
            XCTAssertEqual(window.windowTop, c.top, c.name)
            XCTAssertGreaterThanOrEqual(window.windowTop, 0, c.name)
            XCTAssertLessThanOrEqual(window.windowTop, max(c.grid - c.visible, 0), c.name)
            // The cursor is always inside the window.
            XCTAssertGreaterThanOrEqual(c.cursor - window.windowTop, 0, c.name)
            XCTAssertLessThan(c.cursor - window.windowTop, window.shownRows, c.name)
            // The content bottom is inside the window whenever the cursor does
            // not clamp the window above it (the cursor has priority).
            if c.bottom <= c.cursor {
                XCTAssertLessThan(c.bottom - window.windowTop, window.shownRows, c.name)
            }
        }
    }

    func testMapDisplayTopSplitsWindowZoneAndHistory() {
        let window = self.window(gridRows: 30, visibleRows: 20, scrollbackRows: 10, cursorRow: 29, contentBottomRow: 29)
        XCTAssertEqual(window.windowTop, 10)
        XCTAssertEqual(window.maxTopRow, 20)
        XCTAssertEqual(window.shownRows, 20)

        let table: [(displayTop: Int, ghosttyOffset: Int, shiftRows: Int)] = [
            (displayTop: -3, ghosttyOffset: 0, shiftRows: 0),
            (displayTop: 0, ghosttyOffset: 0, shiftRows: 0),
            (displayTop: 9, ghosttyOffset: 9, shiftRows: 0),
            (displayTop: 10, ghosttyOffset: 10, shiftRows: 0),
            (displayTop: 11, ghosttyOffset: 10, shiftRows: 1),
            (displayTop: 15, ghosttyOffset: 10, shiftRows: 5),
            (displayTop: 20, ghosttyOffset: 10, shiftRows: 10),
            (displayTop: 25, ghosttyOffset: 10, shiftRows: 10),
        ]
        for row in table {
            let mapped = window.map(displayTop: row.displayTop)
            XCTAssertEqual(mapped.ghosttyOffset, row.ghosttyOffset, "displayTop \(row.displayTop)")
            XCTAssertEqual(mapped.shiftRows, row.shiftRows, "displayTop \(row.displayTop)")
        }
        let atBottom = window.map(displayTop: window.maxTopRow)
        XCTAssertEqual(atBottom.ghosttyOffset, 10)
        XCTAssertEqual(atBottom.shiftRows, 10)
    }
}
