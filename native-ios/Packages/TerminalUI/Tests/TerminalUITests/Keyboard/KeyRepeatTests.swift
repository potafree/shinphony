import Foundation
import TerminalCore
import XCTest
@testable import TerminalUI

final class KeyRepeatTests: XCTestCase {
    private func hold(_ key: HardwareKey, for seconds: TimeInterval, step: TimeInterval = 0.004)
        throws -> (repeats: [TimeInterval], sent: SentBytes, keyboard: TerminalKeyboard) {
        let (controller, _, sent) = try makeInputController()
        let keyboard = TerminalKeyboard(controller: controller)
        let start: TimeInterval = 100
        XCTAssertTrue(keyboard.keyDown(key, at: start))
        var repeats: [TimeInterval] = []
        var now = start
        while now < start + seconds {
            now += step
            for _ in 0 ..< keyboard.repeatDue(at: now) { repeats.append(now - start) }
        }
        return (repeats, sent, keyboard)
    }

    func testAHeldArrowRepeatsAfterHalfASecondAtLeastTwentyPerSecond() throws {
        let (repeats, sent, keyboard) = try hold(.key(HID.up), for: 1.5)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(repeats.first), 0.5)
        XCTAssertLessThan(try XCTUnwrap(repeats.first), 0.5 + KeyRepeater.interval)
        let afterDelay = repeats.filter { $0 > 0.5 && $0 <= 1.5 }.count
        XCTAssertGreaterThanOrEqual(Double(afterDelay) / 1.0, 20)
        XCTAssertEqual(sent.writes.count, 1 + repeats.count)
        XCTAssertTrue(sent.writes.allSatisfy { $0 == Data("\u{1B}[A".utf8) })
        keyboard.keyUp(.key(HID.up))
        XCTAssertNil(keyboard.nextRepeatDeadline)
        XCTAssertEqual(keyboard.repeatDue(at: 1000), 0)
    }

    func testAHeldBackspaceRepeatsAndAnotherKeyTakesOver() throws {
        let (repeats, sent, keyboard) = try hold(.key(HID.backspace), for: 1.0)
        XCTAssertGreaterThanOrEqual(repeats.count, 10)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(repeats.first), 0.5)
        XCTAssertTrue(sent.writes.allSatisfy { $0 == Data([0x7F]) })
        sent.clear()
        keyboard.keyDown(.key(HID.left), at: 101)
        keyboard.keyUp(.key(HID.backspace))
        XCTAssertNotNil(keyboard.nextRepeatDeadline)
        XCTAssertEqual(keyboard.repeatDue(at: 101.2), 0)
        let repeated = keyboard.repeatDue(at: 101.6)
        XCTAssertGreaterThan(repeated, 0)
        XCTAssertEqual(sent.text, String(repeating: "\u{1B}[D", count: 1 + repeated))
    }

    func testKeysLeftToTextInputDoNotRepeatHere() throws {
        let (controller, _, sent) = try makeInputController()
        let keyboard = TerminalKeyboard(controller: controller)
        XCTAssertFalse(keyboard.keyDown(.key(HID.a, "a"), at: 0))
        XCTAssertNil(keyboard.nextRepeatDeadline)
        XCTAssertEqual(keyboard.repeatDue(at: 5), 0)
        XCTAssertTrue(sent.isEmpty)
    }
}

final class KittyKeyboardTests: XCTestCase {
    func testKittyDisambiguateEncodesEscapeAndControlLetters() throws {
        let (controller, _, sent) = try makeInputController()
        let keyboard = TerminalKeyboard(controller: controller)
        controller.feed(Data("\u{1B}[>1u".utf8))
        XCTAssertTrue(keyboard.keyDown(.key(HID.escape, "\u{1B}"), at: 0))
        XCTAssertEqual(sent.text, "\u{1B}[27u")
        sent.clear()
        XCTAssertTrue(keyboard.keyDown(.key(HID.c, "c", control: true), at: 0))
        XCTAssertEqual(sent.text, "\u{1B}[99;5u")
        sent.clear()
        XCTAssertFalse(keyboard.keyUp(.key(HID.escape, "\u{1B}")))
        XCTAssertTrue(sent.isEmpty)
    }

    func testKittyReportEventsSendsTheKeyRelease() throws {
        let (controller, _, sent) = try makeInputController()
        let keyboard = TerminalKeyboard(controller: controller)
        controller.feed(Data("\u{1B}[>3u".utf8))
        XCTAssertTrue(keyboard.keyDown(.key(HID.escape, "\u{1B}"), at: 0))
        XCTAssertTrue(keyboard.keyUp(.key(HID.escape, "\u{1B}")))
        XCTAssertEqual(sent.writes.map { String(decoding: $0, as: UTF8.self) }, ["\u{1B}[27u", "\u{1B}[27;1:3u"])
        controller.feed(Data("\u{1B}[<u".utf8))
        sent.clear()
        keyboard.keyDown(.key(HID.escape, "\u{1B}"), at: 0)
        XCTAssertFalse(keyboard.keyUp(.key(HID.escape, "\u{1B}")))
        XCTAssertEqual(sent.text, "\u{1B}")
    }
}
