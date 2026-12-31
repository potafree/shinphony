import ShinConnect
import XCTest

final class RemoteTextTests: XCTestCase {
    func testBinaryAndControlBytesNeverReachTheText() {
        let raw = "failed: 'true' \u{0}\u{1}\u{7}\u{1b}[31m\u{fffd}\u{fffd}\u{85}\u{200e}\u{202e}"
            + String(repeating: "\u{fffd}", count: 40)
        let clean = RemoteText(raw)
        if case .readable(let text) = clean {
            XCTAssertFalse(text.contains("\u{fffd}"))
            XCTAssertTrue(text.unicodeScalars.allSatisfy { $0.value >= 0x20 && $0.value != 0x7f })
            XCTAssertFalse(text.contains("\u{202e}"))
        }
        let mixed = RemoteText("ok \u{0}\u{7}\u{202e} done\u{1b}]0;title\u{7}")
        XCTAssertEqual(mixed, .readable("ok done"))
    }

    func testMostlyUnreadableOutputIsSummarized() {
        let raw = String(String.UnicodeScalarView((0..<300).compactMap { Unicode.Scalar(0x80 + $0 % 60) }))
        XCTAssertEqual(RemoteText(raw), .unreadable)
    }

    func testBounded() {
        guard case .readable(let text) = RemoteText(String(repeating: "a", count: 1000)) else {
            return XCTFail("expected readable text")
        }
        XCTAssertLessThanOrEqual(text.unicodeScalars.count, 160)
        XCTAssertTrue(text.hasSuffix("…"))
        XCTAssertEqual(RemoteText("a  b\n\tc ", max: 160), .readable("a b c"))
        XCTAssertEqual(RemoteText(""), .readable(""))
    }

    func testAJumpHostFailureDetailIsSanitized() {
        let failure = JumpTargetFailure.classify(stderr: "bash: 'true' \u{fffd}\u{fffd}\u{1}\u{fffd}\u{fffd}\u{fffd}\u{fffd}\u{fffd}",
                                                 exitCode: 1)
        XCTAssertEqual(failure.detail, .unreadable)
    }
}
