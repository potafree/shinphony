import Foundation
import TerminalCore
import XCTest
@testable import TerminalUI

/// #757: copying an agent answer at phone width. Real captures (Claude Code
/// 2.1.337, Codex 0.177.4, local tmux, 2026-12-18) live in
/// Fixtures/AgentCopy; the model matrix covers more widths and margins.
final class AgentCopyReflowTests: XCTestCase {
    // MARK: Real captures

    func testClaudeQuoteAt45ColumnsCopiesWithoutGutter() throws {
        let copy = try copyFixture("claude-45", cols: 45)
        XCTAssertTrue(copy.contains("Everything is merged except the cloud bench, all in #1235 (3 checkboxes). "
            + "Whenever you have a moment, please look at the trace and tell me if the numbers match what you saw on the phone."))
        XCTAssertEqual(gutterGlyphs(copy), 0)
    }

    func testRealCapturesMatchExpected() throws {
        for (name, cols) in [("claude-45", 45), ("claude-120", 120), ("codex-45", 45), ("codex-120", 120)] {
            XCTAssertEqual(try copyFixture(name, cols: cols), try expected(name), name)
        }
    }

    // MARK: Model matrix (2 agents x 4 widths x 3 right margins)

    func testFixtureMatrixMatchesExpected() throws {
        var checked = 0
        for agent in AgentLayoutModel.Agent.allCases {
            for cols in [40, 45, 50, 120] {
                for margin in 0 ... 2 {
                    let model = AgentLayoutModel.render(agent, cols: cols, margin: margin)
                    let copy = try copyAll(model.vt, cols: cols)
                    XCTAssertEqual(copy, model.expected, "\(agent) cols \(cols) margin \(margin)")
                    XCTAssertEqual(gutterGlyphs(copy), 0, "\(agent) \(cols) \(margin)")
                    checked += 1
                }
            }
        }
        XCTAssertEqual(checked, 24)
    }

    // MARK: Rules

    func testListHangingIndentJoinsIntoOneItem() {
        let rows = ["⏺ Steps:", "", "  - Rerun the native host tests on the PR", "    head with a clean tree and record the",
                    "    counts in acceptance.md."]
        XCTAssertEqual(reflow(rows, cols: 45),
                       "Steps:\n\n- Rerun the native host tests on the PR head with a clean tree and record the counts in acceptance.md.")
    }

    func testNumberedItemsStaySeparate() {
        let rows = ["⏺ Plan:", "  1. Merge PR #750 after the review passes", "     and pull main again.",
                    "  2. Build TF 230 with tool/tf_next.py and", "     upload it to TestFlight for the testers."]
        XCTAssertEqual(reflow(rows, cols: 45), "Plan:\n1. Merge PR #750 after the review passes and pull main again.\n"
                       + "2. Build TF 230 with tool/tf_next.py and upload it to TestFlight for the testers.")
    }

    func testCodeLineThatFitsIsByteExact() {
        let rows = ["⏺ Code:", "  let x = 1   // three spaces kept", "  if ok { return }", "      indented(more)"]
        XCTAssertEqual(reflow(rows, cols: 45),
                       "Code:\nlet x = 1   // three spaces kept\nif ok { return }\n    indented(more)")
    }

    func testOverWideCodeLineIsNeverJoinedToNextLine() throws {
        let copy = try copyFixture("claude-45", cols: 45)
        XCTAssertTrue(copy.contains("written, including   three spaces\"\nif ok { return }"), copy)
    }

    func testHardBrokenURLRejoinsWithoutSpace() {
        let rows = ["⏺ See https://github.com/example/sample-proj0", "  1/pull/750/files#diff-0123456789abcdef01234",
                    "  56789abcdef for the diff."]
        XCTAssertEqual(reflow(rows, cols: 45),
                       "See https://github.com/example/sample-proj01/pull/750/files#diff-0123456789abcdef0123456789abcdef for the diff.")
    }

