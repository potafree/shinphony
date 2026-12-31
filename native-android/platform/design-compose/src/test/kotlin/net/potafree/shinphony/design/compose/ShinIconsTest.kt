package net.potafree.shinphony.design.compose

import androidx.compose.ui.graphics.vector.VectorGroup
import androidx.compose.ui.graphics.vector.VectorNode
import androidx.compose.ui.graphics.vector.VectorPath
import androidx.compose.ui.unit.dp
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class ShinIconsTest {

    @Test
    fun registryContainsAtLeast36ValidIcons() {
        val all = ShinIcons.all
        assertTrue("Expected at least 36 icons, got ${all.size}", all.size >= 36)

        all.forEach { (name, icon) ->
            assertEquals("$name defaultWidth", 24.dp, icon.defaultWidth)
            assertEquals("$name defaultHeight", 24.dp, icon.defaultHeight)
            assertEquals("$name viewportWidth", 24f, icon.viewportWidth, 0.001f)
            assertEquals("$name viewportHeight", 24f, icon.viewportHeight, 0.001f)
            val pathCount = countNonEmptyPaths(icon.root)
            assertTrue("$name must contain at least one non-empty path", pathCount > 0)
        }
    }

    @Test
    fun allRequiredDomainIconsExist() {
        val required = listOf(
            ShinIcons.Back,
            ShinIcons.ChevronRight,
            ShinIcons.ChevronDown,
            ShinIcons.ChevronUpDown,
            ShinIcons.Close,
            ShinIcons.More,
            ShinIcons.Plus,
            ShinIcons.Search,
            ShinIcons.Check,
            ShinIcons.Refresh,
            ShinIcons.Settings,
            ShinIcons.Sliders,
            ShinIcons.Computer,
            ShinIcons.Terminal,
            ShinIcons.RemoteScreen,
            ShinIcons.Folder,
            ShinIcons.GitBranch,
            ShinIcons.Activity,
            ShinIcons.Edit,
            ShinIcons.Trash,
            ShinIcons.QrCode,
            ShinIcons.Link,
            ShinIcons.Shield,
            ShinIcons.Key,
            ShinIcons.Bell,
            ShinIcons.Warning,
            ShinIcons.Info,
            ShinIcons.Keyboard,
            ShinIcons.Mic,
            ShinIcons.Paperclip,
            ShinIcons.Copy,
            ShinIcons.Paste,
            ShinIcons.Layers,
            ShinIcons.MessageSquare,
            ShinIcons.Sparkle,
            ShinIcons.CircleDot,
            ShinIcons.ArrowUp,
            ShinIcons.ArrowDown,
            ShinIcons.ArrowLeft,
            ShinIcons.ArrowRight,
            ShinIcons.CornerDownLeft,
            ShinIcons.Touchpad,
            ShinIcons.Hand,
            ShinIcons.Maximize,
            ShinIcons.Eye,
            ShinIcons.FileText,
            ShinIcons.Code,
            ShinIcons.Image,
            ShinIcons.Globe,
            ShinIcons.Sun,
            ShinIcons.Moon,
            ShinIcons.Lock,
            ShinIcons.Disconnect,
        )
        assertTrue(required.size >= 36)
        assertEquals(required.size, required.map { it.name }.toSet().size)
    }

    private fun countNonEmptyPaths(node: VectorNode): Int = when (node) {
        is VectorPath -> if (node.pathData.isNotEmpty()) 1 else 0
        is VectorGroup -> (0 until node.size).sumOf { countNonEmptyPaths(node[it]) }
    }
}
