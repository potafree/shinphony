package net.potafree.shinphony.core.git

enum class GitFileStatus {
    MODIFIED,
    ADDED,
    DELETED,
    RENAMED,
    COPIED,
    UNMERGED,
    UNTRACKED,
    IGNORED,
    UNKNOWN,
}

data class GitFileChange(
    val path: String,
    val index: String,
    val worktree: String,
    val originalPath: String? = null,
    val diff: String = "",
) {
    val displayStatus: String
        get() = "$index$worktree".trim().ifEmpty { "M" }

    val isStaged: Boolean
        get() {
            val normalized = index.trim()
            return normalized.isNotEmpty() && normalized != "?" && normalized != "!"
        }

    val isUnstaged: Boolean
        get() {
            val normalized = worktree.trim()
            return normalized.isNotEmpty() && normalized != "?" && normalized != "!"
        }

    val isUntracked: Boolean
        get() = index == "?" && worktree == "?"

    val status: GitFileStatus
        get() {
            val code = "$index$worktree".trim()
            return when {
                code.isEmpty() -> GitFileStatus.UNKNOWN
                code == "??" -> GitFileStatus.UNTRACKED
                code == "!!" -> GitFileStatus.IGNORED
                'U' in code -> GitFileStatus.UNMERGED
                'R' in code -> GitFileStatus.RENAMED
                'C' in code -> GitFileStatus.COPIED
                'A' in code -> GitFileStatus.ADDED
                'D' in code -> GitFileStatus.DELETED
                'M' in code -> GitFileStatus.MODIFIED
                else -> GitFileStatus.UNKNOWN
            }
        }

    val additions: Int get() = countDiffLines("+", "+++")
    val deletions: Int get() = countDiffLines("-", "---")

    val statusLine: String
        get() {
            val left = index.padEnd(1, ' ').take(1)
            val right = worktree.padEnd(1, ' ').take(1)
            val displayPath = if (originalPath == null) path else "$originalPath -> $path"
            return "$left$right $displayPath"
        }

    private fun countDiffLines(marker: String, metadataPrefix: String): Int {
        if (diff.isEmpty()) return 0
        return diff.split('\n')
            .map { it.removeSuffix("\r") }
            .count { it.startsWith(marker) && !it.startsWith(metadataPrefix) }
    }
}

data class GitStatusSummary(
    val branch: String,
    val upstream: String? = null,
    val ahead: Int = 0,
    val behind: Int = 0,
    val isDetached: Boolean = false,
    val files: List<GitFileChange> = emptyList(),
) {
    val stagedFiles: List<GitFileChange> get() = files.filter { it.isStaged }
    val unstagedFiles: List<GitFileChange> get() = files.filter { it.isUnstaged }
    val untrackedFiles: List<GitFileChange> get() = files.filter { it.isUntracked }
    val isClean: Boolean get() = files.none { it.status != GitFileStatus.IGNORED }
}

data class GitBranch(
    val name: String,
    val isCurrent: Boolean,
    val upstream: String? = null,
    val ahead: Int = 0,
    val behind: Int = 0,
    val isRemote: Boolean = false,
)

data class GitCommit(
    val hash: String,
    val author: String,
    val date: String,
    val subject: String,
    val decorations: String = "",
    val graph: String = "",
) {
    val shortHash: String get() = if (hash.length <= 8) hash else hash.substring(0, 8)
    val refs: List<String>
        get() = decorations.split(',').map { it.trim() }.filter { it.isNotEmpty() }
    val graphDisplay: String get() = graph.trim().ifEmpty { "*" }
}

object GitStatusParser {
    private val AHEAD_REGEX = Regex("""ahead\s+(\d+)""")
    private val BEHIND_REGEX = Regex("""behind\s+(\d+)""")

    fun parsePorcelainZ(raw: String): List<GitFileChange> {
        val entries = raw.split('\u0000').filter { it.isNotEmpty() }
        return parseFileEntries(entries, startIndex = 0)
    }

    fun parsePorcelainV1BranchZ(raw: String): GitStatusSummary {
        val entries = raw.split('\u0000').filter { it.isNotEmpty() }
        if (entries.isEmpty()) {
            return GitStatusSummary(branch = "")
        }
        var startIndex = 0
        var branch = ""
        var upstream: String? = null
        var ahead = 0
        var behind = 0
        var isDetached = false

        val first = entries[0]
        if (first.startsWith("## ")) {
            startIndex = 1
            val header = first.removePrefix("## ").trim()
            val parsedHeader = parseBranchHeader(header)
            branch = parsedHeader.branch
            upstream = parsedHeader.upstream
            ahead = parsedHeader.ahead
            behind = parsedHeader.behind
            isDetached = parsedHeader.isDetached
        }

        val files = parseFileEntries(entries, startIndex)
        return GitStatusSummary(
            branch = branch,
            upstream = upstream,
            ahead = ahead,
            behind = behind,
            isDetached = isDetached,
            files = files,
        )
    }

