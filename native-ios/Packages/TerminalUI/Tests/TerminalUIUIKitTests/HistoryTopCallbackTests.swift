#if canImport(UIKit)
import HostRender
import TerminalCore
import TerminalRenderer
@testable import TerminalUI
import UIKit
import XCTest

/// #898: `onReachedHistoryTop` fires once per user drag that reaches the top
/// of the local scrollback while not following; never for layout, replay or
/// programmatic offsets.
@MainActor
final class HistoryTopCallbackTests: XCTestCase {
    private let scale: CGFloat = 3

    private func makeView(lines: Int = 400) throws -> TerminalView {
        let fonts = try FontSet.bundled(.jetBrainsMono, pixelSize: 13 * scale)
        let renderer = try TerminalRenderer(fonts: fonts)
        let terminal = try Terminal(cols: 80, rows: 24, cellWidth: fonts.metrics.cellWidth,
                                    cellHeight: fonts.metrics.cellHeight, scrollbackLines: 5000)
        let view = try TerminalView(terminal: terminal, renderer: renderer, scale: scale)
        view.frame = CGRect(origin: .zero, size: HostRender.Device.iPhone.size)
        view.layoutIfNeeded()
        view.feed(Data((0 ..< lines).map { "line \($0)\r\n" }.joined().utf8))
        for _ in 0 ..< 3 { RunLoop.main.run(until: Date().addingTimeInterval(0.002)) }
        return view
    }

    private var maxY: (TerminalView) -> CGFloat {
        { max($0.scrollView.contentSize.height - $0.scrollView.bounds.height, 0) }
    }

    func testFiresOnceWhenUserDragReachesTop() throws {
        let view = try makeView()
        var fired = 0
        view.onReachedHistoryTop = { fired += 1 }
        XCTAssertGreaterThan(maxY(view), 1000, "enough scrollback to scroll")

        view.scrollViewWillBeginDragging(view.scrollView)
        view.scrollView.contentOffset = CGPoint(x: 0, y: maxY(view) / 2)
        XCTAssertEqual(fired, 0, "mid-history is not the top")
        view.scrollView.contentOffset = CGPoint(x: 0, y: 0)
        XCTAssertEqual(fired, 1)
        // The same drag bouncing around the top must not re-fire.
        view.scrollView.contentOffset = CGPoint(x: 0, y: 0.2)
        view.scrollView.contentOffset = CGPoint(x: 0, y: 0)
        XCTAssertEqual(fired, 1, "debounced: one drag, one callback")
    }

    func testRearmsOnNextDrag() throws {
        let view = try makeView()
        var fired = 0
        view.onReachedHistoryTop = { fired += 1 }
        view.scrollViewWillBeginDragging(view.scrollView)
        view.scrollView.contentOffset = .zero
        view.scrollViewDidEndDragging(view.scrollView, willDecelerate: false)
        XCTAssertEqual(fired, 1)
        // Older rows were prepended elsewhere: the next drag back to the top is a new request.
        view.scrollViewWillBeginDragging(view.scrollView)
        view.scrollView.contentOffset = CGPoint(x: 0, y: maxY(view) / 2)
        view.scrollView.contentOffset = .zero
        XCTAssertEqual(fired, 2)
    }

    func testSilentForProgrammaticOffsetAtTop() throws {
        let view = try makeView()
        var fired = 0
        view.onReachedHistoryTop = { fired += 1 }
        view.setOffset(0)
        view.layoutIfNeeded()
        view.scrollView.contentOffset = CGPoint(x: 0, y: 3)
        XCTAssertEqual(fired, 0, "no drag: layout and programmatic jumps never ask for history")
    }

    func testSilentWhileFollowingTheBottom() throws {
        let view = try makeView()
        var fired = 0
        view.onReachedHistoryTop = { fired += 1 }
        XCTAssertTrue(view.isFollowingOutput)
        view.feed(Data("more\r\n".utf8))
        view.layoutIfNeeded()
        XCTAssertEqual(fired, 0)
    }

    func testSilentDuringReplayDrain() throws {
        let view = try makeView()
        var fired = 0
        view.onReachedHistoryTop = { fired += 1 }
        view.feed(Data("\u{1B}[2J\u{1B}[3J".utf8))
        view.feed(Data((0 ..< 400).map { "replay \($0)\r\n" }.joined().utf8))
        view.layoutIfNeeded()
        view.scrollView.contentOffset = .zero
        XCTAssertEqual(fired, 0, "replay drain: not a user scroll")
    }

    func testSilentWhenContentFitsOnOneScreen() throws {
        let view = try makeView(lines: 3)
        var fired = 0
        view.onReachedHistoryTop = { fired += 1 }
        view.scrollViewWillBeginDragging(view.scrollView)
        view.scrollView.contentOffset = .zero
        XCTAssertEqual(fired, 0, "no scrollback yet: nothing older to ask for")
    }

    /// SR-B2 #1: GridLatch occludes the grid (gridRows 38, shownRows 21); with 25 lines there is
    /// no scrollback, yet the window shift makes the scroll view scrollable. Reaching y=0 must not
    /// ask for history.
    func testSilentWhenOccludedWindowShiftsWithZeroScrollback() throws {
        let fonts = try FontSet.bundled(.jetBrainsMono, pixelSize: 13 * scale)
        let renderer = try TerminalRenderer(fonts: fonts)
        let terminal = try Terminal(cols: 80, rows: 38, cellWidth: fonts.metrics.cellWidth,
                                    cellHeight: fonts.metrics.cellHeight, scrollbackLines: 5000)
        let view = try TerminalView(terminal: terminal, renderer: renderer, scale: scale)
        view.frame = CGRect(origin: .zero, size: HostRender.Device.iPhone.size)
        view.controller.visibleRowsOverrideForTesting = 21
        view.controller.forcedWindowTopForTesting = 4
        view.layoutIfNeeded()
        view.feed(Data((0 ..< 25).map { "line \($0)\r\n" }.joined().utf8))
        for _ in 0 ..< 3 { RunLoop.main.run(until: Date().addingTimeInterval(0.002)) }
        XCTAssertEqual(terminal.scrollbackRows, 0)
        XCTAssertEqual(view.controller.shownRows, 21)
        var fired = 0
        view.onReachedHistoryTop = { fired += 1 }
        view.scrollViewWillBeginDragging(view.scrollView)
        view.scrollView.contentOffset = CGPoint(x: 0, y: 5)
        view.scrollView.contentOffset = CGPoint(x: 0, y: 0)
        XCTAssertEqual(fired, 0, "no scrollback: nothing older to ask for")
    }
}
#endif
