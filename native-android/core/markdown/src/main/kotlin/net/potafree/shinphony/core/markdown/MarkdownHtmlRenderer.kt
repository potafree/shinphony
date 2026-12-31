package net.potafree.shinphony.core.markdown

enum class MarkdownThemeMode(val htmlAttr: String?) {
    SYSTEM(null),
    LIGHT("light"),
    DARK("dark"),
}

/**
 * Self-contained offline HTML5 renderer tailored for monochrome Light/Dark WebView (`blockNetworkLoads = true`).
 * - Strictly HTML-escapes all untrusted text, code, language identifiers, and attributes.
 * - Rejects dangerous URL schemes (`javascript:`, `data:`, `vbscript:`, etc.) — allows only `https:`, `http:`, `mailto:`, `#fragment`.
 * - Emits strict CSP: `default-src 'none'; style-src 'unsafe-inline'; img-src data:;`.
 * - Wraps `mermaid` fenced blocks in offline `<div class="mermaid-block"><pre><code>...</code></pre></div>` containers.
 */
object MarkdownHtmlRenderer {
    const val CSP_POLICY: String = "default-src 'none'; style-src 'unsafe-inline'; img-src data:;"

    private val safeLanguageRegex = Regex("^[A-Za-z0-9_+-]{1,40}$")
    private val safeDataImageRegex = Regex("^data:image/(png|jpeg|jpg|gif|webp);base64,[A-Za-z0-9+/=\\s]+$", RegexOption.IGNORE_CASE)

    fun render(
        markdown: String,
        theme: MarkdownThemeMode = MarkdownThemeMode.SYSTEM,
    ): String = render(MarkdownParser.parse(markdown), theme)

    fun render(
        document: MarkdownDocument,
        theme: MarkdownThemeMode = MarkdownThemeMode.SYSTEM,
    ): String = buildString {
        val themeAttr = theme.htmlAttr?.let { " data-theme=\"$it\"" }.orEmpty()
        append("<!DOCTYPE html><html lang=\"en\"$themeAttr><head>")
        append("<meta charset=\"utf-8\">")
        append("<meta name=\"viewport\" content=\"width=device-width,initial-scale=1\">")
        append("<meta http-equiv=\"Content-Security-Policy\" content=\"$CSP_POLICY\">")
        append("<style>")
        append(MONOCHROME_CSS)
        append("</style></head><body><main class=\"md-root\">")
        renderBlocks(document.blocks, this)
        append("</main></body></html>")
    }

    private fun renderBlocks(blocks: List<MarkdownBlock>, out: StringBuilder) {
        for (block in blocks) {
            when (block) {
                is MarkdownBlock.Heading -> {
                    val lvl = block.level.coerceIn(1, 6)
                    out.append("<h$lvl>")
                    renderInlines(block.inlines, out)
                    out.append("</h$lvl>")
                }
                is MarkdownBlock.Paragraph -> {
                    out.append("<p>")
                    renderInlines(block.inlines, out)
                    out.append("</p>")
                }
                is MarkdownBlock.CodeBlock -> {
                    if (block.isMermaid) {
                        out.append("<div class=\"mermaid-block\"><pre><code>")
                        out.append(escapeHtml(block.code))
                        out.append("</code></pre></div>")
                    } else {
                        val safeLang = block.language?.trim()?.takeIf { safeLanguageRegex.matches(it) }
                        val classAttr = if (safeLang != null) " class=\"language-${escapeHtml(safeLang)}\"" else ""
                        out.append("<pre><code$classAttr>")
                        out.append(escapeHtml(block.code))
                        out.append("</code></pre>")
                    }
                }
                is MarkdownBlock.Blockquote -> {
                    out.append("<blockquote>")
                    renderBlocks(block.blocks, out)
                    out.append("</blockquote>")
                }
                is MarkdownBlock.Callout -> {
                    val kind = block.kind.wireName
                    out.append("<aside class=\"callout callout-$kind\">")
                    out.append("<div class=\"callout-title\">")
                    out.append(escapeHtml(kind.replaceFirstChar { it.uppercaseChar() }))
                    out.append("</div>")
                    renderBlocks(block.blocks, out)
                    out.append("</aside>")
                }
                is MarkdownBlock.ListBlock -> {
                    if (block.ordered) {
                        val startAttr = if (block.start != 1) " start=\"${block.start}\"" else ""
                        out.append("<ol$startAttr>")
                    } else {
                        out.append("<ul>")
                    }
                    for (item in block.items) {
                        if (item.taskChecked != null) {
                            val checked = if (item.taskChecked) " checked" else ""
                            out.append("<li class=\"task-item\"><input type=\"checkbox\" disabled$checked> ")
                        } else {
                            out.append("<li>")
                        }
                        renderBlocks(item.blocks, out)
                        out.append("</li>")
                    }
                    out.append(if (block.ordered) "</ol>" else "</ul>")
                }
                is MarkdownBlock.Table -> {
                    out.append("<div class=\"table-wrap\"><table><thead><tr>")
                    for (i in block.headers.indices) {
                        out.append("<th${alignAttr(block.alignments.getOrNull(i))}>")
                        renderInlines(block.headers[i], out)
                        out.append("</th>")
                    }
                    out.append("</tr></thead><tbody>")
                    for (row in block.rows) {
                        out.append("<tr>")
                        for (i in row.indices) {
                            out.append("<td${alignAttr(block.alignments.getOrNull(i))}>")
                            renderInlines(row[i], out)
                            out.append("</td>")
                        }
                        out.append("</tr>")
                    }
                    out.append("</tbody></table></div>")
                }
                MarkdownBlock.ThematicBreak -> out.append("<hr>")
            }
        }
    }

