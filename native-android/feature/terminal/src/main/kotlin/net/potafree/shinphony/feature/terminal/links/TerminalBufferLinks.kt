package net.potafree.shinphony.feature.terminal.links

import java.net.URI
import net.potafree.shinphony.core.models.terminal.TerminalCellPos
import net.potafree.shinphony.feature.terminal.bridge.TerminalHostBridge

enum class TerminalLinkKind {
    URL,
    FILE_PATH,
}

enum class TerminalLinkConfidence {
    HIGH,
    LOW,
}

data class TerminalLineRange(
    val startLine: Int,
    val endLine: Int? = null,
    val column: Int? = null,
)

data class TerminalLink(
    val text: String,
    val kind: TerminalLinkKind,
    val url: String? = null,
    val filePath: String? = null,
    val lineRange: TerminalLineRange? = null,
    val isDirectoryHint: Boolean = false,
    val confidence: TerminalLinkConfidence = TerminalLinkConfidence.HIGH,
    val startCol: Int,
    val endCol: Int,
    val bufferStart: TerminalCellPos? = null,
    val bufferEnd: TerminalCellPos? = null,
) {
    val isFileLink: Boolean
        get() = kind == TerminalLinkKind.FILE_PATH || filePath != null

    val opensOnSingleTap: Boolean
        get() = confidence == TerminalLinkConfidence.HIGH

    val copyText: String
        get() = when (kind) {
            TerminalLinkKind.URL -> url ?: text
            TerminalLinkKind.FILE_PATH -> filePath ?: text
        }
}

/**
 * Pure on-demand scanner for clickable HTTP/HTTPS URLs and local/remote file paths.
 * Invoked only on an explicit single tap — never from a render or background loop.
 */
object TerminalBufferLinks {

    private val urlRegex = Regex("""https?://[^\s<>"']+""", RegexOption.IGNORE_CASE)
    private val urlPrefixRegex = Regex("""^https?://[^\s<>"']+""", RegexOption.IGNORE_CASE)

    fun linkAt(position: TerminalCellPos, bridge: TerminalHostBridge): TerminalLink? {
        val rowCount = bridge.visibleRowCount()
        val cols = bridge.currentModes().cols
        if (rowCount <= 0 || cols <= 0) return null
        if (position.row !in 0 until rowCount || position.col !in 0 until cols) return null

        val logical = buildLogicalLine(bridge, position.row, position, rowCount, cols)
        val tappedIndex = logical.tappedIndex ?: return null
        val found = linkAt(logical.text, tappedIndex) ?: return null
        return found.copy(
            bufferStart = logical.boundaries.getOrNull(found.startCol),
            bufferEnd = logical.boundaries.getOrNull(found.endCol),
        )
    }

    fun linkAt(line: String, column: Int): TerminalLink? {
        if (column !in line.indices) return null
        return linksInLine(line).firstOrNull { column in it.startCol until it.endCol }
    }

    fun linksInLine(line: String): List<TerminalLink> {
        if (line.isEmpty()) return emptyList()
        val urls = scanUrls(line)
        val files = TerminalFileGrammar.links(line, excluding = urls)
        return (urls + files).sortedBy { it.startCol }
    }

    internal fun trimmedUrl(raw: String): String {
        var result = raw
        while (result.isNotEmpty()) {
            var stripped = result
            while (stripped.isNotEmpty() && stripped.last() in ".,;:!?") {
                stripped = stripped.dropLast(1)
            }
            if (stripped != result) {
                result = stripped
                continue
            }
            val last = result.last()
            val opening = when (last) {
                ')' -> '('
                ']' -> '['
                '}' -> '{'
                else -> null
            } ?: break
            val closingCount = result.count { it == last }
            val openingCount = result.count { it == opening }
            if (closingCount <= openingCount) break
            result = result.dropLast(1)
        }
        return result
    }

