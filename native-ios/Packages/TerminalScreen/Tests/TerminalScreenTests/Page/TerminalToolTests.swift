import XCTest
@testable import TerminalScreen

/// Issue #854: the app links no WebKit, so a session's page offers Terminal, Files and Git only.
final class TerminalToolTests: XCTestCase {
    func testTerminalToolHasNoWebBrowserCase() {
        XCTAssertEqual(TerminalTool.allCases, [.terminal, .files, .git])
    }
}
