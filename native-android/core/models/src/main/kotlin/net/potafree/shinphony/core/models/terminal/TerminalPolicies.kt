package net.potafree.shinphony.core.models.terminal

enum class PasteDecision {
    EMPTY,
    SEND,
    NEEDS_CONFIRMATION,
}

object PasteSafety {
    const val BRACKET_START: String = "\u001b[200~"
    const val BRACKET_END: String = "\u001b[201~"

    fun decide(text: String, bracketed: Boolean): PasteDecision {
        if (text.isEmpty()) return PasteDecision.EMPTY
        if (bracketed) return PasteDecision.SEND
        if (requiresConfirmation(text)) return PasteDecision.NEEDS_CONFIRMATION
        return PasteDecision.SEND
    }

    fun requiresConfirmation(text: String): Boolean {
        if (text.isEmpty()) return false
        if (text.contains('\n') || text.contains('\r')) return true
        return needsXtermRules(text)
    }

    fun needsXtermRules(text: String): Boolean {
        if (text.contains("\r\n")) return true
        var i = 0
        while (i < text.length) {
            val cp = text.codePointAt(i)
            if (cp <= 0x08 || cp == 0x0B || cp == 0x0C || cp in 0x0E..0x1F || cp in 0x7F..0x9F) {
                return true
            }
            i += Character.charCount(cp)
        }
        return false
    }

    fun sanitize(text: String, bracketed: Boolean): String {
        if (bracketed) {
            val noMarkers = text
                .replace(BRACKET_END, "")
                .replace(BRACKET_START, "")
            val sb = StringBuilder(noMarkers.length)
            var i = 0
            while (i < noMarkers.length) {
                val cp = noMarkers.codePointAt(i)
                if (cp != 0x1B && cp !in 0x80..0x9F) {
                    sb.appendCodePoint(cp)
                }
                i += Character.charCount(cp)
            }
            return sb.toString()
        }
        val normalized = text.replace("\r\n", "\n")
        val sb = StringBuilder(normalized.length)
        var i = 0
        while (i < normalized.length) {
            val cp = normalized.codePointAt(i)
            sb.appendCodePoint(if (cp == 0x0A) 0x0D else cp)
            i += Character.charCount(cp)
        }
        return sb.toString()
    }

    fun encode(text: String, bracketed: Boolean): String {
        if (text.isEmpty()) return ""
        val cleaned = sanitize(text, bracketed)
        return if (bracketed) "$BRACKET_START$cleaned$BRACKET_END" else cleaned
    }

    fun encodeBytes(text: String, bracketed: Boolean): ByteArray = encode(text, bracketed).toByteArray(Charsets.UTF_8)
}

enum class CopyMode {
    COPY,
    COPY_AS_ONE_LINE,
    CLEAN_UP_AND_COPY,
}

data class TerminalCopyOptions(
    val joinParagraphs: Boolean = true,
    val removeQuotePrefix: Boolean = false,
    val repairLinks: Boolean = false,
)

object CopyTextCleanup {
    const val PREVIEW_LIMIT: Int = 64 * 1024

    private val quotePrefix = Regex("""^[ \t]{0,3}>[ \t]?""")
    private val fence = Regex("""^ {0,3}(`{3,}|~{3,})""")
    private val structuredLine = Regex(
        """^(?: {4,}|\t|\s*(?:[-+*]\s|\d+[.)]\s|#{1,6}\s|>|[|┌┐└┘├┤│]))|^\s*(?:\d{4}-\d{2}-\d{2}[T ]|\d{2}:\d{2}:\d{2}|\[?(?:TRACE|DEBUG|INFO|WARN(?:ING)?|ERROR|FATAL)\b)|^\s*(?:[$%]\s|[\w.-]+@[\w.-]+[: ])|^\s*[{}\[\]]|[;{\\]\s*$|^\s*\w+\s*=|\||\S {2,}\S|\t|^\s*(?:sudo|ssh|scp|tmux|git|curl|wget|npm|npx|dart|flutter|docker|kubectl|export|import|from|def|class|return|const|let|var|function|if|for|while|SELECT|INSERT|UPDATE)\b""",
    )
    private val urlTail = Regex("""(?:https?://|www\.)[^\s<>"']+$""")
    private val urlContinuation = Regex("""^[A-Za-z0-9_~:/?#\[\]@!$&()*+,;=.%+-]+$""")
    private val boxDrawingLine = Regex("""^[ \t]*[┌┐└┘├┤┬┴┼─━│┃╔╗╚╝╠╣╦╩╬═]+[ \t]*$""")
    private val promptMarker = Regex("""^[ \t]*(?:[$%❯›])[ \t]+""")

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
                output.addAll(paragraph)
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
                output.add(row)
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
                output.add(row)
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
        val stripped = source.replace("\r\n", "\n").replace('\r', '\n')
            .split('\n')
            .filterNot { boxDrawingLine.matches(it) }
            .map { promptMarker.replace(it, "") }
            .joinToString("\n")
        return tidy(
            stripped,
            TerminalCopyOptions(joinParagraphs = true, removeQuotePrefix = true, repairLinks = true),
        )
    }

    fun format(source: String, mode: CopyMode, cols: Int = 80): String = when (mode) {
        CopyMode.COPY -> copy(source)
        CopyMode.COPY_AS_ONE_LINE -> copyAsOneLine(source)
        CopyMode.CLEAN_UP_AND_COPY -> cleanUpAndCopy(source, cols)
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

    internal fun String.trimTrailingSpaces(): String {
        var end = length
        while (end > 0 && (this[end - 1] == ' ' || this[end - 1] == '\t')) end--
        return substring(0, end)
    }

    internal fun String.trimLeadingSpaces(): String {
        var start = 0
        while (start < length && (this[start] == ' ' || this[start] == '\t')) start++
        return substring(start)
    }
}

