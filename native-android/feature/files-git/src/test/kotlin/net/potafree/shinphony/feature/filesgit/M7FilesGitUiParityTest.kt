package net.potafree.shinphony.feature.filesgit

import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import net.potafree.shinphony.core.files.RemoteEntryKind
import net.potafree.shinphony.core.files.RemoteFileEntry
import net.potafree.shinphony.core.git.GitBranch
import net.potafree.shinphony.core.git.GitCommit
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
import net.potafree.shinphony.design.compose.ShinTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-notnight-xxhdpi")
class M7FilesGitUiParityTest {

    @get:Rule
    val compose = createComposeRule()

    @Test
    fun filesBrowserRendersShinTopBarIconActionsTypeBadgesAndCreateSheetHeader() {
        var refreshed = 0
        var openedNewFile = 0
        val entries = listOf(
            RemoteFileEntry("docs", "/home/deploy/fieldnotes/docs", RemoteEntryKind.DIRECTORY, 4096L, 0b111_101_101, 1_795_028_760L),
            RemoteFileEntry("Card.tsx", "/home/deploy/fieldnotes/Card.tsx", RemoteEntryKind.FILE, 2_048L, 0b110_100_100, 1_795_028_760L),
            RemoteFileEntry("README.md", "/home/deploy/fieldnotes/README.md", RemoteEntryKind.FILE, 8_192L, 0b110_100_100, 1_795_028_760L),
            RemoteFileEntry("mockup.png", "/home/deploy/fieldnotes/mockup.png", RemoteEntryKind.FILE, 142_000L, 0b110_100_100, 1_795_028_760L),
        )
        val state = FilesBrowserUiState(
            currentPath = "/home/deploy/fieldnotes",
            breadcrumbs = FilesBrowserUiState.buildBreadcrumbs("/home/deploy/fieldnotes"),
            entries = entries,
            isCreatingFile = true,
            newFileName = "notes.md",
        )

        compose.setContent {
            ShinTheme(dark = true) {
                FilesBrowserSheet(
                    state = state,
                    onOpenDirectory = {},
                    onOpenParent = {},
                    onRefresh = { refreshed += 1 },
                    onToggleHidden = {},
                    onUploadClick = {},
                    onDownloadEntry = {},
                    onPreviewEntry = {},
                    onOpenNewFolder = {},
                    onNewFolderNameChange = {},
                    onCancelNewFolder = {},
                    onSubmitNewFolder = {},
                    onOpenNewFile = { openedNewFile += 1 },
                    onRequestDelete = {},
                    onCancelDelete = {},
                    onConfirmDelete = {},
                    onClosePreview = {},
                    onDismiss = {},
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }

        compose.onNodeWithTag("files-top-bar").assertIsDisplayed()
        compose.onNodeWithTag("files-sort-button").assertIsDisplayed().performClick()
        compose.onNodeWithTag("files-sort-refresh").performClick()
        assertEquals(1, refreshed)
        compose.onNodeWithTag("files-add-button").assertIsDisplayed().performClick()
        compose.onNodeWithTag("files-menu-new-file").performClick()
        assertEquals(1, openedNewFile)
        compose.onNodeWithTag("files-create-sheet-header").assertIsDisplayed()
        compose.onNodeWithTag("files-icon-folder-docs", useUnmergedTree = true).assertIsDisplayed()
        compose.onNodeWithTag("files-icon-code-Card.tsx", useUnmergedTree = true).assertIsDisplayed()
        compose.onNodeWithTag("files-icon-text-README.md", useUnmergedTree = true).assertIsDisplayed()
        compose.onNodeWithTag("files-icon-image-mockup.png", useUnmergedTree = true).assertIsDisplayed()
    }

    @Test
    fun directoryPickerUsesShinSheetHeaderAndGroupedFolderRows() {
        var selected = 0
        val state = DirectoryPickerUiState(
            currentPath = "/home/deploy/fieldnotes",
            breadcrumbs = FilesBrowserUiState.buildBreadcrumbs("/home/deploy/fieldnotes"),
            directories = listOf(
                RemoteFileEntry("src", "/home/deploy/fieldnotes/src", RemoteEntryKind.DIRECTORY, 4096L, 0b111_101_101, 1_795_028_760L),
                RemoteFileEntry("tests", "/home/deploy/fieldnotes/tests", RemoteEntryKind.DIRECTORY, 4096L, 0b111_101_101, 1_795_028_760L),
            ),
            includeHidden = true,
        )

        compose.setContent {
            ShinTheme(dark = true) {
                DirectoryPickerSheet(
                    state = state,
                    onOpenDirectory = {},
                    onOpenParent = {},
                    onToggleHidden = {},
                    onSelectCurrent = { selected += 1 },
                    onDismiss = {},
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }

        compose.onNodeWithTag("directory-picker-sheet-header").assertIsDisplayed()
        compose.onNodeWithTag("directory-picker-select").assertIsDisplayed().performClick()
        assertEquals(1, selected)
        compose.onNodeWithTag("directory-picker-entry-src").assertIsDisplayed()
    }

    @Test
    fun filePreviewHighlightsTargetLineAndExposesTopBarCopyIcon() {
        val code = (1..20).joinToString("\n") { "val line$it = $it" }
        compose.setContent {
            ShinTheme(dark = true) {
                FilePreviewEditorSheet(
                    path = "/home/deploy/fieldnotes/SyncPipelineCoordinator.swift",
                    content = code,
                    onSave = {},
                    onDismiss = {},
                    highlightLine = 14,
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }

        compose.onNodeWithTag("file-editor-top-bar").assertIsDisplayed()
        compose.onNodeWithTag("file-editor-copy-button").assertIsDisplayed()
        compose.onNodeWithTag("file-editor-highlighted-line-14").assertIsDisplayed()
    }

    @Test
    fun markdownViewerExposesShinTopBarCopyIconAndMermaidFullscreenTrigger() {
        val sample = """
            # Architecture Spec

            > [!NOTE]
            > Zero-WebView native rendering.

            ```mermaid
            flowchart TD
              A[Tap] --> B[Preview]
            ```
        """.trimIndent()

        compose.setContent {
            ShinTheme(dark = true) {
                MarkdownViewerSheet(
                    title = "architecture-rich.md",
                    markdown = sample,
                    onSafeExternalLink = {},
                    onEdit = {},
                    onDismiss = {},
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }

        compose.onNodeWithTag("markdown-top-bar").assertIsDisplayed()
        compose.onNodeWithTag("markdown-viewer-copy").assertIsDisplayed()
        compose.onNodeWithTag("mermaid-fullscreen-trigger", useUnmergedTree = true).assertIsDisplayed()
    }

    @Test
    fun gitWorkspaceRendersShinTopBarSegmentedControlStatusBadgesAndCommitDetailSheetHeader() {
        var selectedTab = GitWorkspaceTab.CHANGES
        val sampleDiff = """
            +added line 1
            +added line 2
            -removed line 1
        """.trimIndent()
        val state = GitWorkspaceUiState(
            repoRoot = "/home/deploy/fieldnotes",
            selectedTab = GitWorkspaceTab.CHANGES,
            status = GitStatusSummary(
                branch = "feat/ui-atlas-rich-fixtures",
                ahead = 2,
                behind = 1,
                files = listOf(
                    GitFileChange("src/NewPreviewCard.swift", "A", " "),
                    GitFileChange("src/Card.tsx", " ", "M", diff = sampleDiff),
                    GitFileChange("src/LegacyEdgeSwipe.swift", " ", "D"),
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
                    onSelectTab = { selectedTab = it },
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

        compose.onNodeWithTag("git-top-bar").assertIsDisplayed()
        compose.onNodeWithTag("git-mode-segmented").assertIsDisplayed()
        compose.onNodeWithTag("git-status-badge-A", useUnmergedTree = true).assertIsDisplayed()
        compose.onNodeWithTag("git-status-badge-M", useUnmergedTree = true).assertIsDisplayed()
        compose.onNodeWithTag("git-status-badge-D", useUnmergedTree = true).assertIsDisplayed()
        compose.onNodeWithTag("git-file-stats-src/Card.tsx", useUnmergedTree = true).assertIsDisplayed()
        compose.onNodeWithText("History").performClick()
        assertEquals(GitWorkspaceTab.BRANCHES, selectedTab)
    }

    @Test
    fun gitCommitDetailRendersShinSheetHeaderAndCopyHashIcon() {
        val commit = GitCommit("4b260569abcdef", "Deploy Bot", "4 days ago", "Harden UI Atlas coverage gate")
        val patch = """
            diff --git a/src/Card.tsx b/src/Card.tsx
            --- a/src/Card.tsx
            +++ b/src/Card.tsx
            @@ -1,2 +1,2 @@
            -const old = 1;
            +const next = 2;
        """.trimIndent() + "\n"

        compose.setContent {
            ShinTheme(dark = true) {
                GitCommitDetailSheet(
                    commit = commit,
                    diffDocument = GitDiffParser.parse(patch),
                    isLoading = false,
                    onDismiss = {},
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }

        compose.onNodeWithTag("git-commit-sheet-header").assertIsDisplayed()
        compose.onNodeWithTag("git-commit-copy-hash").assertIsDisplayed()
    }

    @Test
    fun hostMonitorRendersShinTopBarBentoCardsAndGroupedProcesses() {
        var refreshed = 0
        val snapshot = HostMonitorSnapshot(
            platform = HostMonitorPlatform.LINUX,
            hostname = "Production",
            platformDescription = "Linux 6.8 arm64",
            cores = 8,
            uptimeSeconds = 1_233_720.0,
            load = HostMonitorLoad(1.42, 1.18, 0.94),
            cpuPercent = 38.0,
            memory = HostMonitorMemory(
                totalBytes = 32L * 1024 * 1024 * 1024,
                usedBytes = 22L * 1024 * 1024 * 1024,
            ),
            network = HostMonitorNetwork("eth0", 12_400_000.0, 1_800_000.0),
            disks = listOf(
                HostMonitorDisk("/", 480L * 1024 * 1024 * 1024, 342L * 1024 * 1024 * 1024, 138L * 1024 * 1024 * 1024),
            ),
            processes = listOf(
                HostMonitorProcess(102, "dev", "claude", 142.0, 1_800L * 1024 * 1024),
                HostMonitorProcess(101, "dev", "vitest", 64.5, 612L * 1024 * 1024),
            ),
        )
        val history = HostMonitorHistory(
            cpuPercent = listOf(28.0, 32.0, 36.0, 41.0, 38.0),
            memoryPercent = listOf(66.0, 67.0, 68.0, 68.5, 69.0),
            netRxKiBPerSec = listOf(4_000.0, 8_000.0, 12_100.0),
            netTxKiBPerSec = listOf(800.0, 1_200.0, 1_750.0),
        )

        compose.setContent {
            ShinTheme(dark = true) {
                HostMonitorSheet(
                    state = HostMonitorUiState(
                        snapshot = snapshot,
                        history = history,
                        pollerState = HostMonitorPollerState.Running,
                    ),
                    onRefresh = { refreshed += 1 },
                    onSelectProcessSort = {},
                    onRequestKill = {},
                    onCancelKill = {},
                    onConfirmKill = {},
                    onDismiss = {},
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }

        compose.onNodeWithTag("monitor-top-bar").assertIsDisplayed()
        compose.onNodeWithTag("monitor-identity-card").assertIsDisplayed()
        compose.onNodeWithTag("monitor-cpu-card").assertIsDisplayed()
        compose.onNodeWithTag("monitor-memory-card").assertIsDisplayed()
        compose.onNodeWithTag("monitor-network-card").assertIsDisplayed()
        compose.onNodeWithTag("monitor-disk-card").assertIsDisplayed()
        compose.onNodeWithTag("monitor-processes-section").assertIsDisplayed()
        compose.onNodeWithTag("monitor-open-top-row").assertIsDisplayed()
        assertEquals(0, refreshed)
    }
}
