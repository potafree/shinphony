package net.potafree.shinphony.native.markdown

import net.potafree.shinphony.core.markdown.*

object NativeMarkdownBackend : MarkdownParserBackend {
    override fun parse(markdown: String): MarkdownDocument {
        if (markdown.isEmpty()) return MarkdownDocument()
        NativeMarkdownBridge.ensureLoaded()
        return MarkdownDecoder(NativeMarkdownBridge.parseMarkdown(markdown.toByteArray(Charsets.UTF_8))).decode()
    }
}

/** Mirrors md4c's block/span callbacks and the Swift MarkdownBuilder. */
private class MarkdownDecoder(bytes: ByteArray) {
    private val reader = WireReader(bytes)
    private val frames = ArrayList<BlockFrame>()
    private val spans = ArrayList<SpanFrame>()
    private var blockDepth = 0
    private var spanDepth = 0

    // Frames are reused at the same nesting depth. Lists transferred to the
    // immutable AST are detached before the next frame is initialized.
    private class BlockFrame {
        var kind = 0
        var value = 0
        var detail = ""
        private var blockList: ArrayList<MarkdownBlock>? = null
        private var itemList: ArrayList<MarkdownListItem>? = null
        private var rowList: ArrayList<List<List<MarkdownInline>>>? = null
        private var cellList: ArrayList<List<MarkdownInline>>? = null
        private var alignmentList: ArrayList<MarkdownAlignment>? = null
        val blocks get() = blockList ?: ArrayList<MarkdownBlock>().also { blockList = it }
        val inlines = InlineBuffer()
        val items get() = itemList ?: ArrayList<MarkdownListItem>().also { itemList = it }
        val rows get() = rowList ?: ArrayList<List<List<MarkdownInline>>>().also { rowList = it }
        val cells get() = cellList ?: ArrayList<List<MarkdownInline>>().also { cellList = it }
        val alignments get() = alignmentList ?: ArrayList<MarkdownAlignment>().also { alignmentList = it }
        var headers: List<List<MarkdownInline>> = emptyList()
        var text: StringBuilder? = null

        fun reset(kind: Int, value: Int, detail: String) {
            this.kind = kind
            this.value = value
            this.detail = detail
            blockList = null
            itemList = null
            rowList = null
            cellList = null
            alignmentList = null
            headers = emptyList()
            text = null
            inlines.reset()
        }

        fun addText(value: String) {
            val builder = text ?: StringBuilder().also { text = it }
            builder.append(value)
        }
        fun flushLoose() {
            if (kind == 0 || kind == 1 || kind == 4 || kind == 18) {
                if (!inlines.isEmpty()) blocks.add(MarkdownBlock.Paragraph(inlines.take()))
            }
        }
    }

    private class SpanFrame {
        var kind = 0
        var detail = ""
        val inlines = InlineBuffer()
        var code: StringBuilder? = null

        fun reset(kind: Int, detail: String) {
            this.kind = kind
            this.detail = detail
            inlines.reset()
            code = null
        }
    }

    private class InlineBuffer {
        private var items: ArrayList<MarkdownInline>? = null
        private var pending: String? = null
        private var merged: StringBuilder? = null

        fun text(value: String) {
            if (value.isEmpty()) return
            val prior = pending
            if (prior == null) pending = value
            else {
                val builder = merged ?: StringBuilder(prior).also { merged = it }
                builder.append(value)
            }
        }

        fun add(inline: MarkdownInline) {
            flush()
            val list = items ?: ArrayList<MarkdownInline>().also { items = it }
            list.add(inline)
        }

        private fun flush() {
            pending?.let {
                val list = items ?: ArrayList<MarkdownInline>().also { items = it }
                list.add(MarkdownInline.Text(merged?.toString() ?: it))
            }
            pending = null
            merged = null
        }

        fun isEmpty() = pending == null && items.isNullOrEmpty()
        fun reset() {
            items = null
            pending = null
            merged = null
        }

        fun take(): List<MarkdownInline> {
            flush()
            val result = items.orEmpty()
            items = null
            return result
        }
    }

