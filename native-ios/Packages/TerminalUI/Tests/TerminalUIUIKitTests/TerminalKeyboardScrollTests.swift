#if canImport(UIKit)
import HostRender
import Metal
import QuartzCore
import TerminalCore
import TerminalRenderer
@testable import TerminalUI
import UIKit
import XCTest

/// TF-234 feedback 1: keyboard expand/collapse must not scroll the terminal.
///
/// Four fixes are covered here:
/// 1. `layoutSubviews` fits the grid before sizing the scroll view and runs
///    inside `performWithoutAnimation` + callback suppression, so the system
///    keyboard's 350 ms transaction neither stretches the Metal layer nor
///    fires a spurious `scrollViewDidScroll`.
/// 2. A resize anchors the top visible row when reading history.
/// 3. Grid changes coalesce on a 60 ms trailing edge (the first layout is
///    still synchronous, SP-15).
/// 4. `DECSET 2026` and post-resize clear replays present only the settled
///    bottom frame.
@MainActor
final class TerminalKeyboardScrollTests: XCTestCase {
    private let scale: CGFloat = 3

    final class ManualTicks: FrameTickSource {
        var onTick: ((FrameTick) -> Void)?
        var isPaused = true
        var frameRateRange: FrameRateRange?
        private var now = 0.0
        func invalidate() {}
        func tick() {
            now += 1.0 / 120
            onTick?(FrameTick(timestamp: now, targetTimestamp: now + 1.0 / 120))
        }
    }

    private func makeView(_ size: CGSize) throws -> (TerminalView, Terminal) {
        let fonts = try FontSet.bundled(.jetBrainsMono, pixelSize: 13 * scale)
        let renderer = try TerminalRenderer(fonts: fonts)
        let terminal = try Terminal(cols: 80, rows: 24, cellWidth: fonts.metrics.cellWidth,
                                    cellHeight: fonts.metrics.cellHeight, scrollbackLines: 5000)
        let view = try TerminalView(terminal: terminal, renderer: renderer, scale: scale)
        view.frame = CGRect(origin: .zero, size: size)
        view.layoutIfNeeded()
        return (view, terminal)
    }

    private func makeRig(_ size: CGSize) throws -> (TerminalView, ManualTicks, RenderLoop, Terminal) {
        let fonts = try FontSet.bundled(.jetBrainsMono, pixelSize: 13 * scale)
        let renderer = try TerminalRenderer(fonts: fonts)
        let terminal = try Terminal(cols: 80, rows: 24, cellWidth: fonts.metrics.cellWidth,
                                    cellHeight: fonts.metrics.cellHeight, scrollbackLines: 5000)
        let view = try TerminalView(terminal: terminal, renderer: renderer, scale: scale)
        view.frame = CGRect(origin: .zero, size: size)
        view.layoutIfNeeded()
        let drawable = view.metalView.metalLayer.drawableSize
        let target = try OffscreenTarget(device: renderer.device, width: max(1, Int(drawable.width)),
                                         height: max(1, Int(drawable.height)))
        let ticks = ManualTicks()
        view.frameClock.replaceSource(ticks)
        let loop = RenderLoop(renderer: renderer, target: target, driver: view.frameClock.makeRenderDriver(),
                              presenter: view.makePresenter())
        view.renderLoop = loop
        view.scheduleFrame(full: true)
        ticks.tick()
        _ = loop.waitUntilIdle(timeout: 5)
        return (view, ticks, loop, terminal)
    }

    private func history(_ lines: Int) -> Data {
        Data((0 ..< lines).map { String(format: "line-%03d\r\n", $0) }.joined().utf8)
    }

    private func resizeTo(_ size: CGSize, in view: TerminalView) {
        view.frame = CGRect(origin: .zero, size: size)
        view.layoutIfNeeded()
    }

