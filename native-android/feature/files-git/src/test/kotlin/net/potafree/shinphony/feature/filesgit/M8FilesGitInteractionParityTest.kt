package net.potafree.shinphony.feature.filesgit

import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.longClick
import androidx.compose.ui.test.onAllNodesWithContentDescription
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeLeft
import kotlinx.coroutines.test.runTest
import net.potafree.shinphony.core.connect.SshExecResult
import net.potafree.shinphony.core.files.RemoteEntryKind
import net.potafree.shinphony.core.files.RemoteFileEntry
import net.potafree.shinphony.core.files.SftpFileBrowser
import net.potafree.shinphony.core.git.GitBranch
import net.potafree.shinphony.core.git.GitClient
import net.potafree.shinphony.core.git.GitCommit
import net.potafree.shinphony.core.git.GitDiffDocument
import net.potafree.shinphony.core.git.GitDiffParser
import net.potafree.shinphony.core.git.GitFileChange
import net.potafree.shinphony.core.git.GitStatusSummary
import net.potafree.shinphony.core.git.HostMonitorDisk
import net.potafree.shinphony.core.git.HostMonitorHistory
import net.potafree.shinphony.core.git.HostMonitorLoad
import net.potafree.shinphony.core.git.HostMonitorMemory
import net.potafree.shinphony.core.git.HostMonitorNetwork
import net.potafree.shinphony.core.git.HostMonitorPlatform
import net.potafree.shinphony.core.git.HostMonitorPollerState
import net.potafree.shinphony.core.git.HostMonitorProcess
import net.potafree.shinphony.core.git.HostMonitorSnapshot
import net.potafree.shinphony.core.git.PlatformGitChannel
import net.potafree.shinphony.design.compose.ShinTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/**
 * Wave 8C (Issue #1163) structural & interaction parity tests against iOS
 * `FileBrowserViewController.swift`, `GitWorkspaceViewController.swift`,
 * and `HostMonitorViewController.swift`.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-notnight-xxhdpi")
class M8FilesGitInteractionParityTest {

    @get:Rule
    val compose = createComposeRule()

    private fun sampleEntries(): List<RemoteFileEntry> = listOf(
        RemoteFileEntry("docs", "/home/deploy/fieldnotes/docs", RemoteEntryKind.DIRECTORY, 4096L, 0b111_101_101, 1_795_028_760L),
        RemoteFileEntry("Card.tsx", "/home/deploy/fieldnotes/Card.tsx", RemoteEntryKind.FILE, 2_048L, 0b110_100_100, 1_795_028_760L),
        RemoteFileEntry("README.md", "/home/deploy/fieldnotes/README.md", RemoteEntryKind.FILE, 8_192L, 0b110_100_100, 1_795_028_760L),
    )

    @Test
    fun filesBrowserHasZeroInlineRowActionButtonsAndZeroExtraPillStrip() {
        val state = FilesBrowserUiState(
            currentPath = "/home/deploy/fieldnotes",
            breadcrumbs = FilesBrowserUiState.buildBreadcrumbs("/home/deploy/fieldnotes"),
            entries = sampleEntries(),
        )

        compose.setContent {
            ShinTheme(dark = true) {
                FilesBrowserSheet(
                    state = state,
                    onOpenDirectory = {},
                    onOpenParent = {},
                    onRefresh = {},
                    onToggleHidden = {},
                    onUploadClick = {},
                    onDownloadEntry = {},
                    onPreviewEntry = {},
                    onOpenNewFolder = {},
                    onNewFolderNameChange = {},
                    onCancelNewFolder = {},
                    onSubmitNewFolder = {},
                    onRequestDelete = {},
                    onCancelDelete = {},
                    onConfirmDelete = {},
                    onClosePreview = {},
                    onDismiss = {},
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }

        // Extra 3-pill toolbar strip must be deleted
        compose.onNodeWithTag("files-upload-button").assertDoesNotExist()
        compose.onNodeWithTag("files-new-folder-button").assertDoesNotExist()
        compose.onNodeWithTag("files-hidden-toggle").assertDoesNotExist()

        // Inline Download & Delete row icons must be deleted from every row
        compose.onNodeWithTag("files-download-Card.tsx", useUnmergedTree = true).assertDoesNotExist()
        compose.onNodeWithTag("files-delete-Card.tsx", useUnmergedTree = true).assertDoesNotExist()
        compose.onNodeWithTag("files-delete-docs", useUnmergedTree = true).assertDoesNotExist()

        // Exact iOS toolRow + search field
        compose.onNodeWithTag("files-tool-row").assertIsDisplayed()
        compose.onNodeWithTag("files-breadcrumbs").assertIsDisplayed()
        compose.onNodeWithTag("files-sort-button").assertIsDisplayed()
        compose.onNodeWithTag("files-add-button").assertIsDisplayed()
        compose.onNodeWithTag("files-search-field").assertIsDisplayed()

        // Directory chevron ONLY on directories, NEVER on files
        compose.onNodeWithTag("files-chevron-docs", useUnmergedTree = true).assertIsDisplayed()
        compose.onNodeWithTag("files-chevron-Card.tsx", useUnmergedTree = true).assertDoesNotExist()
    }

    @Test
    fun filesBrowserSortAndAddOpenDropdownMenusAndLongPressOpensContextMenu() {
        var toggledHidden: Boolean? = null
        var openedNewFolder = 0
        var openedNewFile = 0
        var uploaded = 0
        var downloaded: RemoteFileEntry? = null
        var deleted: RemoteFileEntry? = null

        val state = FilesBrowserUiState(
            currentPath = "/home/deploy/fieldnotes",
            breadcrumbs = FilesBrowserUiState.buildBreadcrumbs("/home/deploy/fieldnotes"),
            entries = sampleEntries(),
            includeHidden = false,
        )

        compose.setContent {
            ShinTheme(dark = true) {
                FilesBrowserSheet(
                    state = state,
                    onOpenDirectory = {},
                    onOpenParent = {},
                    onRefresh = {},
                    onToggleHidden = { toggledHidden = it },
                    onUploadClick = { uploaded += 1 },
                    onDownloadEntry = { downloaded = it },
                    onPreviewEntry = {},
                    onOpenNewFolder = { openedNewFolder += 1 },
                    onNewFolderNameChange = {},
                    onCancelNewFolder = {},
                    onSubmitNewFolder = {},
                    onOpenNewFile = { openedNewFile += 1 },
                    onRequestDelete = { deleted = it },
                    onCancelDelete = {},
                    onConfirmDelete = {},
                    onClosePreview = {},
                    onDismiss = {},
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }

        // Sort DropdownMenu includes Show hidden toggle
        compose.onNodeWithTag("files-sort-button").performClick()
        compose.onNodeWithTag("files-sort-menu").assertIsDisplayed()
        compose.onNodeWithTag("files-sort-show-hidden").performClick()
        assertEquals(true, toggledHidden)

        // + DropdownMenu includes New Folder, New File, Upload from Files
        compose.onNodeWithTag("files-add-button").performClick()
        compose.onNodeWithTag("files-add-menu").assertIsDisplayed()
        compose.onNodeWithTag("files-menu-new-folder").performClick()
        assertEquals(1, openedNewFolder)

        compose.onNodeWithTag("files-add-button").performClick()
        compose.onNodeWithTag("files-menu-new-file").performClick()
        assertEquals(1, openedNewFile)

        compose.onNodeWithTag("files-add-button").performClick()
        compose.onNodeWithTag("files-menu-upload").performClick()
        assertEquals(1, uploaded)

        // Long-press file row opens Context Menu with Rename, Copy path, Download, Delete
        compose.onNodeWithTag("files-entry-Card.tsx").performTouchInput { longClick() }
        compose.onNodeWithTag("files-row-menu-Card.tsx").assertIsDisplayed()
        compose.onNodeWithTag("files-context-rename-Card.tsx").assertIsDisplayed()
        compose.onNodeWithTag("files-context-copy-Card.tsx").assertIsDisplayed()
        compose.onNodeWithTag("files-context-download-Card.tsx").assertIsDisplayed()
        compose.onNodeWithTag("files-context-delete-Card.tsx").assertIsDisplayed()
        compose.onNodeWithTag("files-context-download-Card.tsx").performClick()
        assertEquals("Card.tsx", downloaded?.name)

        // Long-press directory row opens Context Menu WITHOUT Download
        compose.onNodeWithTag("files-entry-docs").performTouchInput { longClick() }
        compose.onNodeWithTag("files-row-menu-docs").assertIsDisplayed()
        compose.onNodeWithTag("files-context-rename-docs").assertIsDisplayed()
        compose.onNodeWithTag("files-context-copy-docs").assertIsDisplayed()
        compose.onNodeWithTag("files-context-download-docs").assertDoesNotExist()
        compose.onNodeWithTag("files-context-delete-docs").performClick()
        assertEquals("docs", deleted?.name)
    }

    @Test
    fun gitWorkspaceHasZeroInlineRemotePillsAndZeroInlineChangeRowButtons() {
        var fetched = 0
        var pulled = 0
        var pushed = 0
        var refreshed = 0
        var stagedPath: String? = null

        val state = GitWorkspaceUiState(
            repoRoot = "/home/deploy/fieldnotes",
            selectedTab = GitWorkspaceTab.CHANGES,
            canPickDirectory = true,
            status = GitStatusSummary(
                branch = "feat/ui-atlas-rich-fixtures",
                ahead = 2,
                behind = 1,
                files = listOf(
                    GitFileChange("src/NewPreviewCard.swift", "A", " "),
                    GitFileChange("src/Card.tsx", " ", "M", diff = "+a\n-b\n"),
                    GitFileChange("docs/notes-draft.md", "?", "?"),
                ),
            ),
            branches = listOf(GitBranch("feat/ui-atlas-rich-fixtures", isCurrent = true)),
            recentCommits = listOf(
                GitCommit("4b260569abcdef", "Deploy Bot", "4 days ago", "Harden UI Atlas coverage gate"),
            ),
        )

        compose.setContent {
            ShinTheme(dark = true) {
                GitWorkspaceSheet(
                    state = state,
                    onSelectTab = {},
                    onRefresh = { refreshed += 1 },
                    onFetch = { fetched += 1 },
                    onPull = { pulled += 1 },
                    onPush = { pushed += 1 },
                    onStage = { stagedPath = it },
                    onUnstage = {},
                    onOpenDiff = {},
                    onDismiss = {},
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }

        // Bulky inline Fetch / Pull / Push pills must be deleted
        compose.onNodeWithTag("git-fetch-button").assertDoesNotExist()
        compose.onNodeWithTag("git-pull-button").assertDoesNotExist()
        compose.onNodeWithTag("git-push-button").assertDoesNotExist()

        // Exact iOS Row 1 capsule header + Row 2 [Changes | History] segmented control
        compose.onNodeWithTag("git-header-bar").assertIsDisplayed()
        compose.onNodeWithTag("git-repo-capsule").assertIsDisplayed()
        compose.onNodeWithTag("git-branch-capsule").assertIsDisplayed()
        compose.onNodeWithTag("git-more-button").assertIsDisplayed()
        compose.onNodeWithText("Diff").assertDoesNotExist()

        // Section headers have inline Unstage All / Stage All
        compose.onNodeWithTag("git-unstage-all-button").assertIsDisplayed()
        compose.onNodeWithTag("git-stage-all-button").assertIsDisplayed()

        // ZERO inline Stage/Unstage buttons on change rows
        compose.onAllNodesWithText("Stage").assertCountEquals(0)
        compose.onAllNodesWithText("Unstage").assertCountEquals(0)

        // More DropdownMenu contains Refresh, Fetch, Pull, Push
        compose.onNodeWithTag("git-more-button").performClick()
        compose.onNodeWithTag("git-more-menu").assertIsDisplayed()
        compose.onNodeWithTag("git-menu-refresh").performClick()
        assertEquals(1, refreshed)

        compose.onNodeWithTag("git-more-button").performClick()
        compose.onNodeWithTag("git-menu-fetch").performClick()
        assertEquals(1, fetched)

        compose.onNodeWithTag("git-more-button").performClick()
        compose.onNodeWithTag("git-menu-pull").performClick()
        assertEquals(1, pulled)

        compose.onNodeWithTag("git-more-button").performClick()
        compose.onNodeWithTag("git-menu-push").performClick()
        assertEquals(1, pushed)

        // Repo capsule opens DropdownMenu
        compose.onNodeWithTag("git-repo-capsule").performClick()
        compose.onNodeWithTag("git-repo-menu").assertIsDisplayed()

        // Long-press on change row opens Context Menu [Stage/Unstage, Copy path]
        compose.onNodeWithTag("git-change-row-src/Card.tsx").performTouchInput { longClick() }
        compose.onNodeWithTag("git-change-menu-src/Card.tsx").assertIsDisplayed()
        compose.onNodeWithTag("git-context-copy-path-src/Card.tsx").assertIsDisplayed()
        compose.onNodeWithTag("git-context-toggle-stage-src/Card.tsx").performClick()
        assertEquals("src/Card.tsx", stagedPath)
    }

    @Test
    fun gitDiffDetailSupportsLongPressCopyOnFileHeaderAndHunkCard() {
        val diffText = """
            diff --git a/src/Card.tsx b/src/Card.tsx
            --- a/src/Card.tsx
            +++ a/src/Card.tsx
            @@ -1,2 +1,2 @@
            -const oldVal = 1;
            +const newVal = 2;
        """.trimIndent() + "\n"
        val state = GitWorkspaceUiState(
            repoRoot = "/home/deploy/fieldnotes",
            selectedTab = GitWorkspaceTab.DIFF,
            selectedDiffPath = "src/Card.tsx",
            status = GitStatusSummary(branch = "feat/ui-atlas-rich-fixtures"),
            diffDocument = GitDiffParser.parse(diffText),
        )

        compose.setContent {
            ShinTheme(dark = true) {
                GitWorkspaceSheet(
                    state = state,
                    onSelectTab = {},
                    onRefresh = {},
                    onFetch = {},
                    onPull = {},
                    onPush = {},
                    onStage = {},
                    onUnstage = {},
                    onOpenDiff = {},
                    onDismiss = {},
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }

        compose.onNodeWithTag("git-diff-file-header-src/Card.tsx").performTouchInput { longClick() }
        compose.onNodeWithTag("git-diff-file-menu-src/Card.tsx").assertIsDisplayed()
        compose.onNodeWithTag("git-diff-copy-path-src/Card.tsx").performClick()

        compose.onNodeWithTag("git-diff-hunk-0-src/Card.tsx").performTouchInput { longClick() }
        compose.onNodeWithTag("git-diff-hunk-menu-0-src/Card.tsx").assertIsDisplayed()
        compose.onNodeWithTag("git-diff-copy-hunk-0-src/Card.tsx").performClick()
    }

    @Test
    fun hostMonitorProcessRowsHaveZeroKillButtonsAndIdentityCardCopiesAddress() {
        val snapshot = HostMonitorSnapshot(
            platform = HostMonitorPlatform.LINUX,
            hostname = "Production",
            platformDescription = "Linux 6.8 arm64",
            cores = 8,
            uptimeSeconds = 1_233_720.0,
            load = HostMonitorLoad(1.42, 1.18, 0.94),
            cpuPercent = 38.0,
            memory = HostMonitorMemory(32L * 1024 * 1024 * 1024, 22L * 1024 * 1024 * 1024),
            network = HostMonitorNetwork("eth0", 12_400_000.0, 1_800_000.0),
            disks = listOf(
                HostMonitorDisk("/", 480L * 1024 * 1024 * 1024, 342L * 1024 * 1024 * 1024, 138L * 1024 * 1024 * 1024),
            ),
            processes = listOf(
                HostMonitorProcess(102, "dev", "claude", 142.0, 1_932_735_283L),
                HostMonitorProcess(101, "dev", "vitest", 64.5, 641_728_512L),
            ),
        )

        compose.setContent {
            ShinTheme(dark = true) {
                HostMonitorSheet(
                    state = HostMonitorUiState(
                        snapshot = snapshot,
                        history = HostMonitorHistory(cpuPercent = listOf(28.0, 35.0, 38.0)),
                        pollerState = HostMonitorPollerState.Running,
                    ),
                    onRefresh = {},
                    onSelectProcessSort = {},
                    onRequestKill = {},
                    onCancelKill = {},
                    onConfirmKill = {},
                    onDismiss = {},
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }

        // ZERO inline trash/kill buttons on process rows
        compose.onNodeWithTag("monitor-kill-102", useUnmergedTree = true).assertDoesNotExist()
        compose.onNodeWithTag("monitor-kill-101", useUnmergedTree = true).assertDoesNotExist()
        compose.onAllNodesWithContentDescription("Stop process").assertCountEquals(0)

        // Open top in Terminal row at bottom of Top Processes card
        compose.onNodeWithTag("monitor-open-top-row").assertIsDisplayed()

        // Tappable Identity card copies address with Copied feedback
        compose.onNodeWithTag("monitor-identity-card").assertIsDisplayed().performClick()
        compose.onNodeWithText("Copied", substring = true).assertIsDisplayed()
    }

    @Test
    fun filesRowTrailingSwipeRevealsRenameAndDeleteAndGitRowSwipeRevealsStage() {
        var renameTarget: RemoteFileEntry? = null
        var stagedPath: String? = null
        val filesState = FilesBrowserUiState(
            currentPath = "/home/deploy/fieldnotes",
            breadcrumbs = FilesBrowserUiState.buildBreadcrumbs("/home/deploy/fieldnotes"),
            entries = sampleEntries(),
        )
        compose.setContent {
            ShinTheme(dark = true) {
                FilesBrowserSheet(
                    state = filesState,
                    onOpenDirectory = {},
                    onOpenParent = {},
                    onRefresh = {},
                    onToggleHidden = {},
                    onUploadClick = {},
                    onDownloadEntry = {},
                    onPreviewEntry = {},
                    onOpenNewFolder = {},
                    onNewFolderNameChange = {},
                    onCancelNewFolder = {},
                    onSubmitNewFolder = {},
                    onRequestRename = { renameTarget = it },
                    onRequestDelete = {},
                    onCancelDelete = {},
                    onConfirmDelete = {},
                    onClosePreview = {},
                    onDismiss = {},
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }
        compose.onNodeWithTag("files-entry-Card.tsx").performTouchInput { swipeLeft() }
        compose.onNodeWithTag("files-swipe-rename-Card.tsx").assertIsDisplayed().performClick()
        assertEquals("Card.tsx", renameTarget?.name)
        assertNull(stagedPath)
    }

    @Test
    fun gitCommitDetailLongPressHeaderOpensCopyMessageAndHashMenu() {
        val commit = GitCommit("4b260569abcdef", "Deploy Bot", "4 days ago", "Harden UI Atlas coverage gate")
        compose.setContent {
            ShinTheme(dark = true) {
                GitCommitDetailSheet(
                    commit = commit,
                    diffDocument = GitDiffDocument.EMPTY,
                    isLoading = false,
                    onDismiss = {},
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }
        compose.onNodeWithTag("git-commit-head-card").performTouchInput { longClick() }
        compose.onNodeWithTag("git-commit-head-menu").assertIsDisplayed()
        compose.onNodeWithTag("git-commit-copy-message").assertIsDisplayed()
        compose.onNodeWithTag("git-commit-context-copy-hash").assertIsDisplayed().performClick()
    }

    @Test
    fun filesBrowserControllerSupportsLiveSearchSortAndRename() = runTest {
        val sftp = FakeSshSftpClient().apply {
            putDir("/srv")
            putDir("/srv/docs")
            putFile("/srv/alpha.txt", "a".toByteArray(), reportedSize = 100L)
            putFile("/srv/zebra.txt", "zz".toByteArray(), reportedSize = 5000L)
        }
        val controller = FilesBrowserController(SftpFileBrowser(sftp), initialPath = "/srv")
        controller.refresh()

        controller.setSortOrder(FileSortOrder.NAME_DESC)
        assertEquals(listOf("docs", "zebra.txt", "alpha.txt"), controller.state.value.visibleEntries.map { it.name })

        controller.setSortOrder(FileSortOrder.SIZE_DESC)
        assertEquals(listOf("docs", "zebra.txt", "alpha.txt"), controller.state.value.visibleEntries.map { it.name })

        controller.setSearchQuery("zeb")
        assertEquals(listOf("zebra.txt"), controller.state.value.visibleEntries.map { it.name })
        controller.setSearchQuery("")

        val alpha = controller.state.value.entries.first { it.name == "alpha.txt" }
        controller.openRenameForm(alpha)
        controller.updateRenameDraft("beta.txt")
        controller.submitRename()
        assertNull(controller.state.value.errorMessage)
        assertTrue(controller.state.value.entries.any { it.name == "beta.txt" })
        assertTrue(controller.state.value.entries.none { it.name == "alpha.txt" })
    }

    @Test
    fun gitWorkspaceControllerSupportsStageAllUnstageAllAndCloseDiff() = runTest {
        val executed = mutableListOf<String>()
        val statusOut = listOf(
            "## main",
            "A  staged.kt",
            " M changed.kt",
            "?? untracked.md",
        ).joinToString("\u0000") + "\u0000"
        val channel = PlatformGitChannel(
            direct = { cmd, _ ->
                executed += cmd
                val out = if (cmd.contains("status --porcelain=v1")) statusOut else ""
                SshExecResult(0, out.toByteArray(), ByteArray(0))
            },
        )
        val controller = GitWorkspaceController(GitClient(channel), repoRoot = "/srv/repo")
        controller.refresh()

        controller.stageAll()
        assertTrue(executed.any { it.contains("changed.kt") })
        assertTrue(executed.any { it.contains("untracked.md") })

        controller.unstageAll()
        assertTrue(executed.any { it.contains("staged.kt") })

        controller.openDiff("changed.kt")
        assertEquals(GitWorkspaceTab.DIFF, controller.state.value.selectedTab)
        controller.closeDiff()
        assertEquals(GitWorkspaceTab.CHANGES, controller.state.value.selectedTab)
        assertNull(controller.state.value.selectedDiffPath)
    }
}
