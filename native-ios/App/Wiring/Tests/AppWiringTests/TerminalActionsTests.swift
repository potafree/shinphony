import AppWiring
import ShinModels
import TerminalCore
import XCTest

final class TerminalActionsTests: XCTestCase {
    func testCopyLastOutputSaysWhyWhileTheOtherScreenIsUp() throws {
        let terminal = try Terminal(cols: 40, rows: 10)
        terminal.writeString("\u{1b}]133;A\u{07}$ \u{1b}]133;B\u{07}ls\r\n\u{1b}]133;C\u{07}one\r\ntwo\r\n\u{1b}]133;D;0\u{07}\u{1b}]133;A\u{07}$ ")
        XCTAssertEqual(LastOutputCopy.answer(terminal), .copy("one\ntwo"))
        terminal.writeString("\u{1b}[?1049h")
        XCTAssertEqual(LastOutputCopy.answer(terminal), .unavailable(LastOutputCopy.otherScreenReason))
        terminal.writeString("\u{1b}[?1049l")
        XCTAssertEqual(LastOutputCopy.answer(terminal), .copy("one\ntwo"))
    }

    func testWithoutPromptMarksThereIsNoLastOutput() throws {
        let terminal = try Terminal(cols: 40, rows: 10)
        terminal.writeString("plain text\r\n")
        XCTAssertEqual(LastOutputCopy.answer(terminal), .unavailable(LastOutputCopy.noMarksReason))
    }

    func testARexTreeRowAsksBeforeTakingTheTerminal() {
        XCTAssertTrue(SessionOpening.asksBeforeTakingTheTerminal(RemoteSessionTarget(manager: .rex, name: "block")))
        XCTAssertFalse(SessionOpening.asksBeforeTakingTheTerminal(RemoteSessionTarget(manager: .hc, name: "t1a")))
        XCTAssertFalse(SessionOpening.asksBeforeTakingTheTerminal(nil))
    }
}
