package net.potafree.shinphony.core.markdown

import java.util.Locale

enum class SyntaxTokenKind {
    KEYWORD,
    STRING,
    COMMENT,
    NUMBER,
    TYPE,
    PLAIN,
}

data class SyntaxToken(
    val start: Int,
    val end: Int,
    val kind: SyntaxTokenKind,
)

/**
 * Pure-JVM lightweight syntax token classifier for Kotlin, Swift, Java, JS/TS,
 * Python, Go, Rust, C/C++, JSON, YAML, Shell, Markdown, and SQL.
 * Zero regex backtracking, index-based slices (`[start, end)`), contiguous coverage.
 */
object CodeSyntaxHighlighter {

    private data class LanguageProfile(
        val keywords: Set<String>,
        val caseInsensitiveKeywords: Boolean = false,
        val slashComments: Boolean = true,
        val hashComments: Boolean = false,
        val dashComments: Boolean = false,
        val backtickStrings: Boolean = false,
        val highlightUpperCamelTypes: Boolean = true,
    )

    private val COMMON_KEYWORDS = setOf(
        "abstract", "as", "async", "await", "break", "case", "catch", "class", "const",
        "continue", "default", "do", "else", "enum", "export", "extends", "false", "final",
        "finally", "for", "from", "fun", "func", "function", "guard", "if", "implements",
        "import", "in", "init", "interface", "internal", "is", "let", "match", "mut", "new",
        "nil", "null", "object", "open", "operator", "override", "package", "private",
        "protected", "protocol", "pub", "public", "return", "sealed", "self", "static",
        "struct", "super", "suspend", "switch", "this", "throw", "throws", "trait", "true",
        "try", "type", "typealias", "typeof", "use", "val", "var", "void", "when", "where",
        "while", "yield",
    )

    private val PYTHON_KEYWORDS = setOf(
        "False", "None", "True", "and", "as", "assert", "async", "await", "break", "class",
        "continue", "def", "del", "elif", "else", "except", "finally", "for", "from", "global",
        "if", "import", "in", "is", "lambda", "match", "nonlocal", "not", "or", "pass",
        "raise", "return", "try", "while", "with", "yield",
    )

    private val GO_KEYWORDS = setOf(
        "break", "case", "chan", "const", "continue", "default", "defer", "else", "fallthrough",
        "false", "for", "func", "go", "goto", "if", "import", "interface", "map", "nil",
        "package", "range", "return", "select", "struct", "switch", "true", "type", "var",
    )

    private val RUST_KEYWORDS = setOf(
        "as", "async", "await", "break", "const", "continue", "crate", "dyn", "else", "enum",
        "extern", "false", "fn", "for", "if", "impl", "in", "let", "loop", "match", "mod",
        "move", "mut", "pub", "ref", "return", "self", "Self", "static", "struct", "super",
        "trait", "true", "type", "unsafe", "use", "where", "while",
    )

    private val C_CPP_KEYWORDS = setOf(
        "auto", "bool", "break", "case", "catch", "char", "class", "const", "constexpr",
        "continue", "default", "delete", "do", "double", "else", "enum", "explicit", "extern",
        "false", "float", "for", "friend", "goto", "if", "inline", "int", "long", "namespace",
        "new", "noexcept", "nullptr", "operator", "override", "private", "protected", "public",
        "return", "short", "signed", "sizeof", "static", "struct", "switch", "template",
        "this", "throw", "true", "try", "typedef", "typename", "union", "unsigned", "using",
        "virtual", "void", "volatile", "while",
    )

    private val SHELL_KEYWORDS = setOf(
        "case", "do", "done", "elif", "else", "esac", "export", "fi", "for", "function",
        "if", "in", "local", "readonly", "return", "select", "set", "shift", "then", "trap",
        "unset", "until", "while",
    )

    private val SQL_KEYWORDS = setOf(
        "add", "all", "alter", "and", "as", "asc", "between", "by", "case", "check", "column",
        "constraint", "create", "default", "delete", "desc", "distinct", "drop", "else", "end",
        "exists", "false", "foreign", "from", "group", "having", "in", "index", "inner",
        "insert", "into", "is", "join", "key", "left", "like", "limit", "not", "null", "offset",
        "on", "or", "order", "outer", "primary", "references", "right", "select", "set", "table",
        "then", "true", "union", "unique", "update", "values", "view", "when", "where", "with",
    )

