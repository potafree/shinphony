import XCTest
@testable import ShinModels

/// PS-1 (#608, audit #604 F-P0-4): PowerShell reads U+2018–U+201B as single quotes too.
final class PowerShellQuoteTests: XCTestCase {
    func testDoublesAllFiveSingleQuoteCharacters() {
        for q in ["'", "\u{2018}", "\u{2019}", "\u{201A}", "\u{201B}"] {
            XCTAssertEqual(PowerShellQuote.quote("a\(q)b"), "'a\(q)\(q)b'", q)
            XCTAssertTrue(PowerShellQuote.isSingleQuote(q.unicodeScalars.first!), q)
        }
        XCTAssertFalse(PowerShellQuote.isSingleQuote("\u{201C}"))
        XCTAssertEqual(PowerShellQuote.quote(""), "''")
    }

    func testEveryPayloadIsExactlyOneLiteral() {
        for value in PowerShellLexer.payloads {
            let lexed = PowerShellLexer.lex(PowerShellQuote.quote(value))
            XCTAssertEqual(lexed.literals, [value])
            XCTAssertEqual(lexed.bare, "''")
        }
    }
}
