package net.potafree.shinphony.feature.filesgit

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollToKey
import androidx.compose.ui.unit.dp
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.core.files.RemoteEntryKind
import net.potafree.shinphony.core.files.RemoteFileEntry
import net.potafree.shinphony.core.files.UploadCapsuleState
import net.potafree.shinphony.core.files.UploadPhase
import net.potafree.shinphony.core.git.HostMonitorDisk
import net.potafree.shinphony.core.git.HostMonitorLoad
import net.potafree.shinphony.core.git.HostMonitorMemory
import net.potafree.shinphony.core.git.HostMonitorNetwork
import net.potafree.shinphony.core.git.HostMonitorPlatform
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
@Config(sdk = [35], qualifiers = "en-rUS-w393dp-h851dp-notnight-xxhdpi")
class FilesGitUiInteractionTest {

    @get:Rule
    val compose = createComposeRule()

    @Test
    fun uploadCapsuleRendersAllPhasesAndInvokesCancelOrDismiss() {
        var currentState by mutableStateOf(
            UploadCapsuleState(
                batchId = "b-1",
                phase = UploadPhase.UPLOADING,
                totalFiles = 2,
                currentFileIndex = 1,
                currentFileName = "screenshot.png",
                sentBytes = 5_000_000L,
                totalBytes = 12_000_000L,
            ),
        )
        var cancelled = 0
        var dismissed = 0

        compose.setContent {
            ShinTheme(dark = false) {
                UploadCapsuleView(
                    state = currentState,
                    onCancel = { cancelled += 1 },
                    onDismiss = { dismissed += 1 },
                )
            }
        }

        compose.onNodeWithTag("upload-capsule").assertIsDisplayed()
        compose.onNodeWithText("screenshot.png", substring = true).assertIsDisplayed()
        compose.onNodeWithTag("upload-capsule-progress").assertIsDisplayed()
        compose.onNodeWithText("Cancel upload").assertDoesNotExist()
        compose.onNodeWithTag("upload-capsule-cancel").performClick()
        assertEquals(1, cancelled)

        currentState = currentState.copy(phase = UploadPhase.COMPLETED, sentBytes = 12_000_000L)
        compose.waitForIdle()
        compose.onNodeWithText("Close").assertDoesNotExist()
        compose.onNodeWithTag("upload-capsule-dismiss").assertIsDisplayed().performClick()
        assertEquals(1, dismissed)

        // Event-driven one-shot auto-dismiss on FAILED (2000ms).
        currentState = currentState.copy(batchId = "b-2", phase = UploadPhase.FAILED, errorDetail = "Permission denied")
        compose.waitForIdle()
        compose.onNodeWithText("Permission denied", substring = true).assertIsDisplayed()
        compose.mainClock.advanceTimeBy(2_100L)
        compose.waitForIdle()
        assertTrue("Expected one-shot auto-dismiss after 2000ms on FAILED, dismissed=$dismissed", dismissed >= 2)
    }

    @Test
    fun filesBrowserInlineDeleteConfirmationWorksWithoutDialog() {
        val entry = RemoteFileEntry(
            name = "stale.log",
            path = "/srv/stale.log",
            kind = RemoteEntryKind.FILE,
            sizeBytes = 2048L,
            permissions = 0b110_100_100,
            modifiedEpochSeconds = 1_800_000_000L,
        )
        var state by mutableStateOf(
            FilesBrowserUiState(
                currentPath = "/srv",
                breadcrumbs = listOf(FileBreadcrumb("/", "/"), FileBreadcrumb("srv", "/srv")),
                entries = listOf(entry),
                pendingDeleteEntry = entry,
            ),
        )
        var confirmed = 0

        compose.setContent {
            ShinTheme(dark = false) {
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
                    onCancelDelete = { state = state.copy(pendingDeleteEntry = null) },
                    onConfirmDelete = { confirmed += 1 },
                    onClosePreview = {},
                    onDismiss = {},
                )
            }
        }