    /// Keyboard collapse grows the view while a finger's fling is settling at
    /// the bottom. The grid must be fit without animating the Metal layer or
    /// the scroll view's bounds, and following must survive.
    func testKeyboardCollapseGrowingBoundsDoesNotScrollIntoHistoryOrDropFollow() throws {
        let (view, terminal) = try makeView(CGSize(width: 393, height: 340))
        view.feed(history(500))
        XCTAssertTrue(view.isFollowingOutput)
        XCTAssertTrue(terminal.viewportAtBottom)

        let scroll = view.scrollView
        view.scrollViewWillBeginDragging(scroll)
        var target = scroll.contentOffset
        view.scrollViewWillEndDragging(scroll, withVelocity: .zero, targetContentOffset: &target)
        view.scrollViewDidEndDragging(scroll, willDecelerate: true)

        view.frame = CGRect(origin: .zero, size: CGSize(width: 393, height: 680))
        UIView.animate(withDuration: 0.35) { view.layoutIfNeeded() }

        XCTAssertTrue(view.isFollowingOutput, "the keyboard must not drop following")
        XCTAssertTrue(terminal.viewportAtBottom, "the bottom stays in view")
        XCTAssertEqual(scroll.layer.animationKeys() ?? [], [],
                       "the scroll view's bounds/position must not animate")
        XCTAssertEqual(view.metalView.layer.animationKeys() ?? [], [],
                       "the Metal layer must not stretch")
    }

    /// Reading history: expanding and collapsing the keyboard leaves the top
    /// visible row exactly where it was (0 rows of drift).
    func testKeyboardExpandAndCollapsePreservesScrolledUpTopRow() throws {
        let (view, terminal) = try makeView(CGSize(width: 393, height: 680))
        view.feed(history(500))
        let offset = CGFloat(view.controller.scrollGeometry.offset(forTopRow: 220))
        let scroll = view.scrollView
        view.scrollViewWillBeginDragging(scroll)
        scroll.contentOffset = CGPoint(x: 0, y: offset)
        view.scrollViewDidEndDragging(scroll, willDecelerate: false)
        XCTAssertFalse(view.isFollowingOutput)
        XCTAssertEqual(try terminal.visibleRowText(0), "line-220")

        for size in [CGSize(width: 393, height: 340), CGSize(width: 393, height: 680),
                     CGSize(width: 393, height: 340)] {
            resizeTo(size, in: view)
            XCTAssertEqual(try terminal.visibleRowText(0), "line-220", "\(size)")
        }
    }

    /// The first layout reports synchronously (SP-15); a burst of keyboard
    /// height steps produces exactly one trailing report.
    func testFirstLayoutReportsImmediatelyAndMultiStepKeyboardResizeCoalescesToOneReport() throws {
        let fonts = try FontSet.bundled(.jetBrainsMono, pixelSize: 13 * scale)
        let renderer = try TerminalRenderer(fonts: fonts)
        let terminal = try Terminal(cols: 80, rows: 24, cellWidth: fonts.metrics.cellWidth,
                                    cellHeight: fonts.metrics.cellHeight, scrollbackLines: 1000)
        let view = try TerminalView(terminal: terminal, renderer: renderer, scale: scale)
        // This test pins the pre-TF-239 height-only resize/coalesce path; the
        // grid latch is the default and has its own coverage in
        // TerminalOcclusionTests.
        view.configuration.occlusionPolicy = .resizeGrid
        var reports: [(Int, Int)] = []
        view.onResize = { reports.append(($0, $1)) }
        resizeTo(CGSize(width: 393, height: 680), in: view)
        XCTAssertEqual(reports.count, 1, "the first layout reports at once, 0 ms")
        XCTAssertEqual(reports[0].1, terminal.rows)

        for height in [520.0, 390.0, 340.0] {
            resizeTo(CGSize(width: 393, height: height), in: view)
        }
        XCTAssertEqual(reports.count, 1, "no intermediate height reaches the remote")
        let deadline = Date().addingTimeInterval(0.5)
        while reports.count < 2, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertEqual(reports.count, 2, "one coalesced final report")
        XCTAssertEqual(reports[1].0, terminal.cols)
        XCTAssertEqual(reports[1].1, terminal.rows)
    }

