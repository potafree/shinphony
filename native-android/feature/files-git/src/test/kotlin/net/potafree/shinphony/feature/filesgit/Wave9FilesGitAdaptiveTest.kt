package net.potafree.shinphony.feature.filesgit

import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import org.junit.Assert.assertTrue
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import net.potafree.shinphony.core.files.RemoteEntryKind
import net.potafree.shinphony.core.files.RemoteFileEntry
import net.potafree.shinphony.core.git.*
import net.potafree.shinphony.design.compose.ShinTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "en-rUS-w1180dp-h820dp-land-mdpi")
@OptIn(ExperimentalTestApi::class)
class Wave9FilesGitAdaptiveTest {
    @get:Rule val compose = createComposeRule()

    private val entry = RemoteFileEntry("notes.txt", "/project/notes.txt", RemoteEntryKind.FILE, 200L, 420, 1795028760L)
    private val files = FilesBrowserUiState(currentPath = "/project", entries = listOf(entry))
    private val change = GitFileChange("notes.txt", " ", "M")
    private val commit = GitCommit("4b260569abcdef", "Example", "Today", "Update notes")
    private val git = GitWorkspaceUiState(repoRoot = "/project", status = GitStatusSummary(branch = "main", files = listOf(change)), recentCommits = listOf(commit))
    private val diff = GitDiffParser.parse("diff --git a/notes.txt b/notes.txt\n--- a/notes.txt\n+++ b/notes.txt\n@@ -1 +1 @@\n-old\n+new\n")
    private val monitor = HostMonitorUiState(snapshot = HostMonitorSnapshot(
        platform = HostMonitorPlatform.LINUX, hostname = "Example", platformDescription = "Linux",
        cores = 8, uptimeSeconds = 1000.0, load = HostMonitorLoad(1.0, 1.0, 1.0),
        cpuPercent = 38.0, memory = HostMonitorMemory(32000L, 22000L),
        network = HostMonitorNetwork("eth0", 1200.0, 200.0),
        disks = listOf(HostMonitorDisk("/", 48000L, 34000L, 14000L)),
        processes = emptyList(),
    ))

    @Composable
    private fun Files(state: FilesBrowserUiState, book: Boolean = false, select: (RemoteFileEntry) -> Unit = {}) {
        FilesBrowserSheet(state, {}, {}, {}, {}, {}, {}, select, {}, {}, {}, {}, {}, {}, {}, {}, {},
            modifier = Modifier.fillMaxSize(), bookHingeLeftDp = if (book) 408.dp else 0.dp, bookHingeWidthDp = if (book) 24.dp else 0.dp)
    }

    @Composable
    private fun Git(state: GitWorkspaceUiState, book: Boolean = false, select: (String) -> Unit = {}, tab: (GitWorkspaceTab) -> Unit = {}, history: (GitCommit) -> Unit = {}) {
        GitWorkspaceSheet(state, tab, {}, {}, {}, {}, {}, {}, select, {},
            onOpenCommitDetail = history, modifier = Modifier.fillMaxSize(), bookHingeLeftDp = if (book) 408.dp else 0.dp, bookHingeWidthDp = if (book) 24.dp else 0.dp)
    }

    @Composable
    private fun Monitor(book: Boolean = false) {
        HostMonitorSheet(monitor, {}, {}, {}, {}, {}, {}, modifier = Modifier.fillMaxSize(), bookHingeLeftDp = if (book) 408.dp else 0.dp, bookHingeWidthDp = if (book) 24.dp else 0.dp)
    }

    @Test fun filesListSurvivesSelection() {
        val state = mutableStateOf(files)
        compose.setContent { ShinTheme(dark = true) { Files(state.value) { state.value = files.copy(previewPath = it.path, previewText = "Notes") } } }
        compose.onNodeWithTag("files-entry-notes.txt").performClick()
        compose.onNodeWithTag("files-entry-notes.txt").assertIsDisplayed()
        compose.onNodeWithTag("file-editor-top-bar").assertIsDisplayed()
    }

    @Test fun gitListSurvivesDiffAndCommitSelection() {
        val state = mutableStateOf(git)
        compose.setContent { ShinTheme(dark = true) {
            Git(state.value, select = { state.value = git.copy(selectedTab = GitWorkspaceTab.DIFF, selectedDiffPath = it, diffDocument = diff) },
                tab = { state.value = git.copy(selectedTab = it) },
                history = { state.value = git.copy(selectedTab = GitWorkspaceTab.BRANCHES, selectedCommit = it, selectedCommitDiff = diff) })
        } }
        compose.onNodeWithTag("git-change-row-notes.txt").performClick()
        compose.onNodeWithTag("git-changes-list").assertIsDisplayed()
        compose.onNodeWithTag("git-detail-stage-button").assertIsDisplayed()
        compose.onNodeWithTag("git-tab-history").performClick()
        compose.onNodeWithTag("git-commit-${commit.shortHash}").performClick()
        compose.onNodeWithTag("git-branches-commits-list").assertIsDisplayed()
        compose.onNodeWithTag("git-commit-sheet-header").assertIsDisplayed()
    }

