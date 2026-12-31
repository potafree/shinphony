import Foundation
import ShinKit
import ShinModels
import XCTest
@testable import TerminalUI

/// #979 PW-B (P0-3, NR-16c): the one frame clock asks the display for the range of the most demanding reason it
/// has (scroll, output, partial output, blink), clamped by the Frame Rate setting, Low Power Mode and heat, and
/// pauses the link when nothing wants frames.
final class FrameDemandTests: XCTestCase {
    /// A manual display link that counts range writes.
    final class CountingSource: FrameTickSource {
        var onTick: ((FrameTick) -> Void)?
        var isPaused = true
        var rangeWrites = 0
        var frameRateRange: FrameRateRange? { didSet { rangeWrites += 1 } }
        private(set) var ticks = 0
        private var now = 0.0
        func invalidate() {}

        @discardableResult
        func tick() -> Bool {
            now += 1.0 / 120
            guard !isPaused else { return false }
            ticks += 1
            onTick?(FrameTick(timestamp: now, targetTimestamp: now + 1.0 / 120))
            return true
        }
    }

    private func makeClock() -> (FrameClock, CountingSource, ClockFrameDriver) {
        let source = CountingSource()
        let clock = FrameClock(source: source, budgeted: true)
        let driver = clock.makeRenderDriver()
        clock.capture = { _ in driver.resume() }
        clock.stepScroll = { _ in true }
        return (clock, source, driver)
    }

    private func range(_ min: Float, _ max: Float, _ preferred: Float) -> FrameRateRange {
        FrameRateRange(minimum: min, maximum: max, preferred: preferred)
    }

    func testScrollActiveThenDeceleratingThenIdlePausesTheLink() {
        let (clock, source, _) = makeClock()
        clock.scrollDemand = .scrollActive
        clock.startScrolling()
        XCTAssertFalse(source.isPaused)
        XCTAssertEqual(source.frameRateRange, range(80, 120, 120), "touch drag and fast fling: 120 Hz")
        clock.scrollDemand = .scrollDecelerating
        XCTAssertEqual(source.frameRateRange, range(40, 60, 60), "slow deceleration tail: 60 Hz")
        clock.stopScrolling()
        XCTAssertTrue(source.isPaused, "idle: the link pauses (0 Hz, the panel drops to its floor)")
        XCTAssertFalse(source.tick())
    }

    func testOutputIsCappedAtSixtyAndAtThirtyInLowPowerOrHeat() {
        let (clock, source, driver) = makeClock()
        clock.requestCapture(.output)
        XCTAssertEqual(source.frameRateRange, range(30, 60, 60), "streaming output: 60 Hz, not 120")
        clock.powerState = PowerStateSnapshot(isLowPowerMode: true)
        XCTAssertEqual(source.frameRateRange, range(30, 30, 30), "Low Power Mode: 30 Hz")
        clock.powerState = PowerStateSnapshot(thermalState: .serious)
        XCTAssertEqual(source.frameRateRange, range(30, 30, 30), "serious heat: 30 Hz")
        clock.powerState = .nominal
        XCTAssertEqual(source.frameRateRange, range(30, 60, 60))
        source.tick()
        driver.pause()
        XCTAssertTrue(source.isPaused)
    }

    func testFps30SettingCapsTheLinkRangeAtThirty() {
        let (clock, source, _) = makeClock()
        clock.frameRateSetting = .fps30
        clock.startScrolling()
        XCTAssertEqual(source.frameRateRange?.maximum, 30, "Frame Rate 30 caps even scrolling")
        XCTAssertEqual(source.frameRateRange?.preferred, 30)
        clock.frameRateSetting = .fps60
        XCTAssertEqual(source.frameRateRange, range(60, 60, 60))
        clock.frameRateSetting = .auto
        XCTAssertEqual(source.frameRateRange, range(80, 120, 120))
    }

    func testPartialOutputRunsAtFifteenToThirtyAndPausesInLowPowerMode() {
        let (clock, source, _) = makeClock()
        clock.requestCapture(.partialOutput)
        XCTAssertEqual(source.frameRateRange, range(15, 30, 30))
        XCTAssertFalse(source.isPaused)
        clock.powerState = PowerStateSnapshot(isLowPowerMode: true)
        XCTAssertTrue(source.isPaused, "under a sheet in Low Power Mode nothing is drawn (D4)")
        clock.powerState = .nominal
        XCTAssertFalse(source.isPaused, "the capture still waiting draws once power allows")
    }

    func testBlinkRedrawAsksForTheLowestBand() {
        let (clock, source, driver) = makeClock()
        clock.noteRenderDemand(.blink)
        driver.resume()
        XCTAssertEqual(source.frameRateRange, range(10, 24, 10), "a blink flip keeps the panel at 10 Hz")
        clock.powerState = PowerStateSnapshot(isLowPowerMode: true)
        XCTAssertTrue(source.isPaused)
    }

    func testTheMostDemandingReasonWins() {
        let (clock, source, _) = makeClock()
        clock.noteRenderDemand(.blink)
        clock.requestCapture(.output)
        XCTAssertEqual(source.frameRateRange, range(30, 60, 60))
        clock.startScrolling()
        XCTAssertEqual(source.frameRateRange, range(80, 120, 120))
    }

    func testTheRangeIsWrittenOnlyWhenItChanges() {
        let (clock, source, _) = makeClock()
        for _ in 0 ..< 50 {
            clock.requestCapture(.output)
            source.tick()
        }
        XCTAssertEqual(source.rangeWrites, 1, "50 output frames, one range write")
        clock.startScrolling()
        for _ in 0 ..< 50 { clock.requestCapture(.output); source.tick() }
        XCTAssertEqual(source.rangeWrites, 2, "the scroll band is written once")
    }

    /// `pause()` stops the link at once instead of after one more wasted tick.
    func testPauseStopsLinkWithoutExtraTick() {
        let (clock, source, driver) = makeClock()
        defer { withExtendedLifetime(clock) {} }
        driver.resume()
        XCTAssertFalse(source.isPaused)
        XCTAssertTrue(source.tick())
        driver.pause()
        XCTAssertTrue(source.isPaused, "paused on the main thread right away")
        XCTAssertFalse(source.tick(), "no extra tick")
        XCTAssertEqual(source.ticks, 1)

        driver.resume()
        let paused = expectation(description: "pause from the render queue")
        DispatchQueue.global().async {
            driver.pause()
            DispatchQueue.main.async { paused.fulfill() }
        }
        wait(for: [paused], timeout: 2)
        XCTAssertTrue(source.isPaused, "a pause from the render queue reaches the link before the next tick")
        XCTAssertFalse(source.tick())
        XCTAssertEqual(source.ticks, 1)
    }

    /// An unbudgeted clock (the default) keeps the NR-16c 80-120 Hz range.
    func testAnUnbudgetedClockKeepsTheActiveRange() {
        let source = CountingSource()
        let clock = FrameClock(source: source)
        clock.requestCapture(.blink)
        XCTAssertEqual(source.frameRateRange, .active)
    }
}
