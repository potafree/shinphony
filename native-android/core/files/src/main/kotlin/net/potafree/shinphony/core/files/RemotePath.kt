package net.potafree.shinphony.core.files

import java.util.Locale

enum class RemotePathErrorReason {
    NULL_BYTE,
    CONTROL_CHARACTER,
    TRAVERSAL_ESCAPE,
    PROTECTED_ROOT,
}

class RemotePathException(
    val reason: RemotePathErrorReason,
    val offendingPath: String,
    message: String,
) : IllegalArgumentException(message)

object RemotePath {
    private val MARKDOWN_EXTENSIONS = setOf("md", "markdown", "mdown", "mkd", "mdx")
    private val OPENSSH_WINDOWS_DRIVE_ROOT_REGEX = Regex("^/[A-Za-z]:/?$")
    private val OPENSSH_WINDOWS_DRIVE_PREFIX_REGEX = Regex("^/[A-Za-z]:/.*$")

    fun validateSafe(path: String) {
        for (ch in path) {
            if (ch == '\u0000') {
                throw RemotePathException(
                    reason = RemotePathErrorReason.NULL_BYTE,
                    offendingPath = path,
                    message = "Path contains NUL byte",
                )
            }
            if (ch.code < 0x20 || ch.code == 0x7F) {
                throw RemotePathException(
                    reason = RemotePathErrorReason.CONTROL_CHARACTER,
                    offendingPath = path,
                    message = "Path contains control character U+${ch.code.toString(16).uppercase(Locale.US)}",
                )
            }
        }
    }

    fun normalize(path: String): String {
        validateSafe(path)
        if (path.isEmpty() || path == ".") return "/"
        if (path == "/") return "/"

        if (isWindowsPath(path)) {
            return normalizeWindowsPath(path)
        }
        return normalizePosixPath(path)
    }

    fun expandingHome(path: String, home: String): String {
        validateSafe(path)
        if (path == "~") return normalize(home)
        if (path.startsWith("~/")) return join(home, path.substring(2))
        if (path.startsWith("~\\")) return join(home, path.substring(2))
        return path
    }

    fun join(parent: String, child: String): String {
        validateSafe(parent)
        validateSafe(child)
        val trimmedParent = parent.ifEmpty { "." }
        if (isWindowsPath(trimmedParent) && isWindowsPath(child)) {
            return normalize(child)
        }
        rejectDotDotSegments(child)
        if (isWindowsPath(trimmedParent)) {
            val normalizedParent = normalize(trimmedParent)
            val separator = preferredSeparator(trimmedParent)
            val relativeChild = trimLeadingSeparators(child)
            if (relativeChild.isEmpty()) return normalizedParent
            val joined = if (normalizedParent.endsWith(separator)) {
                normalizedParent + relativeChild
            } else {
                "$normalizedParent$separator$relativeChild"
            }
            return normalize(joined)
        }
        if (trimmedParent == "/") {
            return normalize("/" + trimLeadingSeparators(child))
        }
        if (trimmedParent == ".") {
            return if (isWindowsPath(child)) "./$child" else normalize(child)
        }
        val normalizedParent = normalize(trimmedParent)
        val relativeChild = trimLeadingSeparators(child)
        if (relativeChild.isEmpty()) return normalizedParent
        return normalize("$normalizedParent/$relativeChild")
    }

    fun joinChild(parent: String, entryName: String): String {
        val valid = EntryName.validate(entryName)
        val trimmedParent = parent.ifEmpty { "." }
        if (isWindowsPath(trimmedParent)) {
            val normalizedParent = normalize(trimmedParent)
            val separator = preferredSeparator(trimmedParent)
            return if (normalizedParent.endsWith(separator)) {
                normalizedParent + valid
            } else {
                "$normalizedParent$separator$valid"
            }
        }
        val normalizedParent = normalize(trimmedParent)
        return when (normalizedParent) {
            "/" -> "/$valid"
            "." -> valid
            else -> "$normalizedParent/$valid"
        }
    }

    fun resolveWithin(root: String, relativePath: String): String {
        val normalizedRoot = normalize(root)
        validateSafe(relativePath)
        if (isAbsolute(relativePath)) {
            throw RemotePathException(
                reason = RemotePathErrorReason.TRAVERSAL_ESCAPE,
                offendingPath = relativePath,
                message = "Relative path must not be absolute",
            )
        }
        rejectDotDotSegments(relativePath)
        val joined = join(normalizedRoot, relativePath)
        val rootPrefix = when {
            normalizedRoot == "/" -> "/"
            isWindowsPath(normalizedRoot) && isRootPath(normalizedRoot) -> normalizedRoot
            isWindowsPath(normalizedRoot) -> normalizedRoot + preferredSeparator(normalizedRoot)
            else -> "$normalizedRoot/"
        }
        if (joined != normalizedRoot && !joined.startsWith(rootPrefix)) {
            throw RemotePathException(
                reason = RemotePathErrorReason.TRAVERSAL_ESCAPE,
                offendingPath = relativePath,
                message = "Resolved path escapes root",
            )
        }
        return joined
    }

