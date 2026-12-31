package net.potafree.shinphony.feature.filesgit

import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.unit.dp
import net.potafree.shinphony.core.files.UploadCapsuleState
import net.potafree.shinphony.core.files.UploadPhase
import net.potafree.shinphony.core.models.HerdrHelperNode
import net.potafree.shinphony.core.models.SessionState
import net.potafree.shinphony.design.compose.ShinTheme
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

internal val sampleHelpers = listOf(
    HerdrHelperNode("review", "Review", "t12", status = SessionState.WORKING,
        role = "Reviewer", lastMessage = "Checking acceptance criteria",
        transcriptPreview = "Reviewing the change set.\nAll host checks passed."),
    HerdrHelperNode("render", "Render checks", "t13", parentId = "review",
        status = SessionState.NEEDS_YOU, role = "Tester", lastMessage = "Ready for visual review",
        transcriptPreview = "Captured light and dark scenes.\nWaiting for your review."),
    HerdrHelperNode("docs", "Documentation", "t14", status = SessionState.IDLE,
        role = "Writer", lastMessage = "Acceptance notes are ready"),
)

internal val sampleHistoryChunk = """
    terminal output
    <hc from="t12 Review" to="t10" kind="message">Updated the acceptance checklist.</hc>
    <hc from='t13 Tester' to='t10' kind='question' timestamp='1798559940000'>Can you review the tablet layout before we finalize the acceptance notes? Please check both themes, selection continuity, the transcript preview and the spacing around the Book hinge.</hc>
    <hc from="t12 Review" to="t10" kind="report" timestamp="1798560000000">All checks passed &amp; screenshots are ready.</hc>
""".trimIndent()

