import Foundation
import XCTest

/// PowerShell's tokenizer reduced to what decides where a string ends (test copy; the Dart one is
/// test/powershell_quote_test.dart): the script with string contents removed, and each single-quoted literal.
enum PowerShellLexer {
    static func isSingle(_ s: Unicode.Scalar) -> Bool { s == "'" || (0x2018...0x201B).contains(s.value) }
    static func isDouble(_ s: Unicode.Scalar) -> Bool { s == "\"" || (0x201C...0x201E).contains(s.value) }

    static func lex(_ script: String) -> (bare: String, literals: [String]) {
        let units = Array(script.unicodeScalars)
        var bare = String.UnicodeScalarView(), literals: [String] = []
        var i = 0
        while i < units.count {
            let c = units[i]
            if isSingle(c) {
                var literal = String.UnicodeScalarView()
                i += 1
                while i < units.count {
                    if isSingle(units[i]) {
                        if i + 1 < units.count, isSingle(units[i + 1]) {
                            literal.append(units[i + 1]); i += 2; continue
                        }
                        break
                    }
                    literal.append(units[i]); i += 1
                }
                i += 1
                literals.append(String(literal))
                bare.append(contentsOf: "''".unicodeScalars)
                continue
            }
            if isDouble(c) {
                i += 1
                while i < units.count {
                    if units[i] == "`" { i += 2; continue }
                    if isDouble(units[i]) {
                        if i + 1 < units.count, isDouble(units[i + 1]) { i += 2; continue }
                        break
                    }
                    i += 1
                }
                i += 1
                bare.append(contentsOf: "\"\"".unicodeScalars)
                continue
            }
            bare.append(c); i += 1
        }
        return (String(bare), literals)
    }

    /// The script inside `-EncodedCommand <base64 UTF-16LE>`.
    static func decode(_ command: String) -> String {
        let encoded = String(command.split(separator: " ").last ?? "")
        let bytes = [UInt8](Data(base64Encoded: encoded) ?? Data())
        var units: [UInt16] = []
        var i = 0
        while i + 1 < bytes.count { units.append(UInt16(bytes[i]) | UInt16(bytes[i + 1]) << 8); i += 2 }
        return String(decoding: units, as: UTF16.self)
    }

    /// `a’; calc.exe; ‘.txt` with every quote character on both sides.
    static let payloads: [String] = ["'", "\u{2018}", "\u{2019}", "\u{201A}", "\u{201B}"]
        .map { "a\($0); calc.exe; \($0).txt" } + ["a\u{2019}; calc.exe; \u{2018}.txt"]
}

/// `value` is one whole single-quoted literal of `script` and nothing of it leaks into code.
func assertOneLiteral(_ script: String, _ value: String, file: StaticString = #filePath, line: UInt = #line) {
    let lexed = PowerShellLexer.lex(script)
    XCTAssertTrue(lexed.literals.contains(value), "\(value) is not one literal in:\n\(script)", file: file, line: line)
    XCTAssertFalse(lexed.bare.contains("calc.exe"), "code leaked:\n\(script)", file: file, line: line)
}
