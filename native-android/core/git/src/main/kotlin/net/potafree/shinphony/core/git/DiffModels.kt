package net.potafree.shinphony.core.git

enum class GitDiffLineKind {
    CONTEXT,
    ADDED,
    REMOVED,
    METADATA,
}

data class GitDiffLine(
    val kind: GitDiffLineKind,
    val content: String,
    val oldLine: Int? = null,
    val newLine: Int? = null,
)

data class GitDiffHunk(
    val oldStart: Int,
    val oldCount: Int,
    val newStart: Int,
    val newCount: Int,
    val header: String,
    val lines: List<GitDiffLine>,
)

data class GitDiffFile(
    val oldPath: String,
    val newPath: String,
    val hunks: List<GitDiffHunk>,
    val isBinary: Boolean = false,
    val metadata: List<String> = emptyList(),
) {
    val displayPath: String get() = if (newPath == "/dev/null") oldPath else newPath
    val additions: Int get() = hunks.sumOf { h -> h.lines.count { it.kind == GitDiffLineKind.ADDED } }
    val deletions: Int get() = hunks.sumOf { h -> h.lines.count { it.kind == GitDiffLineKind.REMOVED } }
}

data class GitDiffDocument(
    val files: List<GitDiffFile>,
) {
    val isEmpty: Boolean get() = files.isEmpty()

    companion object {
        val EMPTY = GitDiffDocument(emptyList())
    }
}

/**
 * Pure JVM unified diff parser mirroring iOS `DiffParser`:
 * handles multi-file diffs, hunks, line numbers, quoted paths, binary files,
 * and `\ No newline at end of file` metadata.
 */
object GitDiffParser {
    private val HUNK_HEADER_REGEX = Regex("""^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@(.*)$""")

    fun parse(text: String): GitDiffDocument {
        val rawLines = text.split('\n').map { it.removeSuffix("\r") }.toMutableList()
        if (rawLines.isNotEmpty() && rawLines.last().isEmpty()) {
            rawLines.removeAt(rawLines.lastIndex)
        }

        val files = mutableListOf<GitDiffFile>()
        var oldPath = ""
        var newPath = ""
        var metadata = mutableListOf<String>()
        var hunks = mutableListOf<GitDiffHunk>()
        var currentHunk: MutableDiffHunk? = null
        var inFile = false
        var binary = false

        fun finishHunk() {
            currentHunk?.let { hunks += it.snapshot() }
            currentHunk = null
        }

        fun finishFile() {
            if (!inFile) return
            finishHunk()
            if (hunks.isNotEmpty() || binary) {
                files += GitDiffFile(
                    oldPath = trimDiffPath(oldPath),
                    newPath = trimDiffPath(newPath),
                    hunks = hunks.toList(),
                    isBinary = binary,
                    metadata = metadata.toList(),
                )
            }
            oldPath = ""
            newPath = ""
            metadata = mutableListOf()
            hunks = mutableListOf()
            inFile = false
            binary = false
        }

        for (line in rawLines) {
            if (line.startsWith("diff --git ")) {
                finishFile()
                inFile = true
                metadata += line
                parseDiffGitPaths(line)?.let { (oldP, newP) ->
                    oldPath = oldP
                    newPath = newP
                }
                continue
            }

            if (!inFile && line.isBlank()) continue
            if (!inFile) inFile = true

            if (line.startsWith("--- ")) {
                oldPath = line.substring(4).trim()
                metadata += line
                continue
            }
            if (line.startsWith("+++ ")) {
                newPath = line.substring(4).trim()
                metadata += line
                continue
            }
            if (line.startsWith("Binary files ") || line.startsWith("GIT binary patch")) {
                binary = true
                metadata += line
                continue
            }

            val hunkHeader = parseHunkHeader(line)
            if (hunkHeader != null) {
                finishHunk()
                currentHunk = MutableDiffHunk(
                    oldStart = hunkHeader.oldStart,
                    oldCount = hunkHeader.oldCount,
                    newStart = hunkHeader.newStart,
                    newCount = hunkHeader.newCount,
                    header = line,
                )
                continue
            }

            val hunk = currentHunk
            if (hunk == null) {
                metadata += line
                continue
            }

            when {
                line.startsWith("+") -> hunk.add(GitDiffLineKind.ADDED, line.substring(1))
                line.startsWith("-") -> hunk.add(GitDiffLineKind.REMOVED, line.substring(1))
                line.startsWith(" ") -> hunk.add(GitDiffLineKind.CONTEXT, line.substring(1))
                line.startsWith("\\") -> hunk.addMetadata(line)
                else -> hunk.add(GitDiffLineKind.CONTEXT, line)
            }
        }

        finishFile()
        return GitDiffDocument(files)
    }

    private data class HunkHeader(
        val oldStart: Int,
        val oldCount: Int,
        val newStart: Int,
        val newCount: Int,
    )

