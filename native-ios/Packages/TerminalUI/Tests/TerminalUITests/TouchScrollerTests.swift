import XCTest
@testable import TerminalUI

final class TouchScrollerTests: XCTestCase {
    private let frame = 1.0 / 60

    private final class Sink {
        var events: [Int] = []
        var down: Int { events.filter { $0 > 0 }.reduce(0, +) }
        var up: Int { -events.filter { $0 < 0 }.reduce(0, +) }
        var ticks: Int { down + up }
    }

    private func make(lineHeight: Double = 17, coalesces: Bool = false) -> (TouchScroller, Sink) {
        let scroller = TouchScroller(lineHeight: lineHeight, coalescesUntilOutput: coalesces)
        let sink = Sink()
        scroller.onScroll = { sink.events.append($0) }
        return (scroller, sink)
    }

    @discardableResult
    private func pumpFrames(_ scroller: TouchScroller, from time: inout Double, _ count: Int) -> Double {
        for _ in 0 ..< count {
            time += frame
            scroller.frame(at: time)
        }
        return time
    }

    private func fling(_ scroller: TouchScroller, dy: Double, velocity: Double, time: inout Double) {
        scroller.touchDown(at: time)
        let steps = 5
        for step in 1 ... steps {
            scroller.dragChanged(translationY: dy * Double(step) / Double(steps))
            pumpFrames(scroller, from: &time, 1)
        }
        scroller.dragEnded(velocityY: velocity, at: time)
    }

    func testFlingCurveStepsDecreaseMonotonicallyAndStopWithinTwoSeconds() {
        for velocity in [-8000.0, -2500, 300, 2500, 8000, 20000] {
            let curve = FlingCurve(velocity: velocity)
            XCTAssertLessThanOrEqual(curve.duration, 2.0, "v=\(velocity)")
            var time = 0.0
            var previous = Double.infinity
            var steps: [Double] = []
            while !curve.isDone(at: time) {
                let next = time + frame
                let step = abs(curve.offset(at: next) - curve.offset(at: time))
                XCTAssertLessThanOrEqual(step, previous + 1e-9, "v=\(velocity) t=\(next)")
                previous = step
                steps.append(step)
                time = next
            }
            XCTAssertGreaterThan(steps.count, 1, "v=\(velocity)")
            XCTAssertLessThanOrEqual(time, 2.0 + frame, "v=\(velocity)")
            XCTAssertEqual(curve.offset(at: time + 1), curve.offset(at: curve.duration), accuracy: 1e-9)
            XCTAssertEqual(curve.offset(at: 0), 0)
        }
    }

    func testANewTouchCancelsTheFlingWithinOneFrame() {
        let (scroller, sink) = make()
        var time = 0.0
        fling(scroller, dy: -300, velocity: -2500, time: &time)
        pumpFrames(scroller, from: &time, 4)
        XCTAssertTrue(scroller.isFlinging)
        let before = sink.ticks
        scroller.touchDown(at: time)
        XCTAssertFalse(scroller.isFlinging)
        pumpFrames(scroller, from: &time, 1)
        XCTAssertEqual(sink.ticks, before)
        XCTAssertFalse(scroller.needsFrames)
    }

    func testAFlingKeepsSendingWheelEventsAfterLiftOff() {
        let (scroller, sink) = make()
        var time = 0.0
        fling(scroller, dy: -300, velocity: -2500, time: &time)
        let atLift = sink.ticks
        XCTAssertGreaterThan(atLift, 0)
        XCTAssertEqual(sink.up, 0)
        var windows: [Int] = []
        for _ in 0 ..< 4 {
            let before = sink.ticks
            pumpFrames(scroller, from: &time, 5)
            windows.append(sink.ticks - before)
        }
        XCTAssertGreaterThan(sink.ticks, atLift)
        XCTAssertGreaterThan(windows.first!, windows.last!, "\(windows)")
        pumpFrames(scroller, from: &time, 120)
        let settled = sink.ticks
        pumpFrames(scroller, from: &time, 30)
        XCTAssertEqual(sink.ticks, settled)
        XCTAssertFalse(scroller.needsFrames)
    }

