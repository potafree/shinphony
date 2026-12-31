package net.potafree.shinphony.core.sessions

import kotlinx.coroutines.test.runTest
import net.potafree.shinphony.core.connect.SshDirectTcpIpChannel
import net.potafree.shinphony.core.connect.SshExecResult
import net.potafree.shinphony.core.connect.SshSession
import net.potafree.shinphony.core.connect.SshSftpClient
import net.potafree.shinphony.core.connect.SshShellChannel
import net.potafree.shinphony.core.models.server.ServerPlatform
import net.potafree.shinphony.core.models.session.SessionProvider
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class RemoteSessionDiscoveryTest {

    @Test
    fun `hookFirstCommand prefers validated hook binary and falls back to posix command`() {
        val validSha = "a".repeat(64)
        val cmd = RemoteSessionDiscovery.hookFirstCommand(validSha)
        assertTrue(cmd.contains("shinphony-hook-$validSha"))
        assertTrue(cmd.contains(RemoteSessionDiscovery.HOOK_SESSIONS_HEADER))
        assertTrue(cmd.contains(RemoteSessionDiscovery.TMUX_MARKER))

        val invalidCmd = RemoteSessionDiscovery.hookFirstCommand("../evil;rm -rf /")
        assertFalse(invalidCmd.contains("../evil"))
        assertTrue(invalidCmd.contains("shinphony-hook sessions"))
    }

    @Test
    fun `parses POSIX tmux sessions with windows, panes, zellij, screen, and byobu`() {
        val f = RemoteSessionDiscovery.FIELD_MARKER
        val sample = """
            ${RemoteSessionDiscovery.TMUX_MARKER}
            ${RemoteSessionDiscovery.AVAILABLE_MARKER}
            dev${f}1${f}2${f}${'$'}3${f}4201${f}1730000100${f}/srv/shinphony
            ${RemoteSessionDiscovery.TMUX_WINDOWS_MARKER}
            dev${f}0${f}editor${f}1${f}2
            dev${f}1${f}logs${f}0${f}1
            ${RemoteSessionDiscovery.TMUX_PANES_MARKER}
            dev${f}0${f}0${f}nvim${f}/srv/shinphony${f}1${f}0
            dev${f}0${f}1${f}zsh${f}/srv/shinphony${f}0${f}0
            ${RemoteSessionDiscovery.ZELLIJ_MARKER}
            ${RemoteSessionDiscovery.AVAILABLE_MARKER}
            ${"\u001B"}[32mbuild-session${"\u001B"}[0m (current)
            old-run (EXITED - attach to resurrect)
            ${RemoteSessionDiscovery.SCREEN_MARKER}
            ${RemoteSessionDiscovery.AVAILABLE_MARKER}
            12345.deploy (Detached)
            ${RemoteSessionDiscovery.BYOBU_MARKER}
            ${RemoteSessionDiscovery.AVAILABLE_MARKER}
            ops${f}0${f}1${f}${'$'}9${f}5100${f}1730000200${f}/srv/ops
        """.trimIndent()

        val parsed = RemoteSessionDiscovery.parsePosixOutput(sample)
        assertTrue(DiscoveryManager.TMUX in parsed.availableManagers)
        assertTrue(DiscoveryManager.ZELLIJ in parsed.availableManagers)
        assertTrue(DiscoveryManager.SCREEN in parsed.availableManagers)
        assertTrue(DiscoveryManager.BYOBU in parsed.availableManagers)

        val tmux = parsed.sessions.first { it.manager == DiscoveryManager.TMUX }
        assertEquals("dev", tmux.target.name)
        assertEquals(4201, tmux.target.tmuxServerPid)
        assertEquals("\$3", tmux.target.tmuxSessionId)
        assertEquals(1730000100L, tmux.target.tmuxSessionCreated)
        assertEquals("/srv/shinphony", tmux.target.directory)
        assertEquals(true, tmux.isAttached)
        assertEquals(2, tmux.windowCount)

        assertEquals(2, parsed.tmuxWindows.size)
        val firstWin = parsed.tmuxWindows.first { it.index == 0 }
        assertEquals("editor", firstWin.name)
        assertTrue(firstWin.active)
        assertEquals(2, firstWin.panes.size)
        assertEquals("nvim", firstWin.panes[0].command)

        val zellij = parsed.sessions.filter { it.manager == DiscoveryManager.ZELLIJ }
        assertEquals(1, zellij.size)
        assertEquals("build-session", zellij.single().target.name)

        val screen = parsed.sessions.single { it.manager == DiscoveryManager.SCREEN }
        assertEquals("deploy", screen.target.name)
        assertEquals(false, screen.isAttached)

        val byobu = parsed.sessions.single { it.manager == DiscoveryManager.BYOBU }
        assertEquals("ops", byobu.target.name)
    }

    @Test
    fun `parses Herdr hc ls json extracting full identity, parent, status, and never leaking title into hcName`() {
        val raw = """
            {
              "core": { "id": "core-mac-01" },
              "terminals": [
                {
                  "address": "t1",
                  "name": "Android M2",
                  "where": "Shinphony / 1",
                  "socket": "/tmp/herdr.sock",
                  "created_ms": 1735000000100,
                  "title": "Codex — implement F2.3b home screen",
                  "cwd": "/srv/work/shinphony",
                  "state": "live",
                  "status": {
                    "app": "codex",
                    "state": "blocked",
                    "msg": "Approve Gradle build?"
                  }
                },
                {
                  "address": "t2",
                  "parent": "t1",
                  "where": "Shinphony / 2",
                  "socket": "/tmp/herdr.sock",
                  "created_ms": 1735000000200,
                  "title": "Claude — running unit tests",
                  "cwd": "/srv/work/shinphony/native-android",
                  "state": "live",
                  "status": "working",
                  "agent": "claude-code"
                }
              ]
            }
        """.trimIndent()

        val sessions = RemoteSessionDiscovery.parseHcListJson(raw)
        assertEquals(2, sessions.size)

        val t1 = sessions.first { it.target.name == "t1" }
        assertEquals(SessionProvider.HC, t1.target.provider)
        assertEquals("Android M2", t1.target.hcName)
        assertEquals("Shinphony", t1.target.hcSpace)
        assertEquals("/tmp/herdr.sock", t1.target.hcSocket)
        assertEquals("core-mac-01", t1.target.hcCoreId)
        assertEquals(1735000000100L, t1.target.hcCreatedMs)
        assertEquals("Codex — implement F2.3b home screen", t1.target.hcTitle)
        assertEquals("/srv/work/shinphony", t1.target.directory)
        assertEquals("blocked", t1.activity)
        assertEquals("Approve Gradle build?", t1.message)
        assertEquals("codex", t1.agent)
        assertNull(t1.hcParent)

        val t2 = sessions.first { it.target.name == "t2" }
        assertNull(t2.target.hcName)
        assertEquals("Claude — running unit tests", t2.target.hcTitle)
        assertEquals("t1", t2.hcParent)
        assertEquals("working", t2.activity)
        assertEquals("Claude Code", t2.agent)
    }

    @Test
    fun `adapts Rex pane descriptors into SessionTarget and DiscoveredSession`() {
        val descriptor = RexPaneDescriptor(
            block = "blk-9001",
            sessionId = "sess-abc1234",
            sessionLabel = "Backend",
            instanceId = "inst-1",
            socket = "/tmp/rex.sock",
            directory = "/srv/api",
            isAttached = true,
            observedAtMs = 1735000005000L,
        )
        val discovered = RexSessionTargetAdapter.toDiscoveredSession(descriptor)
        assertEquals(SessionProvider.REX, discovered.target.provider)
        assertEquals("blk-9001", discovered.target.name)
        assertEquals("rex:blk-9001", discovered.target.canonicalIdentity)
        assertEquals("sess-abc1234", discovered.rexSessionId)
        assertEquals("Backend", discovered.rexSessionLabel)
        assertEquals("/srv/api", discovered.target.directory)
    }

    @Test
    fun `discoverServer detects Linux host, parses tmux + hc, and preserves platform`() = runTest {
        val f = RemoteSessionDiscovery.FIELD_MARKER
        val fake = FakeSshSession("srv-linux") { cmd ->
            when {
                cmd == "uname -s" -> execResult(0, "Linux\n")
                cmd == RemoteShellPlatform.POSIX_PROBE_COMMAND -> execResult(0, "${RemoteShellPlatform.POSIX_MARKER}\n")
                cmd.contains(RemoteSessionDiscovery.TMUX_MARKER) -> execResult(
                    0,
                    """
                    ${RemoteSessionDiscovery.TMUX_MARKER}
                    ${RemoteSessionDiscovery.AVAILABLE_MARKER}
                    work${f}1${f}1${f}${'$'}1${f}990${f}1730000000${f}/srv/repo
                    ${RemoteSessionDiscovery.TMUX_WINDOWS_MARKER}
                    work${f}0${f}main${f}1${f}1
                    """.trimIndent(),
                )
                cmd.contains("ls --json") -> execResult(
                    0,
                    """{"core":{"id":"c1"},"terminals":[{"address":"t7","name":"Release","created_ms":100,"state":"live","status":"working"}]}""",
                )
                else -> execResult(1, "")
            }
        }

        val result = RemoteSessionDiscovery.discoverServer(fake, serverId = "srv-linux")
        assertEquals(ServerPlatform.LINUX, result.platform)
        assertEquals(2, result.targets.size)
        assertEquals(1, result.tmuxWindows.size)
        assertEquals("main", result.tmuxWindows.single().name)
        assertTrue(result.warnings.isEmpty())
    }

    @Test
    fun `discoverServer on Windows skips POSIX tmux probe and runs Windows hc discovery`() = runTest {
        val executed = mutableListOf<String>()
        val fake = FakeSshSession("srv-win") { cmd ->
            executed += cmd
            when {
                cmd == "uname -s" -> execResult(1, "")
                cmd == RemoteShellPlatform.POSIX_PROBE_COMMAND -> execResult(1, "")
                cmd == RemoteShellPlatform.WINDOWS_PROBE_COMMAND -> execResult(0, "${RemoteShellPlatform.WINDOWS_MARKER}\r\n")
                cmd.startsWith("powershell.exe") -> execResult(
                    0,
                    """{"core":{"id":"win-core"},"terminals":[{"address":"t1","name":"WinBuild","created_ms":500,"state":"live","status":"idle","cwd":"C:\\dev\\app"}]}""",
                )
                else -> execResult(1, "")
            }
        }

        val result = RemoteSessionDiscovery.discoverServer(
            fake,
            serverId = "srv-win",
            knownPlatform = ServerPlatform.WINDOWS,
        )
        assertEquals(ServerPlatform.WINDOWS, result.platform)
        assertTrue(result.capabilities.usesPowerShell)
        assertFalse(executed.any { it.contains(RemoteSessionDiscovery.TMUX_MARKER) })
        assertEquals(1, result.targets.size)
        assertEquals("WinBuild", result.targets.single().hcName)
    }

    private fun execResult(exitCode: Int, stdout: String): SshExecResult =
        SshExecResult(exitCode, stdout.toByteArray(Charsets.UTF_8), ByteArray(0))

    private class FakeSshSession(
        override val serverId: String,
        private val handler: suspend (String) -> SshExecResult,
    ) : SshSession {
        override val isAlive: Boolean = true
        override suspend fun exec(command: String, stdin: ByteArray?, timeoutMs: Long): SshExecResult =
            handler(command)
        override suspend fun openShell(cols: Int, rows: Int, term: String): SshShellChannel = error("unused")
        override suspend fun openDirectTcpIp(host: String, port: Int): SshDirectTcpIpChannel = error("unused")
        override suspend fun openSftp(): SshSftpClient = error("unused")
        override fun close() = Unit
    }
}
