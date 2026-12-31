package net.potafree.shinphony.core.git

import kotlinx.coroutines.test.runTest
import net.potafree.shinphony.core.connect.SshExecResult
import net.potafree.shinphony.core.models.server.ServerPlatform
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

private class ScriptedGitChannel(
    private val answer: (String, Long?) -> GitCommandResult,
) : GitCommandChannel {
    val commands = mutableListOf<String>()
    val timeouts = mutableListOf<Long?>()

    override suspend fun run(command: String, timeoutMs: Long?): GitCommandResult {
        commands += command
        timeouts += timeoutMs
        return answer(command, timeoutMs)
    }
}

private fun execResult(exitCode: Int, stdout: String = "", stderr: String = ""): SshExecResult =
    SshExecResult(exitCode, stdout.toByteArray(Charsets.UTF_8), stderr.toByteArray(Charsets.UTF_8))

class PlatformGitChannelAndClientTest {
    @Test
    fun `known Windows platform uses PowerShell directly without touching persistent bin-sh`() = runTest {
        val persistent = ScriptedGitChannel { _, _ ->
            throw GitChannelException.OpenFailed("/bin/sh missing")
        }
        val directCommands = mutableListOf<String>()
        val channel = PlatformGitChannel(
            persistent = persistent,
            knownPlatform = { ServerPlatform.WINDOWS },
            direct = { command, _ ->
                directCommands += command
                val decoded = GitQuoting.decodePowerShell(command)
                when {
                    decoded.contains("status --porcelain=v1 -b -z") ->
                        execResult(0, "## main...origin/main [ahead 1]\u0000M  README.md\u0000")
                    decoded.contains("fetch 2>&1") ->
                        execResult(0, "")
                    else -> execResult(0, "main\r\n")
                }
            },
        )
        val client = GitClient(channel)
        val status = client.status("C:/repo")
        val branch = client.currentBranch("C:/repo")
        client.fetch("C:/repo")

        assertEquals("main", status.branch)
        assertEquals(1, status.ahead)
        assertEquals("main", branch)
        assertTrue(persistent.commands.isEmpty(), "known Windows host never opens persistent /bin/sh")
        assertEquals(3, directCommands.size)
        assertTrue(directCommands.all { it.startsWith("powershell") })
    }

    @Test
    fun `unknown Windows host latches persistentShellUnavailable across localized cmd-exe exit-1 and never retries POSIX`() = runTest {
        val localizedErrors = listOf(
            // German cmd.exe single-quote syntax error
            "Die Syntax für den Dateinamen, Verzeichnisnamen oder die Datenträgerbezeichnung ist falsch.",
            // Simplified Chinese cmd.exe single-quote syntax error
            "文件名、目录名或卷标语法不正确。",
            // Japanese cmd.exe single-quote syntax error
            "ファイル名、ディレクトリ名、またはボリューム ラベルの構文が間違っています。",
        )
        val persistentFailures = listOf(
            GitChannelException.OpenFailed("missing /bin/sh"),
            GitChannelException.ChannelDied("shell exited immediately"),
        )

        for ((idx, localizedStderr) in localizedErrors.withIndex()) {
            val failure = persistentFailures[idx % persistentFailures.size]
            val persistent = ScriptedGitChannel { _, _ -> throw failure }
            val directCommands = mutableListOf<String>()
            val channel = PlatformGitChannel(
                persistent = persistent,
                knownPlatform = { null },
                direct = { command, _ ->
                    directCommands += command
                    if (!command.startsWith("powershell")) {
                        return@PlatformGitChannel execResult(1, stderr = localizedStderr)
                    }
                    val script = GitQuoting.decodePowerShell(command)
                    when {
                        script.contains("status --porcelain=v1 -b -z") ->
                            execResult(0, "## feature/win\u0000?? fixture.txt\u0000")
                        script.contains("rev-parse --abbrev-ref HEAD") ->
                            execResult(0, "feature/win\r\n")
                        script.contains("branch -a") ->
                            execResult(0, "*\u001ffeature/win\u001f\u001f\u001frefs/heads/feature/win\n")
                        script.contains("fetch 2>&1") ->
                            execResult(0, "")
                        else -> execResult(0, "")
                    }
                },
            )

            val client = GitClient(channel)
            val status = client.status("C:/repo")
            assertEquals("feature/win", status.branch)
            assertEquals(listOf("fixture.txt"), status.untrackedFiles.map { it.path })
            assertEquals(1, persistent.commands.size, "missing POSIX shell attempted once")
            assertEquals(RemoteGitShell.WINDOWS, channel.effectiveShell())

            val countBeforeSubsequent = directCommands.size
            assertEquals("feature/win", client.currentBranch("C:/repo"))
            assertEquals(listOf("feature/win"), client.branches("C:/repo").map { it.name })
            client.fetch("C:/repo")
            client.status("C:/repo")

            assertEquals(1, persistent.commands.size, "persistent shell never touched again")
            val subsequent = directCommands.drop(countBeforeSubsequent)
            assertEquals(4, subsequent.size)
            assertTrue(
                subsequent.all { it.startsWith("powershell") },
                "0 wasted POSIX attempts after latch; got $subsequent",
            )
        }
    }

