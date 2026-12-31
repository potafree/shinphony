public struct MarkdownDocument: Equatable, Sendable {
    public var blocks: [MarkdownBlock]

    public init(blocks: [MarkdownBlock] = []) {
        self.blocks = blocks
    }
}

public enum MarkdownCalloutKind: String, Equatable, Sendable, CaseIterable {
    case note, tip, important, warning, caution
}

public enum MarkdownAlignment: Equatable, Sendable {
    case none, left, center, right
}

public struct MarkdownListItem: Equatable, Sendable {
    public var blocks: [MarkdownBlock]
    public var taskChecked: Bool?

    public init(blocks: [MarkdownBlock], taskChecked: Bool? = nil) {
        self.blocks = blocks
        self.taskChecked = taskChecked
    }
}

public indirect enum MarkdownBlock: Equatable, Sendable {
    case heading(level: Int, inlines: [MarkdownInline])
    case paragraph([MarkdownInline])
    case codeBlock(language: String?, code: String)
    case blockquote([MarkdownBlock])
    case callout(kind: MarkdownCalloutKind, blocks: [MarkdownBlock])
    case list(ordered: Bool, start: Int, items: [MarkdownListItem])
    case table(alignments: [MarkdownAlignment], headers: [[MarkdownInline]], rows: [[[MarkdownInline]]])
    case thematicBreak

    public var isMermaid: Bool {
        guard case .codeBlock(let language, _) = self, let language else { return false }
        return language.lowercased() == "mermaid"
    }
}

public indirect enum MarkdownInline: Equatable, Sendable {
    case text(String)
    case strong([MarkdownInline])
    case emphasis([MarkdownInline])
    case strikethrough([MarkdownInline])
    case code(String)
    case link(destination: String, children: [MarkdownInline])
    case image(source: String, alt: String)
    case softBreak
    case hardBreak
}
