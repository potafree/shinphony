import Foundation
import TerminalCore

public enum TerminalBufferLinks {
    public static func link(at position: CellPos, in terminal: Terminal) -> TerminalLink? {
        let count = lineCount(of: terminal)
        guard position.row >= 0, position.row < count, position.col >= 0, position.col < terminal.cols else { return nil }
        let logical = logicalLine(in: terminal, row: position.row, tapped: position)
        guard let tappedIndex = logical.tappedIndex else { return nil }
        if let uriText = logical.hyperlinks[tappedIndex], !uriText.isEmpty {
            var start = tappedIndex
            while start > 0, logical.hyperlinks[start - 1] == uriText { start -= 1 }
            var end = tappedIndex
            while end + 1 < logical.chars.count, logical.hyperlinks[end + 1] == uriText { end += 1 }
            if let link = TerminalLinkDetector.osc8Link(target: uriText, text: String(logical.chars[start...end]),
                                                        start: start, end: end + 1, urlOnly: false) {
                return mapped(link, onto: logical)
            }
        }
        // The file grammar runs here, on the one logical line a gesture touched (F6).
        guard let found = TerminalLinkDetector.link(in: String(logical.chars), column: tappedIndex) else { return nil }
        return mapped(found, onto: logical)
    }

    public static func link(forSelection selection: SelectionRange?, in terminal: Terminal) -> TerminalLink? {
        guard let selection else { return nil }
        let begin: CellPos
        let end: CellPos
        if (selection.end.row, selection.end.col) < (selection.start.row, selection.start.col) {
            begin = selection.end
            end = selection.start
        } else {
            begin = selection.start
            end = selection.end
        }
        guard let link = link(at: begin, in: terminal) else { return nil }
        return link.bufferStart == begin && link.bufferEnd == end ? link : nil
    }

    /// Every link (web and file) in `rows`: the file grammar runs on each logical line.
    public static func links(inRows rows: ClosedRange<Int>, in terminal: Terminal) -> [TerminalLink] {
        scan(rows, in: terminal, urlOnly: false)
    }

    /// Web links only (URL text and web OSC 8): the underline scan, with no file-path parsing (NR-HITCH, #590, F6).
    public static func urlLinks(inRows rows: ClosedRange<Int>, in terminal: Terminal) -> [TerminalLink] {
        scan(rows, in: terminal, urlOnly: true)
    }

    private static func scan(_ rows: ClosedRange<Int>, in terminal: Terminal, urlOnly: Bool) -> [TerminalLink] {
        let count = lineCount(of: terminal)
        guard count > 0, rows.upperBound >= 0, rows.lowerBound < count else { return [] }
        let firstRow = max(rows.lowerBound, 0)
        let lastRow = min(rows.upperBound, count - 1)
        var row = firstRow
        while row > 0, joinsLinkRows(in: terminal, nextRow: row) { row -= 1 }
        var result: [TerminalLink] = []
        while row <= lastRow {
            let logical = logicalLine(in: terminal, row: row, tapped: nil)
            result.append(contentsOf: links(in: logical, urlOnly: urlOnly))
            row = logical.lastRow + 1
        }
        return result.sorted {
            let left = ($0.bufferStart?.row ?? 0, $0.bufferStart?.col ?? 0, $0.start)
            let right = ($1.bufferStart?.row ?? 0, $1.bufferStart?.col ?? 0, $1.start)
            return left < right
        }
    }

    public static func decorationRanges(inRows rows: ClosedRange<Int>, in terminal: Terminal) -> [SelectionRange] {
        decorationRanges(of: links(inRows: rows, in: terminal), inRows: rows, in: terminal)
    }

