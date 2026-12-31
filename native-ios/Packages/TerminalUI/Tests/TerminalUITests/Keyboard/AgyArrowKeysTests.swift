import Foundation
import TerminalCore
import XCTest
@testable import TerminalUI

/// #941: the byte stream the real `agy` CLI emits on startup (captured from a
/// PTY probe) must leave every arrow path sending a plain `ESC [ A/B/C/D`,
/// which agy accepts (verified against the real binary).
final class AgyArrowKeysTests: XCTestCase {
    private static let agyStartup = "\u{1B}[?2026$p\u{1B}[?2027$p\u{1B}]7501;?\u{07}\u{1B}]11;?\u{07}"
        + "\u{1B}[>4m\u{1B}[?1049h\u{1B}[?25l\u{1B}[?5W\u{1B}[?2004h\u{1B}[>4;2m\u{1B}[>5u\u{1B}[?u"

    private func make() throws -> (TerminalController, TerminalKeyboard, SentBytes) {
        let (controller, _, sent) = try makeInputController()
        controller.feed(Data(Self.agyStartup.utf8))
        sent.clear() // terminal replies to agy's queries are not keys
        return (controller, TerminalKeyboard(controller: controller), sent)
    }

    func testKeyBarArrowsAfterAgyStartup() throws {
        let (controller, _, sent) = try make()
        let expected: [KeyBarKey: String] = [.up: "\u{1B}[A", .down: "\u{1B}[B", .right: "\u{1B}[C", .left: "\u{1B}[D"]
        for (key, bytes) in expected {
            sent.clear()
            controller.pressKeyBar(key)
            XCTAssertEqual(sent.text, bytes, key.title)
        }
    }

    func testSpacebarTrackpadArrowsAfterAgyStartup() throws {
        let (controller, _, sent) = try make()
        XCTAssertTrue(controller.sendCursorSteps(horizontal: -2, vertical: 1))
        XCTAssertEqual(sent.text, "\u{1B}[D\u{1B}[D\u{1B}[A")
    }

    func testHardwareArrowsAfterAgyStartup() throws {
        let (_, keyboard, sent) = try make()
        for (usage, bytes) in [(HID.up, "\u{1B}[A"), (HID.down, "\u{1B}[B"), (HID.right, "\u{1B}[C"), (HID.left, "\u{1B}[D")] {
            sent.clear()
            XCTAssertTrue(keyboard.keyDown(.key(usage), at: 0))
            keyboard.keyUp(.key(usage))
            XCTAssertEqual(sent.text, bytes)
        }
    }
}
