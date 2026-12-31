import Foundation
import TerminalCore
import XCTest

final class EngineSemanticPromptPortTests: XCTestCase {
    func testPromptOnlyMarksDoNotClaimCommandOutput() throws {
        let terminal = try Terminal(cols: 40, rows: 10)
        defer { terminal.close() }
        terminal.writeString("\u{1B}]133;A\u{7}prompt\u{1B}]133;B\u{7}")
        XCTAssertNil(try terminal.lastCommandOutputText())
        terminal.writeString("ls\r\n\u{1B}]133;C\u{7}out\r\n\u{1B}]133;D;0\u{7}")
        XCTAssertEqual(try terminal.lastCommandOutputText(), "out")
    }
}
