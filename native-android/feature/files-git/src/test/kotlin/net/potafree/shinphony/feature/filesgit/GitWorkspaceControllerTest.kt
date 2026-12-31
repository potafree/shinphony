package net.potafree.shinphony.feature.filesgit

import kotlinx.coroutines.test.runTest
import net.potafree.shinphony.core.connect.SshExecResult
import net.potafree.shinphony.core.git.GitClient
import net.potafree.shinphony.core.git.PlatformGitChannel
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class GitWorkspaceControllerTest {

    private val sampleStatus = listOf(
        "## feat/files-git...origin/feat/files-git [ahead 2, behind 1]",
        "M  src/App.kt",
        " M README.md",
        "?? notes.md",
    ).joinToString("\u0000") + "\u0000"

    private val sampleBranches = listOf(
        "*\u001ffeat/files-git\u001forigin/feat/files-git\u001f[ahead 2, behind 1]\u001frefs/heads/feat/files-git",
        " \u001fmain\u001forigin/main\u001f\u001frefs/heads/main",
    ).joinToString("\n")

    private val sampleLog = listOf(
        "*\u001f9f8e7d6c5b4a\u001f9f8e7d6c\u001fAlice\u001f2 hours ago\u001fHEAD -> feat/files-git\u001fAdd monochrome diff view",
        "*\u001f1a2b3c4d5e6f\u001f1a2b3c4d\u001fBob\u001f1 day ago\u001fmain\u001fInitial workspace",
    ).joinToString("\n")

    private val sampleDiff = """
        diff --git a/src/App.kt b/src/App.kt
        --- a/src/App.kt
        +++ b/src/App.kt
        @@ -10,3 +10,4 @@ fun render() {
         val title = "Files"
        -val old = false
        +val modern = true
        +val monochrome = true
    """.trimIndent() + "\n"

    private fun createClient(
        executed: MutableList<String>,
        failOn: (String) -> Boolean = { false },
    ): GitClient {
        val channel = PlatformGitChannel(
            direct = { command, _ ->
                executed += command
                if (failOn(command)) {
                    SshExecResult(
                        exitCode = 128,
                        stdout = ByteArray(0),
                        stderr = "fatal: remote rejected".toByteArray(),
                    )
                } else {
                    val stdout = when {
                        command.contains("status --porcelain=v1 -b -z") -> sampleStatus
                        command.contains("branch -a --format=") -> sampleBranches
                        command.contains("log --graph") -> sampleLog
                        command.contains(" diff ") || command.endsWith(" diff") -> sampleDiff
                        else -> "ok\n"
                    }
                    SshExecResult(
                        exitCode = 0,
                        stdout = stdout.toByteArray(),
                        stderr = ByteArray(0),
                    )
                }
            },
        )
        return GitClient(channel)
    }

    @Test
    fun refreshLoadsStatusBranchesAndRecentCommits() = runTest {
        val executed = mutableListOf<String>()
        val controller = GitWorkspaceController(
            gitClient = createClient(executed),
            repoRoot = "/srv/repo",
        )

        controller.refresh()

        val state = controller.state.value
        assertFalse(state.isLoading)
        assertNull(state.errorMessage)
        assertEquals("feat/files-git", state.status?.branch)
        assertEquals(2, state.status?.ahead)
        assertEquals(1, state.status?.behind)
        assertEquals(1, state.status?.stagedFiles?.size)
        assertEquals(1, state.status?.unstagedFiles?.size)
        assertEquals(1, state.status?.untrackedFiles?.size)
        assertEquals(2, state.branches.size)
        assertEquals(2, state.recentCommits.size)
    }

    @Test
    fun stageAndUnstageInvokeGitClientAndRefreshStatus() = runTest {
        val executed = mutableListOf<String>()
        val controller = GitWorkspaceController(
            gitClient = createClient(executed),
            repoRoot = "/srv/repo",
        )

        controller.stage("README.md")
        assertTrue(executed.any { it.contains("add -f --") && it.contains("README.md") })

        controller.unstage("src/App.kt")
        assertTrue(executed.any { it.contains("reset") && it.contains("src/App.kt") })
        assertNull(controller.state.value.errorMessage)
    }

    @Test
    fun openDiffLoadsParsedDiffDocumentAndSwitchesToDiffTab() = runTest {
        val executed = mutableListOf<String>()
        val controller = GitWorkspaceController(
            gitClient = createClient(executed),
            repoRoot = "/srv/repo",
        )

        controller.openDiff("src/App.kt")

        val state = controller.state.value
        assertEquals(GitWorkspaceTab.DIFF, state.selectedTab)
        assertEquals("src/App.kt", state.selectedDiffPath)
        assertEquals(1, state.diffDocument.files.size)
        assertEquals(2, state.diffDocument.files.single().additions)
        assertEquals(1, state.diffDocument.files.single().deletions)
    }

    @Test
    fun fetchPullPushExecuteRemoteVerbsAndRefreshStatus() = runTest {
        val executed = mutableListOf<String>()
        val controller = GitWorkspaceController(
            gitClient = createClient(executed),
            repoRoot = "/srv/repo",
        )

        controller.fetch()
        controller.pull()
        controller.push()

        assertTrue(executed.any { it.contains("fetch") })
        assertTrue(executed.any { it.contains("pull --ff-only") })
        assertTrue(executed.any { it.contains("push") })
        assertNull(controller.state.value.errorMessage)
    }

    @Test
    fun errorDuringRefreshSurfacesInlineErrorMessage() = runTest {
        val executed = mutableListOf<String>()
        val controller = GitWorkspaceController(
            gitClient = createClient(executed, failOn = { it.contains("push") }),
            repoRoot = "/srv/repo",
        )

        controller.push()

        val state = controller.state.value
        assertFalse(state.isBusyAction)
        assertNotNull(state.errorMessage)
        assertTrue(state.errorMessage!!.contains("remote rejected"))
    }
}
