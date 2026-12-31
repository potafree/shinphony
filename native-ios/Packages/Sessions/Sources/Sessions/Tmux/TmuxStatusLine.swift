import Foundation

/// A tap on a tmux window token in the status line: which window, and the
/// prefix sequence that selects it.
public struct TmuxStatusTap: Equatable, Sendable {
    public var windowIndex: String
    public var sequence: String

    public init(windowIndex: String, sequence: String) {
        self.windowIndex = windowIndex
        self.sequence = sequence
    }
}

/// The active window as parsed from a tmux status line; used to target the
/// sideband pane lookup when no TTY is known.
public struct TmuxStatusContext: Equatable, Sendable {
    public var sessionPrefix: String
    public var windowIndex: String
    public var windowName: String

    public init(sessionPrefix: String, windowIndex: String, windowName: String) {
        self.sessionPrefix = sessionPrefix
        self.windowIndex = windowIndex
        self.windowName = windowName
    }
}

/// tmux status-line detection, window-token scanning and status-bar taps.
/// Port of the helpers in lib/src/terminal_tmux.dart. Columns are UTF-16
/// offsets, matching Dart's string indexing of the terminal row text.
public enum TmuxStatusLine {
    public static func looksActive(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if looksLikeBracketedStatus(trimmed) { return true }
        let tokens = windowTokens(in: line)
        if tokens.isEmpty { return false }
        if tokens.contains(where: { $0.hasSuffix("*") || $0.hasSuffix("-") }) {
            return true
        }
        return tokens.count >= 2
            && tokens.first!.hasSuffix("]")
            && (line.contains("[") || line.contains("|"))
    }

    public static func showsStatusLine(
        lines: [String], firstVisibleRow: Int, lastVisibleRow: Int
    ) -> Bool {
        guard !lines.isEmpty else { return false }
        let first = min(max(firstVisibleRow, 0), lines.count - 1)
        let last = min(max(lastVisibleRow, 0), lines.count - 1)
        return looksActive(lines[first]) || looksActive(lines[last])
    }

    public static func sessionName(in line: String) -> String? {
        let trimmed = String(line.drop(while: { $0.isWhitespace }))
        guard trimmed.hasPrefix("[") else { return nil }
        let rest = trimmed.dropFirst()
        let end = rest.firstIndex(where: { $0 == "]" || $0 == ":" || $0.isWhitespace })
            ?? rest.endIndex
        let name = String(rest[..<end])
        return name.isEmpty ? nil : name
    }

    public static func context(fromLine line: String) -> TmuxStatusContext? {
        let trimmed = String(line.drop(while: { $0.isWhitespace }))
        // Bracketed form: `[session] 0:name* 1:other- ...`
        if trimmed.hasPrefix("["),
           let close = trimmed.firstIndex(of: "]") {
            let session = String(trimmed[trimmed.index(after: trimmed.startIndex)..<close])
                .trimmingCharacters(in: .whitespaces)
            let after = trimmed[trimmed.index(after: close)...]
            if after.hasPrefix(" ") || after.hasPrefix("\t") {
                let windows = after.trimmingCharacters(in: .whitespaces)
                if !session.isEmpty,
                   let active = windowContext(in: windows, activeOnly: true)
                       ?? windowContext(in: windows, activeOnly: false) {
                    return TmuxStatusContext(
                        sessionPrefix: session, windowIndex: active.0,
                        windowName: active.1)
                }
            }
        }
        // Compact form: `[session0:name*`
        guard trimmed.hasPrefix("[") else { return nil }
        let rest = trimmed.dropFirst()
        var digitsEnd = rest.endIndex
        var scan = rest.startIndex
        while scan < rest.endIndex {
            let char = rest[scan]
            if char >= "0", char <= "9" {
                scan = rest.index(after: scan)
                if scan < rest.endIndex, rest[scan] == ":" {
                    digitsEnd = scan
                    break
                }
                continue
            }
            if char == "[" || char == "]" || char.isWhitespace || char == ":" {
                return nil
            }
            scan = rest.index(after: scan)
        }
        guard digitsEnd < rest.endIndex, rest[digitsEnd] == ":" else { return nil }
        var digitStart = digitsEnd
        while digitStart > rest.startIndex {
            let before = rest.index(before: digitStart)
            guard rest[before] >= "0", rest[before] <= "9" else { break }
            digitStart = before
        }
        let windowIndex = String(rest[digitStart..<digitsEnd])
        let prefix = String(rest[..<digitStart]).trimmingCharacters(in: .whitespaces)
        var nameEnd = rest.index(after: digitsEnd)
        while nameEnd < rest.endIndex {
            let char = rest[nameEnd]
            if char == "*" || char == "-" || char.isWhitespace { break }
            nameEnd = rest.index(after: nameEnd)
        }
        let windowName = String(rest[rest.index(after: digitsEnd)..<nameEnd])
        guard !prefix.isEmpty, !windowIndex.isEmpty, !windowName.isEmpty else {
            return nil
        }
        return TmuxStatusContext(
            sessionPrefix: prefix, windowIndex: windowIndex, windowName: windowName)
    }

    /// Bottom visible edge first, then the top edge (terminal status lines
    /// sit at either edge depending on the tmux config).
    public static func context(bottomLine: String?, topLine: String?) -> TmuxStatusContext? {
        if let bottomLine, let found = context(fromLine: bottomLine) { return found }
        if let topLine, let found = context(fromLine: topLine) { return found }
        return nil
    }

