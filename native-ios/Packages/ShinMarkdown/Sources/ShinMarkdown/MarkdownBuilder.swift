import CMarkdown

final class MarkdownBuilder {
    private enum Kind {
        case document
        case quote
        case callout(MarkdownCalloutKind)
        case list(ordered: Bool, start: Int)
        case item(task: Bool?)
        case heading(Int)
        case paragraph
        case code(language: String?)
        case html
        case table
        case section(head: Bool)
        case rule
        case row
        case cell(header: Bool, alignment: MarkdownAlignment)
    }

    private struct BlockFrame {
        var kind: Kind
        var blocks: [MarkdownBlock] = []
        var inlines: [MarkdownInline] = []
        var items: [MarkdownListItem] = []
        var text = ""
        var alignments: [MarkdownAlignment] = []
        var headers: [[MarkdownInline]] = []
        var rows: [[[MarkdownInline]]] = []
        var cells: [[MarkdownInline]] = []
    }

    private enum SpanKind {
        case strong, emphasis, strikethrough, code
        case link(String)
        case image(String)
        case other
    }

    private struct SpanFrame {
        var kind: SpanKind
        var inlines: [MarkdownInline] = []
        var code = ""
    }

    private var frames = [BlockFrame(kind: .document)]
    private var spans: [SpanFrame] = []
    private var pending = ""

    static func from(_ user: UnsafeMutableRawPointer?) -> MarkdownBuilder {
        Unmanaged<MarkdownBuilder>.fromOpaque(user!).takeUnretainedValue()
    }

    func finish() -> [MarkdownBlock] {
        flushText()
        flushLooseInlines()
        return frames[0].blocks
    }

    func enterBlock(_ type: MD_BLOCKTYPE, _ detail: UnsafeMutableRawPointer?) {
        if frames.count == 1, type == MD_BLOCK_DOC { return }
        flushText()
        flushLooseInlines()
        switch type {
        case MD_BLOCK_QUOTE:
            frames.append(BlockFrame(kind: .quote))
        case MD_BLOCK_ADMONITION:
            let attribute = detail!.assumingMemoryBound(to: MD_BLOCK_ADMONITION_DETAIL.self).pointee.type
            let kind = MarkdownCalloutKind(rawValue: Self.string(attribute).lowercased()) ?? .note
            frames.append(BlockFrame(kind: .callout(kind)))
        case MD_BLOCK_UL:
            frames.append(BlockFrame(kind: .list(ordered: false, start: 1)))
        case MD_BLOCK_OL:
            let start = detail!.assumingMemoryBound(to: MD_BLOCK_OL_DETAIL.self).pointee.start
            frames.append(BlockFrame(kind: .list(ordered: true, start: Int(start))))
        case MD_BLOCK_LI:
            let item = detail!.assumingMemoryBound(to: MD_BLOCK_LI_DETAIL.self).pointee
            let task: Bool? = item.is_task != 0 ? (item.task_mark != 0x20) : nil
            frames.append(BlockFrame(kind: .item(task: task)))
        case MD_BLOCK_H:
            let level = detail!.assumingMemoryBound(to: MD_BLOCK_H_DETAIL.self).pointee.level
            frames.append(BlockFrame(kind: .heading(Int(level))))
        case MD_BLOCK_CODE:
            let language = Self.string(detail!.assumingMemoryBound(to: MD_BLOCK_CODE_DETAIL.self).pointee.lang)
            frames.append(BlockFrame(kind: .code(language: language.isEmpty ? nil : language)))
        case MD_BLOCK_HTML:
            frames.append(BlockFrame(kind: .html))
        case MD_BLOCK_P:
            frames.append(BlockFrame(kind: .paragraph))
        case MD_BLOCK_TABLE:
            frames.append(BlockFrame(kind: .table))
        case MD_BLOCK_THEAD, MD_BLOCK_TBODY:
            frames.append(BlockFrame(kind: .section(head: type == MD_BLOCK_THEAD)))
        case MD_BLOCK_TR:
            frames.append(BlockFrame(kind: .row))
        case MD_BLOCK_TH, MD_BLOCK_TD:
            let align = detail!.assumingMemoryBound(to: MD_BLOCK_TD_DETAIL.self).pointee.align
            frames.append(BlockFrame(kind: .cell(header: type == MD_BLOCK_TH, alignment: Self.alignment(align))))
        case MD_BLOCK_HR:
            frames.append(BlockFrame(kind: .rule))
        default:
            frames.append(BlockFrame(kind: .html))
        }
    }