    private fun scanUrls(line: String): List<TerminalLink> {
        val result = mutableListOf<TerminalLink>()
        for (match in urlRegex.findAll(line)) {
            val start = match.range.first
            val trimmed = trimmedUrl(match.value)
            if (trimmed.isEmpty()) continue
            if (!isValidHttpUrl(trimmed)) continue
            result.add(
                TerminalLink(
                    text = trimmed,
                    kind = TerminalLinkKind.URL,
                    url = trimmed,
                    startCol = start,
                    endCol = start + trimmed.length,
                ),
            )
        }
        return result
    }

    private fun isValidHttpUrl(candidate: String): Boolean {
        val schemeIdx = candidate.indexOf("://")
        if (schemeIdx <= 0) return false
        val scheme = candidate.substring(0, schemeIdx).lowercase()
        if (scheme != "http" && scheme != "https") return false
        val afterScheme = candidate.substring(schemeIdx + 3)
        if (afterScheme.isEmpty() || afterScheme.startsWith('/')) return false
        return try {
            val uri = URI(candidate)
            val host = uri.host ?: uri.rawAuthority?.substringBefore(':')?.takeIf { it.isNotEmpty() }
            !host.isNullOrBlank()
        } catch (_: Exception) {
            val authority = afterScheme.substringBefore('/').substringBefore('?').substringBefore('#')
            authority.isNotEmpty() && !authority.startsWith(':')
        }
    }

    private data class LogicalLine(
        val text: String,
        val boundaries: List<TerminalCellPos>,
        val tappedIndex: Int?,
    )

    private fun buildLogicalLine(
        bridge: TerminalHostBridge,
        row: Int,
        tapped: TerminalCellPos,
        rowCount: Int,
        cols: Int,
    ): LogicalLine {
        val rowCache = mutableMapOf<Int, String>()
        fun rowText(r: Int): String = rowCache.getOrPut(r) { bridge.visibleRowText(r).orEmpty() }

        var firstRow = row
        while (firstRow > 0 && joinsWrappedRows(bridge, firstRow, cols, ::rowText)) {
            firstRow--
        }
        var lastRow = row
        while (lastRow + 1 < rowCount && joinsWrappedRows(bridge, lastRow + 1, cols, ::rowText)) {
            lastRow++
        }

        val sb = StringBuilder()
        val boundaries = mutableListOf<TerminalCellPos>()
        var tappedIndex: Int? = null

        for (currentRow in firstRow..lastRow) {
            val raw = rowText(currentRow)
            val effective = if (currentRow < lastRow) {
                raw
            } else {
                raw.trimEnd(' ')
            }
            var visualCol = 0
            var i = 0
            while (i < effective.length && visualCol < cols) {
                val cp = effective.codePointAt(i)
                val charCount = Character.charCount(cp)
                val width = cellWidth(cp)
                val idx = sb.length
                if (tapped.row == currentRow && tapped.col in visualCol until (visualCol + width)) {
                    tappedIndex = idx
                }
                val startPos = TerminalCellPos(row = currentRow, col = visualCol)
                val nextCol = (visualCol + width).coerceAtMost(cols)
                val endPos = if (nextCol >= cols && currentRow < lastRow) {
                    TerminalCellPos(row = currentRow + 1, col = 0)
                } else {
                    TerminalCellPos(row = currentRow, col = nextCol)
                }
                for (u in 0 until charCount) {
                    val unitIdx = sb.length
                    if (boundaries.size == unitIdx) {
                        boundaries.add(startPos)
                    } else {
                        boundaries[unitIdx] = startPos
                    }
                    sb.append(effective[i + u])
                    boundaries.add(endPos)
                }
                visualCol += width
                i += charCount
            }
        }
        return LogicalLine(
            text = sb.toString(),
            boundaries = boundaries,
            tappedIndex = tappedIndex,
        )
    }

    private fun cellWidth(cp: Int): Int {
        val wide = cp in 0x1100..0x115F ||
            cp in 0x2E80..0xA4CF ||
            cp in 0xAC00..0xD7A3 ||
            cp in 0xF900..0xFAFF ||
            cp in 0xFE30..0xFE4F ||
            cp in 0xFF00..0xFF60 ||
            cp in 0xFFE0..0xFFE6 ||
            cp in 0x1F300..0x1FAFF ||
            cp in 0x20000..0x3FFFD
        return if (wide) 2 else 1
    }