    public static func windowTokens(in line: String) -> [String] {
        let units = Array(line.utf16)
        return tokenSpans(in: line).map { span in
            String(decoding: units[span], as: UTF16.self)
        }
    }

    public static func windowIndex(in line: String, atColumn column: Int) -> String? {
        guard column >= 0 else { return nil }
        for span in tokenSpans(in: line) where column >= span.lowerBound && column < span.upperBound {
            // Dart parity: the tapped window is identified by its first digit
            // (tmux prefix+digit selection is single-digit).
            let units = Array(line.utf16)
            return String(decoding: [units[span.lowerBound]], as: UTF16.self)
        }
        return nil
    }

    /// A tap selects a window only on the bottom status row.
    public static func tap(
        lines: [String], tappedRow: Int, column: Int, bottomRow: Int, prefix: String?
    ) -> TmuxStatusTap? {
        guard tappedRow == bottomRow, column >= 0,
              lines.indices.contains(tappedRow) else { return nil }
        let line = lines[tappedRow]
        guard let windowIndex = windowIndex(in: line, atColumn: column),
              let sequence = TmuxPrefix.windowSelectSequence(prefix, windowIndex: windowIndex)
        else { return nil }
        return TmuxStatusTap(windowIndex: windowIndex, sequence: sequence)
    }

    // MARK: - token scanning

    private static func windowContext(
        in line: String, activeOnly: Bool
    ) -> (String, String)? {
        let chars = Array(line)
        var index = 0
        while index < chars.count {
            var start = index
            while start < chars.count, !(chars[start] >= "0" && chars[start] <= "9") {
                start += 1
            }
            guard start < chars.count else { return nil }
            nodeBreak: do {
                var digitEnd = start + 1
                while digitEnd < chars.count,
                      chars[digitEnd] >= "0", chars[digitEnd] <= "9" {
                    digitEnd += 1
                }
                guard digitEnd < chars.count, chars[digitEnd] == ":" else {
                    index = digitEnd
                    break nodeBreak
                }
                var nameEnd = digitEnd + 1
                while nameEnd < chars.count, !chars[nameEnd].isWhitespace,
                      chars[nameEnd] != "*" && chars[nameEnd] != "-" {
                    nameEnd += 1
                }
                let marker = nameEnd < chars.count ? chars[nameEnd] : " "
                if activeOnly && marker != "*" {
                    index = nameEnd
                    break nodeBreak
                }
                let windowIndex = String(chars[start..<digitEnd])
                let windowName = String(chars[(digitEnd + 1)..<nameEnd])
                if windowIndex.isEmpty || windowName.isEmpty {
                    index = nameEnd
                    break nodeBreak
                }
                return (windowIndex, windowName)
            }
            if index <= start { index = start + 1 }
        }
        return nil
    }

    private static func looksLikeBracketedStatus(_ trimmed: String) -> Bool {
        guard trimmed.hasPrefix("["), trimmed.contains(":"),
              trimmed.contains("*") || trimmed.contains("-") || trimmed.contains("\"")
        else { return false }
        if trimmed.contains("]") || trimmed.contains("\" ") { return true }
        // `\b\d{1,2}:\d{2}\b` clock in the status line.
        return hasClockToken(Array(trimmed))
    }

    private static func hasClockToken(_ chars: [Character]) -> Bool {
        for start in chars.indices where chars[start] >= "0" && chars[start] <= "9" {
            var end = start + 1
            while end < chars.count, chars[end] >= "0", chars[end] <= "9" { end += 1 }
            guard end - start <= 2, end < chars.count, chars[end] == ":" else { continue }
            var tail = end + 1
            var digits = 0
            while tail < chars.count, chars[tail] >= "0", chars[tail] <= "9" {
                tail += 1
                digits += 1
            }
            if digits == 2 { return true }
        }
        return false
    }

    /// UTF-16 spans of window tokens such as `1:zsh*` (same scan as Dart):
    /// a digit run preceded by whitespace, `[` or `|`, followed by one of
    /// `: ] * -`, extending to the next whitespace or `|`.
    private static func tokenSpans(in line: String) -> [Range<Int>] {
        let units = Array(line.utf16)
        func isDigit(_ value: UInt16) -> Bool { value >= 0x30 && value <= 0x39 }
        func isWhitespace(_ value: UInt16) -> Bool {
            value == 0x20 || value == 0x09 || value == 0x0a || value == 0x0d
        }
        var spans: [Range<Int>] = []
        var index = 0
        while index < units.count {
            guard isDigit(units[index]) else { index += 1; continue }
            let previous: UInt16 = index > 0 ? units[index - 1] : 0x20
            guard isWhitespace(previous) || previous == 0x5b || previous == 0x7c else {
                index += 1
                continue
            }
            let digitStart = index
            var digitEnd = index + 1
            while digitEnd < units.count && isDigit(units[digitEnd]) { digitEnd += 1 }
            guard digitEnd < units.count,
                  units[digitEnd] == 0x3a || units[digitEnd] == 0x5d
                      || units[digitEnd] == 0x2a || units[digitEnd] == 0x2d
            else { index = digitEnd; continue }
            var tokenEnd = digitEnd
            while tokenEnd < units.count && !isWhitespace(units[tokenEnd])
                && units[tokenEnd] != 0x7c { tokenEnd += 1 }
            spans.append(digitStart..<tokenEnd)
            index = tokenEnd
        }
        return spans
    }
}

