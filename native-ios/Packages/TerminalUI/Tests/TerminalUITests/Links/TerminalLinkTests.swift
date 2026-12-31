import Foundation
import XCTest
@testable import TerminalUI

final class TerminalLinkTests: XCTestCase {
    func testFilePathLinkStripsBackticksAndQuotes() {
        XCTAssertEqual(
            TerminalLinkDetector.link(in: "`~/shots/a.jpg`", column: 3)?.filePath,
            "~/shots/a.jpg")
        XCTAssertEqual(
            TerminalLinkDetector.link(in: "'~/shots/a.jpg'", column: 3)?.filePath,
            "~/shots/a.jpg")
        XCTAssertEqual(
            TerminalLinkDetector.link(in: "\"~/shots/a.jpg\"", column: 3)?.filePath,
            "~/shots/a.jpg")
        XCTAssertEqual(
            TerminalLinkDetector.link(in: "`/tmp/shots/a.png`", column: 4)?.filePath,
            "/tmp/shots/a.png")
        XCTAssertEqual(
            TerminalLinkDetector.link(in: "`/tmp/shots/a.png`", column: 4)?.text,
            "/tmp/shots/a.png")
    }
}