data class CopiedRow(
    val text: String,
    val startColumn: Int = 0,
    val softWraps: Boolean = false,
)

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

data class CursorBlinkDecision(
    val cursorVisible: Boolean,
    val nextWakeDelayMs: Long?,
)

class CursorBlinkPolicy(
    val settleTimeoutMs: Long = DEFAULT_SETTLE_TIMEOUT_MS,
    val halfPeriodMs: Long = DEFAULT_HALF_PERIOD_MS,
) {
    init {
        require(settleTimeoutMs >= 0L) { "settleTimeoutMs must be non-negative" }
        require(halfPeriodMs > 0L) { "halfPeriodMs must be positive" }
    }

    private var initialized = false
    private var phaseStartMs = 0L
    private var lastActivityMs = 0L

    fun reset(nowMs: Long) {
        initialized = true
        phaseStartMs = nowMs
        lastActivityMs = nowMs
    }

    fun noteActivity(nowMs: Long) {
        if (!initialized || isSettled(nowMs)) {
            phaseStartMs = nowMs
        }
        initialized = true
        lastActivityMs = nowMs
    }

    fun isSettled(nowMs: Long): Boolean =
        initialized && (nowMs - lastActivityMs) >= settleTimeoutMs

    fun evaluate(
        nowMs: Long,
        blinkEnabled: Boolean,
        isPowerSaveMode: Boolean,
        isFocused: Boolean,
        isReduceMotion: Boolean = false,
    ): CursorBlinkDecision {
        if (!initialized) {
            initialized = true
            phaseStartMs = nowMs
            lastActivityMs = nowMs
        }
        if (!blinkEnabled || isPowerSaveMode || !isFocused || isReduceMotion) {
            return CursorBlinkDecision(cursorVisible = true, nextWakeDelayMs = null)
        }
        if (isSettled(nowMs)) {
            return CursorBlinkDecision(cursorVisible = true, nextWakeDelayMs = null)
        }
        val elapsed = (nowMs - phaseStartMs).coerceAtLeast(0L)
        val halfPeriods = elapsed / halfPeriodMs
        val visible = (halfPeriods % 2L) == 0L
        val nextFlipMs = phaseStartMs + (halfPeriods + 1L) * halfPeriodMs
        val settleAtMs = lastActivityMs + settleTimeoutMs
        return if (nextFlipMs < settleAtMs) {
            CursorBlinkDecision(cursorVisible = visible, nextWakeDelayMs = (nextFlipMs - nowMs).coerceAtLeast(1L))
        } else if (visible) {
            CursorBlinkDecision(cursorVisible = true, nextWakeDelayMs = null)
        } else {
            CursorBlinkDecision(cursorVisible = false, nextWakeDelayMs = (settleAtMs - nowMs).coerceAtLeast(1L))
        }
    }

    companion object {
        const val DEFAULT_SETTLE_TIMEOUT_MS: Long = 15_000L
        const val DEFAULT_HALF_PERIOD_MS: Long = 530L
    }
}

data class TerminalCellPos(val row: Int, val col: Int) : Comparable<TerminalCellPos> {
    override fun compareTo(other: TerminalCellPos): Int {
        val r = row.compareTo(other.row)
        return if (r != 0) r else col.compareTo(other.col)
    }
}

data class TerminalSelectionRange(
    val start: TerminalCellPos,
    val end: TerminalCellPos,
    val rectangle: Boolean = false,
) {
    fun normalized(): TerminalSelectionRange =
        if (rectangle) {
            TerminalSelectionRange(
                start = TerminalCellPos(minOf(start.row, end.row), minOf(start.col, end.col)),
                end = TerminalCellPos(maxOf(start.row, end.row), maxOf(start.col, end.col)),
                rectangle = true,
            )
        } else if (start <= end) {
            this
        } else {
            TerminalSelectionRange(start = end, end = start, rectangle = false)
        }

    fun contains(pos: TerminalCellPos): Boolean {
        val n = normalized()
        if (n.rectangle) {
            return pos.row in n.start.row..n.end.row && pos.col in n.start.col..n.end.col
        }
        return pos >= n.start && pos <= n.end
    }

    fun contains(row: Int, col: Int): Boolean = contains(TerminalCellPos(row, col))

    val isSingleCell: Boolean get() = start == end
    val rowSpan: Int
        get() {
            val n = normalized()
            return n.end.row - n.start.row + 1
        }

    companion object {
        const val DEFAULT_WORD_DELIMITERS: String = " \t\r\n`'\"()[]{}<>.,;:!?|&="

        fun expandWord(
            rowText: String,
            row: Int,
            col: Int,
            wordDelimiters: String = DEFAULT_WORD_DELIMITERS,
        ): TerminalSelectionRange? {
            if (col !in rowText.indices) return null
            if (rowText[col] in wordDelimiters) return null
            var left = col
            while (left > 0 && rowText[left - 1] !in wordDelimiters) left--
            var right = col
            while (right + 1 < rowText.length && rowText[right + 1] !in wordDelimiters) right++
            return TerminalSelectionRange(TerminalCellPos(row, left), TerminalCellPos(row, right))
        }

        fun expandLine(row: Int, cols: Int): TerminalSelectionRange {
            val lastCol = (cols - 1).coerceAtLeast(0)
            return TerminalSelectionRange(TerminalCellPos(row, 0), TerminalCellPos(row, lastCol))
        }
    }
}
