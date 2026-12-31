package net.potafree.shinphony.native.markdown

import net.potafree.shinphony.core.markdown.*
import org.junit.Assert.*
import org.junit.Test

class NativeMermaidParityTest {
    @Test fun shapesGroupsStylesAndLabels() {
        val source = """
            flowchart TD
            subgraph g [Stage]
              A[Rect] --> B(Round)
              B -.-> C{Diamond}
              C ==>|retry| D([Stadium])
              D --> E[[Subroutine]]
              E --> F[(Cylinder)]
              F --> G{{Hexagon}}
              G --> H((Circle)):::hot
            end
            classDef hot fill:#f96
            class A hot
        """.trimIndent()
        val list = (NativeMermaidBackend.layout(source, MermaidLayoutOptions()) as MermaidResult.Success).drawList
        assertEquals(8, list.nodeCount)
        assertEquals(7, list.edgeCount)
        assertTrue(list.width > 0 && list.height > 0)
        assertTrue(list.commands.any { it.role == MermaidColorRole.SUBGRAPH_FILL })
        assertTrue(list.commands.any { it.role == MermaidColorRole.ACCENT_FILL })
        assertTrue(list.commands.filterIsInstance<MermaidCommand.StrokeCubic>().any { it.style == MermaidStrokeStyle.DASHED })
        assertTrue(list.commands.filterIsInstance<MermaidCommand.StrokeCubic>().any { it.style == MermaidStrokeStyle.THICK })
        assertTrue(list.commands.filterIsInstance<MermaidCommand.Text>().any { it.text == "retry" })
        assertTrue(list.commands.filterIsInstance<MermaidCommand.FillPolygon>().any { it.points.size == 6 })
        assertTrue(list.commands.any { it is MermaidCommand.FillEllipse })
    }

    @Test fun customMeasurementAndErrors() {
        var calls = 0
        val options = MermaidLayoutOptions(measurer = MermaidTextMeasurer { _, _, _ ->
            calls++
            MermaidTextMetrics(100f, 40f)
        })
        val result = NativeMermaidBackend.layout("graph LR\nA[你好 👋] --> B", options) as MermaidResult.Success
        assertTrue(calls >= 2)
        assertTrue(result.drawList.commands.filterIsInstance<MermaidCommand.Text>().any { it.text == "你好 👋" && it.width == 100f })
        assertTrue(NativeMermaidBackend.layout("sequenceDiagram\nA->>B: hi", options) is MermaidResult.UnsupportedDiagram)
        assertTrue(NativeMermaidBackend.layout("graph TD\nA[unclosed", options) is MermaidResult.ParseError)
    }
}