    fun parent(path: String): String {
        validateSafe(path)
        if (path.isEmpty() || path == "." || path == "/") return "/"
        if (OPENSSH_WINDOWS_DRIVE_ROOT_REGEX.matches(path)) return path
        val normalized = normalize(path)
        if (OPENSSH_WINDOWS_DRIVE_ROOT_REGEX.matches(normalized)) return normalized
        if (OPENSSH_WINDOWS_DRIVE_PREFIX_REGEX.matches(normalized)) {
            val slash = normalized.lastIndexOf('/')
            if (slash <= 3) return normalized.substring(0, 4) // e.g. "/C:/"
            return normalized.substring(0, slash)
        }
        if (isWindowsPath(normalized)) {
            val rootLen = windowsRootLength(normalized)
            if (normalized.length <= rootLen) return normalized
            val sepIdx = lastSeparatorIndex(normalized)
            if (sepIdx == null || sepIdx < rootLen) return normalized.substring(0, rootLen)
            return normalized.substring(0, sepIdx)
        }
        val slash = normalized.lastIndexOf('/')
        if (slash <= 0) return "/"
        return normalized.substring(0, slash)
    }

    fun basename(path: String): String {
        validateSafe(path)
        if (path.isEmpty() || path == "/") return ""
        val normalized = normalize(path)
        if (normalized == "/") return ""
        if (isWindowsPath(normalized)) {
            val rootLen = windowsRootLength(normalized)
            if (normalized.length <= rootLen) return ""
            val sepIdx = lastSeparatorIndex(normalized)
            return if (sepIdx != null) normalized.substring(sepIdx + 1) else normalized
        }
        val slash = normalized.lastIndexOf('/')
        return if (slash >= 0) normalized.substring(slash + 1) else normalized
    }

    fun fileName(path: String): String = basename(path)

    fun sibling(path: String, name: String): String {
        EntryName.validate(name)
        val normalized = normalize(path)
        if (isWindowsPath(normalized)) {
            val sepIdx = lastSeparatorIndex(normalized) ?: return name
            val rootLen = windowsRootLength(normalized)
            return if (sepIdx < rootLen) {
                normalized.substring(0, rootLen) + name
            } else {
                normalized.substring(0, sepIdx + 1) + name
            }
        }
        val slash = normalized.lastIndexOf('/')
        return when {
            slash < 0 -> name
            slash == 0 -> "/$name"
            else -> normalized.substring(0, slash) + "/$name"
        }
    }

    fun numberedSibling(path: String, number: Int): String {
        val name = basename(path)
        val dot = name.lastIndexOf('.')
        val stem: String
        val ext: String
        if (dot > 0) {
            stem = name.substring(0, dot)
            ext = name.substring(dot)
        } else {
            stem = name
            ext = ""
        }
        return sibling(path, "$stem $number$ext")
    }

    fun sftpPathCandidates(path: String): List<String> {
        validateSafe(path)
        if (!isWindowsPath(path)) return listOf(normalize(path))
        val candidates = ArrayList<String>(3)
        fun add(value: String) {
            if (value.isNotEmpty() && !candidates.contains(value)) candidates.add(value)
        }
        add(path)
        val normalized = normalize(path)
        add(normalized)
        add(windowsOpenSshPath(normalized))
        return candidates
    }

    fun isWindowsPath(path: String): Boolean = isDrivePath(path) || hasUncPrefix(path)

    fun isAbsolute(path: String): Boolean {
        if (path.startsWith("/")) return true
        if (path.length >= 3 && isAsciiLetter(path[0]) && path[1] == ':' && isSeparator(path[2])) {
            return true
        }
        return hasUncPrefix(path)
    }

    fun isRootPath(path: String): Boolean {
        if (path == "/") return true
        if (OPENSSH_WINDOWS_DRIVE_ROOT_REGEX.matches(path)) return true
        if (isWindowsPath(path)) {
            return path.length <= windowsRootLength(path)
        }
        return false
    }

    fun isMarkdownFile(path: String): Boolean {
        val name = basename(path)
        val dot = name.lastIndexOf('.')
        if (dot <= 0 || dot == name.length - 1) return false
        val ext = name.substring(dot + 1).lowercase(Locale.US)
        return ext in MARKDOWN_EXTENSIONS
    }