    func testTouchDownStopsTheFling() {
        let (scroller, sink) = make()
        var time = 0.0
        fling(scroller, dy: -300, velocity: -2500, time: &time)
        pumpFrames(scroller, from: &time, 4)
        let beforeTouch = sink.ticks
        scroller.touchDown(at: time)
        pumpFrames(scroller, from: &time, 40)
        XCTAssertEqual(sink.ticks, beforeTouch)
        scroller.dragEnded(velocityY: 0, at: time)
        pumpFrames(scroller, from: &time, 10)
        XCTAssertEqual(sink.ticks, beforeTouch)
    }

    func testASlowDragSendsOneEventPerTextLineOfTravel() {
        let (scroller, sink) = make(lineHeight: 18)
        var time = 0.0
        scroller.touchDown(at: time)
        for step in 1 ... 20 {
            scroller.dragChanged(translationY: -36 * Double(step))
            pumpFrames(scroller, from: &time, 6)
        }
        scroller.dragEnded(velocityY: -40, at: time)
        pumpFrames(scroller, from: &time, 30)
        XCTAssertEqual(sink.down, 40)
        XCTAssertEqual(sink.up, 0)
        let settled = sink.ticks
        pumpFrames(scroller, from: &time, 30)
        XCTAssertEqual(sink.ticks, settled)
    }

    func testADownwardFlingScrollsBackwards() {
        let (scroller, sink) = make()
        var time = 0.0
        fling(scroller, dy: 300, velocity: 2500, time: &time)
        pumpFrames(scroller, from: &time, 20)
        XCTAssertGreaterThan(sink.up, 0)
        XCTAssertEqual(sink.down, 0)
    }

    func testAFrameSendsAtMostEightEvents() {
        let (scroller, sink) = make()
        var time = 0.0
        scroller.touchDown(at: time)
        scroller.dragChanged(translationY: -18 * 20)
        pumpFrames(scroller, from: &time, 1)
        XCTAssertEqual(sink.events, [8])
        pumpFrames(scroller, from: &time, 2)
        XCTAssertEqual(sink.events, [8, 8, 4])
    }

    func testReenablingDoesNotReuseOldAccumulatedTravel() {
        let (scroller, sink) = make(lineHeight: 18)
        var time = 0.0
        scroller.touchDown(at: time)
        scroller.dragChanged(translationY: -10)
        pumpFrames(scroller, from: &time, 1)
        XCTAssertEqual(sink.ticks, 0)
        scroller.reset()
        scroller.touchDown(at: time)
        scroller.dragChanged(translationY: -10)
        pumpFrames(scroller, from: &time, 1)
        XCTAssertEqual(sink.ticks, 0)
        scroller.dragChanged(translationY: -18)
        pumpFrames(scroller, from: &time, 1)
        XCTAssertEqual(sink.events, [1])
    }

    func testCoalescedWheelWaitsForTheRedrawAndCapsTheBacklog() {
        let (scroller, sink) = make(lineHeight: 18, coalesces: true)
        var time = 0.0
        scroller.touchDown(at: time)
        scroller.dragChanged(translationY: -18 * 3)
        pumpFrames(scroller, from: &time, 1)
        XCTAssertEqual(sink.events, [3])
        scroller.dragChanged(translationY: -18 * 100)
        pumpFrames(scroller, from: &time, 3)
        XCTAssertEqual(sink.events, [3])
        scroller.outputArrived()
        pumpFrames(scroller, from: &time, 1)
        XCTAssertEqual(sink.events, [3, 24])
        scroller.dragChanged(translationY: -18 * 105)
        pumpFrames(scroller, from: &time, 60)
        XCTAssertEqual(sink.events, [3, 24])
        pumpFrames(scroller, from: &time, 40)
        XCTAssertEqual(sink.events, [3, 24, 5])
    }

    func testDispatcherKeepsTheSubTickRemainder() {
        var dispatcher = WheelScrollDispatcher(lineHeight: 10)
        XCTAssertEqual(dispatcher.tickDistance, 18)
        dispatcher.moveTo(17)
        XCTAssertEqual(dispatcher.takeFrame(), 0)
        dispatcher.moveTo(37)
        XCTAssertEqual(dispatcher.takeFrame(), 2)
        XCTAssertEqual(dispatcher.dispatchedOffset, 36)
        dispatcher.moveTo(-1)
        XCTAssertEqual(dispatcher.takeFrame(), -2)
        dispatcher.moveTo(18 * 100)
        dispatcher.dropBacklogBeyond(24)
        XCTAssertEqual(dispatcher.takeAll(), 24)
        dispatcher.lineHeight = .nan
        XCTAssertEqual(dispatcher.lineHeight, 10)
    }
}
