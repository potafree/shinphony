package net.potafree.shinphony.feature.filesgit

import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import net.potafree.shinphony.core.files.FilePreviewCategory
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onRoot
import com.github.takahirom.roborazzi.captureRoboImage
import java.io.File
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
import net.potafree.shinphony.core.git.HostMonitorProcessSort
import net.potafree.shinphony.core.git.HostMonitorSnapshot
import net.potafree.shinphony.core.markdown.MermaidLayout
import net.potafree.shinphony.core.markdown.MermaidResult
import net.potafree.shinphony.design.compose.ShinTheme
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** Wave 9C tablet and Book host evidence. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "en-rUS-w1180dp-h820dp-land-mdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class Wave9FilesGitRoborazziRenderTest {
    @get:Rule val compose = createComposeRule()

    @Test fun filesTabletLight() = renderFilesBrowser(false, "files-2pane-tablet-landscape-light", false)

    @Test fun filesTabletDark() = renderFilesBrowser(true, "files-2pane-tablet-landscape-dark", false)

    @Config(qualifiers = "en-rUS-w840dp-h700dp-land-mdpi")
    @Test fun filesBookLight() = renderFilesBrowser(false, "files-book-hinge-light", true)

    @Config(qualifiers = "en-rUS-w840dp-h700dp-land-mdpi")
    @Test fun filesBookDark() = renderFilesBrowser(true, "files-book-hinge-dark", true)

    @Test fun gitTabletLight() = renderGitWorkspaceDiff(false, "git-2pane-tablet-landscape-light", false)

    @Test fun gitTabletDark() = renderGitWorkspaceDiff(true, "git-2pane-tablet-landscape-dark", false)

    @Config(qualifiers = "en-rUS-w840dp-h700dp-land-mdpi")
    @Test fun gitBookLight() = renderGitWorkspaceDiff(false, "git-book-hinge-light", true)

    @Config(qualifiers = "en-rUS-w840dp-h700dp-land-mdpi")
    @Test fun gitBookDark() = renderGitWorkspaceDiff(true, "git-book-hinge-dark", true)

    @Test fun monitorTabletLight() = renderHostMonitor(false, "host-monitor-4col-tablet-light", false)

    @Test fun monitorTabletDark() = renderHostMonitor(true, "host-monitor-4col-tablet-dark", false)

    @Config(qualifiers = "en-rUS-w840dp-h700dp-land-mdpi")
    @Test fun monitorBookLight() = renderHostMonitor(false, "host-monitor-book-hinge-light", true)

    @Config(qualifiers = "en-rUS-w840dp-h700dp-land-mdpi")
    @Test fun monitorBookDark() = renderHostMonitor(true, "host-monitor-book-hinge-dark", true)

    private fun renderFilesBrowser(dark: Boolean, suffix: String, book: Boolean) {
        val mtime = 1_795_028_760L
        val entries = listOf(
            RemoteFileEntry("docs", "/home/deploy/fieldnotes/docs", RemoteEntryKind.DIRECTORY, 4096L, 0b111_101_101, mtime),
            RemoteFileEntry("src", "/home/deploy/fieldnotes/src", RemoteEntryKind.DIRECTORY, 4096L, 0b111_101_101, mtime),
            RemoteFileEntry("tests", "/home/deploy/fieldnotes/tests", RemoteEntryKind.DIRECTORY, 4096L, 0b111_101_101, mtime),
            RemoteFileEntry(".env", "/home/deploy/fieldnotes/.env", RemoteEntryKind.FILE, 428L, 0b110_000_000, mtime),
            RemoteFileEntry("ARCHITECTURE_RICH_PREVIEW.md", "/home/deploy/fieldnotes/ARCHITECTURE_RICH_PREVIEW.md", RemoteEntryKind.FILE, 8_192L, 0b110_100_100, mtime),
            RemoteFileEntry("artifacts-round-01-bundle.zip", "/home/deploy/fieldnotes/artifacts-round-01-bundle.zip", RemoteEntryKind.FILE, 4_194_304L, 0b110_100_100, mtime),
            RemoteFileEntry("Card.tsx", "/home/deploy/fieldnotes/Card.tsx", RemoteEntryKind.FILE, 2_048L, 0b110_100_100, mtime),
            RemoteFileEntry("current-release-link", "/home/deploy/fieldnotes/current-release-link", RemoteEntryKind.SYMLINK, 32L, 0b111_111_111, mtime, symlinkTarget = "releases/v1.3"),
            RemoteFileEntry("dashboard-mockup-2x.png", "/home/deploy/fieldnotes/dashboard-mockup-2x.png", RemoteEntryKind.FILE, 284_120L, 0b110_100_100, mtime),
        )
        val state = FilesBrowserUiState(
            previewPath = "/home/deploy/fieldnotes/Card.tsx",
            previewCategory = FilePreviewCategory.CODE,
            previewText = """
                import React from "react";

                export function Card({ title, body }) {
                    return (
                        <article className="card">
                            <h3>{title}</h3>
                            <p>{body}</p>
                        </article>
                    );
                }
            """.trimIndent(),
            currentPath = "/home/deploy/fieldnotes",
            breadcrumbs = FilesBrowserUiState.buildBreadcrumbs("/home/deploy/fieldnotes"),
            entries = entries,
            includeHidden = true,
        )

        compose.setContent {
            ShinTheme(dark = dark) {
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
                    bookHingeLeftDp = if (book) 408.dp else 0.dp,
                    bookHingeWidthDp = if (book) 24.dp else 0.dp,
                )
            }
        }

        compose.onNodeWithTag("files-tool-row").assertIsDisplayed()
        compose.onNodeWithTag("files-search-field").assertIsDisplayed()
        capture("$suffix.png")
    }

    private fun renderGitWorkspaceDiff(dark: Boolean, suffix: String, book: Boolean) {
        val diffText = """
            diff --git a/src/Card.tsx b/src/Card.tsx
            --- a/src/Card.tsx
            +++ b/src/Card.tsx
            @@ -1,6 +1,8 @@
             export function Card({ title, body }) {
            -  return <div className="legacy">{title}</div>;
            +  return (
            +    <article className="card card--notes">
            +      <h3>{title}</h3>
            +      <p>{body}</p>
            +    </article>
            +  );
             }
        """.trimIndent() + "\n"
        val state = GitWorkspaceUiState(
            repoRoot = "/home/deploy/fieldnotes",
            selectedTab = GitWorkspaceTab.DIFF,
            selectedDiffPath = "src/Card.tsx",
            canPickDirectory = true,
            status = GitStatusSummary(
                branch = "feat/preview",
                files = listOf(
                    GitFileChange("src/PreviewCard.tsx", "A", " "),
                    GitFileChange("src/Card.tsx", " ", "M"),
                    GitFileChange("src/LegacyCard.tsx", " ", "D"),
                    GitFileChange("docs/notes.md", "?", "?"),
                ),
            ),
            diffDocument = GitDiffParser.parse(diffText),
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
                    bookHingeLeftDp = if (book) 408.dp else 0.dp,
                    bookHingeWidthDp = if (book) 24.dp else 0.dp,
                )
            }
        }

        compose.onNodeWithTag("git-detail-nav-bar").assertIsDisplayed()
        capture("$suffix.png")
    }

    private fun renderHostMonitor(dark: Boolean, suffix: String, book: Boolean) {
        val snapshot = HostMonitorSnapshot(
            platform = HostMonitorPlatform.LINUX,
            hostname = "Production",
            platformDescription = "production.example.internal · Linux 6.8 arm64",
            cores = 8,
            uptimeSeconds = 1_233_720.0,
            load = HostMonitorLoad(1.42, 1.18, 0.94),
            cpuPercent = 38.0,
            memory = HostMonitorMemory(
                totalBytes = 32L * 1024 * 1024 * 1024,
                usedBytes = 22L * 1024 * 1024 * 1024,
                swapTotalBytes = 4L * 1024 * 1024 * 1024,
                swapUsedBytes = 0L,
            ),
            network = HostMonitorNetwork(
                interfaceName = "eth0",
                rxBytesPerSecond = 12_400_000.0,
                txBytesPerSecond = 1_800_000.0,
            ),
            disks = listOf(
                HostMonitorDisk("/", 480L * 1024 * 1024 * 1024, 342L * 1024 * 1024 * 1024, 138L * 1024 * 1024 * 1024),
                HostMonitorDisk("/data", 2_000L * 1024 * 1024 * 1024, 600L * 1024 * 1024 * 1024, 1_400L * 1024 * 1024 * 1024),
            ),
            processes = listOf(
                HostMonitorProcess(102, "dev", "claude", 142.0, 1_932_735_283L),
                HostMonitorProcess(101, "dev", "vitest", 64.5, 641_728_512L),
                HostMonitorProcess(103, "dev", "postgres", 3.2, 6_442_450_944L),
                HostMonitorProcess(104, "dev", "sshd", 0.1, 12_582_912L),
            ),
        )
        val history = HostMonitorHistory(
            cpuPercent = listOf(38.0, 38.0, 38.0, 38.0, 38.0, 38.0, 38.0, 38.0),
            memoryPercent = listOf(68.8, 69.0),
            netRxKiBPerSec = listOf(12_100.0),
            netTxKiBPerSec = listOf(1_750.0),
        )

        compose.setContent {
            ShinTheme(dark = dark) {
                HostMonitorSheet(
                    state = HostMonitorUiState(
                        snapshot = snapshot,
                        history = history,
                        pollerState = HostMonitorPollerState.Running,
                        processSort = HostMonitorProcessSort.CPU,
                    ),
                    onRefresh = {},
                    onSelectProcessSort = {},
                    onRequestKill = {},
                    onCancelKill = {},
                    onConfirmKill = {},
                    onDismiss = {},
                    modifier = Modifier.fillMaxSize(),
                    bookHingeLeftDp = if (book) 408.dp else 0.dp,
                    bookHingeWidthDp = if (book) 24.dp else 0.dp,
                )
            }
        }

        compose.onNodeWithTag("monitor-top-bar").assertIsDisplayed()
        compose.onNodeWithTag("monitor-identity-card").assertIsDisplayed()
        compose.onNodeWithTag("monitor-open-top-row").assertIsDisplayed()
        capture("$suffix.png")
    }

    private fun capture(fileName: String) {
        val dir = File(requireNotNull(System.getProperty("shinphony.m9.review.dir")))
        dir.mkdirs()
        val output = File(dir, fileName)
        compose.onRoot().captureRoboImage(output.absolutePath)
        check(output.isFile && output.length() > 0) { "Expected non-empty Roborazzi output at ${output.absolutePath}" }
    }
}