    /// A 20-chunk `DECSET 2026` clear-and-replay after a resize presents no
    /// intermediate frame, only the settled bottom one.
    func testSynchronizedOutputAndPostResizeClearReplayPresentOnlyFinalBottomFrame() throws {
        let (view, ticks, loop, terminal) = try makeRig(CGSize(width: 393, height: 340))
        view.feed(history(1500))
        ticks.tick()
        XCTAssertTrue(loop.waitUntilIdle(timeout: 5))

        resizeTo(CGSize(width: 393, height: 680), in: view)
        ticks.tick()
        XCTAssertTrue(loop.waitUntilIdle(timeout: 5))

        let replay = "\u{1B}[?2026h\u{1B}[2J\u{1B}[3J\u{1B}[H"
            + (0 ..< 1500).map { "replay-\($0)\r\n" }.joined()
            + "\u{1B}[?2026l"
        let before = view.captureSequence
        for chunk in Self.chunks(of: Data(replay.utf8), count: 20) {
            view.feed(chunk)
            ticks.tick()
            XCTAssertTrue(loop.waitUntilIdle(timeout: 5))
        }
        ticks.tick()
        XCTAssertTrue(loop.waitUntilIdle(timeout: 5))
        XCTAssertEqual(view.captureSequence - before, 1, "only the settled frame is presented")
        XCTAssertTrue(terminal.viewportAtBottom)
    }

    /// A TUI that replays a clear after a resize without `DECSET 2026` (an
    /// old Ink build) still merges the arriving chunks into one frame.
    func testPostResizeClearReplayCoalescesWithoutSynchronizedOutput() throws {
        let (view, ticks, loop, _) = try makeRig(CGSize(width: 393, height: 340))
        view.feed(history(1500))
        ticks.tick()
        XCTAssertTrue(loop.waitUntilIdle(timeout: 5))
        resizeTo(CGSize(width: 393, height: 680), in: view)
        ticks.tick()
        XCTAssertTrue(loop.waitUntilIdle(timeout: 5))

        let before = view.captureSequence
        view.feed(Data("\u{1B}[2J\u{1B}[3J\u{1B}[H".utf8))
        for n in 0 ..< 40 {
            view.feed(Data((0 ..< 40).map { "replay \(n)-\($0)\r\n" }.joined().utf8))
        }
        ticks.tick()
        XCTAssertTrue(loop.waitUntilIdle(timeout: 5))
        XCTAssertEqual(view.captureSequence, before, "the replay is held until it is quiet")
        // The replay drain's quiet threshold is Q = max(150 ms, 1.5 × p95), so
        // the settle takes at least 150 ms now (was the 45 ms post-resize hold).
        RunLoop.main.run(until: Date().addingTimeInterval(0.20))
        ticks.tick()
        XCTAssertTrue(loop.waitUntilIdle(timeout: 5))
        XCTAssertEqual(view.captureSequence, before + 1, "one settled frame")
    }

    /// An unclosed `?2026h` must not lock the screen: the 600 ms watchdog
    /// releases the held frame.
    func testUnclosedSynchronizedOutputReleasesOnWatchdog() throws {
        let (view, ticks, loop, _) = try makeRig(CGSize(width: 393, height: 680))
        view.feed(Data("\u{1B}[?2026h\u{1B}[2Jheld".utf8))
        let before = view.captureSequence
        ticks.tick()
        XCTAssertTrue(loop.waitUntilIdle(timeout: 5))
        XCTAssertEqual(view.captureSequence, before, "the frame is held")
        RunLoop.main.run(until: Date().addingTimeInterval(0.70))
        ticks.tick()
        XCTAssertTrue(loop.waitUntilIdle(timeout: 5))
        XCTAssertEqual(view.captureSequence, before + 1, "the watchdog presents it")
    }