    private fun parseHunkHeader(line: String): HunkHeader? {
        val match = HUNK_HEADER_REGEX.matchEntire(line) ?: return null
        val oldStart = match.groupValues[1].toIntOrNull() ?: return null
        val oldCount = match.groupValues[2].toIntOrNull() ?: 1
        val newStart = match.groupValues[3].toIntOrNull() ?: return null
        val newCount = match.groupValues[4].toIntOrNull() ?: 1
        return HunkHeader(oldStart, oldCount, newStart, newCount)
    }

    private fun trimDiffPath(path: String): String {
        val trimmed = path.trim()
        if (trimmed == "/dev/null") return trimmed
        val unquoted = unquoteDiffPath(trimmed)
        return if (unquoted.startsWith("a/") || unquoted.startsWith("b/")) {
            unquoted.substring(2)
        } else {
            unquoted
        }
    }

    private fun unquoteDiffPath(path: String): String {
        if (path.length < 2 || !path.startsWith("\"") || !path.endsWith("\"")) return path
        val out = StringBuilder(path.length - 2)
        var i = 1
        while (i < path.length - 1) {
            val ch = path[i]
            if (ch == '\\' && i + 1 < path.length - 1) {
                out.append(path[i + 1])
                i += 2
                continue
            }
            out.append(ch)
            i += 1
        }
        return out.toString()
    }

    private fun parseDiffGitPaths(line: String): Pair<String, String>? {
        val prefix = "diff --git "
        if (!line.startsWith(prefix)) return null
        val body = line.substring(prefix.length)
        val tokens = parseDiffPathTokens(body)
        if (tokens.size == 2) return tokens[0] to tokens[1]
        splitDiffGitBody(body)?.let { return it }
        if (tokens.size < 2) return null
        return tokens[0] to tokens[1]
    }

    private fun splitDiffGitBody(body: String): Pair<String, String>? {
        var quote: Char? = null
        var i = 0
        while (i < body.length) {
            val ch = body[i]
            if (quote != null) {
                if (ch == '\\' && i + 1 < body.length) {
                    i += 2
                    continue
                }
                if (ch == quote) quote = null
                i += 1
                continue
            }
            if (ch == '"' || ch == '\'') {
                quote = ch
                i += 1
                continue
            }
            if (ch.isWhitespace()) {
                val rest = body.substring(i).trim()
                if (rest.startsWith("b/")) {
                    val oldPath = body.substring(0, i).trim()
                    if (oldPath.isNotEmpty()) return oldPath to rest
                }
            }
            i += 1
        }
        return null
    }

    private fun parseDiffPathTokens(text: String): List<String> {
        val tokens = mutableListOf<String>()
        val buffer = StringBuilder()
        var tokenStarted = false
        var quote: Char? = null

        fun flush() {
            if (!tokenStarted && buffer.isEmpty()) return
            tokens += buffer.toString()
            buffer.clear()
            tokenStarted = false
        }

        var i = 0
        while (i < text.length) {
            val ch = text[i]
            if (quote != null) {
                if (ch == quote) {
                    quote = null
                    i += 1
                    continue
                }
                if (ch == '\\' && i + 1 < text.length) {
                    buffer.append(text[i + 1])
                    tokenStarted = true
                    i += 2
                    continue
                }
                buffer.append(ch)
                tokenStarted = true
                i += 1
                continue
            }
            if (ch.isWhitespace()) {
                flush()
                i += 1
                continue
            }
            if (ch == '"' || ch == '\'') {
                quote = ch
                tokenStarted = true
                i += 1
                continue
            }
            if (ch == '\\' && i + 1 < text.length) {
                buffer.append(text[i + 1])
                tokenStarted = true
                i += 2
                continue
            }
            buffer.append(ch)
            tokenStarted = true
            i += 1
        }
        flush()
        return tokens
    }

    private class MutableDiffHunk(
        private val oldStart: Int,
        private val oldCount: Int,
        private val newStart: Int,
        private val newCount: Int,
        private val header: String,
    ) {
        private val lines = mutableListOf<GitDiffLine>()
        private var oldLine = oldStart
        private var newLine = newStart

        fun add(kind: GitDiffLineKind, content: String) {
            when (kind) {
                GitDiffLineKind.ADDED -> {
                    lines += GitDiffLine(GitDiffLineKind.ADDED, content, newLine = newLine)
                    newLine += 1
                }
                GitDiffLineKind.REMOVED -> {
                    lines += GitDiffLine(GitDiffLineKind.REMOVED, content, oldLine = oldLine)
                    oldLine += 1
                }
                GitDiffLineKind.CONTEXT -> {
                    lines += GitDiffLine(GitDiffLineKind.CONTEXT, content, oldLine = oldLine, newLine = newLine)
                    oldLine += 1
                    newLine += 1
                }
                GitDiffLineKind.METADATA -> addMetadata(content)
            }
        }

        fun addMetadata(content: String) {
            lines += GitDiffLine(GitDiffLineKind.METADATA, content)
        }

        fun snapshot(): GitDiffHunk = GitDiffHunk(
            oldStart = oldStart,
            oldCount = oldCount,
            newStart = newStart,
            newCount = newCount,
            header = header,
            lines = lines.toList(),
        )
    }
}
