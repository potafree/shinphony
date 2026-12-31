package net.potafree.shinphony.core.files

import java.util.Locale

enum class FilePreviewCategory {
    MARKDOWN,
    CODE,
    PLAIN_TEXT,
    IMAGE,
    PDF,
    BINARY_UNSUPPORTED,
}

/**
 * Pure-JVM file preview classifier and line-ending helper mirroring iOS `FilePreviewType`.
 * Inspects file name/extension first, falling back to bounded UTF-8/NUL sniffing when
 * `contentSample` is supplied for unknown extensions.
 */
object FilePreviewClassifier {
    private val MARKDOWN_EXTENSIONS = setOf("md", "markdown", "mdown", "mkd")
    private val IMAGE_EXTENSIONS = setOf("png", "jpg", "jpeg", "gif", "webp", "bmp")
    private val CODE_EXTENSIONS = setOf(
        "kt", "kts", "swift", "java", "js", "jsx", "mjs", "cjs", "ts", "tsx",
        "py", "rb", "go", "rs", "c", "h", "cc", "cpp", "cxx", "hpp", "hh",
        "sh", "bash", "zsh", "json", "yaml", "yml", "toml", "xml", "svg",
        "html", "htm", "css", "scss", "sql", "dart", "gradle", "cmake",
        "ini", "conf", "cfg", "properties", "env", "dockerfile", "makefile",
    )
    private val PLAIN_TEXT_EXTENSIONS = setOf("txt", "log", "csv", "tsv", "rst", "adoc", "diff", "patch")
    private val BINARY_EXTENSIONS = setOf(
        "zip", "tar", "gz", "tgz", "bz2", "xz", "7z", "rar", "zst",
        "so", "a", "o", "dll", "exe", "dylib", "dex", "apk", "aab", "jar", "class", "wasm",
        "mp4", "mov", "m4v", "webm", "avi", "mkv", "mp3", "m4a", "aac", "wav", "flac", "ogg",
        "ttf", "otf", "woff", "woff2", "ico", "icns", "sqlite", "db", "bin", "dmg", "iso",
    )
    private val SPECIAL_CODE_FILENAMES = setOf(
        "makefile", "dockerfile", "cmakelists.txt", "gemfile", "podfile", "vagrantfile",
        ".gitignore", ".gitattributes", ".editorconfig", ".bashrc", ".zshrc", ".profile",
    )

    fun classify(fileName: String, contentSample: ByteArray? = null): FilePreviewCategory {
        val base = fileName.substringAfterLast('/').substringAfterLast('\\').lowercase(Locale.ROOT)
        if (base in SPECIAL_CODE_FILENAMES) return FilePreviewCategory.CODE
        val ext = base.substringAfterLast('.', missingDelimiterValue = "")
        if (ext in MARKDOWN_EXTENSIONS) return FilePreviewCategory.MARKDOWN
        if (ext in IMAGE_EXTENSIONS) return FilePreviewCategory.IMAGE
        if (ext == "pdf") return FilePreviewCategory.PDF
        if (ext in BINARY_EXTENSIONS) return FilePreviewCategory.BINARY_UNSUPPORTED
        if (ext in CODE_EXTENSIONS) {
            return if (contentSample != null && looksBinary(contentSample)) {
                FilePreviewCategory.BINARY_UNSUPPORTED
            } else {
                FilePreviewCategory.CODE
            }
        }
        if (ext in PLAIN_TEXT_EXTENSIONS) {
            return if (contentSample != null && looksBinary(contentSample)) {
                FilePreviewCategory.BINARY_UNSUPPORTED
            } else {
                FilePreviewCategory.PLAIN_TEXT
            }
        }
        if (contentSample != null && looksBinary(contentSample)) {
            return FilePreviewCategory.BINARY_UNSUPPORTED
        }
        return FilePreviewCategory.PLAIN_TEXT
    }

    fun isEditable(category: FilePreviewCategory): Boolean = when (category) {
        FilePreviewCategory.MARKDOWN,
        FilePreviewCategory.CODE,
        FilePreviewCategory.PLAIN_TEXT,
        -> true
        FilePreviewCategory.IMAGE,
        FilePreviewCategory.PDF,
        FilePreviewCategory.BINARY_UNSUPPORTED,
        -> false
    }

    fun looksBinary(bytes: ByteArray, sampleLimit: Int = 8192): Boolean {
        val limit = minOf(bytes.size, sampleLimit)
        if (limit == 0) return false
        var controlCount = 0
        for (i in 0 until limit) {
            val b = bytes[i].toInt() and 0xFF
            if (b == 0) return true
            if (b < 0x20 && b != 0x09 && b != 0x0A && b != 0x0D && b != 0x0C) {
                controlCount++
            }
        }
        return controlCount.toDouble() / limit.toDouble() > 0.15
    }

    fun detectLineEnding(text: String): String {
        val crlf = text.indexOf("\r\n")
        if (crlf >= 0) return "\r\n"
        val lf = text.indexOf('\n')
        if (lf >= 0) return "\n"
        val cr = text.indexOf('\r')
        if (cr >= 0) return "\r"
        return "\n"
    }

    fun normalizeLineEndings(text: String, lineEnding: String): String {
        val normalized = text.replace("\r\n", "\n").replace('\r', '\n')
        return if (lineEnding == "\n") normalized else normalized.replace("\n", lineEnding)
    }
}
