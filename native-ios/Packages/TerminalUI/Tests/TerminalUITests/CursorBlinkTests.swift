import CoreGraphics
import Foundation
import TerminalCore
import XCTest
@testable import TerminalUI

/// NR-22: the cursor blinks 0.5 s on / 0.5 s off, restarts "on" on a
/// keystroke or output that moves the cursor, stops off screen or in the
/// background, and follows the program's DECSCUSR blink or steady shape.
final class CursorBlinkTests: XCTestCase {
    private final class Clock {
        var now = 0.0
    }

    private func running(at time: Double = 0) -> CursorBlinker {
        let blinker = CursorBlinker()
        blinker.setOnScreen(true, at: time)
        blinker.setBlinking(true, at: time)
        return blinker
    }

    private func make() throws -> (TerminalController, Clock) {
        let terminal = try Terminal(cols: 20, rows: 5, cellWidth: 16, cellHeight: 34, scrollbackLines: 100)
        let controller = try TerminalController(terminal: terminal, cellPixelWidth: 16, cellPixelHeight: 34, scale: 2)
        _ = controller.layout(viewSize: CGSize(width: 160, height: 85))
        let clock = Clock()
        controller.clock = { clock.now }
        controller.blinker.setOnScreen(true, at: 0)
        controller.feed(Data("\u{1B}[1 q$ ".utf8))
        _ = try controller.captureFrame()
        return (controller, clock)
    }

    func testBlinkPhaseIsHalfASecondOnThenHalfASecondOff() {
        let blinker = running()
        XCTAssertTrue(blinker.isRunning)
        for (time, on) in [(0.0, true), (0.1, true), (0.49, true), (0.5, false), (0.99, false),
                           (1.0, true), (1.49, true), (1.6, false), (10.25, true), (10.75, false)] {
            XCTAssertEqual(blinker.isOn(at: time), on, "t=\(time)")
        }
        XCTAssertEqual(blinker.nextFlip(after: 0.1) ?? -1, 0.5, accuracy: 1e-9)
        XCTAssertEqual(blinker.nextFlip(after: 0.5) ?? -1, 1.0, accuracy: 1e-9)
        XCTAssertEqual(blinker.nextFlip(after: 0.7) ?? -1, 1.0, accuracy: 1e-9)
        XCTAssertEqual(CursorBlinker.interval, 0.5)
    }

    func testAKeystrokeResetsTheBlinkToOn() throws {
        let (c, clock) = try make()
        XCTAssertTrue(c.blinker.isRunning)
        clock.now = 0.7
        XCTAssertFalse(c.blinker.isOn(at: 0.7))
        c.insertText("a")
        XCTAssertTrue(c.blinker.isOn(at: 0.7), "typing shows the cursor at once")
        XCTAssertTrue(c.blinker.isOn(at: 1.19))
        XCTAssertFalse(c.blinker.isOn(at: 1.2))
        XCTAssertEqual(c.blinker.nextFlip(after: 0.7) ?? -1, 1.2, accuracy: 1e-9)
        clock.now = 1.3
        c.pressKeyBar(.escape)
        XCTAssertTrue(c.blinker.isOn(at: 1.3), "key bar keys count as keystrokes")
    }

    func testOutputThatMovesTheCursorResetsTheBlink() throws {
        let (c, clock) = try make()
        clock.now = 0.6
        XCTAssertFalse(c.blinker.isOn(at: 0.6))
        c.feed(Data("ls".utf8))
        XCTAssertTrue(c.blinker.isOn(at: 0.6), "echo at the cursor")
        clock.now = 1.2
        XCTAssertFalse(c.blinker.isOn(at: 1.2))
        c.feed(Data("\u{1B}7\u{1B}[4;1Hstatus\u{1B}8".utf8))
        XCTAssertFalse(c.blinker.isOn(at: 1.2), "output elsewhere that leaves the cursor where it was")
    }

    func testBlinkStopsWhileOffScreenOrInTheBackground() {
        let blinker = running()
        blinker.setOnScreen(false, at: 0.7)
        XCTAssertFalse(blinker.isRunning)
        XCTAssertNil(blinker.nextFlip(after: 0.7))
        XCTAssertTrue(blinker.isOn(at: 0.7), "a stopped cursor is drawn steady")
        blinker.setOnScreen(true, at: 2.3)
        XCTAssertTrue(blinker.isRunning)
        XCTAssertTrue(blinker.isOn(at: 2.3), "coming back starts on")
        XCTAssertEqual(blinker.nextFlip(after: 2.3) ?? -1, 2.8, accuracy: 1e-9)
        blinker.setAppActive(false, at: 2.9)
        XCTAssertFalse(blinker.isRunning)
        XCTAssertNil(blinker.nextFlip(after: 2.9))
        blinker.setAppActive(true, at: 5)
        XCTAssertTrue(blinker.isRunning)
        XCTAssertTrue(blinker.isOn(at: 5))
    }

    func testTheProgramsSteadyOrBlinkingCursorShapeDecidesTheBlink() throws {
        let (c, clock) = try make()
        XCTAssertTrue(c.blinker.isBlinking)
        for (sequence, blinking) in [("\u{1B}[2 q", false), ("\u{1B}[5 q", true), ("\u{1B}[4 q", false),
                                     ("\u{1B}[3 q", true), ("\u{1B}[6 q", false), ("\u{1B}[1 q", true)] {
            clock.now += 0.3
            c.feed(Data(sequence.utf8))
            let frame = try c.captureFrame()
            XCTAssertEqual(frame.cursor?.blinking, blinking, sequence.debugDescription)
            XCTAssertEqual(c.blinker.isBlinking, blinking, sequence.debugDescription)
            XCTAssertEqual(c.blinker.isRunning, blinking)
        }
        c.feed(Data("\u{1B}[?25l".utf8))
        _ = try c.captureFrame()
        XCTAssertFalse(c.blinker.isRunning, "a hidden cursor does not blink")
    }
}
