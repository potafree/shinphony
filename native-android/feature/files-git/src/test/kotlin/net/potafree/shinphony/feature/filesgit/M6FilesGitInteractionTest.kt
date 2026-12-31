package net.potafree.shinphony.feature.filesgit

import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextInput
import kotlinx.coroutines.test.runTest
import net.potafree.shinphony.core.connect.SshExecResult
import net.potafree.shinphony.core.files.FilePreviewCategory
import net.potafree.shinphony.core.files.SftpFileBrowser
import net.potafree.shinphony.core.git.GitClient
import net.potafree.shinphony.core.git.GitCommit
import net.potafree.shinphony.core.git.GitDiffDocument
import net.potafree.shinphony.core.git.HostMonitorHistory
import net.potafree.shinphony.core.git.HostMonitorPauseReason
import net.potafree.shinphony.core.git.HostMonitorPlatform
import net.potafree.shinphony.core.git.HostMonitorPollerState
import net.potafree.shinphony.core.git.HostMonitorSnapshot
import net.potafree.shinphony.core.git.HostMonitorNetwork
import net.potafree.shinphony.core.git.PlatformGitChannel
import net.potafree.shinphony.design.compose.ShinTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "en-rUS-w393dp-h851dp-notnight-xxhdpi")
class M6FilesGitInteractionTest {

    @get:Rule
    val compose = createComposeRule()

