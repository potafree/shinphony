package net.potafree.shinphony.feature.terminal

import net.potafree.shinphony.core.models.terminal.TerminalCellPos
import net.potafree.shinphony.feature.terminal.bridge.TerminalHostModes
import net.potafree.shinphony.feature.terminal.input.TerminalGestureController
import net.potafree.shinphony.feature.terminal.links.TerminalBufferLinks
import net.potafree.shinphony.feature.terminal.links.TerminalLineRange
import net.potafree.shinphony.feature.terminal.links.TerminalLink
import net.potafree.shinphony.feature.terminal.links.TerminalLinkConfidence
import net.potafree.shinphony.feature.terminal.links.TerminalLinkKind
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class TerminalBufferLinksTest {

    @Test
    fun detectsHttpAndHttpsUrlsAndStripsUnbalancedTrailingPunctuation() {
        val line = "See https://example.com/docs_(v2)/guide.html). Also http://localhost:8080/health?ok=1, thanks!"
        val links = TerminalBufferLinks.linksInLine(line)
        assertEquals(2, links.size)

        val first = links[0]
        assertEquals(TerminalLinkKind.URL, first.kind)
        assertEquals("https://example.com/docs_(v2)/guide.html", first.url)
        assertEquals("https://example.com/docs_(v2)/guide.html", first.text)
        assertFalse(first.isFileLink)

        val second = links[1]
        assertEquals(TerminalLinkKind.URL, second.kind)
        assertEquals("http://localhost:8080/health?ok=1", second.url)
        assertEquals("http://localhost:8080/health?ok=1", second.copyText)
    }

    @Test
    fun preservesBalancedParenthesesInWikipediaStyleUrl() {
        val line = "Reference: (https://en.wikipedia.org/wiki/Terminal_(electronics))"
        val links = TerminalBufferLinks.linksInLine(line)
        assertEquals(1, links.size)
        assertEquals("https://en.wikipedia.org/wiki/Terminal_(electronics)", links[0].url)
    }

    @Test
    fun detectsFilePathsWithOptionalLineAndColumnAnchors() {
        val line = "Errors at src/Foo.kt:42, ./README.md, /var/log/app.log:10:5, and ~/notes.md#L12-L20."
        val links = TerminalBufferLinks.linksInLine(line)
        assertEquals(4, links.size)

        assertEquals("src/Foo.kt", links[0].filePath)
        assertEquals(TerminalLineRange(startLine = 42), links[0].lineRange)
        assertEquals(TerminalLinkKind.FILE_PATH, links[0].kind)
        assertTrue(links[0].isFileLink)
        assertEquals(TerminalLinkConfidence.HIGH, links[0].confidence)

        assertEquals("./README.md", links[1].filePath)
        assertNull(links[1].lineRange)

        assertEquals("/var/log/app.log", links[2].filePath)
        assertEquals(TerminalLineRange(startLine = 10, column = 5), links[2].lineRange)

        assertEquals("~/notes.md", links[3].filePath)
        assertEquals(TerminalLineRange(startLine = 12, endLine = 20), links[3].lineRange)
    }

    @Test
    fun rejectsProseRatiosGitRefsAndBareSchemes() {
        val line = "Branch origin/main ratio 3/4 sed s/a/b/g bare https:// done"
        val links = TerminalBufferLinks.linksInLine(line)
        assertTrue("Expected no links in prose line, got: $links", links.isEmpty())
    }

    @Test
    fun joinsWrappedContinuationRowsOnDemandForTappedUrl() {
        val bridge = FakeTerminalHostBridge(
            modes = TerminalHostModes(cols = 30, rows = 4),
            visibleRows = listOf(
                "Open https://example.com/long/",
                "path/to/resource?id=42 done",
                "plain line",
                "",
            ),
            wrappedContinuationRows = setOf(1),
        )

        val tappedFirst = TerminalBufferLinks.linkAt(TerminalCellPos(row = 0, col = 10), bridge)
        assertNotNull(tappedFirst)
        assertEquals("https://example.com/long/path/to/resource?id=42", tappedFirst!!.url)
        assertEquals(TerminalCellPos(row = 0, col = 5), tappedFirst.bufferStart)
        assertEquals(TerminalCellPos(row = 1, col = 22), tappedFirst.bufferEnd)

        val tappedWrappedTail = TerminalBufferLinks.linkAt(TerminalCellPos(row = 1, col = 6), bridge)
        assertNotNull(tappedWrappedTail)
        assertEquals("https://example.com/long/path/to/resource?id=42", tappedWrappedTail!!.url)

        val miss = TerminalBufferLinks.linkAt(TerminalCellPos(row = 2, col = 2), bridge)
        assertNull(miss)
    }

    @Test
    fun singleTapScansOnDemandAndInvokesLinkCallbackOnlyWhenTapped() {
        val bridge = FakeTerminalHostBridge(
            modes = TerminalHostModes(cols = 60, rows = 4),
            visibleRows = listOf(
                "Inspect src/Main.kt:99 for details",
                "dev % ",
            ),
            cursorPosition = TerminalCellPos(row = 1, col = 6),
        )
        val tappedLinks = mutableListOf<TerminalLink>()
        val gestures = TerminalGestureController(
            bridge = bridge,
            onLinkTapped = { tappedLinks.add(it) },
        )

        // Zero scans before any tap.
        assertEquals(0, bridge.visibleRowTextCalls)

        // Tap column 10 on row 0 ("src/Main.kt:99"): x = 10 * 18 + 2 = 182, y = 10
        val handled = gestures.onSingleTap(xPx = 182f, yPx = 10f)
        assertTrue(handled)
        assertEquals(1, tappedLinks.size)
        assertEquals("src/Main.kt", tappedLinks[0].filePath)
        assertEquals(TerminalLineRange(startLine = 99), tappedLinks[0].lineRange)
        assertTrue(bridge.visibleRowTextCalls > 0)
    }

    @Test
    fun round2_p2a_mapsWideCjkCellColumnsToExactUrlAndFileTarget() {
        // "文档 " occupies 5 visual cells: '文'(0..1), '档'(2..3), ' '(4).
        // "https://example.com/a" starts at visual cell 5 and ends at visual cell 26.
        val bridge = FakeTerminalHostBridge(
            modes = TerminalHostModes(cols = 60, rows = 2),
            visibleRows = listOf("文档 https://example.com/a 结束", ""),
        )
        // Tapping visual cell 24 ('/' in "/a") must resolve the URL, NOT miss past endCol!
        val linkAtTail = TerminalBufferLinks.linkAt(TerminalCellPos(row = 0, col = 24), bridge)
        assertNotNull("Expected URL when tapping cell 24 after wide CJK prefix", linkAtTail)
        assertEquals("https://example.com/a", linkAtTail!!.url)
        assertEquals(TerminalCellPos(row = 0, col = 5), linkAtTail.bufferStart)
        assertEquals(TerminalCellPos(row = 0, col = 26), linkAtTail.bufferEnd)
        // Tapping visual cell 3 ('档' second half) must NOT prematurely hit the URL!
        assertNull(TerminalBufferLinks.linkAt(TerminalCellPos(row = 0, col = 3), bridge))
    }
}
