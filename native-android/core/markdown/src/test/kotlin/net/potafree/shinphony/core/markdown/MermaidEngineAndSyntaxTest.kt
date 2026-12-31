package net.potafree.shinphony.core.markdown

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class MermaidEngineAndSyntaxTest {

    @Test
    fun `flowchart TD lays out nodes shapes edges labels and subgraphs into valid DrawList`() {
        val source = """
            flowchart TD
              subgraph Client["Mobile Client"]
                A([Start]) --> B[Parse AST]
                B -.->|valid| C{Decision}
              end
              C ==>|yes| D[[Native Canvas]]
              C --- E((End))
        """.trimIndent()

        val result = MermaidLayout.layout(source)
        assertTrue(result is MermaidResult.Success, "Expected Success, got $result")
        val dl = (result as MermaidResult.Success).drawList

        assertEquals(5, dl.nodeCount)
        assertEquals(4, dl.edgeCount)
        assertTrue(dl.width > 100f && dl.height > 100f, "Expected non-trivial bounds: ${dl.width}x${dl.height}")

        // Surface, subgraph fill/stroke/title, node shapes, edges, arrows, edge labels
        assertTrue(dl.commands.any { it is MermaidCommand.FillRoundedRect && it.role == MermaidColorRole.SURFACE })
        assertTrue(dl.commands.any { it is MermaidCommand.FillRoundedRect && it.role == MermaidColorRole.SUBGRAPH_FILL })
        assertTrue(dl.commands.any { it is MermaidCommand.Text && it.text == "Mobile Client" })
        assertTrue(dl.commands.any { it is MermaidCommand.FillPolygon && it.role == MermaidColorRole.ACCENT_FILL }) // Diamond
        assertTrue(dl.commands.any { it is MermaidCommand.FillEllipse }) // Circle
        assertTrue(dl.commands.any { it is MermaidCommand.StrokePolyline }) // Subroutine sidebars
        assertTrue(dl.commands.any { it is MermaidCommand.StrokeCubic && it.style == MermaidStrokeStyle.DASHED })
        assertTrue(dl.commands.any { it is MermaidCommand.StrokeCubic && it.style == MermaidStrokeStyle.THICK })
        assertTrue(dl.commands.any { it is MermaidCommand.FillPolygon && it.role == MermaidColorRole.EDGE_ARROW })
        assertTrue(dl.commands.any { it is MermaidCommand.FillRoundedRect && it.role == MermaidColorRole.EDGE_LABEL_BG })
        assertTrue(dl.commands.any { it is MermaidCommand.Text && it.role == MermaidColorRole.EDGE_LABEL_TEXT && it.text == "valid" })
        assertTrue(dl.commands.any { it is MermaidCommand.Text && it.role == MermaidColorRole.EDGE_LABEL_TEXT && it.text == "yes" })

        // Every command coordinate must be finite and inside bounds
        for (cmd in dl.commands) {
            when (cmd) {
                is MermaidCommand.FillRoundedRect -> {
                    assertTrue(cmd.x.isFinite() && cmd.y.isFinite() && cmd.width >= 0f && cmd.height >= 0f)
                }
                is MermaidCommand.StrokeCubic -> {
                    assertTrue(cmd.points.size >= 4 && (cmd.points.size - 1) % 3 == 0)
                    assertTrue(cmd.points.all { it.x.isFinite() && it.y.isFinite() })
                }
                else -> Unit
            }
        }
    }

    @Test
    fun `graph LR BT RL directions orient primary rank axis properly and invoke custom measurer`() {
        var measureCalls = 0
        val measurer = MermaidTextMeasurer { text, fontSize, _ ->
            measureCalls += 1
            MermaidTextMetrics(width = text.length * fontSize * 0.6f, height = fontSize * 1.2f, lineCount = 1)
        }
        val opts = MermaidLayoutOptions(measurer = measurer)

        val lr = MermaidLayout.layout("graph LR\n  A[Alpha] --> B[Beta]", opts) as MermaidResult.Success
        val tb = MermaidLayout.layout("graph TB\n  A[Alpha] --> B[Beta]", opts) as MermaidResult.Success
        val rl = MermaidLayout.layout("graph RL\n  A[Alpha] --> B[Beta]", opts) as MermaidResult.Success
        val bt = MermaidLayout.layout("graph BT\n  A[Alpha] --> B[Beta]", opts) as MermaidResult.Success

        assertTrue(measureCalls >= 8)
        assertTrue(lr.drawList.width > lr.drawList.height, "LR diagram should be wider than tall")
        assertTrue(tb.drawList.height > tb.drawList.width, "TB diagram should be taller than wide")
        assertTrue(rl.drawList.width > rl.drawList.height, "RL diagram should be wider than tall")
        assertTrue(bt.drawList.height > bt.drawList.width, "BT diagram should be taller than wide")

        val lrTexts = lr.drawList.commands.filterIsInstance<MermaidCommand.Text>()
        val lrA = lrTexts.first { it.text == "Alpha" }
        val lrB = lrTexts.first { it.text == "Beta" }
        assertTrue(lrA.x < lrB.x, "LR should place A left of B")

        val rlTexts = rl.drawList.commands.filterIsInstance<MermaidCommand.Text>()
        val rlA = rlTexts.first { it.text == "Alpha" }
        val rlB = rlTexts.first { it.text == "Beta" }
        assertTrue(rlA.x > rlB.x, "RL should place A right of B")

        val btTexts = bt.drawList.commands.filterIsInstance<MermaidCommand.Text>()
        val btA = btTexts.first { it.text == "Alpha" }
        val btB = btTexts.first { it.text == "Beta" }
        assertTrue(btA.y > btB.y, "BT should place A below B")
    }

    @Test
    fun `unsupported diagrams parse errors cycles and DoS limits never throw`() {
        val seq = MermaidLayout.layout("sequenceDiagram\n  Alice->>Bob: Hi")
        assertTrue(seq is MermaidResult.UnsupportedDiagram)
        assertEquals("sequenceDiagram", (seq as MermaidResult.UnsupportedDiagram).diagramType)

        val empty = MermaidLayout.layout("   \n  ")
        assertTrue(empty is MermaidResult.ParseError)

        val badSubgraph = MermaidLayout.layout("flowchart TD\n  subgraph Unclosed\n    A --> B")
        assertTrue(badSubgraph is MermaidResult.ParseError)

        // Cycles and self-loops must succeed cleanly
        val cyclic = MermaidLayout.layout("flowchart TD\n  A --> B\n  B --> C\n  C --> A\n  A --> A")
        assertTrue(cyclic is MermaidResult.Success)

        // DoS limit: > 256 nodes rejected cleanly with ParseError
        val hugeNodes = buildString {
            appendLine("flowchart TD")
            for (i in 1..260) {
                appendLine("  N$i[Node $i]")
            }
        }
        assertTrue(MermaidLayout.layout(hugeNodes) is MermaidResult.ParseError)

        // DoS limit: > 512 edges rejected cleanly with ParseError
        val hugeEdges = buildString {
            appendLine("flowchart TD")
            for (i in 0 until 520) {
                appendLine("  N${i % 40} --> N${(i + 1) % 40}")
            }
        }
        assertTrue(MermaidLayout.layout(hugeEdges) is MermaidResult.ParseError)
    }

    @Test
    fun `CodeSyntaxHighlighter classifies keywords strings comments numbers types and plain tokens across languages`() {
        val ktLine = """val count: Int = 42 // answer "ok""""
        val ktTokens = CodeSyntaxHighlighter.tokenizeLine(ktLine, "kotlin")
        assertEquals(ktLine, ktTokens.joinToString("") { ktLine.substring(it.start, it.end) })
        assertTrue(ktTokens.any { it.kind == SyntaxTokenKind.KEYWORD && ktLine.substring(it.start, it.end) == "val" })
        assertTrue(ktTokens.any { it.kind == SyntaxTokenKind.TYPE && ktLine.substring(it.start, it.end) == "Int" })
        assertTrue(ktTokens.any { it.kind == SyntaxTokenKind.NUMBER && ktLine.substring(it.start, it.end) == "42" })
        assertTrue(ktTokens.any { it.kind == SyntaxTokenKind.COMMENT && ktLine.substring(it.start, it.end).startsWith("//") })

        val pyLine = """def compute(x): return "hi" # note"""
        val pyTokens = CodeSyntaxHighlighter.tokenizeLine(pyLine, "python")
        assertEquals(pyLine, pyTokens.joinToString("") { pyLine.substring(it.start, it.end) })
        assertTrue(pyTokens.any { it.kind == SyntaxTokenKind.KEYWORD && pyLine.substring(it.start, it.end) == "def" })
        assertTrue(pyTokens.any { it.kind == SyntaxTokenKind.STRING && pyLine.substring(it.start, it.end) == "\"hi\"" })
        assertTrue(pyTokens.any { it.kind == SyntaxTokenKind.COMMENT && pyLine.substring(it.start, it.end).startsWith("#") })

        val sqlLine = "SELECT count FROM users WHERE id = 7 -- active"
        val sqlTokens = CodeSyntaxHighlighter.tokenizeLine(sqlLine, "sql")
        assertTrue(sqlTokens.any { it.kind == SyntaxTokenKind.KEYWORD && sqlLine.substring(it.start, it.end) == "SELECT" })
        assertTrue(sqlTokens.any { it.kind == SyntaxTokenKind.COMMENT && sqlLine.substring(it.start, it.end).startsWith("--") })

        assertEquals("kotlin", CodeSyntaxHighlighter.languageFromFileName("Main.kt"))
        assertEquals("swift", CodeSyntaxHighlighter.languageFromFileName("View.swift"))
        assertEquals("rust", CodeSyntaxHighlighter.languageFromFileName("lib.rs"))
        assertEquals("json", CodeSyntaxHighlighter.languageFromFileName("package.json"))
        assertEquals("yaml", CodeSyntaxHighlighter.languageFromFileName("ci.yml"))
        assertEquals("shell", CodeSyntaxHighlighter.languageFromFileName("deploy.sh"))
        assertEquals("sql", CodeSyntaxHighlighter.languageFromFileName("schema.sql"))
        assertFalse(CodeSyntaxHighlighter.tokenize("/* multi\nline */ val x = 1", "kotlin").isEmpty())
    }
}