internal val sampleUpload = UploadCapsuleState("batch", UploadPhase.UPLOADING, 2,
    currentFileIndex = 1, currentFileName = "acceptance.zip", sentBytes = 524288, totalBytes = 1048576)

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-port-mdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class Wave11HelpersAndHistoryTest {
    @get:Rule val compose = createComposeRule()

    @Test fun helperTreeIndentationAndCompactNavigation() {
        var selected: HerdrHelperNode? = null
        var jumped: HerdrHelperNode? = null
        var sent: Pair<HerdrHelperNode, String>? = null
        compose.setContent { ShinTheme(dark = true) {
            HerdrHelpersSheet(sampleHelpers, onSelect = { selected = it },
                onJumpToSession = { jumped = it },
                onSendMessage = { node, text -> sent = node to text; true })
        } }
        val root = compose.onNodeWithTag("herdr-helper-review").fetchSemanticsNode().boundsInRoot
        val child = compose.onNodeWithTag("herdr-helper-render").fetchSemanticsNode().boundsInRoot
        assertTrue(child.left > root.left)
        compose.onNodeWithTag("herdr-helper-render").performClick()
        assertEquals(sampleHelpers[1], selected)
        compose.onNodeWithTag("herdr-transcript-pane").assertIsDisplayed()
        compose.onNodeWithTag("herdr-helper-tree").assertDoesNotExist()
        compose.onNodeWithTag("herdr-jump").performClick()
        assertEquals(sampleHelpers[1], jumped)
        compose.onNodeWithTag("herdr-message-input").performTextInput("Looks good")
        compose.onNodeWithTag("herdr-send").performClick()
        assertEquals(sampleHelpers[1] to "Looks good", sent)
        compose.onNodeWithTag("herdr-back").performClick()
        compose.onNodeWithTag("herdr-helper-tree").assertIsDisplayed()
    }

    @Test fun emptyHelperTree() {
        compose.setContent { ShinTheme(dark = false) { HerdrHelpersSheet(emptyList()) } }
        compose.onNodeWithTag("herdr-empty").assertIsDisplayed()
    }

    @Config(qualifiers = "en-rUS-w1180dp-h820dp-land-mdpi")
    @Test fun tabletSelectionAndLiveTranscript() {
        val nodes = mutableStateOf(sampleHelpers)
        compose.setContent { ShinTheme(dark = false) { HerdrHelpersSheet(nodes.value) } }
        compose.onNodeWithTag("herdr-helper-tree").assertIsDisplayed()
        compose.onNodeWithTag("herdr-helper-render").performClick()
        compose.onNodeWithTag("herdr-helper-tree").assertIsDisplayed()
        compose.onNodeWithTag("herdr-transcript-pane").assertIsDisplayed()
        nodes.value = sampleHelpers.map { if (it.id == "render") it.copy(transcriptPreview = "New output") else it }
        compose.onNodeWithText("New output").assertIsDisplayed()
    }

    @Config(qualifiers = "en-rUS-w840dp-h700dp-land-mdpi")
    @Test fun bookHelperPanesExcludeHinge() {
        compose.setContent { ShinTheme(dark = true) {
            HerdrHelpersSheet(sampleHelpers, initialSelectionId = "render",
                bookHingeLeftDp = 408.dp, bookHingeWidthDp = 24.dp)
        } }
        assertTrue(compose.onNodeWithTag("herdr-helper-tree").fetchSemanticsNode().boundsInRoot.right <= 408f)
        assertTrue(compose.onNodeWithTag("herdr-transcript-pane").fetchSemanticsNode().boundsInRoot.left >= 432f)
        assertNoHingeIntersection()
    }

    @Test fun chronologicalHcReadIsNormalizedNewestFirst() {
        val chunk = "<hc from='t12'>Old</hc>\n<hc from='t12'>New</hc>"
        assertEquals(listOf("New", "Old"), parseHcHistoryChunk(chunk).map { it.cleanedText })
    }

    @Test fun parseHistoryUsesHcDocumentAndCleanBody() {
        val entries = parseHcHistoryChunk(sampleHistoryChunk)
        assertEquals(3, entries.size)
        assertEquals("Review (t12)", entries[0].sender)
        assertEquals("t10", entries[0].recipient)
        assertEquals("report", entries[0].kind)
        assertEquals(1798560000000L, entries[0].timestampMs)
        assertEquals("All checks passed & screenshots are ready.", entries[0].cleanedText)
        assertEquals(3, entries.map { it.id }.distinct().size)
        assertEquals(entries, parseHcHistoryChunk(sampleHistoryChunk))
        assertTrue(parseHcHistoryChunk("ordinary terminal output").isEmpty())
        assertTrue(parseHcHistoryChunk("`<hc from='t12'>literal</hc>`").isEmpty())
        val escaped = parseHcHistoryChunk("<hc from='t12' to='a > b'>\u001b[31m&amp;lt;\u001b[0m</hc>").single()
        assertEquals("a > b", escaped.recipient)
        assertEquals("&lt;", escaped.cleanedText)
        val duplicate = parseHcHistoryChunk("<hc from='t12'/> <hc from='t12'/>")
        assertEquals(2, duplicate.size)
        assertEquals("", duplicate[0].cleanedText)
        assertNotEquals(duplicate[0].id, duplicate[1].id)
        assertTrue(parseHcHistoryChunk("<hc from='t12'>incomplete").isEmpty())
    }

    @Test fun historyFilterExpansionCopyAndPagination() {
        val entries = parseHcHistoryChunk(sampleHistoryChunk)
        val data = mutableStateOf(entries)
        val loading = mutableStateOf(false)
        var loads = 0
        var copied = ""
        compose.setContent { ShinTheme(dark = false) {
            HcHistorySheet(data.value, hasMore = true, isLoadingOlder = loading.value,
                onLoadOlder = { loads++; loading.value = true }, onCopyClean = { copied = it })
        } }
        compose.onNodeWithTag("hc-filter-Tester (t13)").performClick()
        compose.onNodeWithTag("hc-entry-${entries[0].id}").assertDoesNotExist()
        compose.onNodeWithTag("hc-entry-${entries[1].id}").assertIsDisplayed()
        val collapsed = compose.onNodeWithTag("hc-entry-${entries[1].id}").fetchSemanticsNode().boundsInRoot.height
        compose.onNodeWithTag("hc-expand-${entries[1].id}").performClick()
        assertTrue(compose.onNodeWithTag("hc-entry-${entries[1].id}").fetchSemanticsNode().boundsInRoot.height > collapsed)
        compose.onNodeWithTag("hc-expand-${entries[1].id}").assertIsSelected()
        compose.onNodeWithTag("hc-copy-${entries[1].id}").performClick()
        assertEquals(entries[1].cleanedText, copied)
        compose.onNodeWithTag("hc-load-older").performClick()
        assertEquals(1, loads)
        compose.onNodeWithTag("hc-load-older").assertIsNotEnabled()
        data.value = entries + parseHcHistoryChunk("<hc from='t13 Tester'>Earlier message</hc>")
        loading.value = false
        compose.onNodeWithText("Earlier message").assertIsDisplayed()
        compose.onNodeWithTag("hc-load-older").assertIsEnabled()
        compose.onNodeWithTag("hc-filter-all").performClick()
        compose.onNodeWithTag("hc-entry-${entries[0].id}").assertIsDisplayed()
    }

    @Config(qualifiers = "en-rUS-w1180dp-h820dp-land-mdpi")
    @Test fun historyReadableWidth() {
        compose.setContent { ShinTheme(dark = true) { HcHistorySheet(parseHcHistoryChunk(sampleHistoryChunk)) } }
        val bounds = compose.onNodeWithTag("hc-history-sheet").fetchSemanticsNode().boundsInRoot
        assertTrue(bounds.width <= 640f)
        assertEquals(590f, bounds.center.x, 1f)
    }

    @Config(qualifiers = "en-rUS-w840dp-h700dp-land-mdpi")
    @Test fun historyBookExcludesHinge() {
        compose.setContent { ShinTheme(dark = true) {
            HcHistorySheet(parseHcHistoryChunk(sampleHistoryChunk), hasMore = true,
                bookHingeLeftDp = 408.dp, bookHingeWidthDp = 24.dp)
        } }
        assertNoHingeIntersection()
    }

    @Config(qualifiers = "en-rUS-w840dp-h700dp-land-mdpi")
    @Test fun uploadCapsuleAnchorsInWidestBookPane() {
        val hinge = mutableStateOf(408.dp)
        compose.setContent { ShinTheme(dark = true) {
            UploadCapsuleView(sampleUpload, {}, {}, bookHingeLeftDp = hinge.value,
                bookHingeWidthDp = 24.dp)
        } }
        assertTrue(compose.onNodeWithTag("upload-capsule").fetchSemanticsNode().boundsInRoot.right <= 408f)
        hinge.value = 300.dp
        assertTrue(compose.onNodeWithTag("upload-capsule").fetchSemanticsNode().boundsInRoot.left >= 324f)
        hinge.value = 408.dp
        assertNoHingeIntersection()
    }

    private fun assertNoHingeIntersection() {
        compose.onAllNodes(hasClickAction() or hasScrollAction() or hasSetTextAction(), useUnmergedTree = true)
            .fetchSemanticsNodes().forEach { node ->
                val bounds = node.boundsInRoot
                assertTrue("Hinge intersection: $node", bounds.right <= 408f || bounds.left >= 432f)
            }
    }
}
