import CoreGraphics
import Foundation
import TerminalCore
import XCTest
@testable import TerminalUI

/// NR-22, moved from NR-19: a dictation phrase that the system reports
/// more than once (hypotheses as marked text, the final result, then the
/// session end) reaches the remote exactly once.
final class TerminalTextInputCaseTests: XCTestCase {
    func testTerminalTextInputIgnoresARepeatedDictationCommit() throws {
        let terminal = try Terminal(cols: 20, rows: 5, cellWidth: 16, cellHeight: 34, scrollbackLines: 100)
        let controller = try TerminalController(terminal: terminal, cellPixelWidth: 16, cellPixelHeight: 34, scale: 2)
        var sent: [String] = []
        controller.onSend = { sent.append(String(decoding: $0, as: UTF8.self)) }

        controller.setMarkedText("你", selectedRange: NSRange(location: 1, length: 0))
        controller.setMarkedText("你好", selectedRange: NSRange(location: 2, length: 0))
        controller.setMarkedText("你好", selectedRange: NSRange(location: 2, length: 0))
        XCTAssertEqual(sent, [], "hypotheses are not sent")
        controller.insertText("你好")
        XCTAssertEqual(sent, ["你好"])
        controller.unmarkText()
        controller.unmarkText()
        XCTAssertEqual(sent, ["你好"], "the session end commits nothing again")
        XCTAssertNil(controller.composer.markedRange)
        XCTAssertEqual(controller.composer.document, InputComposer.placeholder)
    }
}
