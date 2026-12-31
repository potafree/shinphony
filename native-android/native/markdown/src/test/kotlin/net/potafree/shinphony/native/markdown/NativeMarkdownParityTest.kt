package net.potafree.shinphony.native.markdown

import net.potafree.shinphony.core.markdown.*
import org.junit.Assert.*
import org.junit.Test

class NativeMarkdownParityTest {
    @Test fun setextAndEntities() {
        assertEquals(
            MarkdownDocument(listOf(
                MarkdownBlock.Heading(1, listOf(MarkdownInline.Text("Title"))),
                MarkdownBlock.Paragraph(listOf(MarkdownInline.Text("& — A 👋"))),
            )),
            NativeMarkdownBackend.parse("Title\n=====\n\n&amp; &mdash; &#x41; 👋"),
        )
    }

    @Test fun tablesCalloutsTasksAndFences() {
        val document = NativeMarkdownBackend.parse(
            "| L | C | R |\n|:--|:-:|--:|\n| a | **b** | c |\n\n" +
                "> [!TIP]\n> body\n\n- [x] done\n  1. nested\n- [ ] todo\n\n" +
                "```mermaid\ngraph TD\nA-->B\n```",
        )
        assertEquals(listOf(MarkdownAlignment.LEFT, MarkdownAlignment.CENTER, MarkdownAlignment.RIGHT),
            (document.blocks[0] as MarkdownBlock.Table).alignments)
        assertEquals(MarkdownCalloutKind.TIP, (document.blocks[1] as MarkdownBlock.Callout).kind)
        val items = (document.blocks[2] as MarkdownBlock.ListBlock).items
        assertEquals(true, items[0].taskChecked)
        assertTrue(items[0].blocks[1] is MarkdownBlock.ListBlock)
        assertEquals(false, items[1].taskChecked)
        assertEquals(MarkdownBlock.CodeBlock("mermaid", "graph TD\nA-->B"), document.blocks[3])
    }

    @Test fun allCalloutKindsAndUnknownQuote() {
        for (kind in MarkdownCalloutKind.entries) {
            val block = NativeMarkdownBackend.parse("> [!${kind.name}]\n> body *here*").blocks.single()
            assertEquals(MarkdownBlock.Callout(kind, listOf(MarkdownBlock.Paragraph(listOf(
                MarkdownInline.Text("body "), MarkdownInline.Emphasis(listOf(MarkdownInline.Text("here"))),
            )))), block)
        }
        assertTrue(NativeMarkdownBackend.parse("> [!UNKNOWN]\n> x").blocks.single() is MarkdownBlock.Blockquote)
    }

    @Test fun unicodeLinksEscapesHtmlAndCode() {
        // Generate a synthetic reserved-domain address at runtime.
        val syntheticAddress = "a" + '@' + "b.example"
        val source = "[**go**](https://example.com/?x=1&amp;y=2) ![a *cat*](cat.png) `&amp;`\n" +
            "https://example.com $syntheticAddress\n\n<em>raw</em>\n\n" +
            "a\u0000b &notanentity; &#0; &#x1F44B;"
        val blocks = NativeMarkdownBackend.parse(source).blocks
        val first = (blocks[0] as MarkdownBlock.Paragraph).inlines
        assertEquals(MarkdownInline.Link("https://example.com/?x=1&y=2", listOf(MarkdownInline.Strong(listOf(MarkdownInline.Text("go"))))), first[0])
        assertTrue(first.contains(MarkdownInline.Image("cat.png", "a cat")))
        assertTrue(first.contains(MarkdownInline.Code("&amp;")))
        assertTrue(first.filterIsInstance<MarkdownInline.Link>().any { it.destination == "mailto:$syntheticAddress" })
        assertEquals(MarkdownBlock.Paragraph(listOf(MarkdownInline.Text("<em>raw</em>"))), blocks[1])
        assertEquals(MarkdownBlock.Paragraph(listOf(MarkdownInline.Text("a�b &notanentity; � 👋"))), blocks[2])
    }

    @Test fun runtimeRoutesAllThreeCoreEntryPoints() {
        val priorMarkdown = MarkdownParser.nativeBackend
        val priorMermaid = MermaidLayoutEngine.nativeBackend
        val priorHc = net.potafree.shinphony.core.hcformat.HcMessageFormatter.nativeBackend
        try {
            NativeMarkdownRuntime.install()
            assertSame(NativeMarkdownBackend, MarkdownParser.nativeBackend)
            assertSame(NativeMermaidBackend, MermaidLayoutEngine.nativeBackend)
            assertSame(NativeHcMessageBackend, net.potafree.shinphony.core.hcformat.HcMessageFormatter.nativeBackend)
            assertEquals(NativeMarkdownBackend.parse("Title\n====="), MarkdownParser.parse("Title\n====="))
            assertTrue(MermaidLayout.layout("graph TD\nA-->B") is MermaidResult.Success)
        } finally {
            MarkdownParser.nativeBackend = priorMarkdown
            MermaidLayoutEngine.nativeBackend = priorMermaid
            net.potafree.shinphony.core.hcformat.HcMessageFormatter.nativeBackend = priorHc
        }
    }
}