    func leaveBlock(_ type: MD_BLOCKTYPE) {
        if frames.count == 1 { return }
        flushText()
        flushLooseInlines()
        let frame = frames.removeLast()
        let top = frames.count - 1
        switch frame.kind {
        case .document:
            break
        case .rule:
            frames[top].blocks.append(.thematicBreak)
        case .quote:
            frames[top].blocks.append(.blockquote(frame.blocks))
        case .callout(let kind):
            frames[top].blocks.append(.callout(kind: kind, blocks: frame.blocks))
        case .list(let ordered, let start):
            frames[top].blocks.append(.list(ordered: ordered, start: start, items: frame.items))
        case .item(let task):
            frames[top].items.append(MarkdownListItem(blocks: frame.blocks, taskChecked: task))
        case .heading(let level):
            frames[top].blocks.append(.heading(level: level, inlines: frame.inlines))
        case .paragraph:
            frames[top].blocks.append(.paragraph(frame.inlines))
        case .code(let language):
            var code = frame.text
            if code.hasSuffix("\n") { code.removeLast() }
            frames[top].blocks.append(.codeBlock(language: language, code: code))
        case .html:
            var html = frame.text
            while html.hasSuffix("\n") { html.removeLast() }
            if !html.isEmpty { frames[top].blocks.append(.paragraph([.text(html)])) }
        case .table:
            frames[top].blocks.append(.table(alignments: frame.alignments, headers: frame.headers, rows: frame.rows))
        case .section(let head):
            if head {
                frames[top].headers = frame.rows.first ?? []
                frames[top].alignments = frame.alignments
            } else {
                frames[top].rows.append(contentsOf: frame.rows)
            }
        case .row:
            frames[top].rows.append(frame.cells)
            if frames[top].alignments.isEmpty { frames[top].alignments = frame.alignments }
        case .cell(_, let alignment):
            frames[top].cells.append(frame.inlines)
            frames[top].alignments.append(alignment)
        }
    }

    func enterSpan(_ type: MD_SPANTYPE, _ detail: UnsafeMutableRawPointer?) {
        flushText()
        switch type {
        case MD_SPAN_STRONG: spans.append(SpanFrame(kind: .strong))
        case MD_SPAN_EM: spans.append(SpanFrame(kind: .emphasis))
        case MD_SPAN_DEL: spans.append(SpanFrame(kind: .strikethrough))
        case MD_SPAN_CODE: spans.append(SpanFrame(kind: .code))
        case MD_SPAN_A:
            let href = Self.string(detail!.assumingMemoryBound(to: MD_SPAN_A_DETAIL.self).pointee.href)
            spans.append(SpanFrame(kind: .link(href)))
        case MD_SPAN_IMG:
            let src = Self.string(detail!.assumingMemoryBound(to: MD_SPAN_IMG_DETAIL.self).pointee.src)
            spans.append(SpanFrame(kind: .image(src)))
        default:
            spans.append(SpanFrame(kind: .other))
        }
    }

    func leaveSpan(_ type: MD_SPANTYPE) {
        flushText()
        let span = spans.removeLast()
        switch span.kind {
        case .strong: append(.strong(span.inlines))
        case .emphasis: append(.emphasis(span.inlines))
        case .strikethrough: append(.strikethrough(span.inlines))
        case .code: append(.code(span.code))
        case .link(let destination): append(.link(destination: destination, children: span.inlines))
        case .image(let source): append(.image(source: source, alt: MarkdownParser.plainText(span.inlines)))
        case .other: span.inlines.forEach(append)
        }
    }