    fun formatByteSize(bytes: Long): String {
        val safe = bytes.coerceAtLeast(0L)
        if (safe < 1024L) return "$safe B"
        val units = arrayOf("KB", "MB", "GB", "TB", "PB")
        var value = safe.toDouble() / 1024.0
        var unitIndex = 0
        while (value >= 1024.0 && unitIndex < units.lastIndex) {
            value /= 1024.0
            unitIndex += 1
        }
        return String.format(Locale.US, "%.1f %s", value, units[unitIndex])
    }

    private fun normalizePosixPath(path: String): String {
        val absolute = path.startsWith("/")
        val segments = ArrayList<String>()
        for (segment in path.split('/')) {
            when (segment) {
                "", "." -> continue
                ".." -> throw RemotePathException(
                    reason = RemotePathErrorReason.TRAVERSAL_ESCAPE,
                    offendingPath = path,
                    message = "Path traversal segment '..' is not allowed",
                )
                else -> segments.add(segment)
            }
        }
        return when {
            absolute && segments.isEmpty() -> "/"
            absolute -> "/" + segments.joinToString("/")
            segments.isEmpty() -> "."
            else -> segments.joinToString("/")
        }
    }

    private fun normalizeWindowsPath(path: String): String {
        val separator = preferredSeparator(path)
        val rootLen = windowsRootLength(path)
        val root = path.substring(0, rootLen)
        val tail = if (rootLen < path.length) path.substring(rootLen) else ""
        val segments = ArrayList<String>()
        for (segment in tail.split('/', '\\')) {
            when (segment) {
                "", "." -> continue
                ".." -> throw RemotePathException(
                    reason = RemotePathErrorReason.TRAVERSAL_ESCAPE,
                    offendingPath = path,
                    message = "Path traversal segment '..' is not allowed",
                )
                else -> segments.add(segment)
            }
        }
        if (segments.isEmpty()) return root
        val joinedTail = segments.joinToString(separator.toString())
        return if (root.endsWith('/') || root.endsWith('\\')) {
            root + joinedTail
        } else {
            "$root$separator$joinedTail"
        }
    }

    private fun rejectDotDotSegments(path: String) {
        for (segment in path.split('/', '\\')) {
            if (segment == "..") {
                throw RemotePathException(
                    reason = RemotePathErrorReason.TRAVERSAL_ESCAPE,
                    offendingPath = path,
                    message = "Path traversal segment '..' is not allowed",
                )
            }
        }
    }

    private fun hasUncPrefix(path: String): Boolean =
        path.length >= 2 && path[0] == '\\' && path[1] == '\\'

    private fun isDrivePath(path: String): Boolean {
        if (path.length < 2 || !isAsciiLetter(path[0]) || path[1] != ':') return false
        return path.length == 2 || isSeparator(path[2])
    }

    private fun isAsciiLetter(ch: Char): Boolean = (ch in 'A'..'Z') || (ch in 'a'..'z')

    private fun isSeparator(ch: Char): Boolean = ch == '/' || ch == '\\'

    private fun preferredSeparator(path: String): Char = if (path.contains('\\')) '\\' else '/'

    private fun trimLeadingSeparators(path: String): String = path.trimStart { isSeparator(it) }

    private fun windowsRootLength(path: String): Int {
        if (path.length >= 3 && isAsciiLetter(path[0]) && path[1] == ':' && isSeparator(path[2])) {
            return 3
        }
        if (path.length == 2 && isAsciiLetter(path[0]) && path[1] == ':') {
            return 2
        }
        if (hasUncPrefix(path)) {
            val first = nextSeparatorIndex(path, 2) ?: return path.length
            val second = nextSeparatorIndex(path, first + 1) ?: return path.length
            return second + 1
        }
        return 0
    }

    private fun windowsOpenSshPath(path: String): String {
        if (path.length >= 2 && isAsciiLetter(path[0]) && path[1] == ':') {
            val drive = path[0]
            val rest = trimLeadingSeparators(path.substring(2)).replace('\\', '/')
            return if (rest.isEmpty()) "/$drive:/" else "/$drive:/$rest"
        }
        if (hasUncPrefix(path)) {
            return "//" + trimLeadingSeparators(path).replace('\\', '/')
        }
        return path
    }

    private fun nextSeparatorIndex(path: String, start: Int): Int? {
        for (i in start until path.length) {
            if (isSeparator(path[i])) return i
        }
        return null
    }

    private fun lastSeparatorIndex(path: String): Int? {
        for (i in path.lastIndex downTo 0) {
            if (isSeparator(path[i])) return i
        }
        return null
    }
}
