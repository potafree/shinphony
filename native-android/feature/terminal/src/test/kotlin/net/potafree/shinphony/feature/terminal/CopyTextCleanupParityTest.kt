package net.potafree.shinphony.feature.terminal

import net.potafree.shinphony.core.models.terminal.CopyMode
import net.potafree.shinphony.core.models.terminal.TerminalCellPos
import net.potafree.shinphony.core.models.terminal.TerminalSelectionRange
import net.potafree.shinphony.feature.terminal.selection.AgentCopyReflow
import net.potafree.shinphony.feature.terminal.selection.CopiedRow
import net.potafree.shinphony.feature.terminal.selection.CopyTextCleanup
import net.potafree.shinphony.feature.terminal.ui.TerminalWorkspaceController
import org.junit.Assert.assertEquals
import org.junit.Test

class CopyTextCleanupParityTest {

    @Test
    fun stripsBoxDrawingBordersPromptGuttersAndTrailingWhitespaceWhileReflowingProse() {
        val raw = listOf(
            "┌────────────────────────────────────┐",
            "│ This is a wrapped paragraph inside │   ",
            "│ a terminal box that should unwrap  │",
            "│ cleanly without keeping borders.   │",
            "└────────────────────────────────────┘",
        ).joinToString("\n")

        val cleaned = CopyTextCleanup.cleanUpAndCopy(raw, cols = 40)
        assertEquals(
            "This is a wrapped paragraph inside a terminal box that should unwrap cleanly without keeping borders.",
            cleaned,
        )
    }

    @Test
    fun stripsThickAndLeftBarBordersAndPreservesBlankParagraphBreaks() {
        val raw = listOf(
            "┃ First paragraph wraps onto",
            "┃ the second line cleanly.",
            "┃",
            "▎ Second paragraph stays",
            "▎ separated by a blank line.",
        ).joinToString("\n")

        val cleaned = CopyTextCleanup.cleanUpAndCopy(raw, cols = 40)
        assertEquals(
            "First paragraph wraps onto the second line cleanly.\n\nSecond paragraph stays separated by a blank line.",
            cleaned,
        )
    }

    @Test
    fun preservesFencedCodeBlocksAndBulletListsWithoutCollapsingThem() {
        val raw = listOf(
            "Intro prose wrapped across",
            "two lines.",
            "",
            "- First bullet item",
            "- Second bullet item",
            "",
            "```kotlin",
            "val x = 1",
            "val y = 2",
            "```",
        ).joinToString("\n")

        val cleaned = CopyTextCleanup.cleanUpAndCopy(raw, cols = 60)
        assertEquals(
            listOf(
                "Intro prose wrapped across two lines.",
                "",
                "- First bullet item",
                "- Second bullet item",
                "",
                "```kotlin",
                "val x = 1",
                "val y = 2",
                "```",
            ).joinToString("\n"),
            cleaned,
        )
    }

    @Test
    fun agentReflowStripsLeadGutterAndRejoinsGreedyWrappedAgentOutput() {
        val rows = listOf(
            CopiedRow("⏺ The build completed cleanly and", softWraps = false),
            CopiedRow("  all unit tests passed on host.", softWraps = false),
            CopiedRow("  ▎ Quoted note that wraps onto", softWraps = false),
            CopiedRow("  ▎ the following terminal row.", softWraps = false),
        )
        val reflowed = AgentCopyReflow.reflow(rows, cols = 34)
        assertEquals(
            "The build completed cleanly and all unit tests passed on host.\nQuoted note that wraps onto the following terminal row.",
            reflowed,
        )
    }

    @Test
    fun workspaceControllerCleanCopyUsesSelectionCopyTextCleanup() {
        val boxOutput = listOf(
            "│ Hello wrapped",
            "│ world!",
        ).joinToString("\n")
        val copied = mutableListOf<String>()
        val bridge = FakeTerminalHostBridge(selectedTextProvider = { boxOutput })
        val controller = TerminalWorkspaceController(
            bridge = bridge,
            onCopyToClipboard = { copied.add(it) },
        )
        controller.updateSelection(TerminalSelectionRange(TerminalCellPos(0, 0), TerminalCellPos(1, 14)))

        val result = controller.performCopy(CopyMode.CLEAN_UP_AND_COPY)
        assertEquals("Hello wrapped world!", result)
        assertEquals("Hello wrapped world!", copied.last())
    }
}
