import CMarkdown

public enum MarkdownParser {
    public static func parse(_ markdown: String) -> MarkdownDocument {
        var markdown = markdown
        let builder = MarkdownBuilder()
        markdown.withUTF8 { buffer in
            guard let base = buffer.baseAddress, !buffer.isEmpty else { return }
            var parser = MD_PARSER(
                abi_version: 0,
                flags: parserFlags,
                enter_block: { type, detail, user in
                    MarkdownBuilder.from(user).enterBlock(type, detail)
                    return 0
                },
                leave_block: { type, _, user in
                    MarkdownBuilder.from(user).leaveBlock(type)
                    return 0
                },
                enter_span: { type, detail, user in
                    MarkdownBuilder.from(user).enterSpan(type, detail)
                    return 0
                },
                leave_span: { type, _, user in
                    MarkdownBuilder.from(user).leaveSpan(type)
                    return 0
                },
                text: { type, text, size, user in
                    MarkdownBuilder.from(user).text(type, text, Int(size))
                    return 0
                },
                debug_log: nil,
                syntax: nil)
            withExtendedLifetime(builder) {
                let user = Unmanaged.passUnretained(builder).toOpaque()
                _ = base.withMemoryRebound(to: CChar.self, capacity: buffer.count) {
                    md_parse($0, MD_SIZE(buffer.count), &parser, user)
                }
            }
        }
        return MarkdownDocument(blocks: builder.finish())
    }

    public static func plainText(_ document: MarkdownDocument) -> String {
        var lines: [String] = []
        collectPlainText(document.blocks, into: &lines)
        return lines.joined(separator: "\n")
    }

    public static func plainText(_ inlines: [MarkdownInline]) -> String {
        var result = ""
        for inline in inlines {
            switch inline {
            case .text(let text), .code(let text): result += text
            case .strong(let children), .emphasis(let children), .strikethrough(let children),
                 .link(_, let children): result += plainText(children)
            case .image(_, let alt): result += alt
            case .softBreak, .hardBreak: result += " "
            }
        }
        return result
    }

    private static let parserFlags: UInt32 =
        UInt32(MD_FLAG_PERMISSIVEURLAUTOLINKS | MD_FLAG_PERMISSIVEEMAILAUTOLINKS | MD_FLAG_PERMISSIVEWWWAUTOLINKS
            | MD_FLAG_TABLES | MD_FLAG_STRIKETHROUGH | MD_FLAG_TASKLISTS | MD_FLAG_ADMONITIONS)

    private static func collectPlainText(_ blocks: [MarkdownBlock], into lines: inout [String]) {
        for block in blocks {
            switch block {
            case .heading(_, let inlines), .paragraph(let inlines):
                lines.append(plainText(inlines))
            case .codeBlock(_, let code):
                lines.append(code)
            case .blockquote(let children), .callout(_, let children):
                collectPlainText(children, into: &lines)
            case .list(_, _, let items):
                for item in items { collectPlainText(item.blocks, into: &lines) }
            case .table(_, let headers, let rows):
                lines.append(headers.map(plainText).joined(separator: " "))
                for row in rows { lines.append(row.map(plainText).joined(separator: " ")) }
            case .thematicBreak:
                break
            }
        }
    }
}
