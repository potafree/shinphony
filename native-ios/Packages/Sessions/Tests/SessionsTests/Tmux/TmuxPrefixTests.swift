import Foundation
import XCTest
@testable import Sessions

final class TmuxPrefixTests: XCTestCase {
    func testDefaultPrefixIsCtrlB() {
        XCTAssertEqual(TmuxPrefix.sequence(nil), "\u{02}")
        XCTAssertEqual(TmuxPrefix.sequence(""), "\u{02}")
        XCTAssertEqual(TmuxPrefix.sequence("  "), "\u{02}")
        XCTAssertEqual(TmuxPrefix.copyModeSequence(nil), "\u{02}[")
        XCTAssertEqual(TmuxPrefix.commandPromptSequence(nil), "\u{02}:")
    }

    func testCustomPrefixes() {
        XCTAssertEqual(TmuxPrefix.sequence("ctrl+a"), "\u{01}")
        XCTAssertEqual(TmuxPrefix.sequence("Ctrl-A"), "\u{01}")
        XCTAssertEqual(TmuxPrefix.sequence("control+b"), "\u{02}")
        XCTAssertEqual(TmuxPrefix.sequence("C-a"), "\u{01}")
        XCTAssertEqual(TmuxPrefix.sequence("^A"), "\u{01}")
        XCTAssertEqual(TmuxPrefix.sequence("ctrl+"), "\u{02}")
        XCTAssertEqual(TmuxPrefix.sequence("esc"), "\u{1b}")
        XCTAssertEqual(TmuxPrefix.sequence("escape"), "\u{1b}")
        XCTAssertEqual(TmuxPrefix.sequence("tab"), "\t")
        XCTAssertEqual(TmuxPrefix.sequence("F9"), "f9") // Dart lowercases the raw value
    }

    func testDisabledPrefixIsEmpty() {
        for raw in ["none", "off", "disabled", " NONE "] {
            XCTAssertEqual(TmuxPrefix.sequence(raw), "")
            XCTAssertEqual(TmuxPrefix.copyModeSequence(raw), "")
            XCTAssertNil(TmuxPrefix.commandPromptSequence(raw))
            XCTAssertNil(TmuxPrefix.batchScrollSequence(raw, scrollUp: true, steps: 3))
        }
    }

    func testCopyModeBatchScrollSequenceUsesConfiguredPrefix() {
        XCTAssertEqual(
            TmuxPrefix.batchScrollSequence(nil, scrollUp: true, steps: 4),
            "\u{02}:send-keys -X -N 4 scroll-up\r")
        XCTAssertEqual(
            TmuxPrefix.batchScrollSequence("ctrl+a", scrollUp: false, steps: 2),
            "\u{01}:send-keys -X -N 2 scroll-down\r")
        XCTAssertNil(TmuxPrefix.batchScrollSequence(nil, scrollUp: true, steps: 0))
        XCTAssertEqual(
            TmuxPrefix.batchScrollCommand(scrollUp: true, steps: 3),
            "send-keys -X -N 3 scroll-up\r")
        XCTAssertNil(TmuxPrefix.batchScrollCommand(scrollUp: true, steps: 0))
    }

    func testKeyScrollAndWindowSelectSequences() {
        XCTAssertEqual(TmuxPrefix.keyScrollSequence(scrollUp: true, steps: 3), "\u{0b}\u{0b}\u{0b}")
        XCTAssertEqual(TmuxPrefix.keyScrollSequence(scrollUp: false, steps: 2), "\u{0a}\u{0a}")
        XCTAssertNil(TmuxPrefix.keyScrollSequence(scrollUp: true, steps: 0))
        XCTAssertEqual(TmuxPrefix.windowSelectSequence(nil, windowIndex: "2"), "\u{02}2")
        XCTAssertEqual(TmuxPrefix.windowSelectSequence("ctrl+a", windowIndex: "1"), "\u{01}1")
        XCTAssertNil(TmuxPrefix.windowSelectSequence("none", windowIndex: "1"))
        XCTAssertNil(TmuxPrefix.windowSelectSequence(nil, windowIndex: ""))
    }

    func testNativeWheelSequenceEncodings() {
        XCTAssertEqual(
            TmuxNativeWheel.sequence(scrollUp: true, column: 4, row: 2, encoding: .sgr),
            "\u{1b}[<64;5;3M")
        XCTAssertEqual(
            TmuxNativeWheel.sequence(scrollUp: false, column: 0, row: 0, encoding: .sgr),
            "\u{1b}[<65;1;1M")
        XCTAssertEqual(
            TmuxNativeWheel.sequence(scrollUp: true, column: 4, row: 2, encoding: .urxvt),
            "\u{1b}[96;5;3M")
        XCTAssertEqual(
            TmuxNativeWheel.sequence(scrollUp: true, column: 4, row: 2, encoding: .x10),
            "\u{1b}[M" + String(UnicodeScalar(32 + 64)!) + String(UnicodeScalar(32 + 5)!) + String(UnicodeScalar(32 + 3)!))
    }
}