    func testCJKParagraphJoinsWithoutSpaces() {
        let rows = ["⏺ 中文段落：复制终端里代理的回答时，引用块的", "  竖线和缩进不应该进入剪贴板，长段落应当合并", "  成一行。"]
        XCTAssertEqual(reflow(rows, cols: 45), "中文段落：复制终端里代理的回答时，引用块的竖线和缩进不应该进入剪贴板，长段落应当合并成一行。")
    }

    func testShellOutputIsUnchanged() throws {
        let controls = [
            ".\n├── native-ios\n│   ├── Packages\n│   └── project.yml\n└── tool",
            "* 2c9664ce docs(feature-map): record user\n| * 554f1e06 docs: add full native iOS\n|/\n* 3018283c Merge pull request #750",
            "┌──────┬──────┐\n│ col  │ val  │\n│ a    │ 1    │\n└──────┴──────┘",
            "-rw-r--r--  1 user  staff  1234 Dec 18 a.txt\n-rw-r--r--  1 user  staff    12 Dec 18 b.txt",
            "  name: shinphony\n  items:\n    - first item in the list here\n    - second",
            "$ swift build --package-path native-ios/Pac\nkages/TerminalUI\nBuilding for debugging...",
            "error: cannot find 'foo' in scope at line 12\nwarning: variable 'bar' was never mutated\nnote: change 'var' to 'let'",
            "  ▎ a short line\n  plain text that follows the quote here",
        ]
        for control in controls {
            let terminal = try load(control.replacingOccurrences(of: "\n", with: "\r\n"), cols: 45)
            let range = all(terminal)
            let plain = try terminal.text(range)
            let copy = try AgentCopyReflow.text(in: terminal, range: range)
            if control.hasPrefix("  ▎") {
                XCTAssertEqual(copy, "a short line\nplain text that follows the quote here")
            } else {
                XCTAssertEqual(copy, plain, control)
            }
        }
    }

    func testSingleRowSelectionIsUnchanged() throws {
        let terminal = try load(try fixture("claude-45.ans"), cols: 45)
        let range = SelectionRange(start: CellPos(col: 0, row: 3), end: CellPos(col: 44, row: 3))
        XCTAssertEqual(try AgentCopyReflow.text(in: terminal, range: range), try terminal.text(range))
    }

    func testSoftWrappedRowsStillJoinExactly() throws {
        let line = "Everything is merged except the cloud bench, all in #1235 (3 checkboxes)."
        let terminal = try load(line + "\r\n", cols: 45)
        XCTAssertEqual(try AgentCopyReflow.text(in: terminal, range: all(terminal)), line)
        // Codex leaves a long URL to the terminal: the soft wrap is exact.
        XCTAssertTrue(try copyFixture("codex-45", cols: 45).contains(
            "See https://github.com/example/sample-proj01/pull/750/files#diff-0123456789abcdef0123456789abcdef for the diff."))
    }

    func testPartialFirstRowSelection() throws {
        let terminal = try load(try fixture("claude-45.ans"), cols: 45)
        // From "bench," (row 4 col 4) to the end of the quote.
        let range = SelectionRange(start: CellPos(col: 4, row: 4), end: CellPos(col: 44, row: 7))
        XCTAssertEqual(try AgentCopyReflow.text(in: terminal, range: range),
                       "bench, all in #1235 (3 checkboxes). Whenever you have a moment, please look at the trace and tell me "
                       + "if the numbers match what you saw on the phone.")
    }

    /// Astra B on #772: Select All + Copy at 43 columns after `cat` of the
    /// 45-column capture (scrollback + soft-wrapped rows) wrote nothing.
    func testSelectAllOverScrollbackAndSoftWrapsCopiesText() throws {
        let terminal = try Terminal(cols: 43, rows: 20, scrollbackLines: 1000)
        terminal.writeString("bench$ cat claude-45.ans\r\n" + (try fixture("claude-45.ans")) + "bench$ ")
        let range = try XCTUnwrap(terminal.selectAllRange())
        try terminal.setSelection(range)
        let plain = try terminal.selectedText()
        XCTAssertFalse(plain.isEmpty)
        let rows = try AgentCopyReflow.rows(in: terminal, range: range)
        XCTAssertFalse(rows.isEmpty)
        let copy = try AgentCopyReflow.text(in: terminal, range: range)
        XCTAssertFalse(copy.isEmpty)
        XCTAssertTrue(copy.contains("中文段落"), copy)
    }