    private fun joinsWrappedRows(
        bridge: TerminalHostBridge,
        nextRow: Int,
        cols: Int,
        rowText: (Int) -> String,
    ): Boolean {
        if (nextRow <= 0 || cols <= 0) return false
        if (bridge.rowIsWrapContinuation(nextRow) || bridge.rowWraps(nextRow - 1)) return true

        val prev = rowText(nextRow - 1).trimEnd(' ')
        val next = rowText(nextRow)
        if (prev.length < cols || next.isEmpty()) return false
        val prevLast = prev[cols - 1]
        val nextFirst = next[0]
        if (!isUrlAscii(prevLast) || !isUrlAscii(nextFirst)) return false
        if (prevLast in ")]}") return false
        if (urlPrefixRegex.containsMatchIn(next)) return false

        // Walk back to check whether prev's trailing token is an HTTP/HTTPS URL.
        var tokenStart = cols - 1
        while (tokenStart > 0 && isUrlAscii(prev[tokenStart - 1])) {
            tokenStart--
        }
        val tailToken = prev.substring(tokenStart, cols)
        return urlPrefixRegex.containsMatchIn(tailToken)
    }

    private fun isUrlAscii(ch: Char): Boolean =
        ch in '0'..'9' || ch in 'A'..'Z' || ch in 'a'..'z' || ch in ":/?#[]@!$&()*+,;=._~%+-"
}

internal object TerminalFileGrammar {

    private data class Classified(
        val path: String,
        val lineRange: TerminalLineRange?,
        val confidence: TerminalLinkConfidence,
        val isDirectoryHint: Boolean,
    )

    private val extensions: Set<String> = setOf(
        "swift", "m", "mm", "c", "cc", "cpp", "h", "hpp", "rs", "go", "py", "js", "jsx", "ts", "tsx", "mjs", "cjs",
        "dart", "kt", "kts", "java", "rb", "php", "sh", "bash", "zsh", "fish", "ps1", "md", "mdx", "txt", "rst",
        "adoc", "json", "jsonl", "jsonc", "yaml", "yml", "toml", "xml", "plist", "strings", "xcstrings", "csv",
        "tsv", "sql", "graphql", "proto", "html", "css", "scss", "vue", "svelte", "png", "jpg", "jpeg", "webp",
        "gif", "heic", "svg", "pdf", "lock", "env", "gitignore", "dockerignore", "editorconfig", "log",
    )

    private val wellKnownNames: Set<String> = setOf(
        "Makefile", "Dockerfile", "Podfile", "Gemfile", "Rakefile", "Justfile", "Cargo.toml", "Cargo.lock",
        "Package.swift", "CMakeLists.txt", "BUILD", "WORKSPACE", "AGENTS.md", "CLAUDE.md", "DESIGN.md", "README",
        "LICENSE",
    )

    private val jsPackageStems: Set<String> = setOf(
        "next", "node", "vue", "nuxt", "d3", "three", "express", "chart", "react", "angular", "ember", "backbone",
        "p5", "pixi", "anime", "moment", "day", "alpine", "solid", "svelte", "deno", "bun", "preact", "knockout",
        "socket", "video", "hls", "pdf", "mathjax", "highlight", "marked", "leaflet", "tone", "matter", "paper",
    )

    private val gitRefRoots: Set<String> = setOf("origin", "upstream", "refs", "heads", "remotes", "tags")

    private val separators: Set<Char> = setOf('(', '[', '{', '<', '>', '"', '\'', '`')
    private val trailingPunctuation: Set<Char> = setOf(
        '.', ',', ';', ':', '!', '?', '$', '。', '，', '、', '；', '：', '！', '？', '）', '】', '》', '」', '』',
    )
    private val quotePairs: Map<Char, Char> = mapOf('`' to '`', '\'' to '\'', '"' to '"', '(' to ')')

