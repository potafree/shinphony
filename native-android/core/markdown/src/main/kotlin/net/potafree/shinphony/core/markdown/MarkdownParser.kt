package net.potafree.shinphony.core.markdown

/**
 * Pure Kotlin offline Markdown/GFM parser producing an immutable [MarkdownDocument] AST.
 * Supports headings, paragraphs, fenced code blocks (including `mermaid`), inline formatting,
 * links/images, bullet/ordered/task lists, blockquotes/callouts, thematic breaks, and GFM pipe tables.
 */
object KotlinMarkdownParserBackend : MarkdownParserBackend {
    private const val MAX_NESTING_DEPTH = 32
    private val headingRegex = Regex("^ {0,3}(#{1,6})(?:[ \\t]+(.*?))?(?:[ \\t]+#+)?[ \\t]*$")
    private val fenceOpenRegex = Regex("^ {0,3}(`{3,}|~{3,})([^`~]*)$")
    private val thematicBreakRegex = Regex("^ {0,3}(?:\\*[ \\t]*){3,}$|^ {0,3}(?:-[ \\t]*){3,}$|^ {0,3}(?:_[ \\t]*){3,}$")
    private val bulletItemRegex = Regex("^([ \\t]{0,3})([-*+])[ \\t]+(.*)$")
    private val orderedItemRegex = Regex("^([ \\t]{0,3})(\\d{1,9})[.)][ \\t]+(.*)$")
    private val taskPrefixRegex = Regex("^\\[([ xX])][ \\t]+(.*)$")
    private val calloutHeaderRegex = Regex("^\\[!([A-Za-z]+)]$")
    private val delimiterCellRegex = Regex("^:?-{1,}:?$")

    override fun parse(markdown: String): MarkdownDocument {
        if (markdown.isEmpty()) return MarkdownDocument()
        val lines = markdown.replace("\r\n", "\n").replace('\r', '\n').split('\n')
        return MarkdownDocument(blocks = parseBlocks(lines, depth = 0))
    }

    fun plainText(document: MarkdownDocument): String {
        val out = mutableListOf<String>()
        collectPlainText(document.blocks, out)
        return out.joinToString("\n")
    }

    fun plainText(inlines: List<MarkdownInline>): String = buildString {
        for (inline in inlines) {
            when (inline) {
                is MarkdownInline.Text -> append(inline.text)
                is MarkdownInline.Code -> append(inline.code)
                is MarkdownInline.Strong -> append(plainText(inline.children))
                is MarkdownInline.Emphasis -> append(plainText(inline.children))
                is MarkdownInline.Strikethrough -> append(plainText(inline.children))
                is MarkdownInline.Link -> append(plainText(inline.children))
                is MarkdownInline.Image -> append(inline.alt)
                MarkdownInline.SoftBreak, MarkdownInline.HardBreak -> append(' ')
            }
        }
    }

    private fun collectPlainText(blocks: List<MarkdownBlock>, out: MutableList<String>) {
        for (block in blocks) {
            when (block) {
                is MarkdownBlock.Heading -> out += plainText(block.inlines)
                is MarkdownBlock.Paragraph -> out += plainText(block.inlines)
                is MarkdownBlock.CodeBlock -> out += block.code
                is MarkdownBlock.Blockquote -> collectPlainText(block.blocks, out)
                is MarkdownBlock.Callout -> collectPlainText(block.blocks, out)
                is MarkdownBlock.ListBlock -> block.items.forEach { collectPlainText(it.blocks, out) }
                is MarkdownBlock.Table -> {
                    out += block.headers.joinToString(" ") { plainText(it) }
                    for (row in block.rows) {
                        out += row.joinToString(" ") { plainText(it) }
                    }
                }
                MarkdownBlock.ThematicBreak -> Unit
            }
        }
    }

