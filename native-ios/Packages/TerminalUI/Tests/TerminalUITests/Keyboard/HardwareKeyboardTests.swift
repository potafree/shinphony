import CoreGraphics
import Foundation
import TerminalCore
import XCTest
@testable import TerminalUI

final class HardwareKeyboardTests: XCTestCase {
    private func make() throws -> (TerminalKeyboard, TerminalController, SentBytes) {
        let (controller, _, sent) = try makeInputController()
        return (TerminalKeyboard(controller: controller), controller, sent)
    }

    func testPageUpPageDownBackspaceAndEnterSendTheirSequences() throws {
        let (keyboard, _, sent) = try make()
        let expected: [(Int, String)] = [
            (HID.pageUp, "\u{1B}[5~"), (HID.pageDown, "\u{1B}[6~"), (HID.backspace, "\u{7F}"), (HID.enter, "\r"),
        ]
        for (usage, bytes) in expected {
            sent.clear()
            XCTAssertTrue(keyboard.keyDown(.key(usage), at: 0))
            XCTAssertEqual(sent.text, bytes)
        }
    }

    func testEveryKeyBarKeyAndABarModifierOnAHardwareKey() throws {
        let (keyboard, controller, sent) = try make()
        let expected: [KeyBarKey: String] = [
            .escape: "\u{1B}", .tab: "\t", .left: "\u{1B}[D", .down: "\u{1B}[B", .up: "\u{1B}[A",
            .right: "\u{1B}[C", .text("|"): "|", .text("~"): "~", .text("/"): "/", .enter: "\r",
        ]
        for key in KeyBarKey.standard where key != .ctrl && key != .alt {
            sent.clear()
            controller.pressKeyBar(key)
            XCTAssertEqual(sent.text, expected[key], key.title)
        }
        sent.clear()
        controller.pressKeyBar(.ctrl)
        XCTAssertTrue(keyboard.keyDown(.key(HID.up), at: 0))
        XCTAssertEqual(sent.text, "\u{1B}[1;5A")
        XCTAssertEqual(controller.latchedModifiers, [])
    }

    func testModifierKeysAloneAndTheBarLatchesSendNothing() throws {
        let (keyboard, controller, sent) = try make()
        for usage in [HID.leftGUI, HID.leftControl, HID.leftShift, HID.leftAlt] {
            XCTAssertFalse(keyboard.keyDown(.key(usage, command: usage == HID.leftGUI), at: 0))
        }
        controller.pressKeyBar(.ctrl)
        controller.pressKeyBar(.alt)
        XCTAssertTrue(sent.isEmpty)
    }

    func testKeysGoThroughTheEncoderWithTheLiveModes() throws {
        let (keyboard, controller, sent) = try make()
        XCTAssertTrue(keyboard.keyDown(.key(HID.up), at: 0))
        controller.feed(Data("\u{1B}[?1h".utf8))
        keyboard.keyDown(.key(HID.up), at: 0)
        keyboard.keyDown(.key(HID.c, "c", control: true), at: 0)
        keyboard.keyDown(.key(HID.enter, "\r", shift: true), at: 0)
        XCTAssertEqual(sent.writes.map { String(decoding: $0, as: UTF8.self) },
                       ["\u{1B}[A", "\u{1B}OA", "\u{03}", "\u{1B}[27;2;13~"])
    }

    func testKeyUpPlainLettersAndUnknownKeysAreLeftToTextInput() throws {
        let (keyboard, _, sent) = try make()
        XCTAssertFalse(keyboard.keyUp(.key(HID.up)))
        XCTAssertFalse(keyboard.keyDown(.key(HID.a, "a"), at: 0))
        XCTAssertFalse(keyboard.keyDown(.key(HID.unknown), at: 0))
        XCTAssertTrue(sent.isEmpty)
    }

    func testOptionLetterIsThePlatformsUnlessOptionIsAlt() throws {
        let (keyboard, _, sent) = try make()
        XCTAssertFalse(keyboard.keyDown(.key(HID.b, "b", alt: true), at: 0))
        XCTAssertTrue(sent.isEmpty)
        XCTAssertTrue(keyboard.keyDown(.key(HID.up, alt: true), at: 0))
        XCTAssertEqual(sent.text, "\u{1B}[1;3A")
        sent.clear()
        keyboard.optionAsAlt = true
        XCTAssertTrue(keyboard.keyDown(.key(HID.b, "b", alt: true), at: 0))
        XCTAssertEqual(sent.text, "\u{1B}b")
    }

    func testCommandChordsAreAppCommandsNotTerminalInput() throws {
        let (keyboard, _, sent) = try make()
        let chords: [(Int, String)] = [
            (HID.t, "t"), (HID.w, "w"), (HID.k, "k"), (HID.digit1, "1"), (HID.comma, ","), (HID.backslash, "\\"),
            (HID.bracketLeft, "["), (HID.n, "n"),
        ]
        for (usage, characters) in chords {
            XCTAssertFalse(keyboard.keyDown(.key(usage, characters, command: true), at: 0), characters)
        }
        XCTAssertTrue(sent.isEmpty)
        XCTAssertEqual(TerminalCommand.matching(.key(HID.k, "k", command: true)), .switchSession)
        XCTAssertEqual(TerminalCommand.matching(.key(HID.bracketLeft, "[", command: true)), .previousSession)
        XCTAssertEqual(TerminalCommand.matching(.key(HID.n, "n", command: true)), .newSession)
        XCTAssertEqual(TerminalCommand.matching(.key(HID.digit1, "1", command: true)), .tool(1))
        XCTAssertEqual(TerminalCommand.matching(.key(0x22, "5", command: true)), .tool(5))
        XCTAssertEqual(TerminalCommand.matching(.key(HID.w, "w", command: true)), .closeSession)
        XCTAssertNil(TerminalCommand.matching(.key(0x23, "6", command: true)))
        XCTAssertNil(TerminalCommand.matching(.key(HID.k, "k")))
        XCTAssertNil(TerminalCommand.matching(.key(HID.k, "K", shift: true, command: true)))
        XCTAssertNil(TerminalCommand.matching(.key(HID.k, "k", control: true, command: true)))
        XCTAssertEqual(TerminalCommand.all.count, 12)
        XCTAssertEqual(Set(TerminalCommand.all.map(\.input)).count, 12)
    }