    fun links(line: String, excluding: List<TerminalLink>): List<TerminalLink> {
        val occupied = excluding.map { it.startCol to it.endCol }.toMutableList()
        fun isFree(start: Int, end: Int): Boolean = occupied.none { start < it.second && end > it.first }

        val result = mutableListOf<TerminalLink>()
        for (md in markdownLinks(line)) {
            if (isFree(md.startCol, md.endCol)) {
                occupied.add(md.startCol to md.endCol)
                result.add(md)
            }
        }

        val diffHeader = isDiffHeader(line)
        for ((rawStart, rawEnd) in tokenSpans(line)) {
            if (!isFree(rawStart, rawEnd)) continue
            val trimmed = trimToken(line, rawStart, rawEnd) ?: continue
            val (start, end) = trimmed
            val token = line.substring(start, end)
            val quoted = start > 0 && end < line.length && quotePairs[line[start - 1]] == line[end]

            if (diffHeader && token.length > 2 && (token[0] == 'a' || token[0] == 'b') && token[1] == '/') {
                val file = classify(token.substring(2), quoted = false, trusted = true)
                if (file != null) {
                    result.add(buildLink(line, start + 2, end, file))
                    continue
                }
            }
            val direct = classify(token, quoted = quoted, trusted = false)
            if (direct != null) {
                result.add(buildLink(line, start, end, direct))
            } else {
                val embeddedOffset = embeddedPathStart(token)
                if (embeddedOffset != null) {
                    val embedded = classify(token.substring(embeddedOffset), quoted = false, trusted = false)
                    if (embedded != null && embedded.confidence == TerminalLinkConfidence.HIGH) {
                        result.add(buildLink(line, start + embeddedOffset, end, embedded))
                    }
                }
            }
        }
        return result
    }

    private fun buildLink(line: String, start: Int, end: Int, file: Classified): TerminalLink =
        TerminalLink(
            text = line.substring(start, end),
            kind = TerminalLinkKind.FILE_PATH,
            filePath = file.path,
            lineRange = file.lineRange,
            isDirectoryHint = file.isDirectoryHint,
            confidence = file.confidence,
            startCol = start,
            endCol = end,
        )

    private fun isDiffHeader(line: String): Boolean =
        line.startsWith("diff --git ") ||
            line.startsWith("--- a/") ||
            line.startsWith("+++ b/") ||
            line.startsWith("--- b/") ||
            line.startsWith("+++ a/")

    private fun tokenSpans(line: String): List<Pair<Int, Int>> {
        val spans = mutableListOf<Pair<Int, Int>>()
        var index = 0
        while (index < line.length) {
            while (index < line.length && (line[index].isWhitespace() || line[index] in separators)) index++
            val start = index
            while (index < line.length && !line[index].isWhitespace() && line[index] !in separators) index++
            if (index > start) spans.add(start to index)
        }
        return spans
    }

    private fun trimToken(line: String, start: Int, rawEnd: Int): Pair<Int, Int>? {
        var end = rawEnd
        while (end > start) {
            val last = line[end - 1]
            if (last in trailingPunctuation) {
                end--
                continue
            }
            val opening = when (last) {
                ')' -> '('
                ']' -> '['
                '}' -> '{'
                else -> null
            }
            if (opening != null) {
                val segment = line.substring(start, end)
                if (segment.count { it == last } > segment.count { it == opening }) {
                    end--
                    continue
                }
            }
            break
        }
        return if (end > start) start to end else null
    }

    private fun embeddedPathStart(token: String): Int? {
        for (index in 1 until token.length) {
            if (token[index - 1] == '=' || token[index - 1] == ':') {
                if (token[index] == '/' || (token[index] == '~' && index + 1 < token.length && token[index + 1] == '/')) {
                    return index
                }
            }
        }
        return null
    }