    fun decode(): MarkdownDocument {
        check(reader.int() == 0) { "md4c parse failed" }
        val count = reader.int()
        var pool = 8 + count * 12
        enterBlock(0, 0, "")
        repeat(count) {
            val tag = reader.int()
            val op = tag ushr 8
            val kind = tag and 255
            val value = reader.int()
            val length = reader.int()
            val text = if (length == 0) "" else reader.at(pool, length)
            pool += length
            when (op) {
                0 -> if (kind != 0) {
                    currentBlock().flushLoose()
                    enterBlock(kind, value, text)
                }
                1 -> if (kind != 0) leaveBlock()
                2 -> enterSpan(kind, text)
                3 -> leaveSpan()
                4 -> text(kind, text)
            }
        }
        check(blockDepth == 1 && spanDepth == 0)
        currentBlock().flushLoose()
        return MarkdownDocument(currentBlock().blocks)
    }

    private fun currentBlock() = frames[blockDepth - 1]
    private fun currentSpan() = if (spanDepth == 0) null else spans[spanDepth - 1]

    private fun enterBlock(kind: Int, value: Int, detail: String) {
        if (blockDepth == frames.size) frames.add(BlockFrame())
        frames[blockDepth++].reset(kind, value, detail)
    }

    private fun enterSpan(kind: Int, detail: String) {
        if (spanDepth == spans.size) spans.add(SpanFrame())
        spans[spanDepth++].reset(kind, detail)
    }

    private fun leaveBlock() {
        val frame = frames[--blockDepth]
        frame.flushLoose()
        val parent = currentBlock()
        when (frame.kind) {
            1 -> parent.blocks.add(MarkdownBlock.Blockquote(frame.blocks))
            2, 3 -> parent.blocks.add(MarkdownBlock.ListBlock(frame.kind == 3, if (frame.kind == 3) frame.value else 1, frame.items))
            4 -> parent.items.add(MarkdownListItem(frame.blocks, when (frame.value) { 1 -> false; 2 -> true; else -> null }))
            5 -> parent.blocks.add(MarkdownBlock.ThematicBreak)
            6 -> parent.blocks.add(MarkdownBlock.Heading(frame.value, frame.inlines.take()))
            7 -> parent.blocks.add(MarkdownBlock.CodeBlock(frame.detail.ifEmpty { null }, frame.text?.toString().orEmpty().removeSuffix("\n")))
            8 -> {
                val html = frame.text?.toString().orEmpty().trimEnd('\n')
                if (html.isNotEmpty()) parent.blocks.add(MarkdownBlock.Paragraph(listOf(MarkdownInline.Text(html))))
            }
            9 -> parent.blocks.add(MarkdownBlock.Paragraph(frame.inlines.take()))
            10 -> parent.blocks.add(MarkdownBlock.Table(frame.alignments, frame.headers, frame.rows))
            11 -> {
                parent.headers = frame.rows.firstOrNull().orEmpty()
                parent.alignments.addAll(frame.alignments)
            }
            12 -> parent.rows.addAll(frame.rows)
            13 -> {
                parent.rows.add(frame.cells)
                if (parent.alignments.isEmpty()) parent.alignments.addAll(frame.alignments)
            }
            14, 15 -> {
                parent.cells.add(frame.inlines.take())
                parent.alignments.add(MarkdownAlignment.entries[frame.value])
            }
            18 -> parent.blocks.add(MarkdownBlock.Callout(MarkdownCalloutKind.fromTag(frame.detail) ?: MarkdownCalloutKind.NOTE, frame.blocks))
        }
    }

    private fun currentInlines(): InlineBuffer = currentSpan()?.inlines ?: currentBlock().inlines

    private fun leaveSpan() {
        val span = spans[--spanDepth]
        val children = span.inlines.take()
        val inline = when (span.kind) {
            0 -> MarkdownInline.Emphasis(children)
            1 -> MarkdownInline.Strong(children)
            2 -> MarkdownInline.Link(span.detail, children)
            3 -> MarkdownInline.Image(span.detail, MarkdownParser.plainText(children))
            4 -> MarkdownInline.Code(span.code?.toString().orEmpty())
            6 -> MarkdownInline.Strikethrough(children)
            else -> {
                children.forEach(currentInlines()::add)
                return
            }
        }
        currentInlines().add(inline)
    }

    private fun text(kind: Int, value: String) {
        val block = currentBlock()
        val span = currentSpan()
        when {
            kind == 2 -> currentInlines().add(MarkdownInline.HardBreak)
            kind == 3 -> currentInlines().add(MarkdownInline.SoftBreak)
            span?.kind == 4 -> {
                val code = span.code ?: StringBuilder().also { span.code = it }
                code.append(value)
            }
            block.kind == 7 || block.kind == 8 -> block.addText(value)
            else -> currentInlines().text(value)
        }
    }
}
