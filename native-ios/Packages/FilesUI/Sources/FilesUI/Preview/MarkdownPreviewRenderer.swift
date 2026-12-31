import Foundation
import ShinMarkdown

public enum MarkdownBlock: Equatable, Sendable {
    case heading(level: Int, text: String)
    case paragraph(String)
    case code(String)
    case quote(String)
    case table(headers: [String], rows: [[String]])
    case rule
}

/// Flattens the ShinMarkdown document into the preview's plain block list.
public enum MarkdownPreviewRenderer {
    public static func document(from markdown: String) -> MarkdownDocument {
        MarkdownParser.parse(markdown)
    }

    public static func blocks(from markdown: String) -> [MarkdownBlock] {
        flatten(document(from: markdown).blocks)
    }

    private static func flatten(_ blocks: [ShinMarkdown.MarkdownBlock]) -> [MarkdownBlock] {
        var result: [MarkdownBlock] = []
        for block in blocks {
            switch block {
            case .heading(let level, let inlines):
                result.append(.heading(level: level, text: MarkdownParser.plainText(inlines)))
            case .paragraph(let inlines):
                result.append(.paragraph(MarkdownParser.plainText(inlines)))
            case .codeBlock(_, let code):
                result.append(.code(code))
            case .blockquote(let children), .callout(_, let children):
                let text = flatten(children).map(quoteText).filter { !$0.isEmpty }.joined(separator: " ")
                result.append(.quote(text))
            case .list(let ordered, let start, let items):
                for (index, item) in items.enumerated() {
                    let marker: String
                    if let checked = item.taskChecked {
                        marker = checked ? "[x]" : "[ ]"
                    } else {
                        marker = ordered ? "\(start + index)." : "-"
                    }
                    let text = flatten(item.blocks).map(quoteText).filter { !$0.isEmpty }.joined(separator: " ")
                    result.append(.paragraph("\(marker) \(text)"))
                }
            case .table(_, let headers, let rows):
                result.append(.table(
                    headers: headers.map(MarkdownParser.plainText),
                    rows: rows.map { $0.map(MarkdownParser.plainText) }))
            case .thematicBreak:
                result.append(.rule)
            }
        }
        return result
    }

    private static func quoteText(_ block: MarkdownBlock) -> String {
        switch block {
        case .heading(_, let text), .paragraph(let text), .code(let text), .quote(let text): text
        case .table(let headers, let rows): ([headers] + rows).map { $0.joined(separator: " ") }.joined(separator: " ")
        case .rule: ""
        }
    }

    public static func plainText(_ blocks: [MarkdownBlock]) -> String {
        var result: [String] = []
        for block in blocks {
            switch block {
            case .heading(_, let text):
                result.append(stripInline(text))
            case .paragraph(let text):
                result.append(stripInline(text))
            case .code(let text):
                result.append(text)
            case .quote(let text):
                result.append(stripInline(text))
            case .table(let headers, let rows):
                result.append(headers.map(stripInline).joined(separator: " "))
                for row in rows { result.append(row.map(stripInline).joined(separator: " ")) }
            case .rule:
                break
            }
        }
        return result.joined(separator: "\n")
    }

    public static func stripInline(_ text: String) -> String {
        var result = text
        result = result.replacingOccurrences(of: "**", with: "")
        result = result.replacingOccurrences(of: "__", with: "")
        result = result.replacingOccurrences(of: "`", with: "")
        result = result.replacingOccurrences(of: "*", with: "")
        let pattern = #"!?\[([^\]]*)\]\([^)]*\)"#
        if let regex = try? NSRegularExpression(pattern: pattern) {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: "$1")
        }
        return result
    }
}
