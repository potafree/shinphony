package net.potafree.shinphony.native.markdown

import net.potafree.shinphony.core.markdown.*

object NativeMermaidBackend : MermaidLayoutBackend {
    override fun layout(source: String, options: MermaidLayoutOptions): MermaidResult {
        NativeMarkdownBridge.ensureLoaded()
        val reader = WireReader(NativeMarkdownBridge.layoutMermaid(
            source.toByteArray(Charsets.UTF_8),
            floatArrayOf(options.fontSize, options.edgeLabelFontSize, options.nodePaddingX,
                options.nodePaddingY, options.rankGap, options.nodeGap, options.maxLabelWidth, options.padding),
            options.measurer?.let(::NativeTextMeasurer),
        ))
        val status = reader.int()
        val error = reader.string()
        val unsupportedKind = reader.string()
        if (status == 1) return MermaidResult.UnsupportedDiagram(unsupportedKind, error)
        if (status != 0) {
            val line = error.takeIf { it.startsWith("line ") }?.substringAfter("line ")?.substringBefore(':')?.toIntOrNull()
            return MermaidResult.ParseError(error, line)
        }
        reader.float() // origin x
        reader.float() // origin y
        val width = reader.float()
        val height = reader.float()
        val nodes = reader.int()
        val edges = reader.int()
        val count = reader.int()
        val pointCount = reader.int()
        reader.int() // text arena length
        val pointBase = reader.buffer.position() + count * 60
        val textBase = pointBase + pointCount * 8
        val commands = ArrayList<MermaidCommand>(count)
        repeat(count) {
            val op = reader.int()
            val role = MermaidColorRole.entries[reader.int()]
            val style = MermaidStrokeStyle.entries[reader.int()]
            val align = MermaidTextAlign.entries[reader.int()]
            val x = reader.float()
            val y = reader.float()
            val w = reader.float()
            val h = reader.float()
            val radius = reader.float()
            val lineWidth = reader.float()
            val font = reader.float()
            val pointsOffset = reader.int()
            val pointsCount = reader.int()
            val textOffset = reader.int()
            val textLength = reader.int()
            val points = if (pointsCount == 0) emptyList() else List(pointsCount) { index ->
                val offset = pointBase + (pointsOffset + index) * 8
                MermaidPoint(reader.buffer.getFloat(offset), reader.buffer.getFloat(offset + 4))
            }
            commands.add(when (op) {
                0 -> MermaidCommand.FillRoundedRect(role, x, y, w, h, radius)
                1 -> MermaidCommand.StrokeRoundedRect(role, x, y, w, h, radius, lineWidth, style)
                2 -> MermaidCommand.FillPolygon(role, points)
                3 -> MermaidCommand.StrokePolygon(role, points, lineWidth, style)
                4 -> MermaidCommand.FillEllipse(role, x, y, w, h)
                5 -> MermaidCommand.StrokeEllipse(role, x, y, w, h, lineWidth, style)
                6 -> MermaidCommand.StrokePolyline(role, points, lineWidth, style)
                7 -> MermaidCommand.StrokeCubic(role, points, lineWidth, style)
                8 -> MermaidCommand.Text(role, reader.at(textBase + textOffset, textLength), x, y, w, h, font, align)
                else -> error("Unknown CMermaid command $op")
            })
        }
        return MermaidResult.Success(MermaidDrawList(width, height, commands, nodes, edges))
    }
}