    @Test
    fun tappingMermaidOpensFullscreenWithResetZoom() {
        val sample = "# Flow\n\n```mermaid\nflowchart LR\n  A[One] --> B[Two]\n```"
        compose.setContent {
            ShinTheme(dark = false) {
                MarkdownViewerSheet(
                    title = "FLOW.md",
                    markdown = sample,
                    onSafeExternalLink = {},
                    onDismiss = {},
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }

        compose.onNodeWithTag("mermaid-diagram-canvas").assertIsDisplayed().performClick()
        compose.onNodeWithTag("mermaid-fullscreen-sheet").assertIsDisplayed()
        compose.onNodeWithTag("mermaid-reset-zoom").assertIsDisplayed().performClick()
        compose.onNodeWithTag("mermaid-fullscreen-close").performClick()
        compose.onNodeWithTag("markdown-native-view").assertIsDisplayed()
    }

    @Test
    fun filePreviewEditorSupportsEditDirtyDiscardAndSave() {
        var savedContent: String? = null
        var dismissed = 0

        compose.setContent {
            ShinTheme(dark = false) {
                FilePreviewEditorSheet(
                    path = "/srv/app.kt",
                    content = "val a = 1",
                    onSave = { savedContent = it },
                    onDismiss = { dismissed += 1 },
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }

        compose.onNodeWithTag("file-editor-edit-button").assertIsDisplayed().performClick()
        compose.onNodeWithTag("file-editor-input").assertIsDisplayed().performTextInput("2")

        // Closing while dirty must show inline discard banner instead of dismissing immediately
        compose.onNodeWithTag("file-editor-close-button").performClick()
        assertEquals(0, dismissed)
        compose.onNodeWithTag("file-editor-discard-banner").assertIsDisplayed()

        // Cancel discard, then Save
        compose.onNodeWithTag("file-editor-discard-cancel").performClick()
        compose.onNodeWithTag("file-editor-save-button").performClick()
        assertNotNull(savedContent)
        assertTrue(savedContent!!.contains("2"))
    }

    @Test
    fun imageSampleSizeCapsDecodeDimensionsToPowerOfTwoUnder2048() {
        assertEquals(1, NativeImageDecoder.computeSampleSize(800, 600, maxDimensionPx = 2048))
        assertEquals(2, NativeImageDecoder.computeSampleSize(4096, 2048, maxDimensionPx = 2048))
        assertEquals(4, NativeImageDecoder.computeSampleSize(8192, 4096, maxDimensionPx = 2048))
    }

    @Test
    fun filesBrowserControllerCreatesFileClassifiesPreviewsAndSavesEdits() = runTest {
        val sftp = FakeSshSftpClient().apply {
            putDir("/srv")
            putFile("/srv/main.kt", "fun main() {}\r\n".toByteArray())
            putFile("/srv/photo.png", byteArrayOf(0x89.toByte(), 0x50, 0x4E, 0x47))
            putFile("/srv/doc.pdf", "%PDF-1.4\n".toByteArray())
        }
        val controller = FilesBrowserController(SftpFileBrowser(sftp), initialPath = "/srv")
        controller.refresh()

        controller.openNewFileForm()
        controller.updateNewFileName("notes.md")
        controller.submitNewFile()
        assertNull(controller.state.value.errorMessage)
        assertTrue(controller.state.value.entries.any { it.name == "notes.md" })

        val ktEntry = controller.state.value.entries.first { it.name == "main.kt" }
        controller.openPreview(ktEntry)
        assertEquals(FilePreviewCategory.CODE, controller.state.value.previewCategory)
        assertEquals("\r\n", controller.state.value.previewLineEnding)

        controller.saveEditedPreview("fun main() { println(1) }\n")
        assertTrue(controller.state.value.savedNoticeVisible)
        assertEquals("fun main() { println(1) }\r\n", sftp.readFile("/srv/main.kt").toString(Charsets.UTF_8))

        val pngEntry = controller.state.value.entries.first { it.name == "photo.png" }
        controller.openPreview(pngEntry)
        assertEquals(FilePreviewCategory.IMAGE, controller.state.value.previewCategory)
        assertNotNull(controller.state.value.previewBytes)

        val pdfEntry = controller.state.value.entries.first { it.name == "doc.pdf" }
        controller.openPreview(pdfEntry)
        assertEquals(FilePreviewCategory.PDF, controller.state.value.previewCategory)
        assertNotNull(controller.state.value.previewBytes)
    }

    @Test
    fun gitControllerLoadsCommitDetailAndDirectoryPickerSelectsSubdir() = runTest {
        val patch = """
            diff --git a/a.kt b/a.kt
            --- a/a.kt
            +++ b/a.kt
            @@ -1,1 +1,2 @@
             val x = 1
            +val y = 2
        """.trimIndent() + "\n"

        val executed = mutableListOf<String>()
        val channel = PlatformGitChannel(
            direct = { cmd, _ ->
                executed += cmd
                val out = when {
                    cmd.contains(" show ") -> patch
                    cmd.contains("status --porcelain=v1") -> "## main\u0000"
                    else -> ""
                }
                SshExecResult(0, out.toByteArray(), ByteArray(0))
            },
        )
        val gitController = GitWorkspaceController(GitClient(channel), repoRoot = "/srv/repo")
        val commit = GitCommit("abcdef123456", "Alice", "1h ago", "Add y")
        gitController.openCommitDetail(commit)

        assertEquals(commit, gitController.state.value.selectedCommit)
        assertEquals(1, gitController.state.value.selectedCommitDiff.files.size)
        assertTrue(executed.any { it.contains("show") && it.contains("abcdef123456") })

        gitController.changeRepoRoot("/srv/repo/sub")
        assertEquals("/srv/repo/sub", gitController.state.value.repoRoot)

        val sftp = FakeSshSftpClient().apply {
            putDir("/srv")
            putDir("/srv/repo")
            putDir("/srv/repo/sub")
            putFile("/srv/repo/README.md", "hi".toByteArray())
        }
        val picker = DirectoryPickerController(SftpFileBrowser(sftp), initialPath = "/srv")
        picker.refresh()
        assertEquals(listOf("repo"), picker.state.value.directories.map { it.name })
        picker.openDirectory("/srv/repo")
        assertEquals(listOf("sub"), picker.state.value.directories.map { it.name })
        assertFalse(picker.state.value.directories.any { it.name == "README.md" })
    }

    @Test
    fun gitCommitDetailShowsEmptyPatchFallback() {
        val commit = GitCommit("12345678", "Bob", "now", "Merge branch")

        compose.setContent {
            ShinTheme(dark = false) {
                GitCommitDetailSheet(
                    commit = commit,
                    diffDocument = GitDiffDocument.EMPTY,
                    isLoading = false,
                    onDismiss = {},
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }
        compose.onNodeWithText("No patch changes in this commit.").assertIsDisplayed()
    }

    @Test
    fun hostMonitorShowsPausedResumeAndInvokesCallback() {
        var resumed = 0
        var pollerState by mutableStateOf<HostMonitorPollerState>(
            HostMonitorPollerState.Paused(HostMonitorPauseReason.IDLE_TIMEOUT),
        )
        val snap = HostMonitorSnapshot(
            platform = HostMonitorPlatform.LINUX,
            hostname = "box",
            platformDescription = "Linux",
            cores = 4,
            uptimeSeconds = 100.0,
            load = null,
            cpuPercent = 20.0,
            memory = null,
            network = HostMonitorNetwork(),
            disks = emptyList(),
            processes = emptyList(),
        )
        compose.setContent {
            ShinTheme(dark = false) {
                HostMonitorSheet(
                    state = HostMonitorUiState(
                        snapshot = snap,
                        history = HostMonitorHistory(cpuPercent = listOf(10.0, 20.0)),
                        pollerState = pollerState,
                    ),
                    onRefresh = {},
                    onResumeLive = { resumed += 1 },
                    onSelectProcessSort = {},
                    onRequestKill = {},
                    onCancelKill = {},
                    onConfirmKill = {},
                    onDismiss = {},
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }
        compose.onNodeWithTag("monitor-resume-button").assertIsDisplayed().performClick()
        assertEquals(1, resumed)
    }
}