    private val JSON_YAML_KEYWORDS = setOf("true", "false", "null", "yes", "no")

    private val PRIMITIVE_TYPES = setOf(
        "Int", "Long", "Short", "Byte", "Float", "Double", "Boolean", "Char", "String", "Unit",
        "Any", "Nothing", "List", "Map", "Set", "Sequence", "Array", "ByteArray", "Result",
        "Option", "Vec", "Box", "Arc", "Rc", "u8", "u16", "u32", "u64", "usize", "i8", "i16",
        "i32", "i64", "isize", "f32", "f64", "size_t", "uint8_t", "uint16_t", "uint32_t",
        "uint64_t", "int32_t", "int64_t", "string", "number", "boolean", "error", "byte", "rune",
    )

    fun languageFromFileName(fileName: String): String? {
        val base = fileName.substringAfterLast('/').substringAfterLast('\\').lowercase(Locale.ROOT)
        if (base == "makefile" || base == "dockerfile") return "shell"
        val ext = base.substringAfterLast('.', missingDelimiterValue = "")
        return when (ext) {
            "kt", "kts" -> "kotlin"
            "swift" -> "swift"
            "java" -> "java"
            "js", "jsx", "mjs", "cjs" -> "javascript"
            "ts", "tsx" -> "typescript"
            "py" -> "python"
            "go" -> "go"
            "rs" -> "rust"
            "c", "h" -> "c"
            "cc", "cpp", "cxx", "hpp", "hh" -> "cpp"
            "json" -> "json"
            "yaml", "yml" -> "yaml"
            "sh", "bash", "zsh" -> "shell"
            "md", "markdown", "mdown", "mkd" -> "markdown"
            "sql" -> "sql"
            else -> null
        }
    }

    private fun profileFor(language: String?): LanguageProfile = when (language?.trim()?.lowercase(Locale.ROOT)) {
        "py", "python" -> LanguageProfile(
            keywords = PYTHON_KEYWORDS,
            slashComments = false,
            hashComments = true,
        )
        "sh", "bash", "zsh", "shell" -> LanguageProfile(
            keywords = SHELL_KEYWORDS,
            slashComments = false,
            hashComments = true,
            backtickStrings = true,
            highlightUpperCamelTypes = false,
        )
        "yaml", "yml", "toml", "ini", "conf" -> LanguageProfile(
            keywords = JSON_YAML_KEYWORDS,
            slashComments = false,
            hashComments = true,
            highlightUpperCamelTypes = false,
        )
        "json" -> LanguageProfile(
            keywords = JSON_YAML_KEYWORDS,
            slashComments = false,
            hashComments = false,
            highlightUpperCamelTypes = false,
        )
        "sql" -> LanguageProfile(
            keywords = SQL_KEYWORDS,
            caseInsensitiveKeywords = true,
            slashComments = true,
            dashComments = true,
            highlightUpperCamelTypes = false,
        )
        "go", "golang" -> LanguageProfile(
            keywords = GO_KEYWORDS,
            backtickStrings = true,
        )
        "rs", "rust" -> LanguageProfile(
            keywords = RUST_KEYWORDS,
        )
        "c", "cpp", "c++", "cc", "h", "hpp" -> LanguageProfile(
            keywords = C_CPP_KEYWORDS,
        )
        "js", "jsx", "javascript", "ts", "tsx", "typescript" -> LanguageProfile(
            keywords = COMMON_KEYWORDS,
            backtickStrings = true,
        )
        "md", "markdown" -> LanguageProfile(
            keywords = emptySet(),
            slashComments = false,
            hashComments = false,
            backtickStrings = true,
            highlightUpperCamelTypes = false,
        )
        else -> LanguageProfile(
            keywords = COMMON_KEYWORDS,
        )
    }

    fun tokenizeLine(line: String, language: String? = null): List<SyntaxToken> =
        tokenize(line, language)

