#if canImport(UIKit)
import CoreText
import HostRender
import Metal
import TerminalCore
import TerminalRenderer
@testable import TerminalUI
import UIKit
import XCTest

/// NR-16c on a real `TerminalView` (Mac Catalyst host): one display link per
/// view drives scrolling and frames, it asks for its frame budget while active
/// (#979 PW-B: 30-60 Hz for output, 80-120 Hz only for scrolling) and pauses
/// when idle, and the Metal layer never leaves the grid origin.
@MainActor
final class SingleClockViewTests: XCTestCase {
    private func makeView(scale: CGFloat = 3) throws -> TerminalView {
        let fonts = try FontSet.bundled(.jetBrainsMono, pixelSize: 13 * scale)
        let renderer = try TerminalRenderer(fonts: fonts)
        let terminal = try Terminal(cols: 80, rows: 24, cellWidth: fonts.metrics.cellWidth,
                                    cellHeight: fonts.metrics.cellHeight, scrollbackLines: 5000)
        let view = try TerminalView(terminal: terminal, renderer: renderer, scale: scale)
        view.frame = CGRect(origin: .zero, size: HostRender.Device.iPhone.size)
        view.layoutIfNeeded()
        return view
    }

    private func spin(_ seconds: Double) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.002)) }
    }

    func testOneDisplayLinkPerViewDrivesScrollAndFrames() throws {
        let before = DisplayLinkTickSource.created
        let view = try makeView()
        XCTAssertEqual(DisplayLinkTickSource.created - before, 1, "one link per view")
        view.setRenderer(try TerminalRenderer(fonts: try FontSet.bundled(.jetBrainsMono, pixelSize: 45)))
        view.feed(Data((0 ..< 300).map { "line \($0)\r\n" }.joined().utf8))
        view.startScrollFrames()
        XCTAssertTrue(view.frameClock.isScrolling, "touch scrolling runs on the same clock")
        view.stopScrollFrames()
        spin(0.1)
        XCTAssertEqual(DisplayLinkTickSource.created - before, 1, "a new renderer and touch scrolling add no link")
        XCTAssertGreaterThan(view.renderLoop?.committedFrames ?? 0, 0, "the clock captured and rendered")
    }

    func testClockRunsAtItsFrameBudgetWhileActiveAndPausesWhenIdle() throws {
        let view = try makeView()
        let source = view.frameClock.source
        view.feed(Data("hello\r\n".utf8))
        XCTAssertFalse(source.isPaused)
        XCTAssertEqual(source.frameRateRange, FrameRateRange(minimum: 30, maximum: 60, preferred: 60),
                       "#979 PW-B: output asks for 60 Hz; 120 Hz is for scrolling only")
        spin(0.2)
        XCTAssertGreaterThan(view.renderLoop?.committedFrames ?? 0, 0)
        XCTAssertFalse(view.frameClock.isActive)
        XCTAssertTrue(source.isPaused, "idle: the link is paused")
    }

    func testLayerStaysOnTheGridOriginWhileScrolling() throws {
        let view = try makeView()
        view.feed(Data((0 ..< 2000).map { "output line \($0)\r\n" }.joined().utf8))
        let top = CGFloat(view.currentInsets.top)
        let start = CGFloat(view.controller.scrollGeometry.offset(forTopRow: 900))
        var moved: [String] = []
        var inRowSeen = Set<Int>()
        // A user scroll begins dragging before the finger moves (TF-236).
        view.scrollViewWillBeginDragging(view.scrollView)
        for step in 0 ..< 120 {
            view.scrollView.contentOffset = CGPoint(x: 0, y: start + CGFloat(step) * 2.75)
            inRowSeen.insert(Int((view.inRowOffset * 3).rounded()))
            if step % 10 == 0 { view.layoutIfNeeded() }
            if view.metalView.frame.minY != top { moved.append("step \(step): \(view.metalView.frame.minY)") }
        }
        spin(0.1)
        XCTAssertGreaterThan(inRowSeen.count, 10, "sub-row offsets were exercised")
        XCTAssertEqual(view.metalView.frame.minY, top)
        XCTAssertTrue(moved.isEmpty, "\(moved.prefix(4))")
    }
}
#endif