    private fun renderInlines(inlines: List<MarkdownInline>, out: StringBuilder) {
        for (inline in inlines) {
            when (inline) {
                is MarkdownInline.Text -> out.append(escapeHtml(inline.text))
                is MarkdownInline.Strong -> {
                    out.append("<strong>")
                    renderInlines(inline.children, out)
                    out.append("</strong>")
                }
                is MarkdownInline.Emphasis -> {
                    out.append("<em>")
                    renderInlines(inline.children, out)
                    out.append("</em>")
                }
                is MarkdownInline.Strikethrough -> {
                    out.append("<del>")
                    renderInlines(inline.children, out)
                    out.append("</del>")
                }
                is MarkdownInline.Code -> {
                    out.append("<code>")
                    out.append(escapeHtml(inline.code))
                    out.append("</code>")
                }
                is MarkdownInline.Link -> {
                    val safeUrl = sanitizeLinkUrl(inline.destination)
                    if (safeUrl != null) {
                        val relAttr = if (safeUrl.startsWith("#")) "" else " rel=\"noopener noreferrer\""
                        out.append("<a href=\"${escapeHtml(safeUrl)}\"$relAttr>")
                        renderInlines(inline.children, out)
                        out.append("</a>")
                    } else {
                        renderInlines(inline.children, out)
                    }
                }
                is MarkdownInline.Image -> {
                    val safeSrc = sanitizeImageUrl(inline.source)
                    if (safeSrc != null) {
                        out.append("<img src=\"${escapeHtml(safeSrc)}\" alt=\"${escapeHtml(inline.alt)}\">")
                    } else if (inline.alt.isNotEmpty()) {
                        out.append("<span class=\"md-img-alt\">")
                        out.append(escapeHtml(inline.alt))
                        out.append("</span>")
                    }
                }
                MarkdownInline.SoftBreak -> out.append('\n')
                MarkdownInline.HardBreak -> out.append("<br>")
            }
        }
    }

    /**
     * Allows only `https:`, `http:`, `mailto:`, and `#fragment`.
     * Strips control characters and ASCII whitespace before scheme inspection to block obfuscation (e.g. `java\tscript:`).
     */
    fun sanitizeLinkUrl(raw: String): String? {
        val trimmed = raw.trim()
        if (trimmed.isEmpty()) return null
        val compact = trimmed.filterNot { it.code <= 0x20 || it.code == 0x7F }
        if (compact.isEmpty()) return null
        if (compact.startsWith("#")) {
            return if (trimmed.any { it.code < 0x20 || it.code == 0x7F }) null else trimmed
        }
        val colonIdx = compact.indexOf(':')
        if (colonIdx <= 0) return null
        val scheme = compact.substring(0, colonIdx).lowercase()
        if (scheme !in ALLOWED_LINK_SCHEMES) return null
        if (trimmed.any { it.code < 0x20 || it.code == 0x7F }) return null
        return trimmed
    }