    /// Ordinary typing keeps its zero-delay path: one tick, no coalescing.
    func testNormalTypingPresentsWithoutExtraTicks() throws {
        let (view, ticks, loop, _) = try makeRig(CGSize(width: 393, height: 680))
        view.feed(history(200))
        ticks.tick()
        XCTAssertTrue(loop.waitUntilIdle(timeout: 5))
        let before = view.captureSequence
        view.feed(Data("a".utf8))
        ticks.tick()
        XCTAssertTrue(loop.waitUntilIdle(timeout: 5))
        XCTAssertEqual(view.captureSequence, before + 1)
    }

    // MARK: - TF-236: IME-switch wild scrolling & spurious scroll jumps

    /// UIKit changes `contentOffset` on its own (a navigation push, the
    /// keyboard/IME height transition, `scrollRectToVisible`). While the view
    /// follows output, that must never drag libghostty into history.
    func testSpuriousNonUserScrollViewDidScrollWhileFollowingNeverDragsTerminalOffBottom() throws {
        let (view, terminal) = try makeView(CGSize(width: 393, height: 680))
        view.feed(history(500))
        XCTAssertTrue(view.isFollowingOutput)
        XCTAssertTrue(terminal.viewportAtBottom)
        let scroll = view.scrollView
        let maxOffset = CGFloat(view.controller.scrollGeometry.maxOffset)

        // No drag, no fling: a programmatic jump to 0, exactly what
        // `UIScrollView` does outside a gesture.
        scroll.contentOffset = .zero
        view.scrollViewDidScroll(scroll)

        XCTAssertTrue(terminal.viewportAtBottom,
                      "a spurious offset change must not scroll libghostty into history")
        XCTAssertTrue(view.isFollowingOutput)
        XCTAssertEqual(scroll.contentOffset.y, maxOffset, accuracy: 0.5)
    }

    /// A status-bar tap still scrolls to the top: the one non-drag offset
    /// move that *is* a user request.
    func testStatusBarScrollToTopStillMovesTerminalToTop() throws {
        let (view, terminal) = try makeView(CGSize(width: 393, height: 680))
        view.feed(history(500))
        XCTAssertGreaterThan(terminal.scrollbar().offset, 0, "precondition: not at the top")
        let scroll = view.scrollView

        XCTAssertTrue(view.scrollViewShouldScrollToTop(scroll))
        scroll.contentOffset = .zero
        view.scrollViewDidScroll(scroll)

        XCTAssertEqual(terminal.scrollbar().offset, 0, "the status-bar tap reaches the top")
        XCTAssertFalse(view.isFollowingOutput)
    }

    /// An IME switch changes only `rows`. It must wait the 300 ms height-only
    /// interval so a fast switch never sends `SIGWINCH`; a switch that returns
    /// to the reported grid within the window sends nothing at all.
    func testHeightOnlyImeSwitchUses300msDebounceAndCancelsRoundTrip() throws {
        let (view, _) = try makeView(CGSize(width: 393, height: 680))
        // Pins the pre-TF-239 height-only debounce through the kill switch;
        // the default grid latch is covered in TerminalOcclusionTests.
        view.configuration.occlusionPolicy = .resizeGrid
        var reports = 0
        view.onResize = { _, _ in reports += 1 }

        resizeTo(CGSize(width: 393, height: 480), in: view)
        RunLoop.main.run(until: Date().addingTimeInterval(0.10))
        XCTAssertEqual(reports, 0, "a height-only change must not report within 100 ms")
        RunLoop.main.run(until: Date().addingTimeInterval(0.26))
        XCTAssertEqual(reports, 1, "a height-only change reports after 300 ms")

        let (roundTrip, _) = try makeView(CGSize(width: 393, height: 680))
        roundTrip.configuration.occlusionPolicy = .resizeGrid
        var roundTripReports = 0
        roundTrip.onResize = { _, _ in roundTripReports += 1 }
        resizeTo(CGSize(width: 393, height: 480), in: roundTrip)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        resizeTo(CGSize(width: 393, height: 680), in: roundTrip)
        RunLoop.main.run(until: Date().addingTimeInterval(0.40))
        XCTAssertEqual(roundTripReports, 0, "going back to the reported grid sends no report")
    }

