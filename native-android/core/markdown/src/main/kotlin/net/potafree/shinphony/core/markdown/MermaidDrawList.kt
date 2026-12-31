package net.potafree.shinphony.core.markdown

enum class MermaidDirection {
    TB,
    BT,
    LR,
    RL,
}

enum class MermaidNodeShape {
    RECT,
    ROUNDED,
    STADIUM,
    DIAMOND,
    CIRCLE,
    SUBROUTINE,
    CYLINDER,
    HEXAGON,
}

enum class MermaidStrokeStyle {
    SOLID,
    DASHED,
    THICK,
}

enum class MermaidTextAlign {
    CENTER,
    LEFT,
    RIGHT,
}

enum class MermaidColorRole {
    SURFACE,
    SUBGRAPH_FILL,
    SUBGRAPH_STROKE,
    SUBGRAPH_TITLE,
    NODE_FILL,
    NODE_STROKE,
    NODE_TEXT,
    ACCENT_FILL,
    ACCENT_STROKE,
    ACCENT_TEXT,
    EDGE_STROKE,
    EDGE_ARROW,
    EDGE_LABEL_BG,
    EDGE_LABEL_TEXT,
}

data class MermaidPoint(
    val x: Float,
    val y: Float,
)

data class MermaidTextMetrics(
    val width: Float,
    val height: Float,
    val lineCount: Int = 1,
)

fun interface MermaidTextMeasurer {
    fun measure(text: String, fontSize: Float, maxWidth: Float): MermaidTextMetrics
}

data class MermaidLayoutOptions(
    val fontSize: Float = 14f,
    val edgeLabelFontSize: Float = 12f,
    val nodePaddingX: Float = 12f,
    val nodePaddingY: Float = 8f,
    val rankGap: Float = 44f,
    val nodeGap: Float = 28f,
    val maxLabelWidth: Float = 200f,
    val padding: Float = 8f,
    val measurer: MermaidTextMeasurer? = null,
)

sealed interface MermaidCommand {
    val role: MermaidColorRole

    data class FillRoundedRect(
        override val role: MermaidColorRole,
        val x: Float,
        val y: Float,
        val width: Float,
        val height: Float,
        val radius: Float,
    ) : MermaidCommand

    data class StrokeRoundedRect(
        override val role: MermaidColorRole,
        val x: Float,
        val y: Float,
        val width: Float,
        val height: Float,
        val radius: Float,
        val lineWidth: Float,
        val style: MermaidStrokeStyle = MermaidStrokeStyle.SOLID,
    ) : MermaidCommand

    data class FillEllipse(
        override val role: MermaidColorRole,
        val x: Float,
        val y: Float,
        val width: Float,
        val height: Float,
    ) : MermaidCommand

    data class StrokeEllipse(
        override val role: MermaidColorRole,
        val x: Float,
        val y: Float,
        val width: Float,
        val height: Float,
        val lineWidth: Float,
        val style: MermaidStrokeStyle = MermaidStrokeStyle.SOLID,
    ) : MermaidCommand

    data class FillPolygon(
        override val role: MermaidColorRole,
        val points: List<MermaidPoint>,
    ) : MermaidCommand

    data class StrokePolygon(
        override val role: MermaidColorRole,
        val points: List<MermaidPoint>,
        val lineWidth: Float,
        val style: MermaidStrokeStyle = MermaidStrokeStyle.SOLID,
    ) : MermaidCommand

    data class StrokePolyline(
        override val role: MermaidColorRole,
        val points: List<MermaidPoint>,
        val lineWidth: Float,
        val style: MermaidStrokeStyle = MermaidStrokeStyle.SOLID,
    ) : MermaidCommand

    data class StrokeCubic(
        override val role: MermaidColorRole,
        val points: List<MermaidPoint>,
        val lineWidth: Float,
        val style: MermaidStrokeStyle = MermaidStrokeStyle.SOLID,
    ) : MermaidCommand

    data class Text(
        override val role: MermaidColorRole,
        val text: String,
        val x: Float,
        val y: Float,
        val width: Float,
        val height: Float,
        val fontSize: Float,
        val align: MermaidTextAlign = MermaidTextAlign.CENTER,
    ) : MermaidCommand
}

data class MermaidDrawList(
    val width: Float,
    val height: Float,
    val commands: List<MermaidCommand>,
    val nodeCount: Int,
    val edgeCount: Int,
)

sealed interface MermaidResult {
    data class Success(val drawList: MermaidDrawList) : MermaidResult
    data class UnsupportedDiagram(val diagramType: String, val message: String) : MermaidResult
    data class ParseError(val message: String, val line: Int? = null) : MermaidResult
}
