package net.potafree.shinphony.core.markdown

data class MarkdownDocument(
    val blocks: List<MarkdownBlock> = emptyList(),
)

enum class MarkdownAlignment {
    NONE,
    LEFT,
    CENTER,
    RIGHT,
}

enum class MarkdownCalloutKind(val wireName: String) {
    NOTE("note"),
    TIP("tip"),
    IMPORTANT("important"),
    WARNING("warning"),
    CAUTION("caution"),
    ;

    companion object {
        fun fromTag(raw: String): MarkdownCalloutKind? =
            entries.firstOrNull { it.wireName.equals(raw.trim(), ignoreCase = true) }
    }
}

data class MarkdownListItem(
    val blocks: List<MarkdownBlock>,
    val taskChecked: Boolean? = null,
)

sealed interface MarkdownBlock {
    data class Heading(val level: Int, val inlines: List<MarkdownInline>) : MarkdownBlock
    data class Paragraph(val inlines: List<MarkdownInline>) : MarkdownBlock
    data class CodeBlock(val language: String?, val code: String) : MarkdownBlock {
        val isMermaid: Boolean
            get() = language?.trim()?.equals("mermaid", ignoreCase = true) == true
    }
    data class Blockquote(val blocks: List<MarkdownBlock>) : MarkdownBlock
    data class Callout(val kind: MarkdownCalloutKind, val blocks: List<MarkdownBlock>) : MarkdownBlock
    data class ListBlock(
        val ordered: Boolean,
        val start: Int = 1,
        val items: List<MarkdownListItem>,
    ) : MarkdownBlock
    data class Table(
        val alignments: List<MarkdownAlignment>,
        val headers: List<List<MarkdownInline>>,
        val rows: List<List<List<MarkdownInline>>>,
    ) : MarkdownBlock
    data object ThematicBreak : MarkdownBlock
}

sealed interface MarkdownInline {
    data class Text(val text: String) : MarkdownInline
    data class Strong(val children: List<MarkdownInline>) : MarkdownInline
    data class Emphasis(val children: List<MarkdownInline>) : MarkdownInline
    data class Strikethrough(val children: List<MarkdownInline>) : MarkdownInline
    data class Code(val code: String) : MarkdownInline
    data class Link(val destination: String, val children: List<MarkdownInline>) : MarkdownInline
    data class Image(val source: String, val alt: String) : MarkdownInline
    data object SoftBreak : MarkdownInline
    data object HardBreak : MarkdownInline
}