    /// A range captured before a resize (keyboard, rotation, edit menu) no
    /// longer fits the grid; libghostty's own selection does.
    func testStaleRangeAfterResizeThrowsButLiveSelectionCopies() throws {
        let terminal = try Terminal(cols: 43, rows: 20, scrollbackLines: 1000)
        terminal.writeString("bench$ cat claude-45.ans\r\n" + (try fixture("claude-45.ans")) + "bench$ ")
        let stale = try XCTUnwrap(terminal.selectAllRange())
        try terminal.setSelection(stale)
        try terminal.resize(cols: 90, rows: 20)
        XCTAssertThrowsError(try AgentCopyReflow.text(in: terminal, range: stale))
        let live = try XCTUnwrap(terminal.selection)
        XCTAssertTrue(try AgentCopyReflow.text(in: terminal, range: live).contains("中文段落"))
    }

    func testReflowCostFor2000Rows() {
        let block = ["  - Rerun the native host tests on the PR", "    head with a clean tree and record the",
                     "    counts in acceptance.md.", "", "  ▎ Everything is merged except the cloud", "  ▎ bench, all in #1235.", ""]
        var rows = [CopiedRow("⏺ Start")]
        while rows.count < 2000 { rows += block.map { CopiedRow($0) } }
        let start = Date()
        XCTAssertNotNil(AgentCopyReflow.reflow(rows, cols: 45))
        let elapsed = Date().timeIntervalSince(start) * 1000
        XCTAssertLessThanOrEqual(elapsed, 50, "reflow of \(rows.count) rows took \(elapsed) ms")
    }

    // MARK: Helpers

    private func reflow(_ rows: [String], cols: Int) -> String? {
        AgentCopyReflow.reflow(rows.map { CopiedRow($0) }, cols: cols)
    }

    private func gutterGlyphs(_ text: String) -> Int {
        text.filter { "▌▎▍┃⏺".contains($0) }.count
    }

    private static let fixtureDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Fixtures/AgentCopy")

    private func fixture(_ name: String) throws -> String {
        try String(contentsOf: Self.fixtureDir.appendingPathComponent(name), encoding: .utf8)
    }

    private func expected(_ name: String) throws -> String { try fixture("\(name).expected") }

    private func load(_ vt: String, cols: Int) throws -> Terminal {
        let terminal = try Terminal(cols: cols, rows: 80)
        terminal.writeString(vt)
        return terminal
    }

    private func all(_ terminal: Terminal) -> SelectionRange {
        var last = terminal.rows - 1
        while last > 0, ((try? terminal.rowText(last)) ?? "").isEmpty { last -= 1 }
        return SelectionRange(start: CellPos(col: 0, row: 0), end: CellPos(col: terminal.cols - 1, row: last))
    }

    private func copyAll(_ vt: String, cols: Int) throws -> String {
        let terminal = try load(vt, cols: cols)
        return try AgentCopyReflow.text(in: terminal, range: all(terminal))
    }

    private func copyFixture(_ name: String, cols: Int) throws -> String {
        try copyAll(try fixture("\(name).ans"), cols: cols)
    }
}

/// How the two agents lay out one answer (greedy word wrap, gutter and
/// hanging indent on every row), checked against the real captures.
enum AgentLayoutModel {
    enum Agent: CaseIterable { case claude, codex }

    private enum Kind { case paragraph, quote, bullet, numbered, code }