    /// The same for links already found in `rows` (a scan finds them once).
    public static func decorationRanges(of links: [TerminalLink], inRows rows: ClosedRange<Int>,
                                        in terminal: Terminal) -> [SelectionRange] {
        let count = lineCount(of: terminal)
        guard count > 0 else { return [] }
        let firstRow = max(rows.lowerBound, 0)
        let lastRow = min(rows.upperBound, count - 1)
        var result: [SelectionRange] = []
        for link in links {
            // A wrapped line found from a scanned row can carry links on its
            // rows outside them; `a...b` with a > b traps (NR-HITCH).
            guard let start = link.bufferStart, let end = link.bufferEnd,
                  max(start.row, firstRow) <= min(end.row, lastRow) else { continue }
            for row in max(start.row, firstRow)...min(end.row, lastRow) {
                let snapshot = rowSnapshot(in: terminal, row: row)
                var from = row == start.row ? start.col : 0
                let bound = row == end.row ? end.col : terminal.cols
                var to = min(max(bound, 0), snapshot.trimmedLength)
                func blank(_ column: Int) -> Bool {
                    guard column >= 0, column < snapshot.cells.count, let cell = snapshot.cells[column] else { return true }
                    return cell.codepoints.isEmpty || cell.codepoints.first == 0x20
                }
                while from < to, blank(from) { from += 1 }
                while to > from, blank(to - 1) { to -= 1 }
                if from < to {
                    result.append(SelectionRange(start: CellPos(col: from, row: row), end: CellPos(col: to, row: row)))
                }
            }
        }
        return result
    }

    private static func links(in logical: LogicalLine, urlOnly: Bool) -> [TerminalLink] {
        var result: [TerminalLink] = []
        var index = 0
        while index < logical.chars.count {
            guard let uriText = logical.hyperlinks[index], !uriText.isEmpty else {
                index += 1
                continue
            }
            var end = index
            while end + 1 < logical.chars.count, logical.hyperlinks[end + 1] == uriText { end += 1 }
            if let link = TerminalLinkDetector.osc8Link(target: uriText, text: String(logical.chars[index...end]),
                                                        start: index, end: end + 1, urlOnly: urlOnly) {
                result.append(mapped(link, onto: logical))
            }
            index = end + 1
        }
        let line = String(logical.chars)
        let found = urlOnly ? TerminalLinkDetector.urlLinks(in: line) : TerminalLinkDetector.links(in: line)
        for found in found {
            if result.contains(where: { found.start < $0.end && found.end > $0.start }) { continue }
            result.append(mapped(found, onto: logical))
        }
        return result.sorted { $0.start < $1.start }
    }

    private static func mapped(_ link: TerminalLink, onto logical: LogicalLine) -> TerminalLink {
        var copy = link
        copy.bufferStart = logical.boundaries[link.start]
        copy.bufferEnd = logical.boundaries[link.end]
        return copy
    }

    private static func lineCount(of terminal: Terminal) -> Int {
        terminal.scrollbackRows + terminal.rows
    }

    private struct LogicalLine {
        var chars: [Character] = []
        var hyperlinks: [String?] = []
        var boundaries: [CellPos] = []
        var tappedIndex: Int?
        var lastRow: Int = 0
    }

    private struct StyleSignature: Equatable {
        var foreground: UInt32
        var background: UInt32
        var attributes: Int
    }

    private struct RowSnapshot {
        var cells: [CellInfo?]
        var trimmedLength: Int
        var isWrapped: Bool
    }

    private static func rowSnapshot(in terminal: Terminal, row: Int) -> RowSnapshot {
        let cols = terminal.cols
        var cells: [CellInfo?] = []
        cells.reserveCapacity(max(cols, 0))
        for col in 0..<cols {
            cells.append(terminal.cellAt(col: col, row: row))
        }
        var trimmed = 0
        for col in stride(from: cols - 1, through: 0, by: -1) {
            if let cell = cells[col], !cell.codepoints.isEmpty {
                trimmed = col + max(cell.width, 0)
                break
            }
        }
        return RowSnapshot(cells: cells, trimmedLength: trimmed,
                           isWrapped: row > 0 && terminal.rowIsWrapContinuation(row))
    }

    private static func styleSignature(of cell: CellInfo?) -> StyleSignature {
        guard let cell else { return StyleSignature(foreground: 0, background: 0, attributes: 0) }
        var attributes = 0
        if cell.bold { attributes |= 1 }
        if cell.faint { attributes |= 2 }
        if cell.italic { attributes |= 4 }
        if cell.underline != 0 { attributes |= 8 }
        if cell.blink { attributes |= 16 }
        if cell.inverse { attributes |= 32 }
        if cell.invisible { attributes |= 64 }
        if cell.strikethrough { attributes |= 128 }
        return StyleSignature(foreground: cell.foreground, background: cell.background, attributes: attributes)
    }