    private fun markdownLinks(line: String): List<TerminalLink> {
        val result = mutableListOf<TerminalLink>()
        var index = 0
        while (index < line.length) {
            if (line[index] != '[') {
                index++
                continue
            }
            var close = index + 1
            while (close < line.length && line[close] != ']' && line[close] != '[') close++
            if (close + 1 >= line.length || line[close] != ']' || line[close + 1] != '(') {
                index++
                continue
            }
            var paren = close + 2
            var depth = 0
            while (paren < line.length) {
                when (line[paren]) {
                    '(' -> depth++
                    ')' -> {
                        if (depth == 0) break
                        depth--
                    }
                }
                paren++
            }
            if (paren >= line.length) {
                index = close + 1
                continue
            }
            var dest = line.substring(close + 2, paren).trim()
            dest = if (dest.startsWith('<') && dest.indexOf('>') > 0) {
                dest.substring(1, dest.indexOf('>'))
            } else {
                dest.takeWhile { !it.isWhitespace() }
            }
            val start = if (index > 0 && line[index - 1] == '!') index - 1 else index
            if (!dest.contains("://") && !dest.lowercase().startsWith("mailto:") && !dest.startsWith('#')) {
                val file = classify(dest, quoted = false, trusted = true)
                if (file != null) {
                    result.add(buildLink(line, start, paren + 1, file))
                }
            }
            index = paren + 1
        }
        return result
    }

    private fun parseFragmentRange(fragment: String): TerminalLineRange? {
        if (!fragment.startsWith('L')) return null
        var idx = 1
        val start = parseNumber(fragment, idx) ?: return null
        idx = start.second
        if (start.first <= 0) return null
        var endLine: Int? = null
        if (idx < fragment.length && fragment[idx] == '-') {
            idx++
            if (idx < fragment.length && fragment[idx] == 'L') idx++
            val endParsed = parseNumber(fragment, idx) ?: return null
            endLine = endParsed.first
            idx = endParsed.second
        }
        if (idx != fragment.length) return null
        return TerminalLineRange(startLine = start.first, endLine = endLine, column = null)
    }

    private fun parseNumber(text: String, startIndex: Int): Pair<Int, Int>? {
        var idx = startIndex
        while (idx < text.length && text[idx] in '0'..'9') idx++
        val len = idx - startIndex
        if (len <= 0 || len > 9) return null
        val value = text.substring(startIndex, idx).toIntOrNull() ?: return null
        return value to idx
    }

    private fun splitAnchor(token: String): Pair<String, TerminalLineRange?> {
        val hash = token.lastIndexOf('#')
        if (hash > 0) {
            val range = parseFragmentRange(token.substring(hash + 1))
            if (range != null) {
                return token.substring(0, hash) to range
            }
        }
        val numbers = mutableListOf<Int>()
        var end = token.length
        while (numbers.size < 2) {
            val colon = token.lastIndexOf(':', end - 1)
            if (colon <= 0) break
            val digits = token.substring(colon + 1, end)
            if (digits.isEmpty() || digits.length > 9 || !digits.all { it in '0'..'9' }) break
            val value = digits.toIntOrNull() ?: break
            if (value <= 0) break
            numbers.add(0, value)
            end = colon
        }
        val firstLine = numbers.firstOrNull() ?: return token to null
        val col = numbers.getOrNull(1)
        return token.substring(0, end) to TerminalLineRange(startLine = firstLine, endLine = null, column = col)
    }

    private fun hasDrivePrefix(text: String): Boolean =
        text.length >= 3 && text[0].isLetter() && text[0].code < 128 && text[1] == ':' && (text[2] == '\\' || text[2] == '/')