    private static let blocks: [(Kind, String)] = [
        (.paragraph, "I've finished the review. Summary of where things stand:"),
        (.quote, "Everything is merged except the cloud bench, all in #1235 (3 checkboxes). Whenever you have a moment, "
            + "please look at the trace and tell me if the numbers match what you saw on the phone."),
        (.paragraph, "Next steps:"),
        (.bullet, "Rerun the native host tests on the PR head with a clean tree and record the counts in acceptance.md."),
        (.bullet, "Copy the evidence for the last two iterations into the main checkout before removing the worktree."),
        (.numbered, "Merge PR #750 after the review passes and pull main again."),
        (.numbered, "Build TF 230 with tool/tf_next.py and upload it to TestFlight for the testers."),
        (.code, "let message = \"keep this exactly\""),
        (.code, "if ok { return }"),
        (.paragraph, "See https://github.com/example/sample-proj01/pull/750/files#diff-0123456789abcdef0123456789abcdef for the diff."),
        (.paragraph, "中文段落：复制终端里代理的回答时，引用块的竖线和缩进不应该进入剪贴板，长段落应当合并成一行。"),
    ]

    static func render(_ agent: Agent, cols: Int, margin: Int) -> (vt: String, expected: String) {
        let gutter = agent == .claude ? "\u{1B}[2m▎\u{1B}[0m " : "> "
        let bullet = agent == .claude ? "- " : "• "
        let lead = agent == .claude ? "⏺ " : "• "
        let width = cols - margin
        var rows: [String] = []
        var expected: [String] = []
        var number = 0
        for (index, (kind, text)) in blocks.enumerated() {
            let next = index + 1 < blocks.count ? blocks[index + 1].0 : nil
            var marker = ""
            var rowPrefix = ""
            switch kind {
            case .quote: rowPrefix = gutter
            case .bullet: marker = bullet
            case .numbered: number += 1; marker = "\(number). "
            default: break
            }
            let available = width - 2 - CanvasCopy.columns(marker) - (kind == .quote ? 2 : 0)
            let wrapped = wrap(text, width: available, splitLongWords: agent == .claude)
            for (n, line) in wrapped.enumerated() {
                let indent = rows.isEmpty ? lead : "  "
                let hang = n == 0 ? marker : String(repeating: " ", count: CanvasCopy.columns(marker))
                rows.append(indent + rowPrefix + hang + line)
            }
            expected.append(marker + text)
            if next != kind || kind == .paragraph || kind == .quote {
                if index + 1 < blocks.count {
                    rows.append("")
                    expected.append("")
                }
            }
        }
        return (rows.joined(separator: "\r\n") + "\r\n", expected.joined(separator: "\n"))
    }

    /// Greedy wrap: words by spaces, CJK one character at a time. Claude
    /// (Ink, wrap-ansi hard) cuts a too-long word at the edge; Codex leaves it
    /// to the terminal.
    static func wrap(_ text: String, width: Int, splitLongWords: Bool) -> [String] {
        var tokens: [(String, Bool)] = []   // (token, space before)
        for (i, word) in text.split(separator: " ", omittingEmptySubsequences: false).enumerated() {
            if word.unicodeScalars.contains(where: { $0.value >= 0x2E80 }) {
                for (j, ch) in word.enumerated() { tokens.append((String(ch), i > 0 && j == 0)) }
            } else {
                tokens.append((String(word), i > 0))
            }
        }
        var rows: [String] = []
        var line = ""
        for (token, space) in tokens {
            let candidate = line.isEmpty ? token : line + (space ? " " : "") + token
            if CanvasCopy.columns(candidate) <= width {
                line = candidate
                continue
            }
            if CanvasCopy.columns(token) > width && splitLongWords {
                var rest = Substring(line.isEmpty ? token : line + (space ? " " : "") + token)
                while CanvasCopy.columns(String(rest)) > width {
                    rows.append(String(rest.prefix(width)))
                    rest = rest.dropFirst(width)
                }
                line = String(rest)
                continue
            }
            if !line.isEmpty { rows.append(line) }
            line = token
        }
        if !line.isEmpty { rows.append(line) }
        return rows
    }
}
