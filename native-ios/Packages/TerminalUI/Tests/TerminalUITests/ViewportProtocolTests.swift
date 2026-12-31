import CoreGraphics
import Foundation
import TerminalCore
import XCTest
@testable import TerminalUI

final class ViewportProtocolTests: XCTestCase {
    private final class Box {
        var writes: [String] = []
    }

    private func make(cols: Int = 20, rows: Int = 5) throws -> (TerminalController, Terminal, Box) {
        let terminal = try Terminal(cols: cols, rows: rows, cellWidth: 16, cellHeight: 34, scrollbackLines: 1000)
        let controller = try TerminalController(terminal: terminal, cellPixelWidth: 16, cellPixelHeight: 34, scale: 2)
        _ = controller.layout(viewSize: CGSize(width: Double(cols) * 8, height: Double(rows) * 17))
        controller.contentLaidOut()
        let box = Box()
        controller.onSend = { box.writes.append(String(decoding: $0, as: UTF8.self)) }
        return (controller, terminal, box)
    }

    private func lines(_ prefix: String, _ count: Int) -> Data {
        Data((0 ..< count).map { "\(prefix)-\($0)\r\n" }.joined().utf8)
    }

    private func scrollUp(_ c: TerminalController, rows: Int) {
        let offset = c.scrollGeometry.maxOffset - Double(rows) * Double(c.cellSize.height)
        c.follow.userBeganDragging()
        c.follow.didScroll(offset: offset)
        _ = c.applyScroll(offset: offset)
        c.follow.userEndedDragging(offset: offset, willDecelerate: false, targetOffset: offset)
    }

    func testEveryAutomaticReplyReachesTheRawSink() throws {
        let (c, _, box) = try make()
        c.feed(Data("\u{1B}[c\u{1B}[>c\u{1B}[5n\u{1B}[6n\u{1B}[18t".utf8))
        XCTAssertEqual(box.writes.count, 5)
        c.forwardsQueryReplies = false
        c.feed(Data("\u{1B}[c\u{1B}[>c\u{1B}[5n\u{1B}[6n\u{1B}[18t".utf8))
        XCTAssertEqual(box.writes.count, 5)
    }

    func testACursorPositionReportIsOneBasedRelativeToTheMarginInOriginMode() throws {
        let (c, _, box) = try make(cols: 20, rows: 10)
        c.feed(Data("abc\r\ndef\u{1B}[6n".utf8))
        XCTAssertEqual(box.writes, ["\u{1B}[2;4R"])
        box.writes.removeAll()
        c.feed(Data("\u{1B}[2;6r\u{1B}[?6h\u{1B}[1;1H\u{1B}[6n".utf8))
        XCTAssertEqual(box.writes, ["\u{1B}[1;1R"])
        box.writes.removeAll()
        c.feed(Data("\u{1B}[?6l\u{1B}[4;4H\u{1B}[6n".utf8))
        XCTAssertEqual(box.writes, ["\u{1B}[4;4R"])
    }

    func testAReenteredTabLandsAtTheBottomAfterNewOutputWhateverItsFollowState() throws {
        for follow in [false, true] {
            let (c, t, _) = try make()
            c.feed(lines("line", 250))
            c.contentLaidOut()
            if !follow { scrollUp(c, rows: 12) }
            XCTAssertEqual(c.follow.isFollowing, follow)
            c.didHide()
            c.feed(lines("background", 50))
            c.contentLaidOut()
            XCTAssertTrue(c.didReturn(), "new output while hidden")
            c.contentLaidOut()
            XCTAssertEqual(c.contentOffsetForCurrentViewport(), c.scrollGeometry.maxOffset)
            XCTAssertTrue(t.viewportAtBottom)
            XCTAssertTrue(c.follow.isFollowing)
            XCTAssertEqual(c.feed(lines("live", 3)), .snapToBottom)
        }
    }

    func testAReenteredTabWithoutNewOutputKeepsItsPlace() throws {
        let (c, t, _) = try make()
        c.feed(lines("line", 250))
        c.contentLaidOut()
        scrollUp(c, rows: 12)
        let before = c.contentOffsetForCurrentViewport()
        let topText = try t.rowText(t.scrollbar().offset)
        c.didHide()
        XCTAssertFalse(c.didReturn())
        XCTAssertEqual(c.contentOffsetForCurrentViewport(), before)
        XCTAssertEqual(try t.rowText(t.scrollbar().offset), topText)
        XCTAssertFalse(c.follow.isFollowing)
    }

    func testMainAndAlternateBuffersHaveIndependentViewportSnapshots() throws {
        let (c, t, _) = try make()
        c.feed(lines("line", 250))
        c.contentLaidOut()
        scrollUp(c, rows: 12)
        let before = c.contentOffsetForCurrentViewport()
        let topText = try t.rowText(t.scrollbar().offset)
        c.feed(Data("\u{1B}[?1049hfull screen".utf8))
        c.contentLaidOut()
        XCTAssertEqual(c.contentOffsetForCurrentViewport(), 0)
        c.feed(Data("\u{1B}[?1049l".utf8))
        c.contentLaidOut()
        XCTAssertEqual(c.contentOffsetForCurrentViewport(), before)
        XCTAssertEqual(try t.rowText(t.scrollbar().offset), topText)
        c.feed(Data("\r\nmore normal output".utf8))
        c.contentLaidOut()
        XCTAssertEqual(c.contentOffsetForCurrentViewport(), before)
    }

    func testClearingHistoryWhileHiddenClampsTheRestoredViewport() throws {
        let (c, _, _) = try make()
        c.feed(lines("line", 250))
        c.contentLaidOut()
        scrollUp(c, rows: 12)
        c.feed(Data("\u{1B}[3J".utf8))
        c.contentLaidOut()
        let offset = c.contentOffsetForCurrentViewport()
        XCTAssertGreaterThanOrEqual(offset, 0)
        XCTAssertLessThanOrEqual(offset, c.scrollGeometry.maxOffset)
    }

    func testAResizePassesTheCellSizeInPixelsToTheTerminal() throws {
        let (c, _, box) = try make()
        c.feed(Data("\u{1B}[16t".utf8))
        XCTAssertEqual(box.writes, ["\u{1B}[6;34;16t"])
        box.writes.removeAll()
        c.setCellPixelSize(width: 20, height: 40, scale: 2)
        c.feed(Data("\u{1B}[16t".utf8))
        XCTAssertEqual(box.writes, ["\u{1B}[6;40;20t"])
    }

    func testAFlingBackToTheBottomFollowsOutputAgain() throws {
        let (c, t, _) = try make()
        c.feed(lines("line", 100))
        c.contentLaidOut()
        scrollUp(c, rows: 20)
        XCTAssertFalse(c.follow.isFollowing)
        let up = c.scrollGeometry.maxOffset - 20 * Double(c.cellSize.height)
        let bottom = c.scrollGeometry.maxOffset
        c.follow.userBeganDragging()
        c.follow.didScroll(offset: up + 10)
        _ = c.applyScroll(offset: up + 10)
        c.follow.userEndedDragging(offset: up + 10, willDecelerate: true, targetOffset: bottom)
        c.follow.didScroll(offset: bottom + 30)
        _ = c.applyScroll(offset: bottom + 30)
        c.follow.didScroll(offset: bottom)
        _ = c.applyScroll(offset: bottom)
        _ = c.follow.didEndDecelerating(offset: bottom)
        XCTAssertEqual(c.feed(lines("new", 3)), .snapToBottom)
        XCTAssertTrue(c.follow.isFollowing)
        XCTAssertTrue(t.viewportAtBottom)
    }
}
