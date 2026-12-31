import CoreGraphics
import Foundation
import TerminalCore
import XCTest
@testable import TerminalUI

/// #979 PW-B (D2): the cursor settles to steady-on after 15 s with no input or output and restarts "on" at the
/// next keystroke or output; in Low Power Mode it stays steady.
final class CursorBlinkSettleTests: XCTestCase {
    private func running(at time: Double = 0) -> CursorBlinker {
        let blinker = CursorBlinker()
        blinker.setOnScreen(true, at: time)
        blinker.setBlinking(true, at: time)
        return blinker
    }

    func testBlinkSettlesAfter15sIdleAndRestartsOnInput() {
        let blinker = running()
        XCTAssertEqual(CursorBlinker.settleInterval, 15)
        XCTAssertFalse(blinker.isOn(at: 14.6), "still blinking just before the settle")
        XCTAssertEqual(blinker.nextFlip(after: 14.6) ?? -1, 15.0, accuracy: 1e-9,
                       "an off cursor turns on at the settle time")
        XCTAssertTrue(blinker.isOn(at: 15.2), "settled: steady on")
        XCTAssertTrue(blinker.isOn(at: 60), "still steady a minute later")
        XCTAssertNil(blinker.nextFlip(after: 15.0), "settled: no timer")
        XCTAssertNil(blinker.nextFlip(after: 120))

        blinker.reset(at: 100)
        XCTAssertTrue(blinker.isOn(at: 100.2), "a keystroke restarts it on")
        XCTAssertFalse(blinker.isOn(at: 100.6))
        XCTAssertEqual(blinker.nextFlip(after: 100.1) ?? -1, 100.5, accuracy: 1e-9)
        XCTAssertTrue(blinker.isOn(at: 115.1), "settles again 15 s after that keystroke")
        XCTAssertNil(blinker.nextFlip(after: 115.1))

        blinker.noteActivity(at: 200)
        XCTAssertTrue(blinker.isOn(at: 200.1), "output restarts a settled cursor on")
        XCTAssertFalse(blinker.isOn(at: 200.6))
        XCTAssertNotNil(blinker.nextFlip(after: 200.6))
    }

    func testOutputKeepsTheCursorBlinkingPastFifteenSeconds() {
        let blinker = running()
        for second in stride(from: 5.0, through: 40.0, by: 5.0) { blinker.noteActivity(at: second) }
        XCTAssertNotNil(blinker.nextFlip(after: 40.1), "output every 5 s keeps it blinking")
        XCTAssertNil(blinker.nextFlip(after: 55.1), "15 s after the last output it settles")
    }

    func testBlinkSteadyInLowPowerMode() {
        let blinker = running()
        blinker.setLowPowerMode(true, at: 1)
        XCTAssertFalse(blinker.isRunning)
        XCTAssertTrue(blinker.isOn(at: 1.6), "steady on in Low Power Mode")
        XCTAssertNil(blinker.nextFlip(after: 1.6))
        blinker.setLowPowerMode(false, at: 3)
        XCTAssertTrue(blinker.isRunning)
        XCTAssertTrue(blinker.isOn(at: 3.1), "restarts on")
        XCTAssertEqual(blinker.nextFlip(after: 3.1) ?? -1, 3.5, accuracy: 1e-9)
    }

    func testControllerOutputAndKeystrokesRestartASettledCursor() throws {
        let terminal = try Terminal(cols: 20, rows: 5, cellWidth: 16, cellHeight: 34, scrollbackLines: 100)
        let controller = try TerminalController(terminal: terminal, cellPixelWidth: 16, cellPixelHeight: 34, scale: 2)
        _ = controller.layout(viewSize: CGSize(width: 160, height: 85))
        var now = 0.0
        controller.clock = { now }
        controller.blinker.setOnScreen(true, at: 0)
        controller.feed(Data("\u{1B}[1 q$ ".utf8))
        _ = try controller.captureFrame()
        XCTAssertTrue(controller.blinker.isRunning)
        now = 20
        XCTAssertNil(controller.blinker.nextFlip(after: now), "settled after 15 s idle")
        controller.feed(Data("\u{1B}7\u{1B}[4;1Hstatus\u{1B}8".utf8))
        XCTAssertNotNil(controller.blinker.nextFlip(after: now), "output, even away from the cursor, restarts it")
        now = 40
        XCTAssertNil(controller.blinker.nextFlip(after: now))
        controller.insertText("a")
        XCTAssertNotNil(controller.blinker.nextFlip(after: now), "a keystroke restarts it")
    }
}
