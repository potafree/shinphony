import Foundation
import TerminalCore

/// One selected grid row as the formatter returns it with `unwrap: false`.
public struct CopiedRow: Equatable {
    public var text: String
    /// Column of the first character (non-zero only for a selection that
    /// starts mid-row).
    public var startColumn: Int
    /// The terminal soft-wrapped this row into the next one.
    public var softWraps: Bool

    public init(_ text: String, startColumn: Int = 0, softWraps: Bool = false) {
        self.text = text
        self.startColumn = startColumn
        self.softWraps = softWraps
    }
}

/// #757: undoes the hard wrap that coding agents (Claude Code, Codex) apply
/// at narrow widths. They print every row with a real newline and repeat the
/// quote gutter (`▎ `, `▌ `, `> `), the list hanging indent and the message
/// indent on each row, so a plain copy keeps all of it. Reflow drops the
/// message lead, the gutter (D2: plain text) and the indent, and rejoins a
/// row onto the previous one only where a greedy word wrap must have broken
/// it: the next row's first word would not have fit. Code and columnar rows
/// are never merged. Output that does not look like an agent's answer is
/// left alone (`reflow` returns nil).
public enum AgentCopyReflow {
    static let leads = ["⏺ ", "• ", "❯ ", "› "]
    static let gutterGlyphs: Set<Character> = ["▌", "▎", "▍", "┃", "│", ">"]
    private static let listMarker = try! NSRegularExpression(pattern: #"^(?:[-*+•] |\d{1,3}[.)] )"#)
    private static let columnar = try! NSRegularExpression(pattern: #"\S {2,}\S"#)
    private static let urlContinuation = try! NSRegularExpression(pattern: #"^[A-Za-z0-9_~:/?#\[\]@!$&()*+,;=.%-]+$"#)

    /// Text to put on the pasteboard for `range`: the reflowed agent answer,
    /// or exactly what `selectedText()` gives when it is not one.
    public static func text(in terminal: Terminal, range: SelectionRange) throws -> String {
        let rows = try self.rows(in: terminal, range: range)
        if let text = reflow(rows, cols: terminal.cols) { return text }
        return try terminal.text(range)
    }

    /// The selected rows, unwrapped by neither the terminal nor us.
    public static func rows(in terminal: Terminal, range: SelectionRange) throws -> [CopiedRow] {
        let ordered = terminal.ordered(range)
        if ordered.rectangle { return [] }
        let lines = try terminal.text(ordered, unwrap: false, trim: true).components(separatedBy: "\n")
        var rows: [CopiedRow] = []
        for (offset, line) in lines.enumerated() {
            let row = ordered.start.row + offset
            rows.append(CopiedRow(line, startColumn: offset == 0 ? ordered.start.col : 0,
                                  softWraps: row < ordered.end.row && terminal.rowWraps(row)))
        }
        return rows
    }

    private struct Physical {
        var indent: Int          // columns before the gutter/body
        var gutter: Character?
        var body: String
        var width: Int           // last physical row's width, for the fit test
        var overflowed: Bool     // the terminal soft-wrapped it
        var isLead: Bool
        var partial: Bool        // selection starts mid-row
    }

    /// nil when the rows do not carry an agent's layout.
    public static func reflow(_ input: [CopiedRow], cols: Int) -> String? {
        var physical = joinSoftWraps(input).map(parse)
        // A selection that starts mid-row continues the row layout below it.
        if physical.count >= 2, physical[0].partial, !physical[1].body.isEmpty,
           physical[0].indent >= physical[1].indent + (physical[1].gutter == nil ? 0 : 2) {
            physical[0].indent = physical[1].indent
            physical[0].gutter = physical[1].gutter
            physical[0].partial = false
        }
        let nonEmpty = physical.filter { !$0.body.isEmpty || $0.gutter != nil }
        guard nonEmpty.count >= 2 else { return nil }
        // Every row but a lead row or a partial first row sits at >= 2 columns.
        let indented = physical.filter { !$0.body.isEmpty || $0.gutter != nil }.filter { !$0.isLead && !$0.partial }
        guard indented.allSatisfy({ $0.indent >= 2 }) else { return nil }
        let base = indented.map(\.indent).min() ?? 2
        let fitRows = physical.filter { !$0.overflowed && !$0.body.isEmpty }.map(\.width)
        let width = min(cols, max(fitRows.max() ?? cols, cols - 2))

        var out: [String] = []
        var current: String?
        var last: Physical?
        var continuation = 0     // indent a wrapped continuation of `current` has
        var joined = false

        func flush() {
            if let current { out.append(current) }
            current = nil
            last = nil
        }

        for row in physical {
            if row.body.isEmpty {
                flush()
                out.append("")
                continue
            }
            if let previous = last, let text = current, !row.isLead,
               row.gutter == previous.gutter, row.indent == continuation, !startsList(row.body),
               !(matches(columnar, previous.body) && matches(columnar, row.body)),
               let separator = wrapSeparator(previous, text, row.body, width: width) {
                current = text + separator + row.body
                last = row
                joined = true
                continue
            }
            flush()
            let relative = row.gutter == nil ? max(row.indent - base, 0) : 0
            current = String(repeating: " ", count: relative) + row.body
            last = row
            continuation = row.indent + (row.gutter == nil ? listMarkerWidth(row.body) : 0)
        }
        flush()
        while out.last == "" { out.removeLast() }
        let hasLead = physical.contains(where: \.isLead)
        let hasGutter = physical.contains { $0.gutter != nil }
        guard hasLead || hasGutter || joined else { return nil }
        return out.joined(separator: "\n")
    }

    // MARK: Rows

    private static func joinSoftWraps(_ rows: [CopiedRow]) -> [(CopiedRow, overflowed: Bool, lastWidth: Int)] {
        var result: [(CopiedRow, overflowed: Bool, lastWidth: Int)] = []
        var pending: CopiedRow?
        for row in rows {
            if var open = pending {
                open.text += row.text
                open.softWraps = row.softWraps
                pending = open
                if !row.softWraps {
                    result.append((open, true, CanvasCopy.columns(row.text)))
                    pending = nil
                }
            } else if row.softWraps {
                pending = row
            } else {
                result.append((row, false, row.startColumn + CanvasCopy.columns(row.text)))
            }
        }
        if let open = pending { result.append((open, true, CanvasCopy.columns(open.text))) }
        return result
    }

    private static func parse(_ item: (CopiedRow, overflowed: Bool, lastWidth: Int)) -> Physical {
        let (row, overflowed, lastWidth) = item
        var rest = Substring(row.text)
        var isLead = false
        var indent = row.startColumn
        if row.startColumn == 0, let lead = leads.first(where: { rest.hasPrefix($0) }) {
            isLead = true
            rest = rest.dropFirst(lead.count)
            indent = 2
        }
        let spaces = rest.prefix(while: { $0 == " " })
        indent += spaces.count
        rest = rest.dropFirst(spaces.count)
        var gutter: Character?
        if !isLead, let glyph = rest.first, gutterGlyphs.contains(glyph) {
            let after = rest.dropFirst()
            let single = after.isEmpty
                || (after.first == " " && after.dropFirst().first.map { $0 != " " } == true && !after.contains(glyph))
            if single {
                gutter = glyph
                rest = after.dropFirst(min(1, after.count))
            }
        }
        return Physical(indent: indent, gutter: gutter, body: String(rest), width: lastWidth,
                        overflowed: overflowed, isLead: isLead, partial: row.startColumn > 0)
    }

    // MARK: Wrap test

    /// The separator to rejoin `next` onto `previous`, or nil when the break
    /// is a real line end: `next`'s first word would have fit on `previous`.
    private static func wrapSeparator(_ previous: Physical, _ text: String, _ next: String, width: Int) -> String? {
        let tail = text.last
        let head = next.first
        if isCJK(head) {
            let run = next.prefix(while: { isCJK($0) }).count
            let fits = previous.width + 2 * min(run, 4) <= width
            if fits && !previous.overflowed { return nil }
            return isCJK(tail) ? "" : " "
        }
        let word = String(next.prefix(while: { $0 != " " }))
        if !previous.overflowed && previous.width + 1 + CanvasCopy.columns(word) <= width { return nil }
        // A long word (URL, path) cut at the edge continues without a space.
        if !previous.overflowed, previous.width >= width, let tail, tail != " " {
            let lastWord = text.split(separator: " ").last.map(String.init) ?? ""
            // Greedy wrappers only cut a word that is wider than the line.
            let wider = CanvasCopy.columns(lastWord) + CanvasCopy.columns(word) > width - previous.indent
            if wider && matches(urlContinuation, lastWord) && matches(urlContinuation, word) { return "" }
        }
        return " "
    }

    private static func startsList(_ text: String) -> Bool { listMarkerWidth(text) > 0 }

    private static func listMarkerWidth(_ text: String) -> Int {
        guard let match = listMarker.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return 0 }
        return match.range.length
    }

    private static func matches(_ regex: NSRegularExpression, _ text: String) -> Bool {
        regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    private static func isCJK(_ character: Character?) -> Bool {
        guard let value = character?.unicodeScalars.first?.value else { return false }
        return (0x2E80 ... 0x9FFF).contains(value) || (0xF900 ... 0xFAFF).contains(value)
            || (0x3000 ... 0x30FF).contains(value) || (0xFF00 ... 0xFF60).contains(value)
            || (0xAC00 ... 0xD7A3).contains(value)
    }
}
