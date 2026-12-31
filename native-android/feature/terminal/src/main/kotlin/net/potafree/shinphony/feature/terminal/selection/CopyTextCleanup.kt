package net.potafree.shinphony.feature.terminal.selection

import net.potafree.shinphony.core.models.terminal.CopyMode

data class TerminalCopyOptions(
    val joinParagraphs: Boolean = true,
    val removeQuotePrefix: Boolean = false,
    val repairLinks: Boolean = false,
)

data class CopiedRow(
    val text: String,
    val startColumn: Int = 0,
    val softWraps: Boolean = false,
)

/**
 * 1:1 port of iOS CopyTextCleanup + AgentCopyReflow:
 * strips box-drawing borders (`│`, `┃`, `▎`, `▌`, `▍`, `║`, horizontal rules),
 * prompt gutters, and trailing whitespace while smartly unwrapping soft-wrapped
 * prose and preserving fenced code blocks, bullet lists, and blank-line paragraph breaks.
 */
object CopyTextCleanup {
    const val PREVIEW_LIMIT: Int = 64 * 1024

    private val quotePrefix = Regex("""^[ \t]{0,3}>[ \t]?""")
    private val fence = Regex("""^ {0,3}(`{3,}|~{3,})""")
    private val structuredLine = Regex(
        """^(?: {4,}|\t|\s*(?:[-+*•]\s|\d+[.)]\s|#{1,6}\s|>|[|┌┐└┘├┤│]))|^\s*(?:\d{4}-\d{2}-\d{2}[T ]|\d{2}:\d{2}:\d{2}|\[?(?:TRACE|DEBUG|INFO|WARN(?:ING)?|ERROR|FATAL)\b)|^\s*(?:[$%]\s|[\w.-]+@[\w.-]+[: ])|^\s*[{}\[\]]|[;{\\]\s*$|^\s*\w+\s*=|\||\S {2,}\S|\t|^\s*(?:sudo|ssh|scp|tmux|git|curl|wget|npm|npx|dart|flutter|docker|kubectl|export|import|from|def|class|return|const|let|var|function|if|for|while|SELECT|INSERT|UPDATE)\b""",
    )
    private val urlTail = Regex("""(?:https?://|www\.)[^\s<>"']+$""")
    private val urlContinuation = Regex("""^[A-Za-z0-9_~:/?#\[\]@!$&()*+,;=.%+-]+$""")
    private val horizontalBoxRule = Regex("""^[ \t]*[┌┐└┘├┤┬┴┼─━╔╗╚╝╠╣╦╩╬═][┌┐└┘├┤┬┴┼─━│┃╔╗╚╝╠╣╦╩╬═ \t]*$""")
    private val promptMarker = Regex("""^[ \t]*(?:[$%❯›➜])[ \t]+""")
    private val leftBorderChars = setOf('│', '┃', '▎', '▌', '▍', '║')
    private val rightBorderChars = setOf('│', '┃', '║')

    fun tidy(source: String, options: TerminalCopyOptions = TerminalCopyOptions()): String {
        require(source.length <= PREVIEW_LIMIT) { "Source exceeds preview limit ($PREVIEW_LIMIT)" }
        val rows = source.replace("\r\n", "\n").replace('\r', '\n').split('\n')
        val output = mutableListOf<String>()
        val paragraph = mutableListOf<String>()
        var fenceChar: Char? = null
        var fenceLen = 0

        fun flush() {
            if (paragraph.isEmpty()) return
            if (paragraph.any { structuredLine.containsMatchIn(it) }) {
                output.addAll(paragraph.map { it.trimTrailingSpaces() })
            } else {
                var text = paragraph[0].trimTrailingSpaces()
                var previous = text
                for (idx in 1 until paragraph.size) {
                    val row = paragraph[idx]
                    val next = row.trim { it == ' ' || it == '\t' }
                    val splitUrl = looksLikeSplitUrl(previous, next)
                    val separator = when {
                        splitUrl -> if (options.repairLinks) "" else "\n"
                        !options.joinParagraphs -> "\n"
                        isCjkTail(previous) && isCjkHead(next) -> ""
                        else -> " "
                    }
                    text += separator + if (options.joinParagraphs || splitUrl) next else row.trimTrailingSpaces()
                    previous = if (splitUrl && options.repairLinks && previous.length < 4096) previous + next else next
                }
                output.add(text)
            }
            paragraph.clear()
        }

        for (rawRow in rows) {
            var row = rawRow
            if (options.removeQuotePrefix) {
                row = quotePrefix.replace(row, "")
            }
            val marker = fenceMarker(row)
            if (fenceChar != null) {
                output.add(row.trimTrailingSpaces())
                if (marker != null &&
                    marker[0] == fenceChar &&
                    marker.length >= fenceLen &&
                    row.trim { it == ' ' || it == '\t' } == marker
                ) {
                    fenceChar = null
                }
            } else if (marker != null) {
                flush()
                fenceChar = marker[0]
                fenceLen = marker.length
                output.add(row.trimTrailingSpaces())
            } else if (row.trim { it == ' ' || it == '\t' }.isEmpty()) {
                flush()
                output.add("")
            } else {
                paragraph.add(row)
            }
        }
        flush()
        return output.joinToString("\n")
    }

