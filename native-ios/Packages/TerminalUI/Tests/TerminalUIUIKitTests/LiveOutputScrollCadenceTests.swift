#if canImport(UIKit)
import HostRender
import TerminalCore
import TerminalRenderer
@testable import TerminalUI
import UIKit
import XCTest

/// NR-HITCH (#590): a fling through the scrollback while the session keeps
/// redrawing its live region (Claude Code's spinner and status) must keep
/// the frame cadence. TF 9 showed a held frame and a catch-up frame every
/// 8-9 frames (~140 ms) through each deceleration.
///
/// Hitch (same definition as `native-ios/tool/scroll_cadence.py`): a frame
/// whose displacement is below 40 % of the mean of its four neighbours, with
/// a moving frame among the two before it, followed within two frames by
/// one above 160 % of the mean of its own neighbours.
/// Held frames within two frames of each other count as one hitch.
enum ScrollCadence {
    static func neighbourMean(_ deltas: [Double], _ index: Int) -> Double {
        (deltas[index - 2] + deltas[index - 1] + deltas[index + 1] + deltas[index + 2]) / 4
    }

    /// The first held frame of each hitch.
    static func hitches(_ deltas: [Double]) -> [Int] {
        let values = deltas.map(abs)
        guard values.count >= 5 else { return [] }
        let inner = 2 ..< values.count - 2
        var found: [Int] = []
        for index in inner {
            let mean = neighbourMean(values, index)
            guard mean > 0, values[index] < 0.4 * mean, max(values[index - 2], values[index - 1]) > 0 else { continue }
            let follower = (index + 1 ... index + 2).first { next in
                inner.contains(next) && values[next] > 1.6 * neighbourMean(values, next)
            }
            guard follower != nil else { continue }
            if let last = found.last, index - last <= 2 { continue }
            found.append(index)
        }
        return found
    }
}

@MainActor
final class LiveOutputScrollCadenceTests: XCTestCase {
    final class ManualSource: FrameTickSource {
        var onTick: ((FrameTick) -> Void)?
        var isPaused = true
        var frameRateRange: FrameRateRange?
        func invalidate() {}
        func tick(at time: Double, period: Double) {
            onTick?(FrameTick(timestamp: time, targetTimestamp: time + period))
        }
    }

    struct Result {
        var deltas: [Double] = []
        var hitches: [Int] = []
        var chunks = 0
        var maxChunkMs = 0.0
        var maxBusyMs = 0.0
        var maxFrameStepMs = 0.0
        var heldFrames = 0
        var linkScansWhileScrolling = 0
    }

    private let scale: CGFloat = 3

    /// One redraw of a Claude-Code-like live region: erase the previous
    /// region with cursor moves, then the spinner, the input box and the
    /// status lines, inside a synchronized update (~2 KB).
    static func redraw(_ n: Int) -> Data {
        var s = "\u{1B}[?2026h"
        for _ in 0 ..< 10 { s += "\u{1B}[2K\u{1B}[1A" }
        s += "\u{1B}[2K\r"
        let spin = ["✻", "✽", "✶", "✳", "✢", "·"][n % 6]
        s += "\u{1B}[38;2;215;119;87m\(spin) \u{1B}[1mThinking…\u{1B}[0m\u{1B}[38;2;153;153;153m (\(n)s · ↓ \(n * 37) tokens · esc to interrupt)\u{1B}[0m\r\n\r\n"
        s += "\u{1B}[38;2;136;136;136m╭" + String(repeating: "─", count: 46) + "╮\u{1B}[0m\r\n"
        s += "\u{1B}[38;2;136;136;136m│\u{1B}[0m > \u{1B}[7m \u{1B}[0m" + String(repeating: " ", count: 42)
            + "\u{1B}[38;2;136;136;136m│\u{1B}[0m\r\n"
        s += "\u{1B}[38;2;136;136;136m╰" + String(repeating: "─", count: 46) + "╯\u{1B}[0m\r\n"
        for k in 0 ..< 6 {
            s += "\u{1B}[38;2;100;\(120 + k * 10);200m  ⏵⏵ accept edits on\u{1B}[0m\u{1B}[38;2;153;153;153m"
                + " (shift+tab to cycle) · ctx \(n % 100)% · see https://docs.example.com/guide/\(k)?s=\(n)\u{1B}[0m\r\n"
        }
        s += "\u{1B}[?2026l"
        return Data(s.utf8)
    }

