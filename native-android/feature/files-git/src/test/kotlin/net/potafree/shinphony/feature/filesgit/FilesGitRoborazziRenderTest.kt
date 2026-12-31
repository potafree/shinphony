package net.potafree.shinphony.feature.filesgit

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.unit.dp
import com.github.takahirom.roborazzi.captureRoboImage
import java.io.File
import net.potafree.shinphony.core.files.RemoteEntryKind
import net.potafree.shinphony.core.files.RemoteFileEntry
import net.potafree.shinphony.core.files.UploadCapsuleState
import net.potafree.shinphony.core.files.UploadPhase
import net.potafree.shinphony.core.git.GitBranch
import net.potafree.shinphony.core.git.GitCommit
import net.potafree.shinphony.core.git.GitDiffParser
import net.potafree.shinphony.core.git.GitFileChange
import net.potafree.shinphony.core.git.GitStatusSummary
import net.potafree.shinphony.core.git.HostMonitorDisk
import net.potafree.shinphony.core.git.HostMonitorLoad
import net.potafree.shinphony.core.git.HostMonitorMemory
import net.potafree.shinphony.core.git.HostMonitorNetwork
import net.potafree.shinphony.core.git.HostMonitorPlatform
import net.potafree.shinphony.core.git.HostMonitorProcess
import net.potafree.shinphony.core.git.HostMonitorProcessSort
import net.potafree.shinphony.core.git.HostMonitorSnapshot
import net.potafree.shinphony.design.compose.ShinTheme
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "en-rUS-w393dp-h851dp-notnight-xxhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class FilesGitRoborazziRenderTest {

    @get:Rule
    val compose = createComposeRule()

    @Test
    fun filesBrowserLight() = renderFilesBrowser(dark = false, suffix = "light")

    @Test
    fun filesBrowserDark() = renderFilesBrowser(dark = true, suffix = "dark")

    @Test
    fun gitDiffSheetLight() = renderGitDiffSheet(dark = false, suffix = "light")

    @Test
    fun gitDiffSheetDark() = renderGitDiffSheet(dark = true, suffix = "dark")

    @Test
    fun hostMonitorSheetLight() = renderHostMonitorSheet(dark = false, suffix = "light")

    @Test
    fun hostMonitorSheetDark() = renderHostMonitorSheet(dark = true, suffix = "dark")

    private fun renderFilesBrowser(dark: Boolean, suffix: String) {
        val entries = listOf(
            RemoteFileEntry("docs", "/srv/shinphony/docs", RemoteEntryKind.DIRECTORY, 4096L, 0b111_101_101, 1_800_000_000L),
            RemoteFileEntry("src", "/srv/shinphony/src", RemoteEntryKind.DIRECTORY, 4096L, 0b111_101_101, 1_800_000_000L),
            RemoteFileEntry("ARCHITECTURE.md", "/srv/shinphony/ARCHITECTURE.md", RemoteEntryKind.FILE, 18_420L, 0b110_100_100, 1_800_000_000L),
            RemoteFileEntry("deploy.sh", "/srv/shinphony/deploy.sh", RemoteEntryKind.FILE, 2_310L, 0b111_101_101, 1_800_000_000L),
            RemoteFileEntry("release.log", "/srv/shinphony/release.log", RemoteEntryKind.FILE, 94_208L, 0b110_100_100, 1_800_000_000L),
        )
        val state = FilesBrowserUiState(
            currentPath = "/srv/shinphony",
            breadcrumbs = listOf(
                FileBreadcrumb("/", "/"),
                FileBreadcrumb("srv", "/srv"),
                FileBreadcrumb("shinphony", "/srv/shinphony"),
            ),
            entries = entries,
            includeHidden = false,
            pendingDeleteEntry = entries.last(),
        )
        val helperState = HelperTreePeekState(
            parentId = "p-1",
            parentTitle = "Release Lead",
            currentNodeId = "h-1",
            helpers = listOf(
                HelperTreeNodeUi("h-1", "files-git UI", HelperTreeNodeStatus.WORKING, "Rendering sheets", isCurrent = true),
                HelperTreeNodeUi("h-2", "push verifier", HelperTreeNodeStatus.DONE, "Checks green"),
            ),
            isExpanded = true,
        )
        val uploadState = UploadCapsuleState(
            batchId = "u-1",
            phase = UploadPhase.UPLOADING,
            totalFiles = 2,
            currentFileIndex = 1,
            currentFileName = "design-audit.png",
            sentBytes = 4_800_000L,
            totalBytes = 12_000_000L,
        )

        compose.setContent {
            ShinTheme(dark = dark) {
                Column(
                    modifier = Modifier
                        .fillMaxSize()
                        .background(Color(ShinTheme.palette.background))
                        .padding(12.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    HelperTreePeekBar(
                        state = helperState,
                        onBackToParent = {},
                        onToggleExpanded = {},
                        onSelectParent = {},
                        onSelectHelper = {},
                    )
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
                        modifier = Modifier.weight(1f).fillMaxWidth(),
                    )
                    UploadCapsuleView(
                        state = uploadState,
                        onCancel = {},
                        onDismiss = {},
                    )
                }
            }
        }

        compose.onNodeWithTag("files-browser-sheet").assertIsDisplayed()
        compose.onNodeWithTag("upload-capsule").assertIsDisplayed()
        compose.onNodeWithTag("helper-tree-list").assertIsDisplayed()
        compose.onNodeWithText("ARCHITECTURE.md").assertIsDisplayed()
        capture("files-browser-$suffix.png")
    }

    private fun renderGitDiffSheet(dark: Boolean, suffix: String) {
        val diffText = """
            diff --git a/feature/files-git/GitWorkspaceSheet.kt b/feature/files-git/GitWorkspaceSheet.kt
            --- a/feature/files-git/GitWorkspaceSheet.kt
            +++ b/feature/files-git/GitWorkspaceSheet.kt
            @@ -42,6 +42,8 @@ fun GitWorkspaceHeader(branch: String) {
             val palette = ShinTheme.palette
             Row(verticalAlignment = Alignment.CenterVertically) {
            -    Text(text = branch, color = Color(palette.secondary))
            +    Text(text = branch, color = Color(palette.text))
            +    AheadBehindPill(ahead = 2, behind = 1)
             }
            diff --git a/feature/files-git/OfflineMarkdownWebView.kt b/feature/files-git/OfflineMarkdownWebView.kt
            --- a/feature/files-git/OfflineMarkdownWebView.kt
            +++ b/feature/files-git/OfflineMarkdownWebView.kt
            @@ -18,3 +18,5 @@ object OfflineMarkdownWebViewSecurity {
                 settings.blockNetworkLoads = true
            +    settings.javaScriptEnabled = false
            +    settings.allowFileAccess = false
        """.trimIndent() + "\n"

        val state = GitWorkspaceUiState(
            repoRoot = "/srv/shinphony",
            selectedTab = GitWorkspaceTab.DIFF,
            selectedDiffPath = "feature/files-git/GitWorkspaceSheet.kt",
            status = GitStatusSummary(
                branch = "feat/android-m4a-filesgit-ui",
                upstream = "origin/feat/android-m4a-filesgit-ui",
                ahead = 2,
                behind = 1,
                files = listOf(
                    GitFileChange("feature/files-git/GitWorkspaceSheet.kt", "M", " "),
                    GitFileChange("feature/files-git/OfflineMarkdownWebView.kt", " ", "M"),
                    GitFileChange("docs/notes.md", "?", "?"),
                ),
            ),
            diffDocument = GitDiffParser.parse(diffText),
            branches = listOf(
                GitBranch("feat/android-m4a-filesgit-ui", isCurrent = true, upstream = "origin/feat/android-m4a-filesgit-ui", ahead = 2, behind = 1),
                GitBranch("main", isCurrent = false, upstream = "origin/main"),
            ),
            recentCommits = listOf(
                GitCommit("a1b2c3d4e5f6", "Alice", "10m ago", "Add monochrome diff gutter"),
            ),
        )

        compose.setContent {
            ShinTheme(dark = dark) {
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

        compose.onNodeWithTag("git-workspace-sheet").assertIsDisplayed()
        compose.onNodeWithTag("git-diff-view").assertIsDisplayed()
        compose.onNodeWithTag("git-detail-nav-bar").assertIsDisplayed()
        capture("git-diff-sheet-$suffix.png")
    }

    private fun renderHostMonitorSheet(dark: Boolean, suffix: String) {
        val processes = listOf(
            HostMonitorProcess(4821, "deploy", "shinphony-daemon", 48.2, 740L * 1024 * 1024),
            HostMonitorProcess(2001, "postgres", "postgres: writer", 12.6, 1_920L * 1024 * 1024),
            HostMonitorProcess(9104, "build", "gradle-worker", 9.4, 1_150L * 1024 * 1024),
        )
        val snapshot = HostMonitorSnapshot(
            platform = HostMonitorPlatform.LINUX,
            hostname = "build-node-01",
            platformDescription = "Ubuntu 24.04 LTS (arm64)",
            cores = 8,
            uptimeSeconds = 452_100.0,
            load = HostMonitorLoad(1.42, 1.18, 0.94),
            cpuPercent = 38.4,
            memory = HostMonitorMemory(
                totalBytes = 32L * 1024 * 1024 * 1024,
                usedBytes = 21L * 1024 * 1024 * 1024,
                swapTotalBytes = 4L * 1024 * 1024 * 1024,
                swapUsedBytes = 1L * 1024 * 1024 * 1024,
            ),
            network = HostMonitorNetwork(
                interfaceName = "eth0",
                rxBytesPerSecond = 6_400_000.0,
                txBytesPerSecond = 1_250_000.0,
            ),
            disks = listOf(
                HostMonitorDisk("/", 500_000_000_000L, 340_000_000_000L, 160_000_000_000L),
                HostMonitorDisk("/data", 1_000_000_000_000L, 420_000_000_000L, 580_000_000_000L),
            ),
            processes = processes,
        )
        val state = HostMonitorUiState(
            snapshot = snapshot,
            processSort = HostMonitorProcessSort.CPU,
            pendingKillProcess = processes.first(),
        )

        compose.setContent {
            ShinTheme(dark = dark) {
                HostMonitorSheet(
                    state = state,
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

        compose.onNodeWithTag("host-monitor-sheet").assertIsDisplayed()
        compose.onNodeWithText("build-node-01").assertIsDisplayed()
        compose.onNodeWithTag("monitor-kill-inline-banner").assertIsDisplayed()
        capture("host-monitor-sheet-$suffix.png")
    }

    private fun capture(fileName: String) {
        val dir = File(requireNotNull(System.getProperty("shinphony.review.dir")))
        dir.mkdirs()
        val output = File(dir, fileName)
        compose.onRoot().captureRoboImage(output.absolutePath)
        check(output.isFile && output.length() > 0) { "Expected non-empty Roborazzi output at ${output.absolutePath}" }
    }
}