    func text(_ type: MD_TEXTTYPE, _ pointer: UnsafePointer<CChar>?, _ size: Int) {
        let raw = Self.string(pointer, size)
        switch type {
        case MD_TEXT_BR:
            append(.hardBreak)
        case MD_TEXT_SOFTBR:
            append(.softBreak)
        case MD_TEXT_NULLCHAR:
            appendText("\u{FFFD}")
        case MD_TEXT_ENTITY:
            appendText(Self.decodeEntity(raw))
        case MD_TEXT_CODE:
            if let index = spans.indices.last, case .code = spans[index].kind {
                spans[index].code += raw
            } else {
                frames[frames.count - 1].text += raw
            }
        case MD_TEXT_HTML:
            if case .html = frames[frames.count - 1].kind {
                frames[frames.count - 1].text += raw
            } else {
                appendText(raw)
            }
        default:
            appendText(raw)
        }
    }

    private func append(_ inline: MarkdownInline) {
        flushText()
        appendRaw(inline)
    }

    private func appendRaw(_ inline: MarkdownInline) {
        if let index = spans.indices.last {
            spans[index].inlines.append(inline)
        } else {
            frames[frames.count - 1].inlines.append(inline)
        }
    }

    private func flushText() {
        guard !pending.isEmpty else { return }
        let text = pending
        pending = ""
        appendRaw(.text(text))
    }

    private func appendText(_ text: String) {
        if let index = spans.indices.last, case .code = spans[index].kind {
            spans[index].code += text
        } else if case .code = frames[frames.count - 1].kind {
            frames[frames.count - 1].text += text
        } else {
            pending += text
        }
    }

    private func flushLooseInlines() {
        let top = frames.count - 1
        switch frames[top].kind {
        case .document, .quote, .callout, .item:
            if !frames[top].inlines.isEmpty {
                frames[top].blocks.append(.paragraph(frames[top].inlines))
                frames[top].inlines = []
            }
        default:
            break
        }
    }

    private static func string(_ pointer: UnsafePointer<CChar>?, _ size: Int) -> String {
        guard let pointer, size > 0 else { return "" }
        return pointer.withMemoryRebound(to: UInt8.self, capacity: size) {
            String(decoding: UnsafeBufferPointer(start: $0, count: size), as: UTF8.self)
        }
    }

    private static func string(_ attribute: MD_ATTRIBUTE) -> String {
        guard let text = attribute.text, attribute.size > 0 else { return "" }
        guard let types = attribute.substr_types, let offsets = attribute.substr_offsets else {
            return string(text, Int(attribute.size))
        }
        var result = ""
        var index = 0
        while Int(offsets[index]) < Int(attribute.size) {
            let start = Int(offsets[index])
            let end = Int(offsets[index + 1])
            let part = string(text + start, end - start)
            if types[index] == MD_TEXT_ENTITY {
                result += decodeEntity(part)
            } else if types[index] == MD_TEXT_NULLCHAR {
                result += "\u{FFFD}"
            } else {
                result += part
            }
            index += 1
        }
        return result
    }

    private static func alignment(_ align: MD_ALIGN) -> MarkdownAlignment {
        switch align {
        case MD_ALIGN_LEFT: .left
        case MD_ALIGN_CENTER: .center
        case MD_ALIGN_RIGHT: .right
        default: .none
        }
    }

    private static func decodeEntity(_ text: String) -> String {
        var body = Substring(text)
        guard body.hasPrefix("&"), body.hasSuffix(";") else { return text }
        body = body.dropFirst().dropLast()
        if body.hasPrefix("#") {
            let digits = body.dropFirst()
            let value: UInt32?
            if digits.hasPrefix("x") || digits.hasPrefix("X") {
                value = UInt32(digits.dropFirst(), radix: 16)
            } else {
                value = UInt32(digits, radix: 10)
            }
            if let value, value != 0, let scalar = Unicode.Scalar(value) { return String(Character(scalar)) }
            return "\u{FFFD}"
        }
        return text.withCString { pointer -> String in
            guard let entity = entity_lookup(pointer, text.utf8.count) else { return text }
            var result = ""
            let first = entity.pointee.codepoints.0
            let second = entity.pointee.codepoints.1
            if let scalar = Unicode.Scalar(first) { result.unicodeScalars.append(scalar) }
            if second != 0, let scalar = Unicode.Scalar(second) { result.unicodeScalars.append(scalar) }
            return result
        }
    }
}