    fun sanitizeImageUrl(raw: String): String? {
        val trimmed = raw.trim()
        if (trimmed.isEmpty() || trimmed.any { it.code < 0x20 || it.code == 0x7F }) return null
        return if (safeDataImageRegex.matches(trimmed)) trimmed else null
    }

    fun escapeHtml(text: String): String = buildString(text.length) {
        for (ch in text) {
            when (ch) {
                '&' -> append("&amp;")
                '<' -> append("&lt;")
                '>' -> append("&gt;")
                '"' -> append("&quot;")
                '\'' -> append("&#39;")
                else -> append(ch)
            }
        }
    }

    private fun alignAttr(alignment: MarkdownAlignment?): String = when (alignment) {
        MarkdownAlignment.LEFT -> " style=\"text-align:left\""
        MarkdownAlignment.CENTER -> " style=\"text-align:center\""
        MarkdownAlignment.RIGHT -> " style=\"text-align:right\""
        MarkdownAlignment.NONE, null -> ""
    }

    private val ALLOWED_LINK_SCHEMES = setOf("https", "http", "mailto")

    private const val MONOCHROME_CSS =
        ":root{--bg:#ffffff;--fg:#111111;--muted:#5c5c5c;--surface:#f4f4f5;--border:#d4d4d8;--code-bg:#f4f4f5;}" +
            "html[data-theme=\"dark\"]{--bg:#0d0d0f;--fg:#f4f4f5;--muted:#a1a1aa;--surface:#18181b;--border:#2e2e32;--code-bg:#18181b;}" +
            "@media (prefers-color-scheme: dark){html:not([data-theme=\"light\"]){--bg:#0d0d0f;--fg:#f4f4f5;--muted:#a1a1aa;--surface:#18181b;--border:#2e2e32;--code-bg:#18181b;}}" +
            "*{box-sizing:border-box;}" +
            "body{margin:0;padding:16px;background:var(--bg);color:var(--fg);font:15px/1.6 -apple-system,Roboto,sans-serif;word-wrap:break-word;}" +
            ".md-root{max-width:760px;margin:0 auto;}" +
            "h1,h2,h3,h4,h5,h6{line-height:1.25;margin:1.2em 0 0.5em;font-weight:600;}" +
            "h1{font-size:1.5em;border-bottom:1px solid var(--border);padding-bottom:0.25em;}" +
            "h2{font-size:1.25em;border-bottom:1px solid var(--border);padding-bottom:0.2em;}" +
            "p{margin:0.65em 0;}" +
            "a{color:var(--fg);text-decoration:underline;text-underline-offset:2px;}" +
            "code{font:0.88em/1.4 ui-monospace,monospace;background:var(--code-bg);padding:0.12em 0.32em;border-radius:4px;}" +
            "pre{background:var(--code-bg);border:1px solid var(--border);border-radius:8px;padding:12px;overflow-x:auto;margin:0.8em 0;}" +
            "pre code{background:none;padding:0;font-size:0.85em;}" +
            ".mermaid-block{background:var(--surface);border:1px dashed var(--border);border-radius:8px;padding:10px;margin:0.8em 0;}" +
            ".mermaid-block pre{border:none;background:transparent;padding:0;margin:0;}" +
            "blockquote{margin:0.8em 0;padding:0.2em 0 0.2em 12px;border-left:3px solid var(--border);color:var(--muted);}" +
            ".callout{margin:0.8em 0;padding:10px 12px;background:var(--surface);border-left:3px solid var(--fg);border-radius:6px;}" +
            ".callout-title{font-weight:600;font-size:0.85em;margin-bottom:4px;text-transform:uppercase;letter-spacing:0.04em;}" +
            "ul,ol{padding-left:1.4em;margin:0.6em 0;}" +
            "li.task-item{list-style:none;margin-left:-1.1em;}" +
            "hr{border:none;border-top:1px solid var(--border);margin:1.2em 0;}" +
            ".table-wrap{overflow-x:auto;margin:0.8em 0;}" +
            "table{border-collapse:collapse;width:100%;font-size:0.92em;}" +
            "th,td{border:1px solid var(--border);padding:6px 10px;}" +
            "th{background:var(--surface);font-weight:600;}" +
            "img{max-width:100%;height:auto;border-radius:6px;}" +
            ".md-img-alt{color:var(--muted);font-style:italic;}"
}