    /// Scrollback like an agent session: code, paths and links.
    static func history(_ lines: Int) -> Data {
        Data((0 ..< lines).map { n in
            switch n % 4 {
            case 0: return "\u{1B}[3\(1 + n % 6)m⏺\u{1B}[0m Update(Sources/Module\(n % 17)/File\(n).swift) see https://github.com/o/r/pull/\(n)\r\n"
            case 1: return "  ⎿  \u{1B}[32m+\u{1B}[0m let value\(n) = compute(\(n), \"中文\") // src/lib/path_\(n).ts:\(n % 300)\r\n"
            case 2: return "     \(n) │ func handler\(n)() { return try await client.fetch(url: \"https://api.example.com/v1/\(n)\") }\r\n"
            default: return "\u{1B}[2m     … \(n % 40) more lines (ctrl+r to expand)\u{1B}[0m\r\n"
            }
        }.joined().utf8)
    }

    private func makeView() throws -> (TerminalView, ManualSource, RenderLoop) {
        let fonts = try FontSet.bundled(.jetBrainsMono, pixelSize: 13 * scale)
        let renderer = try TerminalRenderer(fonts: fonts)
        let terminal = try Terminal(cols: 80, rows: 24, cellWidth: fonts.metrics.cellWidth,
                                    cellHeight: fonts.metrics.cellHeight, scrollbackLines: 10000)
        let view = try TerminalView(terminal: terminal, renderer: renderer, scale: scale)
        view.frame = CGRect(origin: .zero, size: HostRender.Device.iPhone.size)
        view.layoutIfNeeded()
        view.feed(Self.history(2400))
        for n in 0 ..< 4 { view.feed(Self.redraw(n)) }
        let source = ManualSource()
        view.frameClock.replaceSource(source)
        let size = view.metalView.metalLayer.drawableSize
        let target = try OffscreenTarget(device: renderer.device, width: Int(size.width), height: Int(size.height))
        let loop = RenderLoop(renderer: renderer, target: target, driver: view.frameClock.makeRenderDriver(),
                              presenter: view.makePresenter())
        view.renderLoop = loop
        view.scheduleFrame(full: true)
        source.tick(at: CACurrentMediaTime(), period: 1.0 / 120)
        XCTAssertTrue(loop.waitUntilIdle(timeout: 5))
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        return (view, source, loop)
    }

    /// UIScrollView's normal deceleration: the velocity decays by 0.998 per
    /// millisecond, and the offset is a function of the frame's time.
    private func decelerated(_ v0: Double, after seconds: Double) -> Double {
        let rate = 0.998
        return v0 / 1000 * (1 - pow(rate, seconds * 1000)) / (1 - rate)
    }