    private fun parseBlocks(lines: List<String>, depth: Int): List<MarkdownBlock> {
        if (depth >= MAX_NESTING_DEPTH) {
            val joined = lines.joinToString("\n").trim()
            return if (joined.isEmpty()) emptyList() else listOf(MarkdownBlock.Paragraph(listOf(MarkdownInline.Text(joined))))
        }
        val blocks = mutableListOf<MarkdownBlock>()
        var i = 0
        while (i < lines.size) {
            val line = lines[i]
            if (line.isBlank()) {
                i++
                continue
            }

            // 1. Fenced code block (including mermaid)
            val fenceMatch = fenceOpenRegex.matchEntire(line)
            if (fenceMatch != null) {
                val fence = fenceMatch.groupValues[1]
                val fenceChar = fence[0]
                val fenceLen = fence.length
                val info = fenceMatch.groupValues[2].trim().split(Regex("\\s+")).firstOrNull()?.takeIf { it.isNotEmpty() }
                val codeLines = mutableListOf<String>()
                i++
                while (i < lines.size) {
                    val candidate = lines[i].trimStart()
                    val isClosing = candidate.length >= fenceLen &&
                        candidate.takeWhile { it == fenceChar }.length >= fenceLen &&
                        candidate.trimStart(fenceChar).isBlank()
                    i++
                    if (isClosing) break
                    codeLines += lines[i - 1]
                }
                blocks += MarkdownBlock.CodeBlock(language = info, code = codeLines.joinToString("\n"))
                continue
            }

            // 2. ATX heading
            val headingMatch = headingRegex.matchEntire(line)
            if (headingMatch != null) {
                val level = headingMatch.groupValues[1].length
                val content = headingMatch.groupValues[2].trim()
                blocks += MarkdownBlock.Heading(level = level, inlines = parseInlines(content))
                i++
                continue
            }

            // 3. Thematic break
            if (thematicBreakRegex.matches(line)) {
                blocks += MarkdownBlock.ThematicBreak
                i++
                continue
            }

            // 4. Blockquote / GFM callout
            if (line.trimStart().startsWith(">")) {
                val quoteLines = mutableListOf<String>()
                while (i < lines.size && lines[i].trimStart().startsWith(">")) {
                    val stripped = lines[i].trimStart().removePrefix(">").let {
                        if (it.startsWith(" ")) it.substring(1) else it
                    }
                    quoteLines += stripped
                    i++
                }
                val firstLine = quoteLines.firstOrNull()?.trim().orEmpty()
                val calloutTag = calloutHeaderRegex.matchEntire(firstLine)?.groupValues?.get(1)
                val calloutKind = calloutTag?.let { MarkdownCalloutKind.fromTag(it) }
                if (calloutKind != null) {
                    blocks += MarkdownBlock.Callout(
                        kind = calloutKind,
                        blocks = parseBlocks(quoteLines.drop(1), depth + 1),
                    )
                } else {
                    blocks += MarkdownBlock.Blockquote(parseBlocks(quoteLines, depth + 1))
                }
                continue
            }

            // 5. GFM pipe table
            if (i + 1 < lines.size && looksLikeTableRow(line)) {
                val alignments = parseTableDelimiter(lines[i + 1])
                if (alignments != null) {
                    val headers = splitTableCells(line).map { parseInlines(it) }
                    if (headers.size == alignments.size) {
                        i += 2
                        val rows = mutableListOf<List<List<MarkdownInline>>>()
                        while (i < lines.size && lines[i].isNotBlank() && looksLikeTableRow(lines[i])) {
                            val rawCells = splitTableCells(lines[i])
                            val padded = List(alignments.size) { idx ->
                                parseInlines(rawCells.getOrElse(idx) { "" })
                            }
                            rows += padded
                            i++
                        }
                        blocks += MarkdownBlock.Table(alignments = alignments, headers = headers, rows = rows)
                        continue
                    }
                }
            }

            // 6. Bullet or ordered list
            val bulletMatch = bulletItemRegex.matchEntire(line)
            val orderedMatch = if (bulletMatch == null) orderedItemRegex.matchEntire(line) else null
            if (bulletMatch != null || orderedMatch != null) {
                val isOrdered = orderedMatch != null
                val startNumber = orderedMatch?.groupValues?.get(2)?.toIntOrNull() ?: 1
                val items = mutableListOf<MarkdownListItem>()
                while (i < lines.size) {
                    val cur = lines[i]
                    val m = if (isOrdered) orderedItemRegex.matchEntire(cur) else bulletItemRegex.matchEntire(cur)
                    if (m == null) break
                    val firstBody = if (isOrdered) m.groupValues[3] else m.groupValues[3]
                    val taskMatch = taskPrefixRegex.matchEntire(firstBody)
                    val taskChecked = taskMatch?.let { !it.groupValues[1].equals(" ") }
                    val itemLines = mutableListOf(taskMatch?.groupValues?.get(2) ?: firstBody)
                    i++
                    while (i < lines.size) {
                        val next = lines[i]
                        if (next.isBlank()) {
                            // Peek: keep blank line only if next non-blank is indented continuation
                            if (i + 1 < lines.size && (lines[i + 1].startsWith("  ") || lines[i + 1].startsWith("\t"))) {
                                itemLines += ""
                                i++
                                continue
                            }
                            break
                        }
                        if (next.startsWith("  ") || next.startsWith("\t")) {
                            itemLines += next.removePrefix("  ").removePrefix("\t")
                            i++
                        } else {
                            break
                        }
                    }
                    items += MarkdownListItem(
                        blocks = parseBlocks(itemLines, depth + 1),
                        taskChecked = taskChecked,
                    )
                    if (i < lines.size && lines[i].isBlank()) {
                        if (i + 1 < lines.size &&
                            ((isOrdered && orderedItemRegex.matches(lines[i + 1])) ||
                                (!isOrdered && bulletItemRegex.matches(lines[i + 1])))
                        ) {
                            i++
                        }
                    }
                }
                blocks += MarkdownBlock.ListBlock(ordered = isOrdered, start = startNumber, items = items)
                continue
            }

            // 7. Paragraph
            val paraLines = mutableListOf<String>()
            while (i < lines.size && lines[i].isNotBlank()) {
                val cur = lines[i]
                if (paraLines.isNotEmpty() && isBlockStart(cur, lines.getOrNull(i + 1))) break
                paraLines += cur
                i++
            }
            blocks += MarkdownBlock.Paragraph(parseParagraphInlines(paraLines))
        }
        return blocks
    }