    @Test
    fun `direct-only unknown Windows host latches Windows on localized exit-1 cmd-exe error`() = runTest {
        val directCommands = mutableListOf<String>()
        val channel = PlatformGitChannel(
            persistent = null,
            knownPlatform = { null },
            direct = { command, _ ->
                directCommands += command
                if (!command.startsWith("powershell")) {
                    execResult(1, stderr = "文件名、目录名或卷标语法不正确。")
                } else {
                    val script = GitQuoting.decodePowerShell(command)
                    when {
                        script.contains("status --porcelain=v1 -b -z") ->
                            execResult(0, "## main\u0000 M app.kt\u0000")
                        script.contains("pull --ff-only") ->
                            execResult(0, "Already up to date.\n")
                        else -> execResult(0, "")
                    }
                }
            },
        )
        val client = GitClient(channel)
        val status = client.status("C:\\repo")
        assertEquals("main", status.branch)
        assertEquals(RemoteGitShell.WINDOWS, channel.effectiveShell())
        assertEquals(2, directCommands.size) // 1 failed POSIX + 1 Windows fallback

        val pullOut = client.pull("C:\\repo")
        assertTrue(pullOut.contains("Already up to date"))
        assertEquals(3, directCommands.size, "subsequent pull skips POSIX completely")
        assertTrue(directCommands.last().startsWith("powershell"))
    }

    @Test
    fun `POSIX rejected push and network timeout never retry PowerShell`() = runTest {
        val rejectedCommands = mutableListOf<String>()
        val rejectedChannel = PlatformGitChannel(
            knownPlatform = { null },
            direct = { command, _ ->
                rejectedCommands += command
                execResult(
                    exitCode = 1,
                    stdout = "To remote:repo.git\n ! [rejected] main -> main (non-fast-forward)\nerror: failed to push some refs",
                )
            },
        )
        val rejectedClient = GitClient(rejectedChannel)
        val pushErr = assertThrows(GitCommandException.Failed::class.java) {
            kotlinx.coroutines.runBlocking { rejectedClient.push("/srv/app") }
        }
        assertTrue(pushErr.message.contains("non-fast-forward"))
        assertFalse(pushErr.message.contains("powershell"))
        assertEquals(1, rejectedCommands.size, "git returned an error; never retry PowerShell")

        val timeoutCommands = mutableListOf<String>()
        val timeoutChannel = PlatformGitChannel(
            knownPlatform = { null },
            direct = { command, _ ->
                timeoutCommands += command
                throw GitChannelException.Timeout("timed out after 120s")
            },
        )
        val timeoutClient = GitClient(timeoutChannel)
        assertThrows(GitCommandException.Remote::class.java) {
            kotlinx.coroutines.runBlocking { timeoutClient.fetch("/srv/app") }
        }
        assertEquals(1, timeoutCommands.size, "timeouts must NEVER be retried in the other shell")
    }

