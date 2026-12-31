import Foundation
import XCTest
@testable import Sessions

final class TmuxQuoteTests: XCTestCase {
    func testQuoteEscapesSingleQuotesAndWraps() {
        XCTAssertEqual(TmuxProvider.quote("plain"), "'plain'")
        XCTAssertEqual(TmuxProvider.quote("it's"), "'it'\\''s'")
        XCTAssertEqual(TmuxProvider.quote(""), "''")
        XCTAssertEqual(TmuxProvider.quote("$HOME; rm -rf /"), "'$HOME; rm -rf /'")
    }

    func testSessionTargetExactForms() {
        XCTAssertEqual(TmuxProvider.sessionTarget("$3"), "'$3:'")
        XCTAssertEqual(TmuxProvider.sessionTarget("$12"), "'$12:'")
        XCTAssertEqual(TmuxProvider.sessionTarget("my work"), "'=my work:'")
        XCTAssertEqual(TmuxProvider.sessionTarget("a:b"), "'=a:b:'")
        XCTAssertEqual(TmuxProvider.sessionTarget("it's"), "'=it'\\''s:'")
        XCTAssertEqual(TmuxProvider.sessionTarget("$HOME"), "'=$HOME:'")
    }

    func testFuzz200GeneratedNamesRoundTripThroughTokenizer() throws {
        var state: UInt64 = 0x1234_5678_9abc_def0
        func nextRandom() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state >> 33
        }
        let alphabet = Array("abcXYZ 019'\"$;:\\`~#=.-_*?[](){}!@%+,\u{00e9}\u{65e5}\u{672c}\u{1f600}")
        for _ in 0..<200 {
            let length = 1 + Int(nextRandom() % 24)
            var name = ""
            for _ in 0..<length {
                name.append(alphabet[Int(nextRandom() % UInt64(alphabet.count))])
            }
            let expectedTarget = matchesPattern(name, "^\\$[0-9]+$")
                ? name : "=\(name)"
            let attachTokens = posixTokens(try TmuxProvider.attachCommand(session: name))
            XCTAssertTrue(attachTokens.contains(expectedTarget),
                          "attach target lost for \(name.debugDescription): \(attachTokens)")
            XCTAssertTrue(attachTokens.contains("attach-session"))
            let createTokens = posixTokens(try TmuxProvider.createSessionCommand(
                name: name, directory: "/tmp/a b", operationId: nil))
            XCTAssertTrue(createTokens.contains("new-session"))
            if let sIndex = createTokens.firstIndex(of: "-s"),
               createTokens.indices.contains(sIndex + 1) {
                XCTAssertEqual(createTokens[sIndex + 1], name)
            } else {
                XCTFail("no -s argument for \(name.debugDescription): \(createTokens)")
            }
            if let cIndex = createTokens.firstIndex(of: "-c"),
               createTokens.indices.contains(cIndex + 1) {
                XCTAssertEqual(createTokens[cIndex + 1], "/tmp/a b")
            } else {
                XCTFail("no -c argument for \(name.debugDescription): \(createTokens)")
            }
        }
    }

    private func posixTokens(_ command: String) -> [String] {
        let chars = Array(command)
        var tokens: [String] = []
        var current = ""
        var hasCurrent = false
        var i = 0
        func flush() {
            if hasCurrent {
                tokens.append(current)
                current = ""
                hasCurrent = false
            }
        }
        while i < chars.count {
            let ch = chars[i]
            i += 1
            switch ch {
            case " ", "\t", "\n":
                flush()
            case "'":
                hasCurrent = true
                while i < chars.count, chars[i] != "'" {
                    current.append(chars[i])
                    i += 1
                }
                i += 1
            case "\"":
                hasCurrent = true
                while i < chars.count, chars[i] != "\"" {
                    if chars[i] == "\\", i + 1 < chars.count {
                        i += 1
                    }
                    current.append(chars[i])
                    i += 1
                }
                i += 1
            case "\\":
                hasCurrent = true
                if i < chars.count {
                    current.append(chars[i])
                    i += 1
                }
            case ";", "|", "&":
                flush()
                tokens.append(String(ch))
            default:
                hasCurrent = true
                current.append(ch)
            }
        }
        flush()
        return tokens
    }
}
