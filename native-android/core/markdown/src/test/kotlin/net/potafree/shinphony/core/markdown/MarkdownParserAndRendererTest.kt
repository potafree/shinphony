package net.potafree.shinphony.core.markdown

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class MarkdownParserAndRendererTest {
    @Test
    fun parsesHeadingsParagraphsListsBlockquotesHorizontalRulesAndTables() {
        val md = """
            # Main Title

            Hello **bold**, *italic*, ~~gone~~, and `code`.
            Visit [Docs](https://example.com/docs) today.

            > Quoted line
            >
            > > Nested quote

            - Item one
            - [x] Done task
            - [ ] Open task

            3. Third
            4. Fourth

            ---

            | Name | Score | Status |
            |:-----|:-----:|-------:|
            | Alice | 10 | `ok` |
            | Bob | 20 | **win** |
        """.trimIndent()

        val doc = MarkdownParser.parse(md)
        assertTrue(doc.blocks.any { it is MarkdownBlock.Heading && it.level == 1 })
        assertTrue(doc.blocks.any { it is MarkdownBlock.Paragraph })
        assertTrue(doc.blocks.any { it is MarkdownBlock.Blockquote })
        assertTrue(doc.blocks.any { it is MarkdownBlock.ThematicBreak })

        val bulletList = doc.blocks.filterIsInstance<MarkdownBlock.ListBlock>().first { !it.ordered }
        assertEquals(3, bulletList.items.size)
        assertEquals(null, bulletList.items[0].taskChecked)
        assertEquals(true, bulletList.items[1].taskChecked)
        assertEquals(false, bulletList.items[2].taskChecked)

        val orderedList = doc.blocks.filterIsInstance<MarkdownBlock.ListBlock>().first { it.ordered }
        assertEquals(3, orderedList.start)
        assertEquals(2, orderedList.items.size)

        val table = doc.blocks.filterIsInstance<MarkdownBlock.Table>().single()
        assertEquals(listOf(MarkdownAlignment.LEFT, MarkdownAlignment.CENTER, MarkdownAlignment.RIGHT), table.alignments)
        assertEquals(3, table.headers.size)
        assertEquals(2, table.rows.size)

        val plain = MarkdownParser.plainText(doc)
        assertTrue(plain.contains("Main Title"))
        assertTrue(plain.contains("Alice 10 ok"))
    }

    @Test
    fun preservesMermaidAndCodeBlockLanguages() {
        val md = """
            ```mermaid
            graph TD
                A[Start] --> B[End]
            ```

            ```kotlin
            fun greet() = "<hello>"
            ```
        """.trimIndent()

        val doc = MarkdownParser.parse(md)
        val blocks = doc.blocks.filterIsInstance<MarkdownBlock.CodeBlock>()
        assertEquals(2, blocks.size)
        assertEquals("mermaid", blocks[0].language)
        assertTrue(blocks[0].isMermaid)
        assertEquals("kotlin", blocks[1].language)
        assertFalse(blocks[1].isMermaid)

        val html = MarkdownHtmlRenderer.render(doc)
        assertTrue(html.contains("<div class=\"mermaid-block\"><pre><code>graph TD"))
        assertTrue(html.contains("A[Start] --&gt; B[End]"))
        assertTrue(html.contains("<code class=\"language-kotlin\">fun greet() = &quot;&lt;hello&gt;&quot;</code>"))
    }

    @Test
    fun escapesHtmlBlocksDangerousSchemesAndEmitsStrictOfflineCsp() {
        val mailAddr = listOf("ops", "example.test").joinToString("@")
        val md = """
            # <script>alert(1)</script>

            [evil](javascript:alert(1))
            [data](data:text/html,<script>alert(1)</script>)
            [vb](vbscript:msgbox(1))
            [obfuscated](java	script:alert(1))
            [good](https://example.com/a?x=1&y=2)
            [mail](mailto:$mailAddr)
            [jump](#section-1)
            ![remote](https://evil.example/track.png)
            <img src=x onerror=alert(1)>
        """.trimIndent()

        val html = MarkdownHtmlRenderer.render(MarkdownParser.parse(md), MarkdownThemeMode.SYSTEM)
        assertTrue(html.contains("default-src 'none'; style-src 'unsafe-inline'; img-src data:;"))
        assertFalse(html.contains("<script", ignoreCase = true))
        assertFalse(html.contains("<img", ignoreCase = true))
        assertFalse(Regex("<[^>]*\\bonerror\\s*=", RegexOption.IGNORE_CASE).containsMatchIn(html))
        assertFalse(html.contains("javascript:", ignoreCase = true))
        assertFalse(html.contains("vbscript:", ignoreCase = true))
        assertFalse(html.contains("data:text/html", ignoreCase = true))
        assertFalse(html.contains("evil.example/track.png"))

        assertTrue(html.contains("&lt;script&gt;alert(1)&lt;/script&gt;"))
        assertTrue(html.contains("&lt;img src=x onerror=alert(1)&gt;"))
        assertTrue(html.contains("href=\"https://example.com/a?x=1&amp;y=2\""))
        assertTrue(html.contains("href=\"mailto:$mailAddr\""))
        assertTrue(html.contains("href=\"#section-1\""))
        assertTrue(html.contains("@media (prefers-color-scheme: dark)"))
    }

    @Test
    fun handlesTablePipeInsideInlineCodeAndEscapedPipe() {
        val md = """
            | Expr | Note |
            | --- | --- |
            | `a | b` | escaped \| pipe |
        """.trimIndent()

        val table = MarkdownParser.parse(md).blocks.filterIsInstance<MarkdownBlock.Table>().single()
        assertEquals(2, table.rows.single().size)
        assertEquals("a | b", MarkdownParser.plainText(table.rows.single()[0]))
        assertEquals("escaped | pipe", MarkdownParser.plainText(table.rows.single()[1]))
    }

    @Test
    fun supportsLightDarkThemeModesAndAllSixHeadingLevels() {
        val md = (1..6).joinToString("\n") { "${"#".repeat(it)} Heading $it" }
        val light = MarkdownHtmlRenderer.render(md, MarkdownThemeMode.LIGHT)
        val dark = MarkdownHtmlRenderer.render(md, MarkdownThemeMode.DARK)
        assertTrue(light.contains("data-theme=\"light\""))
        assertTrue(dark.contains("data-theme=\"dark\""))
        for (level in 1..6) {
            assertTrue(light.contains("<h$level>Heading $level</h$level>"))
        }
    }
}
