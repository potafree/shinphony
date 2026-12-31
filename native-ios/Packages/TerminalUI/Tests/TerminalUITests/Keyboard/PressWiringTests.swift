import Foundation
import XCTest

final class PressWiringTests: XCTestCase {
    private func body(of override: String, in source: String) throws -> String {
        let start = try XCTUnwrap(source.range(of: "override func \(override)("))
        var depth = 0
        var opened = false
        var index = start.upperBound
        while index < source.endIndex {
            let character = source[index]
            if character == "{" { depth += 1; opened = true }
            if character == "}" { depth -= 1 }
            if opened && depth == 0 { return String(source[start.upperBound ... index]) }
            index = source.index(after: index)
        }
        throw XCTSkip("unbalanced braces in \(override)")
    }

    func testThePressOverridesRouteThroughTheHardwareKeyboard() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/TerminalUI/TerminalView+Keys.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        let began = try body(of: "pressesBegan", in: source)
        XCTAssertTrue(began.contains("hardwareKeyDown(press)"))
        XCTAssertFalse(began.contains("pressHardwareKey"))
        XCTAssertTrue(try body(of: "pressesEnded", in: source).contains("hardwareKeyUp"))
        XCTAssertTrue(try body(of: "pressesCancelled", in: source).contains("cancelKeyRepeat()"))
    }
}
