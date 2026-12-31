import Foundation
import TerminalCore
import XCTest

final class EngineWordPortTests: XCTestCase {
    private var opened: [Terminal] = []

    override func tearDown() {
        opened.forEach { $0.close() }
        opened = []
        super.tearDown()
    }

    private func terminal(_ text: String, cols: Int = 80, rows: Int = 4) throws -> Terminal {
        let terminal = try Terminal(cols: cols, rows: rows, scrollbackLines: 100)
        opened.append(terminal)
        terminal.writeString(text)
        return terminal
    }

    private func word(_ terminal: Terminal, _ col: Int, _ row: Int) throws -> String? {
        try terminal.wordAt(col: col, row: row).map { try terminal.text($0) }
    }

    func testTheDartWordTableAgainstTheNativeWordRule() throws {
        let cases: [(String, Int, String?)] = [
            ("cd ~/src/app && ls", 6, "~/src/app"),
            ("ls --color=auto", 5, "--color"),
            ("open https://example.com/a?b=c#f now", 10, "https://example.com/a?b"),
            ("echo $HOME", 7, "HOME"),
            ("cat 'quoted arg'", 6, "quoted"),
            ("foo bar", 3, "foo"),
            ("foo  bar", 4, nil),
            ("a && b", 3, nil),
            ("end.", 3, "end."),
            ("你好世界", 0, "你"),
            ("你好世界", 1, "你"),
            ("ab中c", 0, "ab"),
            ("ab中c", 4, "c"),
            ("path/路径/file", 6, "路"),
            ("café-bar", 2, "café-bar"),
            ("x", 20, nil)
        ]
        var differences: [String] = []
        for (text, column, expected) in cases {
            let found = try word(try terminal(text), column, 0)
            if found != expected {
                differences.append("\(text) @\(column): dart \(expected ?? "nil") native \(found ?? "nil")")
            }
        }
        XCTAssertEqual(differences, [
            "ls --color=auto @5: dart --color native --color=auto",
            "open https://example.com/a?b=c#f now @10: dart https://example.com/a?b native :",
            "foo bar @3: dart foo native ",
            "foo  bar @4: dart nil native ",
            "a && b @3: dart nil native &&"
        ])
    }

    func testAWordContinuesAcrossSoftWraps() throws {
        let terminal = try terminal("abcdefghijklmnopqrstuvwxyz0123 next", cols: 10, rows: 6)
        for (col, row) in [(3, 0), (9, 0), (0, 1), (2, 2)] {
            XCTAssertEqual(try word(terminal, col, row), "abcdefghijklmnopqrstuvwxyz0123", "(\(col),\(row))")
        }
        XCTAssertEqual(try word(terminal, 2, 3), "next")
    }

    func testAHardLineBreakEndsAWord() throws {
        let terminal = try terminal("abc\r\ndef")
        XCTAssertEqual(try word(terminal, 1, 1), "def")
        XCTAssertEqual(try word(terminal, 0, 1), "def")
    }
}
