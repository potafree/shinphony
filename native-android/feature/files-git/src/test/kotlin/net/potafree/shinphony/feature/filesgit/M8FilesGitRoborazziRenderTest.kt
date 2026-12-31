package net.potafree.shinphony.feature.filesgit

import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.Modifier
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

/**
 * Wave 8C (Issue #1163) 393x852dp Light + Dark Roborazzi host renders for side-by-side
 * visual verification against the iOS UI Atlas PNGs.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "en-rUS-w393dp-h852dp-notnight-xxhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class M8FilesGitRoborazziRenderTest {

    @get:Rule
    val compose = createComposeRule()

    @Test
    fun filesBrowserLight() = renderFilesBrowser(dark = false, suffix = "light")

    @Test
    fun filesBrowserDark() = renderFilesBrowser(dark = true, suffix = "dark")

    @Test
    fun filesCreateLight() = renderFilesCreate(dark = false, suffix = "light")

    @Test
    fun filesCreateDark() = renderFilesCreate(dark = true, suffix = "dark")

    @Test
    fun filesDirectoryPickerLight() = renderDirectoryPicker(dark = false, suffix = "light")

    @Test
    fun filesDirectoryPickerDark() = renderDirectoryPicker(dark = true, suffix = "dark")

    @Test
    fun fileEditorCodeLight() = renderFilePreviewHighlight(dark = false, suffix = "light")

    @Test
    fun fileEditorCodeDark() = renderFilePreviewHighlight(dark = true, suffix = "dark")

    @Test
    fun fileEditorEditingLight() = renderFileEditorEditing(dark = false, suffix = "light")

    @Test
    fun fileEditorEditingDark() = renderFileEditorEditing(dark = true, suffix = "dark")

    @Test
    fun markdownMermaidLight() = renderMarkdownMermaid(dark = false, suffix = "light")

    @Test
    fun markdownMermaidDark() = renderMarkdownMermaid(dark = true, suffix = "dark")

    @Test
    fun mermaidFullscreenLight() = renderMermaidFullscreen(dark = false, suffix = "light")

    @Test
    fun mermaidFullscreenDark() = renderMermaidFullscreen(dark = true, suffix = "dark")

    @Test
    fun gitWorkspaceChangesLight() = renderGitWorkspaceChanges(dark = false, suffix = "light")

    @Test
    fun gitWorkspaceChangesDark() = renderGitWorkspaceChanges(dark = true, suffix = "dark")

    @Test
    fun gitWorkspaceDiffLight() = renderGitWorkspaceDiff(dark = false, suffix = "light")

    @Test
    fun gitWorkspaceDiffDark() = renderGitWorkspaceDiff(dark = true, suffix = "dark")

    @Test
    fun gitWorkspaceHistoryLight() = renderGitWorkspaceHistory(dark = false, suffix = "light")

    @Test
    fun gitWorkspaceHistoryDark() = renderGitWorkspaceHistory(dark = true, suffix = "dark")

    @Test
    fun gitCommitDetailLight() = renderGitCommitDetail(dark = false, suffix = "light")

    @Test
    fun gitCommitDetailDark() = renderGitCommitDetail(dark = true, suffix = "dark")

    @Test
    fun hostMonitorLight() = renderHostMonitor(dark = false, suffix = "light")

    @Test
    fun hostMonitorDark() = renderHostMonitor(dark = true, suffix = "dark")

    private fun renderFilesBrowser(dark: Boolean, suffix: String) {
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
                )
            }
        }

        compose.onNodeWithTag("files-tool-row").assertIsDisplayed()
        compose.onNodeWithTag("files-search-field").assertIsDisplayed()
        capture("files-browser-$suffix.png")
    }

    private fun renderFilesCreate(dark: Boolean, suffix: String) {
        val state = FilesBrowserUiState(
            currentPath = "/home/deploy/fieldnotes",
            breadcrumbs = FilesBrowserUiState.buildBreadcrumbs("/home/deploy/fieldnotes"),
            isCreatingFile = true,
            newFileName = "release-notes.md",
            entries = listOf(
                RemoteFileEntry("docs", "/home/deploy/fieldnotes/docs", RemoteEntryKind.DIRECTORY, 4096L, 0b111_101_101, 1_795_028_760L),
            ),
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
                )
            }
        }

        compose.onNodeWithTag("files-create-sheet-header").assertIsDisplayed()
        capture("files-create-$suffix.png")
    }

    private fun renderDirectoryPicker(dark: Boolean, suffix: String) {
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
            ShinTheme(dark = dark) {
                DirectoryPickerSheet(
                    state = state,
                    onOpenDirectory = {},
                    onOpenParent = {},
                    onToggleHidden = {},
                    onSelectCurrent = {},
                    onDismiss = {},
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }

        compose.onNodeWithTag("directory-picker-sheet-header").assertIsDisplayed()
        capture("files-directory-picker-$suffix.png")
    }

    private fun renderFilePreviewHighlight(dark: Boolean, suffix: String) {
        val code = """
            import Foundation

            public actor SyncPipelineCoordinator {
                private var pending: [String] = []
                private var generation: Int = 0

                public init() {}

                public func enqueue(_ item: String) {
                    pending.append(item)
                }

                public func flushBatch(limit: Int = 32) async throws -> [String] {
                    generation += 1
                    let slice = Array(pending.prefix(limit))
                    pending.removeFirst(slice.count)
                    return slice
                }

                public func count() -> Int { pending.count }
            }
        """.trimIndent()

        compose.setContent {
            ShinTheme(dark = dark) {
                FilePreviewEditorSheet(
                    path = "/home/deploy/fieldnotes/src/SyncPipelineCoordinator.swift",
                    content = code,
                    onSave = {},
                    onDismiss = {},
                    highlightLine = 13,
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }

        compose.onNodeWithTag("file-editor-top-bar").assertIsDisplayed()
        compose.onNodeWithTag("file-editor-highlighted-line-13").assertIsDisplayed()
        capture("file-editor-code-$suffix.png")
    }

    private fun renderFileEditorEditing(dark: Boolean, suffix: String) {
        val code = """
            import React from "react";

            export function Card({ title, body }: { title: string; body: string }) {
                return (
                    <article className="card card--notes">
                        <header className="card__header">
                            <h3>{title}</h3>
                        </header>
                        <p>{body}</p>
                    </article>
                );
            }
        """.trimIndent()

        compose.setContent {
            ShinTheme(dark = dark) {
                FilePreviewEditorSheet(
                    path = "/home/deploy/fieldnotes/src/Card.tsx",
                    content = code,
                    onSave = {},
                    onDismiss = {},
                    initialEditing = true,
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }

        compose.onNodeWithTag("file-editor-top-bar").assertIsDisplayed()
        capture("file-editor-editing-$suffix.png")
    }

    private fun renderMarkdownMermaid(dark: Boolean, suffix: String) {
        val sample = """
            # Sync Pipeline & Architecture Spec

            ## Release Verification Overview

            Fieldnotes syncs **offline edits**, *staged attachments*, ~~retired edge gestures~~, and inline `hc send` envelopes via [the sync spec](https://example.com/spec).

            > [!NOTE]
            > Zero-WebView native Compose rendering with deterministic Sugiyama Mermaid layout.

            | Surface | Render Engine | Theme |
            | :--- | :--- | ---: |
            | Markdown + Mermaid | Compose Canvas | Light & Dark |
            | Code Preview | Monospace Gutter | Parity |

            ```mermaid
            flowchart TD
              A[User Tap] --> B[Parse Link]
              B --> C{Exists?}
              C -->|Dir| D[Files Browser]
              C -->|File| E[Native Preview]
            ```

            ```kotlin
            val parity: Boolean = true // 1:1 iOS craft
            ```
        """.trimIndent()

        compose.setContent {
            ShinTheme(dark = dark) {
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
        capture("markdown-mermaid-$suffix.png")
    }

    private fun renderMermaidFullscreen(dark: Boolean, suffix: String) {
        val source = """
            flowchart TD
              subgraph Mobile
                A[Tap Link] --> B[Parse Path]
              end
              subgraph Hub
                B --> C{Check?}
                C -->|Missing| D[Not Found]
                C -->|Dir| E[Browser]
                C -->|File| F[Preview]
              end
        """.trimIndent()
        val drawList = (MermaidLayout.layout(source) as MermaidResult.Success).drawList

        compose.setContent {
            ShinTheme(dark = dark) {
                MermaidFullscreenSheet(
                    drawList = drawList,
                    onDismiss = {},
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }

        compose.onNodeWithTag("mermaid-fullscreen-sheet").assertIsDisplayed()
        compose.onNodeWithTag("mermaid-fullscreen-top-bar").assertIsDisplayed()
        capture("mermaid-fullscreen-$suffix.png")
    }

    private fun renderGitWorkspaceChanges(dark: Boolean, suffix: String) {
        val cardDiff = """
            +line 1
            +line 2
            +line 3
            +line 4
            +line 5
            +line 6
            -old 1
            -old 2
            -old 3
        """.trimIndent()
        val state = GitWorkspaceUiState(
            repoRoot = "/home/deploy/fieldnotes",
            selectedTab = GitWorkspaceTab.CHANGES,
            canPickDirectory = true,
            status = GitStatusSummary(
                branch = "feat/ui-atlas-rich-fixtures",
                upstream = "origin/feat/ui-atlas-rich-fixtures",
                ahead = 0,
                behind = 0,
                files = listOf(
                    GitFileChange("src/NewPreviewCard.swift", "A", " "),
                    GitFileChange("src/QuickSwitcherCard.swift", "R", " "),
                    GitFileChange("config/release.xcconfig", "U", " "),
                    GitFileChange("src/Card.tsx", " ", "M", diff = cardDiff),
                    GitFileChange("src/LegacyEdgeSwipe.swift", " ", "D"),
                    GitFileChange("docs/notes-draft.md", "?", "?"),
                ),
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

        compose.onNodeWithTag("git-header-bar").assertIsDisplayed()
        capture("git-workspace-changes-$suffix.png")
    }

    private fun renderGitWorkspaceDiff(dark: Boolean, suffix: String) {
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
                branch = "feat/ui-atlas-rich-fixtures",
                files = listOf(GitFileChange("src/Card.tsx", " ", "M")),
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
                )
            }
        }

        compose.onNodeWithTag("git-detail-nav-bar").assertIsDisplayed()
        capture("git-workspace-diff-$suffix.png")
    }

    private fun renderGitWorkspaceHistory(dark: Boolean, suffix: String) {
        val state = GitWorkspaceUiState(
            repoRoot = "/home/deploy/fieldnotes",
            selectedTab = GitWorkspaceTab.BRANCHES,
            canPickDirectory = true,
            status = GitStatusSummary(
                branch = "feat/ui-atlas-rich-fixtures",
            ),
            branches = listOf(
                GitBranch("feat/ui-atlas-rich-fixtures", isCurrent = true, upstream = "origin/feat/ui-atlas-rich-fixtures"),
                GitBranch("main", isCurrent = false, upstream = "origin/main"),
            ),
            recentCommits = listOf(
                GitCommit("4b260569abcdef", "Deploy Bot", "4 days ago", "Harden UI Atlas coverage gate & rich Tier A fixtures", decorations = "feat/ui-atlas-rich-fixtures"),
                GitCommit("91d2e3f4abcdef", "Alex Chen", "5 days ago", "Retire right-edge swipe in favor of KeyBar S1+ card", decorations = "origin/main"),
                GitCommit("3c4d5e6fabcdef", "Alex Chen", "6 days ago", "Add Mermaid fullscreen zoom viewer and GFM table support"),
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

        compose.onNodeWithTag("git-header-bar").assertIsDisplayed()
        capture("git-workspace-history-$suffix.png")
    }

    private fun renderGitCommitDetail(dark: Boolean, suffix: String) {
        val commit = GitCommit(
            hash = "4b260569abcdef1234567890",
            author = "Deploy Bot",
            date = "4 days ago",
            subject = "Harden UI Atlas coverage gate & rich Tier A fixtures",
            decorations = "feat/ui-atlas-rich-fixtures",
        )
        val patch = """
            diff --git a/feature/files-git/GitWorkspaceSheet.kt b/feature/files-git/GitWorkspaceSheet.kt
            --- a/feature/files-git/GitWorkspaceSheet.kt
            +++ b/feature/files-git/GitWorkspaceSheet.kt
            @@ -84,6 +84,8 @@ fun GitWorkspaceSheet() {
             ShinTopBar(
                 title = stringResource(ShinStrings.GitTitle.resourceId),
            +    subtitle = branchLabel,
             )
            -FilesGitSegmentedBar(options = tabs)
            +ShinSegmentedControl(options = tabs)
        """.trimIndent() + "\n"

        compose.setContent {
            ShinTheme(dark = dark) {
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
        capture("git-commit-detail-$suffix.png")
    }

    private fun renderHostMonitor(dark: Boolean, suffix: String) {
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
                )
            }
        }

        compose.onNodeWithTag("monitor-top-bar").assertIsDisplayed()
        compose.onNodeWithTag("monitor-identity-card").assertIsDisplayed()
        compose.onNodeWithTag("monitor-open-top-row").assertIsDisplayed()
        capture("host-monitor-$suffix.png")
    }

    private fun capture(fileName: String) {
        val dir = File(requireNotNull(System.getProperty("shinphony.m8.review.dir")))
        dir.mkdirs()
        val output = File(dir, fileName)
        compose.onRoot().captureRoboImage(output.absolutePath)
        check(output.isFile && output.length() > 0) { "Expected non-empty Roborazzi output at ${output.absolutePath}" }
    }
}