    private fun isBlockStart(line: String, nextLine: String?): Boolean {
        if (fenceOpenRegex.matches(line)) return true
        if (headingRegex.matches(line)) return true
        if (thematicBreakRegex.matches(line)) return true
        if (line.trimStart().startsWith(">")) return true
        if (bulletItemRegex.matches(line) || orderedItemRegex.matches(line)) return true
        if (nextLine != null && looksLikeTableRow(line) && parseTableDelimiter(nextLine) != null) return true
        return false
    }

    private fun looksLikeTableRow(line: String): Boolean {
        if (!line.contains('|')) return false
        return line.trim().isNotEmpty()
    }

    private fun parseTableDelimiter(line: String): List<MarkdownAlignment>? {
        if (!line.contains('|')) return null
        val cells = splitTableCells(line)
        if (cells.isEmpty()) return null
        val alignments = mutableListOf<MarkdownAlignment>()
        for (cell in cells) {
            val trimmed = cell.trim()
            if (!delimiterCellRegex.matches(trimmed)) return null
            val left = trimmed.startsWith(":")
            val right = trimmed.endsWith(":")
            alignments += when {
                left && right -> MarkdownAlignment.CENTER
                left -> MarkdownAlignment.LEFT
                right -> MarkdownAlignment.RIGHT
                else -> MarkdownAlignment.NONE
            }
        }
        return alignments
    }

    private fun splitTableCells(line: String): List<String> {
        var trimmed = line.trim()
        if (trimmed.startsWith("|")) trimmed = trimmed.substring(1)
        if (trimmed.endsWith("|") && !isEscaped(trimmed, trimmed.lastIndex)) {
            trimmed = trimmed.substring(0, trimmed.length - 1)
        }
        val cells = mutableListOf<String>()
        val current = StringBuilder()
        var i = 0
        var inCodeTicks = 0
        while (i < trimmed.length) {
            val ch = trimmed[i]
            if (ch == '\\' && i + 1 < trimmed.length && trimmed[i + 1] == '|') {
                current.append('|')
                i += 2
                continue
            }
            if (ch == '`') {
                var run = 0
                while (i + run < trimmed.length && trimmed[i + run] == '`') run++
                current.append(trimmed, i, i + run)
                inCodeTicks = when (inCodeTicks) {
                    0 -> run
                    run -> 0
                    else -> inCodeTicks
                }
                i += run
                continue
            }
            if (ch == '|' && inCodeTicks == 0) {
                cells += current.toString().trim()
                current.setLength(0)
                i++
                continue
            }
            current.append(ch)
            i++
        }
        cells += current.toString().trim()
        return cells
    }

