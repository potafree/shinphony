import Foundation

public struct TerminalCopyOptions: Equatable {
    public var joinParagraphs: Bool
    public var removeQuotePrefix: Bool
    public var repairLinks: Bool

    public init(joinParagraphs: Bool = true, removeQuotePrefix: Bool = false, repairLinks: Bool = false) {
        self.joinParagraphs = joinParagraphs
        self.removeQuotePrefix = removeQuotePrefix
        self.repairLinks = repairLinks
    }
}

public enum CanvasCopyError: Error, Equatable {
    case tooLarge
}

public enum CanvasCopy {
    public static let previewLimit = 64 * 1024

    private static let quotePrefix = try! NSRegularExpression(pattern: "^[ \\t]{0,3}>[ \\t]?")
    private static let fence = try! NSRegularExpression(pattern: "^ {0,3}(`{3,}|~{3,})")
    private static let structuredLine = try! NSRegularExpression(pattern: #"^(?: {4,}|\t|\s*(?:[-+*]\s|\d+[.)]\s|#{1,6}\s|>|[|┌┐└┘├┤│]))|^\s*(?:\d{4}-\d{2}-\d{2}[T ]|\d{2}:\d{2}:\d{2}|\[?(?:TRACE|DEBUG|INFO|WARN(?:ING)?|ERROR|FATAL)\b)|^\s*(?:[$%]\s|[\w.-]+@[\w.-]+[: ])|^\s*[{}\[\]]|[;{\\]\s*$|^\s*\w+\s*=|\||\S {2,}\S|\t|^\s*(?:sudo|ssh|scp|tmux|git|curl|wget|npm|npx|dart|flutter|docker|kubectl|export|import|from|def|class|return|const|let|var|function|if|for|while|SELECT|INSERT|UPDATE)\b"#)
    private static let urlTail = try! NSRegularExpression(pattern: #"(?:https?://|www\.)[^\s<>"']+$"#)
    private static let urlContinuation = try! NSRegularExpression(pattern: #"^[A-Za-z0-9_~:/?#\[\]@!$&()*+,;=.%+-]+$"#)

    public static func tidy(_ source: String, options: TerminalCopyOptions = TerminalCopyOptions()) throws -> String {
        if source.utf16.count > previewLimit { throw CanvasCopyError.tooLarge }
        let rows = source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
        var output: [String] = []
        var paragraph: [String] = []
        var fenceCharacter: UnicodeScalar?
        var fenceLength = 0

        func flush() {
            if paragraph.isEmpty { return }
            if paragraph.contains(where: { matches(structuredLine, $0) }) {
                output.append(contentsOf: paragraph)
            } else {
                var text = paragraph[0].trimmingTrailingSpaces
                var previous = text
                for row in paragraph.dropFirst() {
                    let next = row.trimmingCharacters(in: .whitespaces)
                    let splitUrl = looksLikeSplitUrl(previous, next)
                    let separator: String
                    if splitUrl {
                        separator = options.repairLinks ? "" : "\n"
                    } else if !options.joinParagraphs {
                        separator = "\n"
                    } else if isCJKLetting(previous, tail: true) && isCJKStarting(next) {
                        separator = ""
                    } else {
                        separator = " "
                    }
                    text += separator + ((options.joinParagraphs || splitUrl) ? next : row.trimmingTrailingSpaces)
                    previous = splitUrl && options.repairLinks && previous.count < 4096 ? previous + next : next
                }
                output.append(text)
            }
            paragraph.removeAll()
        }

        for rawRow in rows {
            var row = rawRow
            if options.removeQuotePrefix {
                row = quotePrefix.stringByReplacingMatches(in: row, range: NSRange(row.startIndex..., in: row), withTemplate: "")
            }
            let marker = fenceMarker(row)
            if fenceCharacter != nil {
                output.append(row)
                if let marker, marker.hasPrefix(String(fenceCharacter!)), marker.count >= fenceLength,
                   row.trimmingCharacters(in: .whitespaces) == marker {
                    fenceCharacter = nil
                }
            } else if let marker {
                flush()
                fenceCharacter = marker.unicodeScalars.first
                fenceLength = marker.count
                output.append(row)
            } else if row.trimmingCharacters(in: .whitespaces).isEmpty {
                flush()
                output.append("")
            } else {
                paragraph.append(row)
            }
        }
        flush()
        return output.joined(separator: "\n")
    }

    public static func joinRows(_ source: String) -> String {
        let rows = source.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { $0.trimmingTrailingSpaces }
        guard let first = rows.first else { return "" }
        let width = rows.map(columns).max() ?? 0
        var text = first.trimmingLeadingSpaces
        for index in 1 ..< rows.count {
            let previous = rows[index - 1]
            let next = rows[index].trimmingLeadingSpaces
            let tail = previous.trimmingLeadingSpaces.components(separatedBy: " ").last ?? ""
            let head = next.components(separatedBy: " ").first ?? ""
            let split = width >= 20 && columns(previous) == width && columns(tail) + columns(head) > width
            let cjk = isCJKLetting(previous, tail: true) && isCJKStarting(next)
            text += (split || cjk ? "" : " ") + next
        }
        return text
    }

    public static func columns(_ text: String) -> Int {
        var width = 0
        for scalar in text.unicodeScalars {
            let value = scalar.value
            let wide = (0x1100 ... 0x115F).contains(value) || (0x2E80 ... 0xA4CF).contains(value)
                || (0xAC00 ... 0xD7A3).contains(value) || (0xF900 ... 0xFAFF).contains(value)
                || (0xFE30 ... 0xFE4F).contains(value) || (0xFF00 ... 0xFF60).contains(value)
                || (0xFFE0 ... 0xFFE6).contains(value) || (0x1F300 ... 0x1FAFF).contains(value)
                || (0x20000 ... 0x3FFFD).contains(value)
            width += wide ? 2 : 1
        }
        return width
    }

    private static func matches(_ regex: NSRegularExpression, _ text: String) -> Bool {
        regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    private static func fenceMarker(_ row: String) -> String? {
        guard let match = fence.firstMatch(in: row, range: NSRange(row.startIndex..., in: row)), match.numberOfRanges > 1,
              let range = Range(match.range(at: 1), in: row) else { return nil }
        return String(row[range])
    }

    private static func looksLikeSplitUrl(_ left: String, _ right: String) -> Bool {
        if !matches(urlTail, left) || !matches(urlContinuation, right) || right.contains("://") || right.hasPrefix("www.") {
            return false
        }
        if right.contains("/") { return true }
        guard let first = right.first, "?#&=".contains(first) || (left.hasSuffix("/") && right.allSatisfy({ $0.isNumber })) else { return false }
        return true
    }

    private static func isCJKLetting(_ text: String, tail: Bool) -> Bool {
        guard let scalar = text.unicodeScalars.last else { return false }
        let value = scalar.value
        return (0x2E80 ... 0x9FFF).contains(value) || (0xF900 ... 0xFAFF).contains(value) || (0x3040 ... 0x30FF).contains(value)
    }

    private static func isCJKStarting(_ text: String) -> Bool {
        guard let scalar = text.unicodeScalars.first else { return false }
        let value = scalar.value
        if (0x2E80 ... 0x9FFF).contains(value) || (0xF900 ... 0xFAFF).contains(value) || (0x3040 ... 0x30FF).contains(value) { return true }
        return "。，！？、；：）".contains(Character(scalar))
    }
}

private extension String {
    var trimmingTrailingSpaces: String {
        var end = endIndex
        while end > startIndex {
            let previous = index(before: end)
            if self[previous] == " " || self[previous] == "\t" { end = previous } else { break }
        }
        return String(self[..<end])
    }

    var trimmingLeadingSpaces: String {
        var start = startIndex
        while start < endIndex, self[start] == " " || self[start] == "\t" {
            start = index(after: start)
        }
        return String(self[start...])
    }
}