    private fun classify(token: String, quoted: Boolean, trusted: Boolean): Classified? {
        if (token.isEmpty() || token.length > 4096) return null
        val lower = token.lowercase()
        if (token.contains("://") || lower.startsWith("mailto:") || lower.startsWith("www.")) return null

        val (pathText, range) = splitAnchor(token)
        if (pathText.isEmpty()) return null
        val atIdx = pathText.indexOf('@')
        val colonIdx = pathText.indexOf(':')
        if (atIdx >= 0 && colonIdx > atIdx) return null

        explicitPath(pathText, range)?.let { return it }
        if (pathText.startsWith('/') || pathText.contains('\\')) return null

        val isDirectory = pathText.endsWith('/')
        val core = pathText.trimEnd('/')
        if (core.isEmpty()) return null
        val segments = core.split('/')
        if (segments.any { it.isEmpty() || !isPathSegment(it) }) return null

        if (trusted) {
            return Classified(core, range, TerminalLinkConfidence.HIGH, isDirectory)
        }
        val last = segments.last()
        if (segments.size == 1) {
            if (isDirectory) {
                return if (quoted) Classified(core, null, TerminalLinkConfidence.LOW, true) else null
            }
            if (range != null) {
                if (!isKnownFile(last)) return null
                return Classified(core, range, TerminalLinkConfidence.HIGH, false)
            }
            if (!quoted || !(hasExtension(last) || last in wellKnownNames)) return null
            return Classified(core, null, TerminalLinkConfidence.LOW, false)
        }
        val first = segments.first()
        if (first.contains('.') && !first.startsWith('.')) return null
        if (first.lowercase() in gitRefRoots) return null
        if (segments.size >= 3 && (first == "s" || first == "y")) return null
        if (segments.all { seg -> seg.all { it in '0'..'9' || it == '.' } }) return null
        if (segments.all { it.length <= 2 }) return null
        if (isDirectory) return Classified(core, null, TerminalLinkConfidence.LOW, true)
        if (range != null) return Classified(core, range, TerminalLinkConfidence.HIGH, false)
        if (isKnownFile(last)) {
            val isJsPkg = segments.size == 2 && isJsPackage(last)
            return Classified(
                path = core,
                lineRange = null,
                confidence = if (isJsPkg) TerminalLinkConfidence.LOW else TerminalLinkConfidence.HIGH,
                isDirectoryHint = false,
            )
        }
        return Classified(core, null, TerminalLinkConfidence.LOW, false)
    }

    private fun explicitPath(text: String, range: TerminalLineRange?): Classified? {
        if (text.startsWith("//") || text.startsWith("\\\\")) return null
        val prefixLength = when {
            text.startsWith("/") -> 1
            text.startsWith("~/") || text.startsWith("./") || text.startsWith(".\\") -> 2
            text.startsWith("../") || text.startsWith("..\\") || hasDrivePrefix(text) -> 3
            else -> return null
        }
        val body = text.substring(prefixLength)
        if (body.none { it != '/' && it != '\\' }) return null
        if (!body.all { isPathCharacter(it) || it == '/' || it == '\\' }) return null
        val isDirectory = text.endsWith('/') || text.endsWith('\\')
        var trimmed = text
        while (trimmed.length > prefixLength && (trimmed.last() == '/' || trimmed.last() == '\\')) {
            trimmed = trimmed.dropLast(1)
        }
        if (text.startsWith("/")) {
            val parts = trimmed.split('/').filter { it.isNotEmpty() }
            if (parts.size < 2 && range == null && !isKnownFile(parts.lastOrNull().orEmpty())) {
                return null
            }
        }
        return Classified(trimmed, range, TerminalLinkConfidence.HIGH, isDirectory)
    }

    private fun isPathCharacter(ch: Char): Boolean =
        ch.isLetterOrDigit() || ch in "._-+@~,=%"

    private fun isPathSegment(segment: String): Boolean =
        segment.all(::isPathCharacter)

    private fun fileExtension(name: String): String? {
        val dot = name.lastIndexOf('.')
        if (dot < 0 || (dot == 0 && name.length <= 1)) return null
        val ext = name.substring(dot + 1)
        if (ext.isEmpty() || ext.length > 12 || !ext[0].isLetter()) return null
        if (!ext.all { it.code < 128 && (it.isLetter() || it.isDigit()) }) return null
        return ext
    }

    private fun hasExtension(name: String): Boolean {
        val dot = name.lastIndexOf('.')
        if (dot <= 0) return false
        return fileExtension(name) != null
    }

    private fun isKnownFile(name: String): Boolean {
        if (name in wellKnownNames) return true
        val ext = fileExtension(name)?.lowercase() ?: return false
        return ext in extensions
    }

    private fun isJsPackage(name: String): Boolean {
        val lower = name.lowercase()
        if (!lower.endsWith(".js")) return false
        return lower.removeSuffix(".js") in jsPackageStems
    }
}