    private fun isEscaped(text: String, index: Int): Boolean {
        var count = 0
        var j = index - 1
        while (j >= 0 && text[j] == '\\') {
            count++
            j--
        }
        return count % 2 == 1
    }

    private fun parseParagraphInlines(lines: List<String>): List<MarkdownInline> {
        val result = mutableListOf<MarkdownInline>()
        for (idx in lines.indices) {
            val raw = lines[idx]
            val hardBreakBySlash = idx < lines.lastIndex && raw.endsWith("\\") && !isEscaped(raw, raw.lastIndex)
            val hardBreakBySpaces = idx < lines.lastIndex && raw.endsWith("  ")
            val trimmed = when {
                hardBreakBySlash -> raw.dropLast(1).trimEnd()
                hardBreakBySpaces -> raw.trimEnd()
                else -> raw.trim()
            }
            result += parseInlines(trimmed)
            if (idx < lines.lastIndex) {
                result += if (hardBreakBySlash || hardBreakBySpaces) MarkdownInline.HardBreak else MarkdownInline.SoftBreak
            }
        }
        return result
    }

    fun parseInlines(text: String, depth: Int = 0): List<MarkdownInline> {
        if (text.isEmpty() || depth >= MAX_NESTING_DEPTH) {
            return if (text.isEmpty()) emptyList() else listOf(MarkdownInline.Text(text))
        }
        val out = mutableListOf<MarkdownInline>()
        val buf = StringBuilder()

        fun flush() {
            if (buf.isNotEmpty()) {
                out += MarkdownInline.Text(buf.toString())
                buf.setLength(0)
            }
        }

        var i = 0
        while (i < text.length) {
            val ch = text[i]

            // Backslash escape
            if (ch == '\\' && i + 1 < text.length && text[i + 1] in ESCAPABLE_CHARS) {
                buf.append(text[i + 1])
                i += 2
                continue
            }

            // Inline code span
            if (ch == '`') {
                var ticks = 0
                while (i + ticks < text.length && text[i + ticks] == '`') ticks++
                val close = findClosingTicks(text, i + ticks, ticks)
                if (close >= 0) {
                    flush()
                    var content = text.substring(i + ticks, close).replace('\n', ' ')
                    if (content.length >= 2 && content.startsWith(' ') && content.endsWith(' ') && content.any { it != ' ' }) {
                        content = content.substring(1, content.length - 1)
                    }
                    out += MarkdownInline.Code(content)
                    i = close + ticks
                    continue
                } else {
                    buf.append(text, i, i + ticks)
                    i += ticks
                    continue
                }
            }

            // Image ![alt](src)
            if (ch == '!' && i + 1 < text.length && text[i + 1] == '[') {
                val parsed = tryParseLink(text, i + 1)
                if (parsed != null) {
                    flush()
                    val alt = plainText(parseInlines(parsed.label, depth + 1))
                    out += MarkdownInline.Image(source = parsed.destination, alt = alt)
                    i = parsed.endIndex
                    continue
                }
            }

            // Link [label](dest)
            if (ch == '[') {
                val parsed = tryParseLink(text, i)
                if (parsed != null) {
                    flush()
                    out += MarkdownInline.Link(
                        destination = parsed.destination,
                        children = parseInlines(parsed.label, depth + 1),
                    )
                    i = parsed.endIndex
                    continue
                }
            }

            // Strikethrough ~~...~~
            if (ch == '~' && i + 1 < text.length && text[i + 1] == '~') {
                val close = text.indexOf("~~", i + 2)
                if (close > i + 2) {
                    flush()
                    out += MarkdownInline.Strikethrough(parseInlines(text.substring(i + 2, close), depth + 1))
                    i = close + 2
                    continue
                }
            }

            // Bold+Italic *** / ___, Bold ** / __, Italic * / _
            if (ch == '*' || ch == '_') {
                val triple = i + 2 < text.length && text[i + 1] == ch && text[i + 2] == ch
                val double = !triple && i + 1 < text.length && text[i + 1] == ch
                if (triple) {
                    val marker = "$ch$ch$ch"
                    val close = text.indexOf(marker, i + 3)
                    if (close > i + 3) {
                        flush()
                        out += MarkdownInline.Strong(
                            listOf(MarkdownInline.Emphasis(parseInlines(text.substring(i + 3, close), depth + 1))),
                        )
                        i = close + 3
                        continue
                    }
                } else if (double) {
                    val marker = "$ch$ch"
                    val close = text.indexOf(marker, i + 2)
                    if (close > i + 2) {
                        flush()
                        out += MarkdownInline.Strong(parseInlines(text.substring(i + 2, close), depth + 1))
                        i = close + 2
                        continue
                    }
                } else {
                    val close = findSingleDelimiter(text, i + 1, ch)
                    if (close > i + 1) {
                        flush()
                        out += MarkdownInline.Emphasis(parseInlines(text.substring(i + 1, close), depth + 1))
                        i = close + 1
                        continue
                    }
                }
            }

            buf.append(ch)
            i++
        }
        flush()
        return out
    }