    fun parseBranches(raw: String): List<GitBranch> {
        val result = mutableListOf<GitBranch>()
        for (rawLine in raw.split('\n')) {
            val line = rawLine.removeSuffix("\r")
            if (line.isBlank()) continue
            val parts = line.split('\u001f')
            if (parts.size < 2) continue
            val isCurrent = parts[0].trim() == "*"
            val name = parts[1].trim()
            if (name.isEmpty()) continue
            val upstream = parts.getOrNull(2)?.trim()?.takeIf { it.isNotEmpty() }
            val track = parts.getOrNull(3)?.trim().orEmpty()
            val fullRef = parts.getOrNull(4)?.trim().orEmpty()
            val ahead = AHEAD_REGEX.find(track)?.groupValues?.get(1)?.toIntOrNull() ?: 0
            val behind = BEHIND_REGEX.find(track)?.groupValues?.get(1)?.toIntOrNull() ?: 0
            val isRemote = fullRef.startsWith("refs/remotes/")
            result += GitBranch(
                name = name,
                isCurrent = isCurrent,
                upstream = upstream,
                ahead = ahead,
                behind = behind,
                isRemote = isRemote,
            )
        }
        return result
    }

    private fun parseFileEntries(entries: List<String>, startIndex: Int): List<GitFileChange> {
        val files = mutableListOf<GitFileChange>()
        var i = startIndex
        while (i < entries.size) {
            val entry = entries[i]
            i += 1
            if (entry.length < 4 || entry.startsWith("## ")) continue
            val indexStatus = entry[0].toString()
            val worktreeStatus = entry[1].toString()
            val path = entry.substring(3)
            var originalPath: String? = null
            if ((indexStatus == "R" || indexStatus == "C") && i < entries.size) {
                originalPath = entries[i]
                i += 1
            }
            files += GitFileChange(
                path = path,
                index = indexStatus,
                worktree = worktreeStatus,
                originalPath = originalPath,
            )
        }
        return files
    }

    private data class ParsedBranchHeader(
        val branch: String,
        val upstream: String? = null,
        val ahead: Int = 0,
        val behind: Int = 0,
        val isDetached: Boolean = false,
    )

    private fun parseBranchHeader(header: String): ParsedBranchHeader {
        if (header.startsWith("HEAD (no branch)") || header.startsWith("HEAD (detached")) {
            return ParsedBranchHeader(branch = "HEAD", isDetached = true)
        }
        if (header.startsWith("No commits yet on ")) {
            return ParsedBranchHeader(branch = header.removePrefix("No commits yet on ").trim())
        }
        if (header.startsWith("Initial commit on ")) {
            return ParsedBranchHeader(branch = header.removePrefix("Initial commit on ").trim())
        }
        val bracketIdx = header.indexOf(" [")
        val branchPart = if (bracketIdx >= 0) header.substring(0, bracketIdx) else header
        val trackPart = if (bracketIdx >= 0) header.substring(bracketIdx + 1) else ""
        val ahead = AHEAD_REGEX.find(trackPart)?.groupValues?.get(1)?.toIntOrNull() ?: 0
        val behind = BEHIND_REGEX.find(trackPart)?.groupValues?.get(1)?.toIntOrNull() ?: 0

        val dotsIdx = branchPart.indexOf("...")
        return if (dotsIdx >= 0) {
            ParsedBranchHeader(
                branch = branchPart.substring(0, dotsIdx).trim(),
                upstream = branchPart.substring(dotsIdx + 3).trim().takeIf { it.isNotEmpty() },
                ahead = ahead,
                behind = behind,
            )
        } else {
            ParsedBranchHeader(
                branch = branchPart.trim(),
                ahead = ahead,
                behind = behind,
            )
        }
    }
}

object GitLogParser {
    fun parse(text: String): List<GitCommit> {
        if ('\u001e' in text) return parseLegacyLog(text)
        return text.split('\n')
            .map { it.removeSuffix("\r") }
            .mapNotNull(::parseGraphLogLine)
    }

    private fun parseLegacyLog(text: String): List<GitCommit> =
        text.split('\u001e')
            .map { it.trim() }
            .filter { it.isNotEmpty() }
            .mapNotNull { entry ->
                val parts = entry.split('\u001f')
                val hash = parts.getOrNull(0).orEmpty()
                if (hash.isEmpty()) return@mapNotNull null
                GitCommit(
                    hash = hash,
                    author = parts.getOrNull(1).orEmpty(),
                    date = parts.getOrNull(2).orEmpty(),
                    subject = parts.getOrNull(3).orEmpty(),
                )
            }

    private fun parseGraphLogLine(line: String): GitCommit? {
        val parts = line.split('\u001f')
        if (parts.size < 7) return null
        val hash = parts[1].trim()
        if (hash.isEmpty()) return null
        return GitCommit(
            hash = hash,
            author = parts[3].trim(),
            date = parts[4].trim(),
            subject = parts.drop(6).joinToString("\u001f").trim(),
            decorations = parts[5].trim(),
            graph = parts[0],
        )
    }
}