    @Test fun monitorCardsUseFourColumns() {
        compose.setContent { ShinTheme(dark = true) { Monitor() } }
        val cards = listOf("cpu", "memory", "network", "disk").map {
            compose.onNodeWithTag("monitor-$it-card").fetchSemanticsNode().boundsInRoot
        }
        cards.forEach { assertEquals(cards.first().top, it.top, 1f) }
        cards.zipWithNext().forEach { (left, right) -> org.junit.Assert.assertTrue(left.right <= right.left) }
    }

    @OptIn(ExperimentalTestApi::class)
    @Test fun secondaryClickOpensFilesContextMenu() {
        compose.setContent { ShinTheme(dark = true) { Files(files) } }
        compose.onNodeWithTag("files-entry-notes.txt").performMouseInput { click(button = MouseButton.Secondary) }
        compose.onNodeWithTag("files-row-menu-notes.txt").assertIsDisplayed()
    }

    @Test fun splitBreakpointsRespectAccessibilityAndBook() {
        assertTrue(!usesTwoPanes(699.dp, 1f, false))
        assertTrue(usesTwoPanes(700.dp, 1f, false))
        assertTrue(!usesTwoPanes(999.dp, 1.5f, false))
        assertTrue(usesTwoPanes(1000.dp, 1.5f, false))
        assertTrue(usesTwoPanes(650.dp, 2f, true))
        assertTrue(hasBookHinge(840.dp, 408.dp, 24.dp))
        assertTrue(!hasBookHinge(840.dp, 830.dp, 24.dp))
    }

    private fun assertBookPanes(leftTag: String, rightTag: String) {
        val left = compose.onNodeWithTag(leftTag).fetchSemanticsNode().boundsInRoot
        val right = compose.onNodeWithTag(rightTag).fetchSemanticsNode().boundsInRoot
        val hinge = compose.onNodeWithTag("files-git-pane-divider").fetchSemanticsNode().boundsInRoot
        assertEquals(408f, hinge.left, 1f)
        assertEquals(432f, hinge.right, 1f)
        assertTrue(left.right <= hinge.left)
        assertTrue(right.left >= hinge.right)
        val interactive = compose.onAllNodes(hasClickAction() or hasScrollAction(), useUnmergedTree = true).fetchSemanticsNodes()
        interactive.forEach { node ->
            val b = node.boundsInRoot
            assertTrue("Interactive node overlaps hinge: $node", b.right <= hinge.left || b.left >= hinge.right)
        }
    }

    @Config(qualifiers = "en-rUS-w840dp-h700dp-land-mdpi")
    @Test fun filesBookPanesExcludeHinge() {
        compose.setContent { ShinTheme(dark = true) { Files(files.copy(previewPath = entry.path, previewText = "Notes"), book = true) } }
        assertBookPanes("files-browser-sheet", "files-detail-pane")
    }

    @Config(qualifiers = "en-rUS-w840dp-h700dp-land-mdpi")
    @Test fun gitBookPanesExcludeHinge() {
        compose.setContent { ShinTheme(dark = true) { Git(git.copy(selectedTab = GitWorkspaceTab.DIFF, selectedDiffPath = change.path, diffDocument = diff), book = true) } }
        assertBookPanes("git-workspace-sheet", "git-detail-pane")
    }

    @Config(qualifiers = "en-rUS-w840dp-h700dp-land-mdpi")
    @Test fun monitorBookPanesExcludeHinge() {
        compose.setContent { ShinTheme(dark = true) { Monitor(book = true) } }
        assertBookPanes("monitor-cards-list", "monitor-right-pane")
        listOf("identity", "cpu", "memory").forEach {
            assertTrue(compose.onNodeWithTag("monitor-$it-card").fetchSemanticsNode().boundsInRoot.right <= 408f)
        }
        listOf("network", "disk").forEach {
            assertTrue(compose.onNodeWithTag("monitor-$it-card").fetchSemanticsNode().boundsInRoot.left >= 432f)
        }
    }

    @Test fun secondaryClickOpensGitChangeMenu() {
        compose.setContent { ShinTheme(dark = true) { Git(git) } }
        compose.onNodeWithTag("git-change-row-notes.txt").performMouseInput { click(button = MouseButton.Secondary) }
        compose.onNodeWithTag("git-change-menu-notes.txt").assertIsDisplayed()
    }

    @Test fun secondaryClickOpensCommitMenu() {
        compose.setContent { ShinTheme(dark = true) { Git(git.copy(selectedTab = GitWorkspaceTab.BRANCHES)) } }
        compose.onNodeWithTag("git-commit-${commit.shortHash}").performMouseInput { click(button = MouseButton.Secondary) }
        compose.onNodeWithTag("git-context-copy-hash-${commit.shortHash}").assertIsDisplayed()
    }

    @Test fun secondaryClickOpensHunkMenu() {
        compose.setContent { ShinTheme(dark = true) { Git(git.copy(selectedTab = GitWorkspaceTab.DIFF, selectedDiffPath = change.path, diffDocument = diff)) } }
        compose.onNodeWithTag("git-diff-hunk-0-notes.txt").performMouseInput { click(button = MouseButton.Secondary) }
        compose.onNodeWithTag("git-diff-copy-hunk-0-notes.txt").assertIsDisplayed()
    }
}