    @Test
    fun `GitClient runs diff recentCommits fetch pull push over POSIX with GIT_TERMINAL_PROMPT=0`() = runTest {
        val commands = mutableListOf<String>()
        val timeouts = mutableListOf<Long?>()
        val sampleDiff = """
            diff --git a/a.kt b/a.kt
            --- a/a.kt
            +++ b/a.kt
            @@ -1,1 +1,2 @@
             line1
            +line2
        """.trimIndent() + "\n"
        val channel = PlatformGitChannel(
            knownPlatform = { ServerPlatform.LINUX },
            direct = { command, timeout ->
                commands += command
                timeouts += timeout
                when {
                    command.contains("git diff") -> execResult(0, sampleDiff)
                    command.contains("git log") ->
                        execResult(0, "* \u001f1234567890abcdef\u001f12345678\u001fBob\u001f2026-12-28\u001fHEAD -> main\u001fInit\n")
                    command.contains("git fetch") -> execResult(0, "")
                    command.contains("git pull --ff-only") -> execResult(0, "Already up to date.\n")
                    command.contains("git push") -> execResult(0, "Everything up-to-date\n")
                    else -> execResult(0, "")
                }
            },
        )
        val client = GitClient(channel)
        val diffDoc = client.diff("/srv/my app", path = "a.kt")
        assertEquals(1, diffDoc.files.size)
        assertEquals(1, diffDoc.files[0].additions)

        val commits = client.recentCommits("/srv/my app", limit = 10)
        assertEquals(1, commits.size)
        assertEquals("Init", commits[0].subject)

        client.fetch("/srv/my app")
        client.pull("/srv/my app")
        client.push("/srv/my app")

        val remoteCmds = commands.filter {
            it.contains("git fetch") || it.contains("git pull") || it.contains("git push")
        }
        assertEquals(3, remoteCmds.size)
        assertTrue(remoteCmds.all { it.contains("GIT_TERMINAL_PROMPT=0") && it.contains("'/srv/my app'") })
        assertTrue(timeouts.takeLast(3).all { it == GitClient.REMOTE_TIMEOUT_MS })
    }

    @Test
    fun `showCommit and windowsShowCommit place validated hex hash before double-dash and reject option injection`() {
        val validHash = "a1b2c3d4e5f60718"
        val posixCmd = GitCommands.showCommit("/srv/app", validHash)
        assertTrue(posixCmd.contains("--no-ext-diff '$validHash' --"), "Expected validated hash before -- in POSIX showCommit: $posixCmd")
        assertFalse(posixCmd.contains("-- '$validHash'"), "Must not place hash after -- in POSIX showCommit: $posixCmd")

        val winDecoded = GitQuoting.decodePowerShell(GitCommands.windowsShowCommit("C:/repo", validHash))
        assertTrue(winDecoded.contains("--no-ext-diff '$validHash' --"), "Expected validated hash before -- in Windows showCommit: $winDecoded")
        assertFalse(winDecoded.contains("-- '$validHash'"), "Must not place hash after -- in Windows showCommit: $winDecoded")

        val badInputs = listOf("--ext-diff", "--output=/tmp/x", "HEAD~1;rm", "abc", "", "zzzz1234", "-n1")
        for (bad in badInputs) {
            assertThrows(IllegalArgumentException::class.java, {
                GitCommands.showCommit("/srv/app", bad)
            }, "Expected POSIX showCommit to reject '$bad'")
            assertThrows(IllegalArgumentException::class.java, {
                GitCommands.windowsShowCommit("C:/repo", bad)
            }, "Expected Windows showCommit to reject '$bad'")
        }
    }
}
