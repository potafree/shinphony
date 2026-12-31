import Foundation
import TerminalRenderer
import XCTest
@testable import TerminalUI

final class ManualTickSource: FrameTickSource {
    var onTick: ((FrameTick) -> Void)?
    var isPaused = true
    var frameRateRange: FrameRateRange?
    private(set) var invalidated = false
    private var now = 0.0

    func invalidate() { invalidated = true }

    /// Fires one display refresh if the link runs; returns whether it ran.
    @discardableResult
    func tick(period: Double = 1.0 / 120) -> Bool {
        now += period
        guard !isPaused else { return false }
        onTick?(FrameTick(timestamp: now, targetTimestamp: now + period))
        return true
    }
}

/// NR-16c: one display link per terminal view drives scrolling and frames.
/// Each tick steps the scroller first, then captures, then renders, so a
/// frame always shows the offset of its own tick.
final class FrameClockTests: XCTestCase {
    final class Recorder {
        var events: [String] = []
    }

    private func makeClock(_ recorder: Recorder) -> (FrameClock, ManualTickSource, ClockFrameDriver) {
        let source = ManualTickSource()
        let clock = FrameClock(source: source)
        let driver = clock.makeRenderDriver()
        clock.stepScroll = { tick in
            recorder.events.append("step \(tick.timestamp)")
            return true
        }
        clock.capture = { tick in
            recorder.events.append("capture \(tick.timestamp)")
            driver.resume()
        }
        driver.onTick = { recorder.events.append("render") }
        return (clock, source, driver)
    }

    func testEachTickStepsTheScrollerThenCapturesThenRenders() {
        let recorder = Recorder()
        let (clock, source, _) = makeClock(recorder)
        XCTAssertTrue(source.isPaused, "idle until something asks for frames")
        clock.startScrolling()
        clock.requestCapture()
        for _ in 0 ..< 3 {
            XCTAssertTrue(source.tick())
            clock.requestCapture()
        }
        let ticks = Set(recorder.events.compactMap { $0.split(separator: " ").last.flatMap { Double($0) } })
        XCTAssertEqual(ticks.count, 3)
        for chunk in stride(from: 0, to: recorder.events.count, by: 3) {
            let kinds = recorder.events[chunk ..< chunk + 3].map { $0.split(separator: " ").first.map(String.init) ?? "" }
            XCTAssertEqual(kinds, ["step", "capture", "render"], "tick \(chunk / 3): \(recorder.events)")
        }
    }

    func testActiveClockAsksForEightyToOneTwentyAndPausesWhenIdle() {
        let recorder = Recorder()
        let (clock, source, driver) = makeClock(recorder)
        clock.stepScroll = { _ in false }
        XCTAssertTrue(source.isPaused)
        clock.requestCapture()
        XCTAssertFalse(source.isPaused)
        XCTAssertEqual(source.frameRateRange, FrameRateRange(minimum: 80, maximum: 120, preferred: 120))
        source.tick()
        XCTAssertFalse(source.isPaused, "the render loop still wants a frame")
        driver.pause()
        source.tick()
        XCTAssertTrue(source.isPaused, "nothing to scroll, capture or render: the link pauses")
        XCTAssertFalse(source.tick(), "a paused link does not tick")

        clock.startScrolling()
        XCTAssertFalse(source.isPaused)
        source.tick()
        XCTAssertTrue(source.isPaused, "the scroller said it needs no more frames")
        driver.resume()
        XCTAssertFalse(source.isPaused, "the render loop can wake the clock")
    }

    func testANewRenderDriverReplacesTheOldOne() {
        let recorder = Recorder()
        let (clock, source, old) = makeClock(recorder)
        let new = clock.makeRenderDriver()
        var newTicks = 0
        new.onTick = { newTicks += 1 }
        old.resume()
        XCTAssertTrue(source.isPaused, "a replaced driver no longer wakes the clock")
        new.resume()
        source.tick()
        XCTAssertEqual(newTicks, 1)
        XCTAssertFalse(recorder.events.contains("render"))
    }
}