    /// Drags, lets go and decelerates in real time at `hz`: until each
    /// display refresh the main run loop is polled (output arrives every
    /// 120 ms through the main queue, timers fire), one source per poll, so
    /// the longest poll is the longest piece of main-thread work; a refresh
    /// the main thread misses shows the previous frame again.
    private func fling(_ view: TerminalView, _ source: ManualSource, _ loop: RenderLoop,
                       hz: Double = 120, seconds: Double = 1.6, velocity: Double = -3000, output: Bool = true) -> Result {
        let period = 1 / hz
        let scrollView = view.scrollView
        let start = CGFloat(view.controller.scrollGeometry.offset(forTopRow: 1900))
        view.scrollViewWillBeginDragging(scrollView)
        for step in 1 ... 6 {
            scrollView.contentOffset = CGPoint(x: 0, y: start + CGFloat(step) * -4)
        }
        let release = Double(scrollView.contentOffset.y)
        var target = CGPoint(x: 0, y: release + decelerated(velocity, after: 10))
        view.scrollViewWillEndDragging(scrollView, withVelocity: CGPoint(x: 0, y: velocity / 1000),
                                       targetContentOffset: &target)
        view.scrollViewDidEndDragging(scrollView, willDecelerate: true)

        var result = Result()
        let t0 = CACurrentMediaTime()
        var chunkCosts: [Int: Double] = [:]
        var pendingChunk: Int?
        let chunkCount = output ? Int(seconds / 0.12) : 0
        for n in 0 ..< chunkCount {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.02 + Double(n) * 0.12) {
                let began = CACurrentMediaTime()
                view.feed(Self.redraw(100 + n))
                chunkCosts[n] = (CACurrentMediaTime() - began) * 1000
                pendingChunk = n
            }
        }
        let scansBefore = view.linkUnderlines.scanCount
        var displayed: [Double] = []
        var frame = 1
        let frames = Int(seconds * hz)
        while frame <= frames {
            let vsync = t0 + Double(frame) * period
            while CACurrentMediaTime() < vsync {
                let polled = CACurrentMediaTime()
                CFRunLoopRunInMode(.defaultMode, 0, true)
                result.maxBusyMs = max(result.maxBusyMs, (CACurrentMediaTime() - polled) * 1000)
            }
            let now = CACurrentMediaTime()
            let reached = min(Int(((now - t0) / period).rounded(.down)), frames)
            // Refreshes the main thread was too busy for show the last frame.
            while frame < reached {
                displayed.append(displayed.last ?? release)
                result.heldFrames += 1
                frame += 1
            }
            let stepBegan = CACurrentMediaTime()
            let time = t0 + Double(frame) * period
            scrollView.contentOffset = CGPoint(x: 0, y: release + decelerated(velocity, after: time - t0))
            source.tick(at: time, period: period)
            let stepMs = (CACurrentMediaTime() - stepBegan) * 1000
            result.maxFrameStepMs = max(result.maxFrameStepMs, stepMs)
            if let chunk = pendingChunk {
                chunkCosts[chunk, default: 0] += stepMs
                pendingChunk = nil
            }
            displayed.append(Double(scrollView.contentOffset.y))
            frame += 1
        }
        result.linkScansWhileScrolling = view.linkUnderlines.scanCount - scansBefore
        view.scrollViewDidEndDecelerating(scrollView)
        _ = loop.waitUntilIdle(timeout: 5)

