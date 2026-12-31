package net.potafree.shinphony.core.markdown

fun interface MarkdownParserBackend {
    fun parse(markdown: String): MarkdownDocument
}

object MarkdownParser {
    @Volatile var nativeBackend: MarkdownParserBackend? = null

    fun parse(markdown: String): MarkdownDocument =
        (nativeBackend ?: KotlinMarkdownParserBackend).parse(markdown)

    fun plainText(document: MarkdownDocument): String = KotlinMarkdownParserBackend.plainText(document)
    fun plainText(inlines: List<MarkdownInline>): String = KotlinMarkdownParserBackend.plainText(inlines)
}

fun interface MermaidLayoutBackend {
    fun layout(source: String, options: MermaidLayoutOptions): MermaidResult

    fun layout(
        source: String,
        options: MermaidLayoutOptions,
        measureText: ((String, Float, Float) -> Pair<Float, Float>)?,
    ): MermaidResult = layout(source, options.copy(measurer = measureText?.let { callback ->
        MermaidTextMeasurer { text, font, width ->
            val (measuredWidth, measuredHeight) = callback(text, font, width)
            MermaidTextMetrics(measuredWidth, measuredHeight)
        }
    }))
}

object MermaidLayoutEngine {
    @Volatile var nativeBackend: MermaidLayoutBackend? = null

    fun layout(source: String, options: MermaidLayoutOptions = MermaidLayoutOptions()): MermaidResult =
        (nativeBackend ?: KotlinMermaidLayoutBackend).layout(source, options)

    fun layout(
        source: String,
        options: MermaidLayoutOptions,
        measureText: ((String, Float, Float) -> Pair<Float, Float>)?,
    ): MermaidResult = (nativeBackend ?: KotlinMermaidLayoutBackend).layout(source, options, measureText)
}

object MermaidLayout {
    fun layout(source: String, options: MermaidLayoutOptions = MermaidLayoutOptions()): MermaidResult =
        MermaidLayoutEngine.layout(source, options)
}
