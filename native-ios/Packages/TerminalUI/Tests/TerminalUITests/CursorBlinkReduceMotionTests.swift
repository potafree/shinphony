import CoreGraphics
import Foundation
import TerminalCore
@testable import TerminalUI
import XCTest

final class CursorBlinkReduceMotionTests: XCTestCase {
    private final class Clock {
        var now = 0.0
    }

    func testReduceMotionKeepsCursorSteadyAndStopsFlipSchedule() {
        let blinker = CursorBlinker()
        blinker.setOnScreen(true, at: 0)
        blinker.setBlinking(true, at: 0)
        XCTAssertTrue(blinker.isRunning)
        XCTAssertFalse(blinker.isOn(at: 0.6))

        blinker.setReduceMotion(true, at: 0.6)
        XCTAssertTrue(blinker.isReduceMotion)
        XCTAssertFalse(blinker.isRunning)
        XCTAssertTrue(blinker.isOn(at: 0.6))
        XCTAssertTrue(blinker.isOn(at: 1.6))
        XCTAssertNil(blinker.nextFlip(after: 0.6))

        blinker.setReduceMotion(false, at: 2.0)
        XCTAssertFalse(blinker.isReduceMotion)
        XCTAssertTrue(blinker.isRunning)
        XCTAssertTrue(blinker.isOn(at: 2.0))
        XCTAssertFalse(blinker.isOn(at: 2.5))
        XCTAssertEqual(blinker.nextFlip(after: 2.0) ?? -1, 2.5, accuracy: 1e-9)
    }

    func testBlinkAllowedOffKeepsCursorSteadyEvenWhenProgramRequestsBlink() throws {
        let terminal = try Terminal(cols: 20, rows: 5, cellWidth: 16, cellHeight: 34, scrollbackLines: 100)
        defer { terminal.close() }
        let controller = try TerminalController(terminal: terminal, cellPixelWidth: 16, cellPixelHeight: 34, scale: 2)
        let clock = Clock()
        controller.clock = { clock.now }
        controller.blinker.setOnScreen(true, at: 0)
        controller.blinker.setBlinkAllowed(false, at: 0)
        controller.feed(Data("\u{1B}[1 q$ ".utf8))
        let frame = try controller.captureFrame()
        XCTAssertEqual(frame.cursor?.blinking, true)
        XCTAssertFalse(controller.blinker.isBlinkAllowed)
        XCTAssertFalse(controller.blinker.isRunning)
        XCTAssertTrue(controller.blinker.isOn(at: 0.6))
        XCTAssertNil(controller.blinker.nextFlip(after: 0.6))
    }

    func testCursorBlinkResetHookFiresOnDeliverEvenWhenOnSendReplaced() throws {
        let terminal = try Terminal(cols: 20, rows: 5, cellWidth: 16, cellHeight: 34, scrollbackLines: 100)
        defer { terminal.close() }
        let controller = try TerminalController(terminal: terminal, cellPixelWidth: 16, cellPixelHeight: 34, scale: 2)
        let clock = Clock()
        controller.clock = { clock.now }
        controller.blinker.setOnScreen(true, at: 0)
        controller.feed(Data("\u{1B}[1 q$ ".utf8))
        _ = try controller.captureFrame()

        var resetCount = 0
        controller.onSend = { _ in }
        controller.onCursorBlinkReset = { resetCount += 1 }
        clock.now = 0.7
        XCTAssertFalse(controller.blinker.isOn(at: 0.7))
        controller.insertText("a")
        XCTAssertEqual(resetCount, 1)
        XCTAssertTrue(controller.blinker.isOn(at: 0.7))
    }
}