    fun tokenize(code: String, language: String? = null): List<SyntaxToken> {
        if (code.isEmpty()) return emptyList()
        val profile = profileFor(language)
        val out = ArrayList<SyntaxToken>(code.length / 6 + 4)
        var i = 0
        val len = code.length

        fun emit(start: Int, end: Int, kind: SyntaxTokenKind) {
            if (end <= start) return
            if (out.isNotEmpty() && out.last().kind == kind && out.last().end == start) {
                out[out.lastIndex] = out.last().copy(end = end)
            } else {
                out += SyntaxToken(start, end, kind)
            }
        }

        while (i < len) {
            val ch = code[i]

            // Block comment /* ... */
            if (profile.slashComments && ch == '/' && i + 1 < len && code[i + 1] == '*') {
                val start = i
                val close = code.indexOf("*/", i + 2)
                i = if (close >= 0) close + 2 else len
                emit(start, i, SyntaxTokenKind.COMMENT)
                continue
            }

            // Line comment //
            if (profile.slashComments && ch == '/' && i + 1 < len && code[i + 1] == '/') {
                val start = i
                val nl = code.indexOf('\n', i + 2)
                i = if (nl >= 0) nl else len
                emit(start, i, SyntaxTokenKind.COMMENT)
                continue
            }

            // Hash comment #
            if (profile.hashComments && ch == '#') {
                val start = i
                val nl = code.indexOf('\n', i + 1)
                i = if (nl >= 0) nl else len
                emit(start, i, SyntaxTokenKind.COMMENT)
                continue
            }

            // SQL -- comment
            if (profile.dashComments && ch == '-' && i + 1 < len && code[i + 1] == '-') {
                val start = i
                val nl = code.indexOf('\n', i + 2)
                i = if (nl >= 0) nl else len
                emit(start, i, SyntaxTokenKind.COMMENT)
                continue
            }

            // Triple-quoted strings """..."""
            if (ch == '"' && i + 2 < len && code[i + 1] == '"' && code[i + 2] == '"') {
                val start = i
                val close = code.indexOf("\"\"\"", i + 3)
                i = if (close >= 0) close + 3 else len
                emit(start, i, SyntaxTokenKind.STRING)
                continue
            }

            // Quoted strings "...", '...', or `...`
            if (ch == '"' || ch == '\'' || (profile.backtickStrings && ch == '`')) {
                val start = i
                val quote = ch
                i++
                var escaped = false
                while (i < len) {
                    val cur = code[i]
                    if (escaped) {
                        escaped = false
                    } else if (cur == '\\' && quote != '`') {
                        escaped = true
                    } else if (cur == quote) {
                        i++
                        break
                    } else if (cur == '\n' && quote != '`') {
                        break
                    }
                    i++
                }
                emit(start, i, SyntaxTokenKind.STRING)
                continue
            }

            // Identifiers -> KEYWORD / TYPE / PLAIN
            if (ch.isLetter() || ch == '_') {
                val start = i
                i++
                while (i < len && (code[i].isLetterOrDigit() || code[i] == '_')) i++
                val word = code.substring(start, i)
                val isKeyword = if (profile.caseInsensitiveKeywords) {
                    word.lowercase(Locale.ROOT) in profile.keywords
                } else {
                    word in profile.keywords
                }
                val kind = when {
                    isKeyword -> SyntaxTokenKind.KEYWORD
                    word in PRIMITIVE_TYPES -> SyntaxTokenKind.TYPE
                    profile.highlightUpperCamelTypes && word.length >= 2 &&
                        word[0].isUpperCase() && word.any { it.isLowerCase() } -> SyntaxTokenKind.TYPE
                    else -> SyntaxTokenKind.PLAIN
                }
                emit(start, i, kind)
                continue
            }

            // Numbers (hex, binary, float, int)
            if (ch.isDigit()) {
                val start = i
                i++
                while (i < len) {
                    val c = code[i]
                    if (c.isLetterOrDigit() || c == '_' || c == '.') {
                        i++
                    } else {
                        break
                    }
                }
                emit(start, i, SyntaxTokenKind.NUMBER)
                continue
            }

            // Plain punctuation/whitespace
            val start = i
            i++
            emit(start, i, SyntaxTokenKind.PLAIN)
        }
        return out
    }
}
