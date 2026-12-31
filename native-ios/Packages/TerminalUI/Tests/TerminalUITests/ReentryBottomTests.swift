import CoreGraphics
import Foundation
import TerminalCore
import XCTest
@testable import TerminalUI

/// #494 parity (flutter_test/claude_attach_bottom_test.dart): an attach that
/// replays history, clears and redraws, and a session re-entered after a
/// visit that scrolled up, all land at the bottom and keep following.
final class ReentryBottomTests: XCTestCase {
    private let cols = 40
    private let rows = 24

    private func make() throws -> TerminalController {
        let terminal = try Terminal(cols: cols, rows: rows, cellWidth: 16, cellHeight: 34, scrollbackLines: 10000)
        let controller = try TerminalController(terminal: terminal, cellPixelWidth: 16, cellPixelHeight: 34, scale: 2)
        layout(controller, rows: rows)
        return controller
    }

    private func layout(_ c: TerminalController, rows: Int) {
        c.layout(viewSize: CGSize(width: Double(cols) * 8, height: Double(rows) * 17))
        c.contentLaidOut()
    }

    private func history(_ count: Int, _ tag: String) -> Data {
        Data((0 ..< count).map { "\(tag)-\($0)\r\n" }.joined().utf8)
    }

    private func clearAndRedraw(_ c: TerminalController) -> Data {
        let redraw = (0 ..< c.terminal.rows - 1).map { "redraw-\($0)" }.joined(separator: "\r\n")
        return Data("\u{1B}[2J\u{1B}[3J\u{1B}[H\(redraw)".utf8)
    }

    private func feed(_ c: TerminalController, _ data: Data) {
        c.feed(data)
        c.contentLaidOut()
    }

    private func assertAtBottom(_ c: TerminalController, _ step: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(c.contentOffsetForCurrentViewport(), c.scrollGeometry.maxOffset, accuracy: 0.5,
                       "\(step): offset", file: file, line: line)
        XCTAssertTrue(c.terminal.viewportAtBottom, "\(step): viewport", file: file, line: line)
        XCTAssertTrue(c.follow.isFollowing, "\(step): following", file: file, line: line)
    }

    func testAClaudeCodeAttachLandsAndStaysAtTheBottom() throws {
        let c = try make()
        feed(c, history(2000, "history"))
        assertAtBottom(c, "after 2000 lines of history")
        feed(c, clearAndRedraw(c))
        assertAtBottom(c, "after clear + redraw")
        _ = try c.captureFrame()
        feed(c, Data("\r\n".utf8) + history(300, "transcript"))
        assertAtBottom(c, "after transcript replay")
        _ = try c.captureFrame()
        layout(c, rows: rows - 10)
        XCTAssertEqual(c.terminal.rows, rows - 10)
        assertAtBottom(c, "after rows -10")
        layout(c, rows: rows)
        XCTAssertEqual(c.terminal.rows, rows)
        assertAtBottom(c, "after rows +10")
        XCTAssertEqual(c.feed(history(20, "live")), .snapToBottom)
        c.contentLaidOut()
        assertAtBottom(c, "new output still followed")
    }

    func testATranscriptReplayedFrameByFrameAfterTheClearStaysAtTheBottom() throws {
        let c = try make()
        feed(c, history(2000, "history"))
        assertAtBottom(c, "after 2000 lines of history")
        feed(c, clearAndRedraw(c))
        _ = try c.captureFrame()
        assertAtBottom(c, "one frame after clear + redraw")
        for chunk in 0 ..< 40 {
            feed(c, Data("\r\n".utf8) + history(20, "transcript-\(chunk)"))
            _ = try c.captureFrame()
            assertAtBottom(c, "transcript chunk \(chunk)")
        }
    }

    func testReenteringASessionScrolledUpInAPreviousVisitLandsAtTheBottom() throws {
        let c = try make()
        feed(c, history(500, "history"))
        let up = c.scrollGeometry.maxOffset - 600
        c.follow.userBeganDragging()
        c.follow.didScroll(offset: up)
        c.applyScroll(offset: up)
        c.follow.userEndedDragging(offset: up, willDecelerate: false, targetOffset: up)
        XCTAssertLessThan(c.contentOffsetForCurrentViewport(), c.scrollGeometry.maxOffset - 1)
        XCTAssertFalse(c.follow.isFollowing)

        c.didHide()
        feed(c, history(5, "away"))
        XCTAssertTrue(c.didReturn())
        c.contentLaidOut()
        assertAtBottom(c, "after re-entering")
        XCTAssertEqual(c.feed(history(5, "live")), .snapToBottom)
        c.contentLaidOut()
        assertAtBottom(c, "output after re-entering is followed")
    }
}