    private static func codePoint(_ cell: CellInfo?) -> UInt32 {
        guard let cell, !cell.codepoints.isEmpty else { return 0 }
        return cell.codepoints[0]
    }

    private static func cell(at column: Int, in snapshot: RowSnapshot) -> CellInfo? {
        guard column >= 0, column < snapshot.cells.count else { return nil }
        return snapshot.cells[column]
    }

    private static func isUnderlined(_ cell: CellInfo?) -> Bool {
        cell?.underline != 0
    }

    private static func logicalLine(in terminal: Terminal, row: Int, tapped: CellPos?) -> LogicalLine {
        var firstRow = row
        while firstRow > 0, joinsLinkRows(in: terminal, nextRow: firstRow) { firstRow -= 1 }
        var lastRow = row
        let count = lineCount(of: terminal)
        while lastRow + 1 < count, joinsLinkRows(in: terminal, nextRow: lastRow + 1) { lastRow += 1 }
        var logical = LogicalLine()
        logical.lastRow = lastRow
        let cols = terminal.cols
        for currentRow in firstRow...lastRow {
            let snapshot = rowSnapshot(in: terminal, row: currentRow)
            let limit = min(max(snapshot.trimmedLength, 0), cols)
            var firstColumn = 0
            if currentRow > firstRow, !snapshot.isWrapped {
                firstColumn = schemeContinuationIndent(in: terminal, nextRow: currentRow) ?? 0
            }
            for column in firstColumn..<limit {
                guard let cell = cell(at: column, in: snapshot), !cell.codepoints.isEmpty else { continue }
                let width = min(max(cell.width, 1), cols)
                let start = CellPos(col: column, row: currentRow)
                let nextColumn = column + width
                let end: CellPos = nextColumn >= cols && currentRow < lastRow
                    ? CellPos(col: 0, row: currentRow + 1)
                    : CellPos(col: nextColumn, row: currentRow)
                for character in cell.text {
                    let textIndex = logical.chars.count
                    if let tapped, tapped.row == currentRow, tapped.col >= column, tapped.col < column + width {
                        logical.tappedIndex = textIndex
                    }
                    if logical.boundaries.count == textIndex {
                        logical.boundaries.append(start)
                    } else {
                        logical.boundaries[textIndex] = start
                    }
                    logical.chars.append(character)
                    logical.hyperlinks.append(cell.hyperlink)
                    logical.boundaries.append(end)
                }
            }
        }
        return logical
    }

    private static func joinsLinkRows(in terminal: Terminal, nextRow: Int) -> Bool {
        let snapshot = rowSnapshot(in: terminal, row: nextRow)
        if snapshot.isWrapped { return true }
        if schemeContinuationIndent(in: terminal, nextRow: nextRow) != nil { return true }
        let cols = terminal.cols
        guard cols >= 1, nextRow > 0 else { return false }
        let left = rowSnapshot(in: terminal, row: nextRow - 1)
        let right = snapshot
        guard let leftLast = cell(at: cols - 1, in: left), !leftLast.codepoints.isEmpty, isUnderlined(leftLast) else { return false }
        let style = styleSignature(of: leftLast)
        func sameStyle(_ row: RowSnapshot, _ column: Int) -> Bool {
            styleSignature(of: cell(at: column, in: row)) == style
        }
        guard isURLASCIICell(codePoint(leftLast)),
              let rightFirst = cell(at: 0, in: right), !rightFirst.codepoints.isEmpty,
              isURLASCIICell(codePoint(rightFirst)),
              sameStyle(right, 0) else { return false }
        if let lastCharacter = leftLast.text.last, ")]}".contains(lastCharacter) { return false }
        var prefixScalars: [UnicodeScalar] = []
        for column in 0..<min(cols, 16) {
            let scalar = UnicodeScalar(codePoint(cell(at: column, in: right))) ?? UnicodeScalar(0x20)!
            prefixScalars.append(scalar)
        }
        if TerminalLinkDetector.hasURLPrefix(String(String.UnicodeScalarView(prefixScalars))) { return false }
        var reversed: [UInt32] = []
        var row = nextRow - 1
        var column = cols - 1
        let earliestRow = max(nextRow - 16, 0)
        while row >= earliestRow, reversed.count < 4096 {
            let line = rowSnapshot(in: terminal, row: row)
            guard column < line.cells.count,
                  let cell = cell(at: column, in: line), !cell.codepoints.isEmpty,
                  isURLASCIICell(codePoint(cell)),
                  styleSignature(of: cell) == style else { break }
            reversed.append(codePoint(cell))
            if column > 0 {
                column -= 1
            } else {
                row -= 1
                column = cols - 1
            }
        }
        let prefix = String(String.UnicodeScalarView(reversed.reversed().compactMap { UnicodeScalar($0) }))
        guard let match = TerminalLinkDetector.firstURLMatch(in: prefix),
              match.endCharacter == prefix.count else { return false }
        guard let components = URLComponents(string: match.raw),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty,
              !components.path.isEmpty || components.query != nil || components.fragment != nil else { return false }
        return true
    }