    private fun findClosingTicks(text: String, start: Int, count: Int): Int {
        var i = start
        while (i < text.length) {
            if (text[i] == '`') {
                var run = 0
                while (i + run < text.length && text[i + run] == '`') run++
                if (run == count) return i
                i += run
            } else {
                i++
            }
        }
        return -1
    }

    private fun findSingleDelimiter(text: String, start: Int, delimiter: Char): Int {
        if (start >= text.length || text[start].isWhitespace()) return -1
        var i = start
        while (i < text.length) {
            val ch = text[i]
            if (ch == '\\' && i + 1 < text.length) {
                i += 2
                continue
            }
            if (ch == delimiter && !text[i - 1].isWhitespace()) {
                // Skip ** / __ inside single-delim scan
                if (i + 1 < text.length && text[i + 1] == delimiter) {
                    i += 2
                    continue
                }
                return i
            }
            i++
        }
        return -1
    }

    private data class ParsedLink(val label: String, val destination: String, val endIndex: Int)

    private fun tryParseLink(text: String, openBracket: Int): ParsedLink? {
        var depth = 0
        var i = openBracket
        var closeBracket = -1
        while (i < text.length) {
            val ch = text[i]
            if (ch == '\\' && i + 1 < text.length) {
                i += 2
                continue
            }
            if (ch == '[') depth++
            else if (ch == ']') {
                depth--
                if (depth == 0) {
                    closeBracket = i
                    break
                }
            }
            i++
        }
        if (closeBracket < 0 || closeBracket + 1 >= text.length || text[closeBracket + 1] != '(') return null
        val destStart = closeBracket + 2
        var parenDepth = 0
        var j = destStart
        var closeParen = -1
        while (j < text.length) {
            val ch = text[j]
            if (ch == '\\' && j + 1 < text.length) {
                j += 2
                continue
            }
            if (ch == '(') parenDepth++
            else if (ch == ')') {
                if (parenDepth == 0) {
                    closeParen = j
                    break
                }
                parenDepth--
            }
            j++
        }
        if (closeParen < 0) return null
        val rawDest = text.substring(destStart, closeParen).trim()
        val dest = stripOptionalLinkTitle(rawDest)
        return ParsedLink(
            label = text.substring(openBracket + 1, closeBracket),
            destination = dest,
            endIndex = closeParen + 1,
        )
    }

    private fun stripOptionalLinkTitle(raw: String): String {
        val quoteIdx = raw.indexOfAny(charArrayOf('"', '\''))
        if (quoteIdx > 0 && raw[quoteIdx - 1].isWhitespace()) {
            return raw.substring(0, quoteIdx).trim()
        }
        return raw
    }

    private const val ESCAPABLE_CHARS = "\\`*_{}[]()#+-.!|~>\"'&<"
}