        result.deltas = zip(displayed, displayed.dropFirst()).map { ($1 - $0) * Double(scale) }
        result.hitches = ScrollCadence.hitches(result.deltas)
        result.chunks = chunkCosts.count
        result.maxChunkMs = chunkCosts.values.max() ?? 0
        return result
    }

    private func report(_ line: String) {
        print(line)
        guard let path = ProcessInfo.processInfo.environment["PERF_BUDGET_REPORT"], !path.isEmpty else { return }
        let url = URL(fileURLWithPath: path)
        let data = Data((line + "\n").utf8)
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: url)
        }
    }

    func testFlingThroughScrollbackWithLiveOutputKeepsCadence() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["SHINPHONY_PERF_BUDGET"] == "1" || environment["NRHITCH_CADENCE"] == "1",
                          "wall-clock measurement: set SHINPHONY_PERF_BUDGET=1 or NRHITCH_CADENCE=1 (M114)")
        let (view, source, loop) = try makeView()
        XCTAssertGreaterThanOrEqual(view.terminal.scrollbackRows, 2000)
        let result = fling(view, source, loop)
        let line = String(format: "PERF_BUDGET nrhitch-fling-live-output frames=%d hitches=%d held=%d chunks=%d max_chunk_ms=%.2f max_busy_ms=%.2f max_frame_step_ms=%.2f link_scans_while_scrolling=%d",
                          result.deltas.count + 1, result.hitches.count, result.heldFrames, result.chunks,
                          result.maxChunkMs, result.maxBusyMs, result.maxFrameStepMs, result.linkScansWhileScrolling)
        report(line)
        XCTAssertGreaterThanOrEqual(result.chunks, 12, line)
        XCTAssertEqual(result.hitches.count, 0, "\(line) at frames \(result.hitches.prefix(8))")
        XCTAssertLessThanOrEqual(result.maxChunkMs, 4, line)
        XCTAssertLessThanOrEqual(result.maxBusyMs, 4, line)
    }

    /// The same fling with no output: the link scan also ran on scrolling
    /// alone (root cause in STATE-NR-HITCH).
    func testFlingThroughScrollbackWithoutOutputKeepsCadence() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["SHINPHONY_PERF_BUDGET"] == "1" || environment["NRHITCH_CADENCE"] == "1",
                          "wall-clock measurement: set SHINPHONY_PERF_BUDGET=1 or NRHITCH_CADENCE=1 (M114)")
        let (view, source, loop) = try makeView()
        let result = fling(view, source, loop, output: false)
        let line = String(format: "PERF_BUDGET nrhitch-fling-no-output frames=%d hitches=%d held=%d max_busy_ms=%.2f max_frame_step_ms=%.2f link_scans_while_scrolling=%d",
                          result.deltas.count + 1, result.hitches.count, result.heldFrames, result.maxBusyMs,
                          result.maxFrameStepMs, result.linkScansWhileScrolling)
        report(line)
        XCTAssertEqual(result.hitches.count, 0, "\(line) at frames \(result.hitches.prefix(8))")
        XCTAssertLessThanOrEqual(result.maxBusyMs, 4, line)
    }

    private func spin(_ seconds: Double) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
    }

    private func beginFling(_ view: TerminalView) {
        var target = CGPoint(x: 0, y: 0)
        view.scrollViewWillBeginDragging(view.scrollView)
        view.scrollView.contentOffset.y -= 8
        view.scrollViewWillEndDragging(view.scrollView, withVelocity: CGPoint(x: 0, y: -3), targetContentOffset: &target)
        view.scrollViewDidEndDragging(view.scrollView, willDecelerate: true)
    }

    private func rowText(_ view: TerminalView, _ row: Int) -> String {
        (0 ..< view.terminal.cols).compactMap { view.terminal.cellAt(col: $0, row: row) }
            .flatMap(\.codepoints).compactMap(UnicodeScalar.init).map(String.init).joined()
            .trimmingCharacters(in: .whitespaces)
    }

    /// Deterministic half of criterion 3: no link scan while a finger or its
    /// fling moves the view, however long it lasts and whatever arrives;
    /// one scan after it settles.
    func testNoLinkScanRunsWhileTheUserScrollsAndOneRunsAfterItSettles() throws {
        let (view, source, _) = try makeView()
        view.scrollViewWillBeginDragging(view.scrollView)
        view.scrollView.contentOffset.y = CGFloat(view.controller.scrollGeometry.offset(forTopRow: 1500))
        spin(0.3)
        let before = view.linkUnderlines.scanCount
        beginFling(view)
        for step in 0 ..< 40 {
            view.scrollView.contentOffset.y -= 9
            if step % 3 == 0 { view.feed(Self.redraw(step)) }
            source.tick(at: CACurrentMediaTime(), period: 1.0 / 120)
            spin(0.02)
        }
        XCTAssertEqual(view.linkUnderlines.scanCount, before, "no scan in 0.8 s of fling with output")
        XCTAssertNil(view.linkUnderlines.scanTimer)
        view.scrollViewDidEndDecelerating(view.scrollView)
        spin(0.3)
        XCTAssertEqual(view.linkUnderlines.scanCount, before + 1, "one scan once the fling settled")
        XCTAssertFalse(view.linkUnderlines.ranges.isEmpty, "the rows now in view were scanned")
        let top = view.terminal.scrollbar().offset
        XCTAssertTrue(view.linkUnderlines.ranges.contains { $0.start.row >= top && $0.start.row < top + view.terminal.rows })
    }

    /// Output while the user scrolls reaches the terminal at once, but the
    /// content size and overlays are laid out once, at the next frame.
    func testOutputWhileScrollingIsLaidOutOncePerFrame() throws {
        let (view, source, _) = try makeView()
        view.scrollViewWillBeginDragging(view.scrollView)
        view.scrollView.contentOffset.y = CGFloat(view.controller.scrollGeometry.offset(forTopRow: 1500))
        beginFling(view)
        let size = view.scrollView.contentSize
        let offset = view.scrollView.contentOffset
        let rows = view.terminal.scrollbackRows
        for n in 0 ..< 5 { view.feed(Data("new line \(n) a\r\nnew line \(n) b\r\nnew line \(n) c\r\n".utf8)) }
        XCTAssertEqual(view.terminal.scrollbackRows, rows + 15, "the terminal has the output")
        XCTAssertEqual(view.scrollView.contentSize, size, "no layout per chunk")
        XCTAssertEqual(view.scrollView.contentOffset, offset)
        XCTAssertTrue(view.outputLayoutPending)
        source.tick(at: CACurrentMediaTime(), period: 1.0 / 120)
        XCTAssertFalse(view.outputLayoutPending)
        let rowHeight = view.controller.cellSize.height
        XCTAssertEqual(view.scrollView.contentSize.height, size.height + 15 * rowHeight, accuracy: 0.01)
        XCTAssertEqual(view.scrollView.contentOffset, offset, "rows added below move nothing in view")
        XCTAssertTrue(view.controller.follow.isUserScrolling)
    }

    /// Trimming the scrollback while the user scrolls renumbers rows; the
    /// rows in view stay the same and the offset moves with them.
    func testTrimmedScrollbackKeepsTheRowsInViewWhileScrolling() throws {
        let fonts = try FontSet.bundled(.jetBrainsMono, pixelSize: 13 * scale)
        let renderer = try TerminalRenderer(fonts: fonts)
        let terminal = try Terminal(cols: 80, rows: 24, cellWidth: fonts.metrics.cellWidth,
                                    cellHeight: fonts.metrics.cellHeight, scrollbackLines: 2000)
        let view = try TerminalView(terminal: terminal, renderer: renderer, scale: scale)
        view.frame = CGRect(origin: .zero, size: HostRender.Device.iPhone.size)
        view.layoutIfNeeded()
        let source = ManualSource()
        view.frameClock.replaceSource(source)
        view.feed(Data((0 ..< 6000).map { "numbered line \($0)\r\n" }.joined().utf8))
        let total = view.controller.scrollGeometry.totalRows
        view.scrollViewWillBeginDragging(view.scrollView)
        view.scrollView.contentOffset.y = CGFloat(view.controller.scrollGeometry.offset(forTopRow: total - view.terminal.rows - 12))
        beginFling(view)
        source.tick(at: CACurrentMediaTime(), period: 1.0 / 120)
        let topBefore = terminal.scrollbar().offset
        let textBefore = rowText(view, topBefore)
        let offsetBefore = view.scrollView.contentOffset.y
        var added = 0
        while terminal.scrollbar().offset == topBefore && added < 5000 {
            view.feed(Data((0 ..< 20).map { "later line \(added + $0)\r\n" }.joined().utf8))
            added += 20
        }
        let topAfter = terminal.scrollbar().offset
        XCTAssertLessThan(topAfter, topBefore, "precondition: trimming renumbered the rows in view")
        XCTAssertGreaterThan(topAfter, 0, "precondition: the rows in view were not trimmed themselves")
        source.tick(at: CACurrentMediaTime(), period: 1.0 / 120)
        XCTAssertEqual(terminal.scrollbar().offset, topAfter)
        XCTAssertEqual(rowText(view, terminal.scrollbar().offset), textBefore, "the same row stays on top")
        let rowHeight = Double(view.controller.cellSize.height)
        XCTAssertEqual(Double(offsetBefore - view.scrollView.contentOffset.y), Double(topBefore - topAfter) * rowHeight,
                       accuracy: 0.5, "the scroll view keeps its offset on whole pixels")
    }

    func testHitchDefinitionOnSyntheticDeltas() {
        let steady = [Double](repeating: 20, count: 30)
        XCTAssertEqual(ScrollCadence.hitches(steady), [])
        var held = steady
        held[10] = 0
        held[11] = 40
        XCTAssertEqual(ScrollCadence.hitches(held), [10])
        var long = steady
        long[20] = 0
        long[21] = 0
        long[22] = 0
        long[23] = 80
        XCTAssertEqual(ScrollCadence.hitches(long), [21], "three held frames and one catch-up are one hitch")
        let decaying = (0 ..< 60).map { 60 * pow(0.95, Double($0)) }
        XCTAssertEqual(ScrollCadence.hitches(decaying), [], "a smooth deceleration has no hitch")
        var slow = steady
        slow[5] = 15
        XCTAssertEqual(ScrollCadence.hitches(slow), [], "a short frame without a catch-up is not a hitch")
        XCTAssertEqual(ScrollCadence.hitches([0, 0, 0, 0, 30, 30, 28, 26, 24, 22, 20]), [], "motion onset is not a hitch")
        XCTAssertEqual(ScrollCadence.hitches([28, 24, 20, 16, 0, 60, 20, 18, 16, 14]), [4], "TF 9 frames 42-44")
    }
}
#endif