    private static func schemeContinuationIndent(in terminal: Terminal, nextRow: Int) -> Int? {
        let count = lineCount(of: terminal)
        guard nextRow > 0, nextRow < count else { return nil }
        let cols = terminal.cols
        let left = rowSnapshot(in: terminal, row: nextRow - 1)
        let right = rowSnapshot(in: terminal, row: nextRow)
        let end = min(max(left.trimmedLength, 0), cols)
        guard end >= 7, codePoint(cell(at: end - 1, in: left)) == 0x2f,
              let lastCell = cell(at: end - 1, in: left), isUnderlined(lastCell) else { return nil }
        let style = styleSignature(of: lastCell)
        var start = end - 1
        while start > 0, end - start <= 8 {
            let previous = cell(at: start - 1, in: left)
            guard styleSignature(of: previous) == style, isURLASCIICell(codePoint(previous)) else { break }
            start -= 1
        }
        var schemeScalars: [UnicodeScalar] = []
        for column in start..<end {
            if let scalar = UnicodeScalar(codePoint(cell(at: column, in: left))) { schemeScalars.append(scalar) }
        }
        let scheme = String(String.UnicodeScalarView(schemeScalars)).lowercased()
        guard scheme == "http://" || scheme == "https://" else { return nil }
        let limit = min(max(right.trimmedLength, 0), cols)
        var indent = 0
        while indent < limit {
            let code = codePoint(cell(at: indent, in: right))
            if code == 0 || code == 0x20 { indent += 1 } else { break }
        }
        guard indent <= 8, indent < limit else { return nil }
        var tokenEnd = indent
        while tokenEnd < limit {
            let candidate = cell(at: tokenEnd, in: right)
            guard styleSignature(of: candidate) == style, isURLASCIICell(codePoint(candidate)) else { break }
            tokenEnd += 1
        }
        guard tokenEnd > indent else { return nil }
        var tailScalars: [UnicodeScalar] = []
        for column in indent..<tokenEnd {
            if let scalar = UnicodeScalar(codePoint(cell(at: column, in: right))) { tailScalars.append(scalar) }
        }
        let tail = String(String.UnicodeScalarView(tailScalars))
        if TerminalLinkDetector.hasURLPrefix(tail) { return nil }
        let joined = scheme + TerminalLinkDetector.trimmedURL(tail)
        guard let components = URLComponents(string: joined),
              let host = components.host, !host.isEmpty,
              components.user == nil || components.user?.isEmpty == true else { return nil }
        if let port = components.port, !(1...65535).contains(port) { return nil }
        return indent
    }

    private static func isURLASCIICell(_ code: UInt32) -> Bool {
        switch code {
        case 0x30...0x39, 0x41...0x5a, 0x61...0x7a:
            return true
        default:
            guard let scalar = UnicodeScalar(code) else { return false }
            return ":/?#[]@!$&()*+,;=._~%+-".unicodeScalars.contains(scalar)
        }
    }
}