        compose.onNodeWithTag("files-delete-inline-banner").assertIsDisplayed()
        compose.onNodeWithText("Delete stale.log?").assertIsDisplayed()
        compose.onNodeWithTag("files-delete-confirm-button").performClick()
        assertEquals(1, confirmed)
    }

    @Test
    fun filesBrowserEntryListHasBottomContentPaddingSoLastDeleteButtonDoesNotClip() {
        val entries = (1..12).map { idx ->
            val name = "file-%02d.txt".format(idx)
            RemoteFileEntry(
                name = name,
                path = "/srv/$name",
                kind = RemoteEntryKind.FILE,
                sizeBytes = 512L * idx,
                permissions = 0b110_100_100,
                modifiedEpochSeconds = 1_800_000_000L,
            )
        }
        val state = FilesBrowserUiState(
            currentPath = "/srv",
            breadcrumbs = listOf(FileBreadcrumb("/", "/"), FileBreadcrumb("srv", "/srv")),
            entries = entries,
        )

        compose.setContent {
            ShinTheme(dark = false) {
                Box(modifier = Modifier.size(393.dp, 420.dp)) {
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
                    )
                }
            }
        }

        compose.onNodeWithTag("files-entry-list").performScrollToKey("/srv/file-12.txt")
        compose.waitForIdle()

        val listBounds = compose.onNodeWithTag("files-entry-list").getUnclippedBoundsInRoot()
        val lastRowBounds = compose.onNodeWithTag("files-entry-file-12.txt").getUnclippedBoundsInRoot()
        val bottomInsetDp = listBounds.bottom - lastRowBounds.bottom
        assertTrue(
            "Expected >= ${ShinSpacing.lg}.dp bottom padding below last row, got $bottomInsetDp",
            bottomInsetDp >= (ShinSpacing.lg.dp - 1.dp),
        )
    }

    @Test
    fun markdownViewerSwitchesBetweenPreviewAndSourceAndShowsBlockedNotice() {
        val sample = "# Architecture\n\n```mermaid\ngraph TD\n  A --> B\n```"
        compose.setContent {
            ShinTheme(dark = false) {
                MarkdownViewerSheet(
                    title = "ARCHITECTURE.md",
                    markdown = sample,
                    initialMode = MarkdownViewerMode.PREVIEW,
                    initialBlockedLink = "javascript:alert(1)",
                    onSafeExternalLink = {},
                    onDismiss = {},
                )
            }
        }

        compose.onNodeWithTag("markdown-viewer-sheet").assertIsDisplayed()
        compose.onNodeWithTag("markdown-blocked-link-banner").assertIsDisplayed()
        compose.onNodeWithTag("markdown-mode-source").performClick()
        compose.onNodeWithTag("markdown-source-view").assertIsDisplayed()
        compose.onNodeWithText("# Architecture", substring = true).assertIsDisplayed()
    }

    @Test
    fun helperTreePeekExpandsTreeShowsWorkingCountAndInvokesBackToParent() {
        var expanded by mutableStateOf(false)
        var parentReturned = 0
        var selectedHelper: String? = null

        val baseState = HelperTreePeekState(
            parentId = "p-1",
            parentTitle = "Coordinator",
            currentNodeId = "h-2",
            helpers = listOf(
                HelperTreeNodeUi("h-1", "Build Worker", HelperTreeNodeStatus.WORKING, summary = "Running gradle"),
                HelperTreeNodeUi("h-2", "UI Verifier", HelperTreeNodeStatus.NEEDS_YOU, summary = "Inspect PNGs", isCurrent = true),
            ),
            isExpanded = false,
        )

        compose.setContent {
            ShinTheme(dark = false) {
                HelperTreePeekBar(
                    state = baseState.copy(isExpanded = expanded),
                    onBackToParent = { parentReturned += 1 },
                    onToggleExpanded = { expanded = !expanded },
                    onSelectParent = { parentReturned += 1 },
                    onSelectHelper = { selectedHelper = it },
                )
            }
        }

        compose.onNodeWithTag("helper-back-to-parent").assertIsDisplayed().performClick()
        assertEquals(1, parentReturned)

        compose.onNodeWithText("1 working").assertIsDisplayed()
        compose.onNodeWithTag("helper-tree-toggle").performClick()
        compose.onNodeWithTag("helper-tree-list").assertIsDisplayed()
        compose.onNodeWithText("Build Worker").performClick()
        assertEquals("h-1", selectedHelper)
    }

    @Test
    fun hostMonitorInlineKillConfirmationConfirmsWithoutDialog() {
        val worker = HostMonitorProcess(
            pid = 4821,
            user = "deploy",
            command = "worker",
            cpuPercent = 82.4,
            residentBytes = 512L * 1024L * 1024L,
        )
        val snapshot = HostMonitorSnapshot(
            platform = HostMonitorPlatform.LINUX,
            hostname = "prod-01",
            platformDescription = "Ubuntu 24.04",
            cores = 8,
            uptimeSeconds = 7200.0,
            load = HostMonitorLoad(1.2, 0.9, 0.7),
            cpuPercent = 42.5,
            memory = HostMonitorMemory(totalBytes = 16L * 1024 * 1024 * 1024, usedBytes = 8L * 1024 * 1024 * 1024),
            network = HostMonitorNetwork("eth0", 2_400_000.0, 512_000.0),
            disks = listOf(HostMonitorDisk("/", 500_000_000_000L, 300_000_000_000L, 200_000_000_000L)),
            processes = listOf(worker),
        )
        var killed = false

        compose.setContent {
            ShinTheme(dark = false) {
                HostMonitorSheet(
                    state = HostMonitorUiState(
                        snapshot = snapshot,
                        pendingKillProcess = worker,
                    ),
                    onRefresh = {},
                    onSelectProcessSort = {},
                    onRequestKill = {},
                    onCancelKill = {},
                    onConfirmKill = { killed = true },
                    onDismiss = {},
                )
            }
        }

        compose.onNodeWithTag("monitor-kill-inline-banner").assertIsDisplayed()
        compose.onNodeWithText("Stop process worker (PID 4821)?").assertIsDisplayed()
        compose.onNodeWithTag("monitor-kill-confirm-button").performClick()
        assertTrue(killed)
    }
}