    fun joinRows(source: String): String {
        val rows = source.replace("\r\n", "\n")
            .split('\n')
            .filter { it.trim { ch -> ch == ' ' || ch == '\t' }.isNotEmpty() }
            .map { it.trimTrailingSpaces() }
        if (rows.isEmpty()) return ""
        val width = rows.maxOf(::columns)
        val sb = StringBuilder(rows[0].trimLeadingSpaces())
        for (index in 1 until rows.size) {
            val previous = rows[index - 1]
            val next = rows[index].trimLeadingSpaces()
            val tail = previous.trimLeadingSpaces().substringAfterLast(' ')
            val head = next.substringBefore(' ')
            val split = width >= 20 && columns(previous) == width && columns(tail) + columns(head) > width
            val cjk = isCjkTail(previous) && isCjkHead(next)
            sb.append(if (split || cjk) "" else " ").append(next)
        }
        return sb.toString()
    }

    fun columns(text: String): Int {
        var width = 0
        var i = 0
        while (i < text.length) {
            val cp = text.codePointAt(i)
            val wide = cp in 0x1100..0x115F ||
                cp in 0x2E80..0xA4CF ||
                cp in 0xAC00..0xD7A3 ||
                cp in 0xF900..0xFAFF ||
                cp in 0xFE30..0xFE4F ||
                cp in 0xFF00..0xFF60 ||
                cp in 0xFFE0..0xFFE6 ||
                cp in 0x1F300..0x1FAFF ||
                cp in 0x20000..0x3FFFD
            width += if (wide) 2 else 1
            i += Character.charCount(cp)
        }
        return width
    }

    fun copy(source: String): String {
        val rows = source.replace("\r\n", "\n").replace('\r', '\n')
            .split('\n')
            .map { it.trimTrailingSpaces() }
        var start = 0
        var end = rows.size
        while (start < end && rows[start].isEmpty()) start++
        while (end > start && rows[end - 1].isEmpty()) end--
        return rows.subList(start, end).joinToString("\n")
    }

    fun copyAsOneLine(source: String): String = joinRows(source)

    fun cleanUpAndCopy(source: String, cols: Int = 80): String {
        AgentCopyReflow.reflow(source, cols)?.let { return it }

        val normalizedLines = source.replace("\r\n", "\n").replace('\r', '\n').split('\n')
        val stripped = normalizedLines
            .filterNot { horizontalBoxRule.matches(it) }
            .map { raw ->
                val withoutBorders = stripVerticalBorders(raw.trimTrailingSpaces())
                promptMarker.replace(withoutBorders, "").trimTrailingSpaces()
            }

        val cleaned = tidy(
            stripped.joinToString("\n"),
            TerminalCopyOptions(joinParagraphs = true, removeQuotePrefix = true, repairLinks = true),
        )
        return trimOuterBlankLines(cleaned)
    }

    fun format(source: String, mode: CopyMode, cols: Int = 80): String = when (mode) {
        CopyMode.COPY -> copy(source)
        CopyMode.COPY_AS_ONE_LINE -> copyAsOneLine(source)
        CopyMode.CLEAN_UP_AND_COPY -> cleanUpAndCopy(source, cols)
    }

    private fun stripVerticalBorders(line: String): String {
        var result = line
        val trimmedLeft = result.trimLeadingSpaces()
        if (trimmedLeft.isNotEmpty() && trimmedLeft[0] in leftBorderChars) {
            val after = trimmedLeft.substring(1)
            result = if (after.startsWith(' ')) after.substring(1) else after
        }
        result = result.trimTrailingSpaces()
        if (result.isNotEmpty() && result.last() in rightBorderChars) {
            result = result.dropLast(1).trimTrailingSpaces()
        }
        return result
    }

    private fun trimOuterBlankLines(text: String): String {
        val lines = text.split('\n')
        var start = 0
        var end = lines.size
        while (start < end && lines[start].isEmpty()) start++
        while (end > start && lines[end - 1].isEmpty()) end--
        return lines.subList(start, end).joinToString("\n")
    }

