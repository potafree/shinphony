import Foundation
import TerminalRenderer
import XCTest
@testable import TerminalUI

/// NR-16c: a timing model of a fling on a 120 Hz panel (device conditions
/// the host cannot show). Positions are device pixels at 3x, 52 px rows.
///
/// Two clocks (main before NR-16c): a scroll clock moves the offset and the
/// view captures right after it; a second display link renders the newest
/// capture, the drawable is handed to main asynchronously and presented in
/// a transaction that also moves the layer to the frame's in-row offset.
/// Assumption (device, not promised by the API, see STATE): Core Animation
/// shows the layer origin of a commit at the first refresh after the commit,
/// the drawable only once its GPU work has finished.
///
/// One clock (NR-16c): the real `FrameClock` steps the scroll, captures and
/// renders in one tick; the in-row offset is drawn into the drawable and the
/// layer never moves, so the screen is one drawable and nothing else.
final class TwoClockFrameModelTests: XCTestCase {
    static let refresh = 1.0 / 120
    static let rowPixels = 52.0

    struct Frame {
        let position: Double
        var topRow: Int { Int((position / TwoClockFrameModelTests.rowPixels).rounded(.down)) }
        var inRow: Double { position - Double(topRow) * TwoClockFrameModelTests.rowPixels }
        let geometryAt: Double
        let drawableAt: Double
        let drawnOffset: Bool
    }

    struct Timing {
        var scrollPeriod = refresh
        var renderPeriod = refresh
        var renderPhase = 0.0
        var mainWork = 0.0015
        var encode = 0.0006
        var gpu = 0.0025
        var mainHop = 0.0004
    }

    struct Result {
        var moving = 0
        var rowOff = 0
        var per100: Double { moving == 0 ? 0 : Double(rowOff) * 100 / Double(moving) }
    }

    static func fling(_ time: Double) -> Double {
        let curve = FlingCurve(velocity: 9000)
        return 200_000 - curve.offset(at: time) * 3
    }

    /// What each refresh shows: the newest geometry and the newest finished
    /// drawable. Row-off: the depicted position is half a row or more away
    /// from the position the shown drawable was captured at.
    static func screen(_ frames: [Frame], duration: Double) -> Result {
        var result = Result()
        var last: Double?
        var vsync = refresh
        while vsync <= duration {
            let geometry = frames.last { $0.geometryAt <= vsync }
            let drawable = frames.last { $0.drawableAt <= vsync }
            if let drawable {
                let layerInRow = drawable.drawnOffset ? 0 : (geometry?.inRow ?? 0)
                let drawnInRow = drawable.drawnOffset ? drawable.inRow : 0
                let depicted = Double(drawable.topRow) * rowPixels + drawnInRow + layerInRow
                if let previous = last, depicted != previous { result.moving += 1 }
                if abs(depicted - drawable.position) >= rowPixels / 2 { result.rowOff += 1 }
                last = depicted
            }
            vsync += refresh
        }
        return result
    }

    static func twoClocks(_ timing: Timing, duration: Double) -> Result {
        var captures: [(time: Double, position: Double)] = []
        var time = 0.0
        while time < duration {
            captures.append((time + timing.mainWork, fling(time)))
            time += timing.scrollPeriod
        }
        var frames: [Frame] = []
        var lastRendered = -1.0
        var tick = timing.renderPhase
        while tick < duration {
            if let capture = captures.last(where: { $0.time <= tick }), capture.time > lastRendered {
                lastRendered = capture.time
                let scheduled = tick + timing.encode
                frames.append(Frame(position: capture.position, geometryAt: scheduled + timing.mainHop,
                                    drawableAt: max(scheduled + timing.mainHop, scheduled + timing.gpu),
                                    drawnOffset: false))
            }
            tick += timing.renderPeriod
        }
        return screen(frames, duration: duration)
    }

    static func oneClock(_ timing: Timing, duration: Double) -> (Result, [String]) {
        let source = ManualTickSource()
        let clock = FrameClock(source: source)
        let driver = clock.makeRenderDriver()
        var order: [String] = []
        var offset = 0.0
        var captured: Double?
        var frames: [Frame] = []
        var now = 0.0
        clock.stepScroll = { tick in
            order.append("step")
            offset = fling(tick.timestamp)
            return true
        }
        clock.capture = { _ in
            order.append("capture")
            captured = offset
            driver.resume()
        }
        driver.onTick = {
            order.append("render")
            guard let position = captured else { return }
            captured = nil
            let done = now + timing.mainWork + timing.encode + timing.gpu
            frames.append(Frame(position: position, geometryAt: done, drawableAt: done, drawnOffset: true))
        }
        clock.startScrolling()
        while now < duration {
            clock.requestCapture()
            now += timing.renderPeriod
            source.tick(period: timing.renderPeriod)
        }
        return (screen(frames, duration: duration), order)
    }

    func testTwoClocksShowRowOffFramesAndOneClockShowsNone() {
        let duration = 1.2
        let configs: [(String, Double, Double)] = [
            ("120 Hz render / 120 Hz scroll", Self.refresh, Self.refresh),
            ("60 Hz render / 120 Hz scroll", 2 * Self.refresh, Self.refresh),
            ("120 Hz render / 60 Hz scroll", Self.refresh, 2 * Self.refresh)
        ]
        var lines: [String] = []
        for (name, render, scroll) in configs {
            var two = Result()
            var one = Result()
            for step in 0 ..< 8 {
                var timing = Timing()
                timing.renderPeriod = render
                timing.scrollPeriod = scroll
                timing.renderPhase = Double(step) * Self.refresh / 8
                let before = Self.twoClocks(timing, duration: duration)
                two.moving += before.moving
                two.rowOff += before.rowOff
                let (after, order) = Self.oneClock(timing, duration: duration)
                one.moving += after.moving
                one.rowOff += after.rowOff
                XCTAssertEqual(Array(order.prefix(3)), ["step", "capture", "render"])
            }
            lines.append(String(format: "%@: two clocks %.1f per 100 moving frames (%d of %d), one clock %.1f (%d of %d)",
                                name, two.per100, two.rowOff, two.moving, one.per100, one.rowOff, one.moving))
            XCTAssertGreaterThan(two.rowOff, 0, "\(name): the model must reproduce the device row-off frames")
            XCTAssertGreaterThan(one.moving, 100, name)
            XCTAssertEqual(one.rowOff, 0, name)
        }
        print("NR-16c model:\n" + lines.joined(separator: "\n"))
    }
}
