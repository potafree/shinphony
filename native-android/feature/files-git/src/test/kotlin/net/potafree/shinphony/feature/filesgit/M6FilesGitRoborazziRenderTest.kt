package net.potafree.shinphony.feature.filesgit

import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import com.github.takahirom.roborazzi.captureRoboImage
import java.io.File
import net.potafree.shinphony.core.git.GitCommit
import net.potafree.shinphony.core.git.GitDiffParser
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
class M6FilesGitRoborazziRenderTest {

    @get:Rule
    val compose = createComposeRule()

    @Test
    fun markdownNativeMermaidLight() = renderMarkdownNativeMermaid(dark = false, suffix = "light")

    @Test
    fun markdownNativeMermaidDark() = renderMarkdownNativeMermaid(dark = true, suffix = "dark")

    @Test
    fun fileEditorCodeLight() = renderFileEditorCode(dark = false, suffix = "light")

    @Test
    fun fileEditorCodeDark() = renderFileEditorCode(dark = true, suffix = "dark")

    @Test
    fun gitCommitDetailLight() = renderGitCommitDetail(dark = false, suffix = "light")

    @Test
    fun gitCommitDetailDark() = renderGitCommitDetail(dark = true, suffix = "dark")

    @Test
    fun hostMonitorSparklinesLight() = renderHostMonitorSparklines(dark = false, suffix = "light")

    @Test
    fun hostMonitorSparklinesDark() = renderHostMonitorSparklines(dark = true, suffix = "dark")

    private fun renderMarkdownNativeMermaid(dark: Boolean, suffix: String) {
        val sample = """
            # Native Architecture

            Zero-WebView **Compose** rendering with `Sugiyama` Mermaid layout.

            ```mermaid
            flowchart TD
              A([Markdown AST]) --> B[Sugiyama Engine]
              B -->|DrawList| C{Compose Canvas}
              C ==> D[Fullscreen Zoom]
            ```

            ```kotlin
            val nodes: Int = 4 // zero WebView overhead
            ```

            | Component | Runtime |
            | :--- | ---: |
            | Mermaid | Pure JVM |
            | Preview | Compose |
        """.trimIndent()

        compose.setContent {
            ShinTheme(dark = dark) {
                MarkdownViewerSheet(
                    title = "ARCHITECTURE.md",
                    markdown = sample,
                    onSafeExternalLink = {},
                    onDismiss = {},
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }

        compose.onNodeWithTag("markdown-native-view").assertIsDisplayed()
        compose.onNodeWithTag("mermaid-diagram-canvas").assertIsDisplayed()
        capture("markdown-native-mermaid-$suffix.png")
    }

    private fun renderFileEditorCode(dark: Boolean, suffix: String) {
        val code = """
            package net.potafree.shinphony

            // Monochrome syntax preview & inline editor
            fun computeLatency(samples: List<Int>): Int {
                val valid = samples.filter { it >= 0 }
                return if (valid.isEmpty()) 0 else valid.sum() / valid.size
            }
        """.trimIndent()

        compose.setContent {
            ShinTheme(dark = dark) {
                FilePreviewEditorSheet(
                    path = "/srv/shinphony/Metrics.kt",
                    content = code,
                    onSave = {},
                    onDismiss = {},
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }

        compose.onNodeWithTag("file-preview-editor-sheet").assertIsDisplayed()
        compose.onNodeWithText("Metrics.kt").assertIsDisplayed()
        capture("file-editor-code-$suffix.png")
    }

    private fun renderGitCommitDetail(dark: Boolean, suffix: String) {
        val commit = GitCommit(
            hash = "9f8e7d6c5b4a3210fedcba9876543210",
            author = "Alice",
            date = "2 hours ago",
            subject = "Replace WebView markdown renderer with native Compose canvas",
        )
        val patch = """
            diff --git a/feature/files-git/MarkdownViewerSheet.kt b/feature/files-git/MarkdownViewerSheet.kt
            --- a/feature/files-git/MarkdownViewerSheet.kt
            +++ b/feature/files-git/MarkdownViewerSheet.kt
            @@ -140,7 +140,7 @@ fun MarkdownViewerSheet() {
             } else {
            -    OfflineMarkdownWebView(html = html)
            +    NativeMarkdownView(document = parsedDocument)
             }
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

        compose.onNodeWithTag("git-commit-detail-sheet").assertIsDisplayed()
        compose.onNodeWithText("9f8e7d6c", substring = true).assertIsDisplayed()
        capture("git-commit-detail-$suffix.png")
    }

    private fun renderHostMonitorSparklines(dark: Boolean, suffix: String) {
        val processes = listOf(
            HostMonitorProcess(4821, "deploy", "shinphony-daemon", 48.2, 740L * 1024 * 1024),
            HostMonitorProcess(2001, "postgres", "postgres: writer", 12.6, 1_920L * 1024 * 1024),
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
            ),
            processes = processes,
        )
        val history = HostMonitorHistory(
            cpuPercent = listOf(18.0, 22.0, 28.0, 31.0, 25.0, 44.0, 52.0, 46.0, 39.0, 38.4),
            memoryPercent = listOf(61.0, 62.0, 62.5, 63.0, 64.0, 64.2, 65.0, 65.1, 65.5, 65.6),
            netRxKiBPerSec = listOf(420.0, 900.0, 1800.0, 3400.0, 2800.0, 5200.0, 6100.0, 4900.0, 5800.0, 6250.0),
            netTxKiBPerSec = listOf(120.0, 210.0, 380.0, 740.0, 650.0, 1100.0, 1300.0, 980.0, 1180.0, 1220.0),
        )
        val state = HostMonitorUiState(
            snapshot = snapshot,
            history = history,
            pollerState = HostMonitorPollerState.Running,
            processSort = HostMonitorProcessSort.CPU,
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
        compose.onNodeWithTag("monitor-live-pill").assertIsDisplayed()
        compose.onNodeWithTag("monitor-cpu-sparkline").assertIsDisplayed()
        capture("host-monitor-sparklines-$suffix.png")
    }

    private fun capture(fileName: String) {
        val dir = File(requireNotNull(System.getProperty("shinphony.m6.review.dir")))
        dir.mkdirs()
        val output = File(dir, fileName)
        compose.onRoot().captureRoboImage(output.absolutePath)
        check(output.isFile && output.length() > 0) { "Expected non-empty Roborazzi output at ${output.absolutePath}" }
    }
}