    private fun fenceMarker(row: String): String? =
        fence.find(row)?.groupValues?.getOrNull(1)

    private fun looksLikeSplitUrl(left: String, right: String): Boolean {
        if (!urlTail.containsMatchIn(left) ||
            !urlContinuation.matches(right) ||
            right.contains("://") ||
            right.startsWith("www.")
        ) {
            return false
        }
        if (right.contains('/')) return true
        val first = right.firstOrNull() ?: return false
        return first in "?#&=" || (left.endsWith('/') && right.all { it.isDigit() })
    }

    private fun isCjkTail(text: String): Boolean {
        if (text.isEmpty()) return false
        val cp = text.codePointBefore(text.length)
        return cp in 0x2E80..0x9FFF || cp in 0xF900..0xFAFF || cp in 0x3040..0x30FF
    }

    private fun isCjkHead(text: String): Boolean {
        if (text.isEmpty()) return false
        val cp = text.codePointAt(0)
        if (cp in 0x2E80..0x9FFF || cp in 0xF900..0xFAFF || cp in 0x3040..0x30FF) return true
        return cp.toChar() in "。，！？、；：）"
    }

    private fun String.trimTrailingSpaces(): String {
        var end = length
        while (end > 0 && (this[end - 1] == ' ' || this[end - 1] == '\t')) end--
        return substring(0, end)
    }

    private fun String.trimLeadingSpaces(): String {
        var start = 0
        while (start < length && (this[start] == ' ' || this[start] == '\t')) start++
        return substring(start)
    }
}

/**
 * Undoes narrow-width hard wrapping applied by coding agents (Claude Code, Codex):
 * strips message leads (`⏺ `, `• `, `❯ `, `› `), repeated quote gutters (`▌`, `▎`, `▍`, `┃`, `│`, `>`),
 * and hanging indents, rejoining lines where greedy word-wrap broke them while preserving
 * code blocks, lists, and columnar tables.
 */
object AgentCopyReflow {
    val leads: List<String> = listOf("⏺ ", "• ", "❯ ", "› ")
    val gutterGlyphs: Set<Char> = setOf('▌', '▎', '▍', '┃', '│', '>')

    private val listMarker = Regex("""^(?:[-*+•] |\d{1,3}[.)] )""")
    private val columnar = Regex("""\S {2,}\S""")
    private val urlContinuation = Regex("""^[A-Za-z0-9_~:/?#\[\]@!$&()*+,;=.%-]+$""")

    private data class Physical(
        var indent: Int,
        var gutter: Char?,
        val body: String,
        val width: Int,
        val overflowed: Boolean,
        val isLead: Boolean,
        var partial: Boolean,
    )

    fun reflow(source: String, cols: Int): String? {
        val rows = source.replace("\r\n", "\n").replace('\r', '\n')
            .split('\n')
            .map { CopiedRow(it) }
        return reflow(rows, cols)
    }

    fun reflow(input: List<CopiedRow>, cols: Int): String? {
        val physical = joinSoftWraps(input).map(::parse).toMutableList()
        if (physical.size >= 2 && physical[0].partial && physical[1].body.isNotEmpty()) {
            val extra = if (physical[1].gutter == null) 0 else 2
            if (physical[0].indent >= physical[1].indent + extra) {
                physical[0].indent = physical[1].indent
                physical[0].gutter = physical[1].gutter
                physical[0].partial = false
            }
        }
        val nonEmpty = physical.filter { it.body.isNotEmpty() || it.gutter != null }
        if (nonEmpty.size < 2) return null
        val indented = nonEmpty.filter { !it.isLead && !it.partial }
        if (!indented.all { it.indent >= 2 }) return null
        val base = indented.minOfOrNull { it.indent } ?: 2
        val fitRows = physical.filter { !it.overflowed && it.body.isNotEmpty() }.map { it.width }
        val width = minOf(cols, maxOf(fitRows.maxOrNull() ?: cols, cols - 2))

        val out = mutableListOf<String>()
        var current: String? = null
        var last: Physical? = null
        var continuation = 0
        var joined = false

        fun flush() {
            current?.let { out.add(it) }
            current = null
            last = null
        }

        for (row in physical) {
            if (row.body.isEmpty()) {
                flush()
                out.add("")
                continue
            }
            val prev = last
            val curText = current
            if (prev != null &&
                curText != null &&
                !row.isLead &&
                row.gutter == prev.gutter &&
                row.indent == continuation &&
                !startsList(row.body) &&
                !(columnar.containsMatchIn(prev.body) && columnar.containsMatchIn(row.body))
            ) {
                val separator = wrapSeparator(prev, curText, row.body, width)
                if (separator != null) {
                    current = curText + separator + row.body
                    last = row
                    joined = true
                    continue
                }
            }
            flush()
            val relative = if (row.gutter == null) (row.indent - base).coerceAtLeast(0) else 0
            current = " ".repeat(relative) + row.body
            last = row
            continuation = row.indent + if (row.gutter == null) listMarkerWidth(row.body) else 0
        }
        flush()
        while (out.isNotEmpty() && out.last().isEmpty()) out.removeAt(out.lastIndex)
        val hasLead = physical.any { it.isLead }
        val hasGutter = physical.any { it.gutter != null }
        if (!hasLead && !hasGutter && !joined) return null
        return out.joinToString("\n")
    }