    func testClipboardChordsOnApple() throws {
        let (keyboard, controller, sent) = try make()
        XCTAssertEqual(TerminalCommand.matching(.key(HID.c, "c", command: true)), .copy)
        XCTAssertEqual(TerminalCommand.matching(.key(HID.v, "v", command: true)), .paste)
        XCTAssertEqual(TerminalCommand.matching(.key(HID.a, "a", command: true)), .selectAll)
        XCTAssertNil(TerminalCommand.matching(.key(HID.c, "c", control: true)))
        controller.feed(Data("alpha beta".utf8))
        var copied: [String] = []
        keyboard.writePasteboard = { copied.append($0) }
        XCTAssertFalse(keyboard.perform(.copy))
        XCTAssertTrue(keyboard.perform(.selectAll))
        XCTAssertTrue(keyboard.perform(.copy))
        XCTAssertEqual(copied.first?.hasPrefix("alpha beta"), true)
        var commands: [TerminalCommand] = []
        keyboard.onCommand = { commands.append($0) }
        XCTAssertTrue(keyboard.perform(.tool(2)))
        XCTAssertTrue(keyboard.perform(.switchSession))
        XCTAssertEqual(commands, [.tool(2), .switchSession])
        XCTAssertTrue(sent.isEmpty)
    }

    func testCommittedTextGoesOutAsTypedReturnAndBackspaceAreKeys() throws {
        let (keyboard, controller, sent) = try make()
        controller.insertText("ls -la")
        controller.deleteBackward()
        keyboard.keyDown(.key(HID.enter, "\r"), at: 0)
        XCTAssertEqual(sent.writes.map { String(decoding: $0, as: UTF8.self) }, ["ls -la", "\u{7F}", "\r"])
        sent.clear()
        controller.feed(Data("\u{1B}[20h".utf8))
        XCTAssertTrue(keyboard.keyDown(.key(HID.enter, "\r"), at: 0))
        XCTAssertEqual(sent.text, "\r")
    }

    func testPasteFollowsBracketedPasteMode() throws {
        let (keyboard, controller, sent) = try make()
        keyboard.readPasteboard = { "a\nb" }
        XCTAssertTrue(keyboard.perform(.paste))
        controller.feed(Data("\u{1B}[?2004h".utf8))
        XCTAssertTrue(keyboard.perform(.paste))
        XCTAssertEqual(sent.writes.map { String(decoding: $0, as: UTF8.self) }, ["a\rb", "\u{1B}[200~a\nb\u{1B}[201~"])
        keyboard.readPasteboard = { nil }
        XCTAssertFalse(keyboard.perform(.paste))
    }

    func testTheTextInputClientFeedsTheControllerAndKeysWaitForComposition() throws {
        let (keyboard, controller, sent) = try make()
        controller.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0))
        XCTAssertFalse(keyboard.keyDown(.key(HID.down), at: 0))
        XCTAssertTrue(sent.isEmpty)
        controller.insertText("你")
        controller.deleteBackward()
        XCTAssertTrue(keyboard.keyDown(.key(HID.down), at: 0))
        XCTAssertEqual(sent.writes.map { String(decoding: $0, as: UTF8.self) }, ["你", "\u{7F}", "\u{1B}[B"])
    }

    func testTheAppSeesKeysFirst() throws {
        let (keyboard, _, sent) = try make()
        keyboard.interceptor = { $0.hidUsage == HID.tab }
        XCTAssertTrue(keyboard.keyDown(.key(HID.tab, "\t"), at: 0))
        XCTAssertTrue(keyboard.keyDown(.key(HID.escape, "\u{1B}"), at: 0))
        XCTAssertEqual(sent.text, "\u{1B}")
    }

    func testReadOnlyKeysAndCommandsSendNothing() throws {
        let (keyboard, controller, sent) = try make()
        controller.feed(Data("alpha beta".utf8))
        keyboard.isReadOnly = true
        keyboard.readPasteboard = { "x" }
        XCTAssertTrue(keyboard.keyDown(.key(HID.up), at: 0))
        XCTAssertTrue(keyboard.keyDown(.key(HID.a, "a"), at: 0))
        XCTAssertFalse(keyboard.perform(.paste))
        XCTAssertEqual(keyboard.repeatDue(at: 2), 0)
        XCTAssertTrue(sent.isEmpty)
        var copied: [String] = []
        keyboard.writePasteboard = { copied.append($0) }
        XCTAssertTrue(keyboard.perform(.selectAll))
        XCTAssertTrue(keyboard.perform(.copy))
        XCTAssertEqual(copied.count, 1)
    }
}