    /// A viewport clear (`ESC[2J`) 400 ms after a resize still replays over
    /// SSH (300-600 ms). The replay must hold every intermediate frame and
    /// present only the settled bottom one, even though the scrollback did
    /// not shrink.
    func testPostResizeReplayAfter400msWithViewportClearHoldsUntilSettled() throws {
        let (view, ticks, loop, terminal) = try makeRig(CGSize(width: 393, height: 340))
        view.feed(history(1500))
        ticks.tick()
        XCTAssertTrue(loop.waitUntilIdle(timeout: 5))

        resizeTo(CGSize(width: 393, height: 680), in: view)
        ticks.tick()
        XCTAssertTrue(loop.waitUntilIdle(timeout: 5))

        // Past the old 250 ms window, inside the new 1.5 s one.
        RunLoop.main.run(until: Date().addingTimeInterval(0.40))
        ticks.tick()
        XCTAssertTrue(loop.waitUntilIdle(timeout: 5))
        let before = view.captureSequence

        for chunk in 0 ..< 20 {
            view.feed(Data("\u{1B}[2J".utf8) + history(1000))
            ticks.tick()
            XCTAssertTrue(loop.waitUntilIdle(timeout: 5))
            XCTAssertEqual(view.captureSequence, before, "chunk \(chunk) must be held")
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        // Q = max(150 ms, 1.5 × p95) is the drain's quiet threshold (was 45 ms).
        RunLoop.main.run(until: Date().addingTimeInterval(0.20))
        ticks.tick()
        XCTAssertTrue(loop.waitUntilIdle(timeout: 5))
        XCTAssertEqual(view.captureSequence, before + 1, "only the settled bottom frame is presented")
        XCTAssertTrue(terminal.viewportAtBottom)
    }

    /// `scrollToBottom` heals a terminal that drifted (or a stale in-row
    /// offset) even when the scroll offset already matched the end, so the
    /// `setOffset` short-circuit cannot leave the view inconsistent.
    func testScrollToBottomHealsDriftedTerminalEvenWhenOffsetMatches() throws {
        let (view, terminal) = try makeView(CGSize(width: 393, height: 680))
        view.feed(history(500))
        let scroll = view.scrollView
        let maxOffset = CGFloat(view.controller.scrollGeometry.maxOffset)
        XCTAssertEqual(scroll.contentOffset.y, maxOffset, accuracy: 0.5)

        // Terminal drifted and the in-row offset is stale while the scroll
        // offset already sits at the end (the `setOffset` guard would
        // short-circuit).
        view.inRowOffset = 7
        terminal.scrollToRow(5)
        XCTAssertFalse(terminal.viewportAtBottom)
        view.needsFullFrame = false

        view.scrollToBottom(animated: false)

        XCTAssertTrue(terminal.viewportAtBottom)
        XCTAssertEqual(view.inRowOffset, 0, accuracy: 0.001)
        XCTAssertEqual(scroll.contentOffset.y, maxOffset, accuracy: 0.5)
        XCTAssertTrue(view.needsFullFrame, "a healed scroll-to-bottom repaints fully")
    }

    static func chunks(of data: Data, count: Int) -> [Data] {
        guard count > 0, !data.isEmpty else { return [data] }
        let size = max(1, Int(ceil(Double(data.count) / Double(count))))
        var result: [Data] = []
        var index = data.startIndex
        while index < data.endIndex {
            let end = data.index(index, offsetBy: size, limitedBy: data.endIndex) ?? data.endIndex
            result.append(Data(data[index ..< end]))
            index = end
        }
        return result
    }
}
#endif