    private fun joinSoftWraps(rows: List<CopiedRow>): List<Triple<CopiedRow, Boolean, Int>> {
        val result = mutableListOf<Triple<CopiedRow, Boolean, Int>>()
        var pending: CopiedRow? = null
        for (row in rows) {
            val open = pending
            if (open != null) {
                val merged = open.copy(text = open.text + row.text, softWraps = row.softWraps)
                if (!row.softWraps) {
                    result.add(Triple(merged, true, CopyTextCleanup.columns(row.text)))
                    pending = null
                } else {
                    pending = merged
                }
            } else if (row.softWraps) {
                pending = row
            } else {
                result.add(Triple(row, false, row.startColumn + CopyTextCleanup.columns(row.text)))
            }
        }
        pending?.let { open ->
            result.add(Triple(open, true, CopyTextCleanup.columns(open.text)))
        }
        return result
    }

    private fun parse(item: Triple<CopiedRow, Boolean, Int>): Physical {
        val (row, overflowed, lastWidth) = item
        var rest = row.text
        var isLead = false
        var indent = row.startColumn
        if (row.startColumn == 0) {
            val lead = leads.firstOrNull { rest.startsWith(it) }
            if (lead != null) {
                isLead = true
                rest = rest.removePrefix(lead)
                indent = 2
            }
        }
        var spaces = 0
        while (spaces < rest.length && rest[spaces] == ' ') spaces++
        indent += spaces
        rest = rest.substring(spaces)
        var gutter: Char? = null
        if (!isLead && rest.isNotEmpty() && rest[0] in gutterGlyphs) {
            val glyph = rest[0]
            val after = rest.substring(1)
            val single = after.isEmpty() ||
                (after[0] == ' ' && after.length >= 2 && after[1] != ' ' && !after.contains(glyph))
            if (single) {
                gutter = glyph
                rest = if (after.isNotEmpty()) after.substring(1) else ""
            }
        }
        return Physical(
            indent = indent,
            gutter = gutter,
            body = rest,
            width = lastWidth,
            overflowed = overflowed,
            isLead = isLead,
            partial = row.startColumn > 0,
        )
    }

    private fun wrapSeparator(previous: Physical, text: String, next: String, width: Int): String? {
        if (next.isEmpty()) return null
        val headCp = next.codePointAt(0)
        if (isCjk(headCp)) {
            var run = 0
            var i = 0
            while (i < next.length) {
                val cp = next.codePointAt(i)
                if (!isCjk(cp)) break
                run++
                i += Character.charCount(cp)
            }
            val fits = previous.width + 2 * minOf(run, 4) <= width
            if (fits && !previous.overflowed) return null
            val tailCp = if (text.isEmpty()) -1 else text.codePointBefore(text.length)
            return if (tailCp >= 0 && isCjk(tailCp)) "" else " "
        }
        val word = next.substringBefore(' ')
        if (!previous.overflowed && previous.width + 1 + CopyTextCleanup.columns(word) <= width) return null
        if (!previous.overflowed && previous.width >= width && text.isNotEmpty() && text.last() != ' ') {
            val lastWord = text.split(' ').lastOrNull { it.isNotEmpty() } ?: ""
            val wider = CopyTextCleanup.columns(lastWord) + CopyTextCleanup.columns(word) > width - previous.indent
            if (wider && urlContinuation.matches(lastWord) && urlContinuation.matches(word)) return ""
        }
        return " "
    }

    private fun startsList(text: String): Boolean = listMarkerWidth(text) > 0

    private fun listMarkerWidth(text: String): Int =
        listMarker.find(text)?.value?.length ?: 0

    private fun isCjk(cp: Int): Boolean =
        cp in 0x2E80..0x9FFF ||
            cp in 0xF900..0xFAFF ||
            cp in 0x3000..0x30FF ||
            cp in 0xFF00..0xFF60 ||
            cp in 0xAC00..0xD7A3
}
