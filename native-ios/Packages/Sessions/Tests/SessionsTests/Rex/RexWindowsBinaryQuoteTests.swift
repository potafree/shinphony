import Foundation
import XCTest
@testable import Sessions

/// PS-1 (#608, audit #604 F-P0-4): the Rex binary path is pasted into a PowerShell single-quoted string, so the
/// four characters PowerShell also reads as single quotes (U+2018–U+201B) are refused like the ASCII one
/// (Dart: test/powershell_quote_test.dart 'a Rex binary path with a smart quote is refused').
final class RexWindowsBinaryQuoteTests: XCTestCase {
    static let pipe = #"\\.\pipe\rex-test"#

    func testABinaryPathWithASmartQuoteIsRefused() throws {
        for q in ["\u{2018}", "\u{2019}", "\u{201A}", "\u{201B}"] {
            let bad = "C:\\Users\\a\(q)\\rex.exe"
            XCTAssertThrowsError(try RexProvider.statusOutput("\(RexProvider.binaryMarker) \(bad)\n{}", nativeWindows: true),
                                 bad)
            XCTAssertThrowsError(try RexProvider.dialCommand(binary: bad, pipe: Self.pipe), bad)
        }
        let good = "C:\\Users\\a\\rex.exe"
        XCTAssertTrue(try RexProvider.dialCommand(binary: good, pipe: Self.pipe).contains("-EncodedCommand"))
        XCTAssertEqual(try RexProvider.statusOutput("\(RexProvider.binaryMarker) \(good)\n{}", nativeWindows: true).binary,
                       good)
    }
}
