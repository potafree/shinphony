package net.potafree.shinphony.core.inventory

import net.potafree.shinphony.core.models.server.ServerPlatform
import net.potafree.shinphony.core.models.server.ServerProfile
import net.potafree.shinphony.core.models.session.HomePinRecord
import net.potafree.shinphony.core.models.session.OpenSessionRecord
import net.potafree.shinphony.core.models.session.SessionProvider
import net.potafree.shinphony.core.models.session.SessionTarget
import net.potafree.shinphony.core.sessions.DiscoveredSession
import net.potafree.shinphony.core.sessions.DiscoveryManager
import net.potafree.shinphony.core.sessions.RemoteDiscoveryResult
import net.potafree.shinphony.core.sessions.RemoteShellCapabilities
import net.potafree.shinphony.core.sessions.TmuxWindowInfo
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class ConversationTreeAndInventoryTest {

    private val macServer = ServerProfile(
        id = "srv-mac",
        name = "Studio Mac",
        host = "studio.example.test",
        username = "dev",
    )

    @Test
    fun `preserves rawTitle as windowTitle on live tmux window rows while displaying custom title`() {
        val tmuxTarget = SessionTarget(
            provider = SessionProvider.TMUX,
            identity = SessionTarget.tmuxIdentity(serverPid = 4201, sessionId = "\$3", sessionCreated = 1730000100L),
            name = "dev",
            tmuxServerPid = 4201,
            tmuxSessionId = "\$3",
            tmuxSessionCreated = 1730000100L,
        )
        val input = MachineTreeInput(
            server = macServer,
            connected = true,
            discovered = listOf(DiscoveredSession(target = tmuxTarget, manager = DiscoveryManager.TMUX)),
            tmuxWindows = listOf(
                TmuxWindowInfo(sessionName = "dev", index = 0, name = "editor", active = true, paneCount = 1),
                TmuxWindowInfo(sessionName = "dev", index = 1, name = "logs", active = false, paneCount = 1),
            ),
        )
        val customTitles = mapOf(tmuxTarget.canonicalIdentity to "Android Build")

        val machine = ConversationTree.machine(input, customTitles = customTitles)
        val group = machine.groups.single { it.kind == TreeGroupKind.TMUX_SESSION }
        assertEquals("Android Build", group.label)
        assertEquals(2, group.conversations.size)

        val editorRow = group.conversations.first { it.rawTitle == "editor" }
        assertEquals("Android Build · editor", editorRow.title)
        assertEquals("editor", editorRow.rawTitle)
        assertEquals("editor", editorRow.windowName)

        val logsRow = group.conversations.first { it.rawTitle == "logs" }
        assertEquals("Android Build · logs", logsRow.title)
        assertEquals("logs", logsRow.rawTitle)
    }

    @Test
    fun `never leaks Codex, AGY, or Claude hcTitle into primary session titles`() {
        val codexTarget = SessionTarget(
            provider = SessionProvider.HC,
            identity = SessionTarget.hcIdentity("default", "/tmp/hc.sock", "c1", "t1", 100L),
            name = "t1",
            directory = "/srv/repos/shinphony-app",
            hcName = null,
            hcSpace = null,
            hcSocket = "/tmp/hc.sock",
            hcCoreId = "c1",
            hcCreatedMs = 100L,
            hcTitle = "Codex — Refactor entire SSH layer right now",
        )
        val claudeTarget = SessionTarget(
            provider = SessionProvider.HC,
            identity = SessionTarget.hcIdentity("default", "/tmp/hc.sock", "c1", "t2", 200L),
            name = "t2",
            directory = "/srv/repos/docs",
            hcName = "Release Prep",
            hcSpace = "Workspace",
            hcSocket = "/tmp/hc.sock",
            hcCoreId = "c1",
            hcCreatedMs = 200L,
            hcTitle = "Claude — Drafting changelog bullet points",
        )
        val agyTarget = SessionTarget(
            provider = SessionProvider.HC,
            identity = SessionTarget.hcIdentity("default", "/tmp/hc.sock", "c1", "t3", 300L),
            name = "t3",
            directory = null,
            hcName = null,
            hcSpace = "Infra",
            hcSocket = "/tmp/hc.sock",
            hcCoreId = "c1",
            hcCreatedMs = 300L,
            hcTitle = "Antigravity — Check kernel logs",
        )

        val machine = ConversationTree.machine(
            MachineTreeInput(
                server = macServer,
                connected = true,
                discovered = listOf(
                    DiscoveredSession(codexTarget, agent = "codex", activity = "working", hcNameKnown = true),
                    DiscoveredSession(claudeTarget, agent = "claude-code", activity = "blocked", hcNameKnown = true),
                    DiscoveredSession(agyTarget, agent = "agy", activity = "idle", hcNameKnown = true),
                ),
            ),
        )

        val rows = machine.groups.flatMap { it.conversations }
        val byAddress = rows.associateBy { it.target?.name }

        // Folder fallback when hcName and hcSpace are absent — NEVER hcTitle!
        assertEquals("shinphony-app", byAddress["t1"]?.title)
        assertFalse(byAddress["t1"]!!.title.contains("Codex"))
        // Explicit hcName wins over hcSpace and hcTitle
        assertEquals("Release Prep", byAddress["t2"]?.title)
        assertFalse(byAddress["t2"]!!.title.contains("Claude"))
        // hcSpace wins when hcName is absent — NEVER hcTitle!
        assertEquals("Infra", byAddress["t3"]?.title)
        assertFalse(byAddress["t3"]!!.title.contains("Antigravity"))
    }

    @Test
    fun `nests hc child helpers under their parent conversation`() {
        val parentTarget = SessionTarget(
            provider = SessionProvider.HC,
            identity = SessionTarget.hcIdentity("default", "/tmp/hc.sock", "c1", "t10", 100L),
            name = "t10",
            hcName = "Coordinator",
            hcSpace = "M2",
            hcSocket = "/tmp/hc.sock",
            hcCoreId = "c1",
            hcCreatedMs = 100L,
        )
        val helperTarget = SessionTarget(
            provider = SessionProvider.HC,
            identity = SessionTarget.hcIdentity("default", "/tmp/hc.sock", "c1", "t11", 200L),
            name = "t11",
            hcName = "Worker-Home",
            hcSpace = "M2",
            hcSocket = "/tmp/hc.sock",
            hcCoreId = "c1",
            hcCreatedMs = 200L,
        )

        val machine = ConversationTree.machine(
            MachineTreeInput(
                server = macServer,
                connected = true,
                discovered = listOf(
                    DiscoveredSession(parentTarget, activity = "working"),
                    DiscoveredSession(helperTarget, activity = "working", hcParent = "t10"),
                ),
            ),
        )

        val topLevel = machine.groups.flatMap { it.conversations }
        assertEquals(1, topLevel.size)
        val parent = topLevel.single()
        assertEquals("Coordinator", parent.title)
        assertEquals(1, parent.helpers.size)
        assertEquals("Worker-Home", parent.helpers.single().title)
        assertTrue(parent.helpers.single().isHelper)
        assertEquals(1, parent.workingHelpers)
    }

    @Test
    fun `HomeInventoryBuilder partitions needsYou, working, continueWorking, pinned, computers, and snapshot timestamps`() {
        val blockedTarget = SessionTarget(
            provider = SessionProvider.HC,
            identity = SessionTarget.hcIdentity("default", "/tmp/hc.sock", "c1", "t1", 100L),
            name = "t1",
            hcName = "Auth Review",
            hcSpace = "Shinphony",
            hcSocket = "/tmp/hc.sock",
            hcCoreId = "c1",
            hcCreatedMs = 100L,
        )
        val workingTarget = SessionTarget(
            provider = SessionProvider.HC,
            identity = SessionTarget.hcIdentity("default", "/tmp/hc.sock", "c1", "t2", 200L),
            name = "t2",
            hcName = "Build Pipeline",
            hcSpace = "Shinphony",
            hcSocket = "/tmp/hc.sock",
            hcCoreId = "c1",
            hcCreatedMs = 200L,
        )

        val discovery = RemoteDiscoveryResult(
            serverId = macServer.id,
            platform = ServerPlatform.DARWIN,
            capabilities = RemoteShellCapabilities(usesPowerShell = false, supportsPosix = true, platform = ServerPlatform.DARWIN),
            targets = listOf(blockedTarget, workingTarget),
            sessions = listOf(
                DiscoveredSession(
                    target = blockedTarget,
                    agent = "claude-code",
                    activity = "blocked",
                    message = "Allow running gradle test?",
                    observedAtMs = 5_000L,
                    hcPinned = true,
                ),
                DiscoveredSession(
                    target = workingTarget,
                    agent = "codex",
                    activity = "working",
                    observedAtMs = 4_000L,
                ),
            ),
        )

        val openTab = OpenSessionRecord(
            id = "tab-1",
            serverId = macServer.id,
            title = "Auth Review",
            target = blockedTarget,
        )

        val snapshot = HomeInventoryBuilder.build(
            servers = listOf(macServer),
            discoveries = mapOf(macServer.id to discovery),
            openSessions = listOf(openTab),
            pins = listOf(
                HomePinRecord(
                    serverId = macServer.id,
                    targetIdentity = workingTarget.canonicalIdentity,
                    rank = 0,
                ),
            ),
            connectedServerIds = setOf(macServer.id),
            snapshotTimestampsMs = mapOf("tab-1" to 4_500L),
        )

        assertEquals(1, snapshot.needsYou.size)
        assertEquals("Auth Review", snapshot.needsYou.single().title)
        assertEquals(4_500L, snapshot.needsYou.single().snapshotCapturedAtMs)

        assertEquals(1, snapshot.working.size)
        assertEquals("Build Pipeline", snapshot.working.single().title)
        assertNull(snapshot.working.single().snapshotCapturedAtMs)

        assertEquals(2, snapshot.pinned.size)
        assertTrue(snapshot.continueWorking.isNotEmpty())
        assertEquals(1, snapshot.computers.size)
        assertEquals(ServerPlatform.DARWIN, snapshot.computers.single().platform)
        assertEquals(1, snapshot.computers.single().openTabCount)
        assertEquals(1, snapshot.computers.single().needsYouCount)
        assertEquals(1, snapshot.machines.size)
    }

    @Test
    fun `HomeInventoryBuilder includes blocked hc child helpers in needsYou and needsYouCount`() {
        val parentTarget = SessionTarget(
            provider = SessionProvider.HC,
            identity = SessionTarget.hcIdentity("default", "/tmp/hc.sock", "c1", "t10", 100L),
            name = "t10",
            hcName = "Coordinator",
            hcSpace = "Shinphony",
            hcSocket = "/tmp/hc.sock",
            hcCoreId = "c1",
            hcCreatedMs = 100L,
        )
        val blockedHelper = SessionTarget(
            provider = SessionProvider.HC,
            identity = SessionTarget.hcIdentity("default", "/tmp/hc.sock", "c1", "t11", 200L),
            name = "t11",
            hcName = "Worker-Blocked",
            hcSpace = "Shinphony",
            hcSocket = "/tmp/hc.sock",
            hcCoreId = "c1",
            hcCreatedMs = 200L,
        )
        val discovery = RemoteDiscoveryResult(
            serverId = macServer.id,
            platform = ServerPlatform.DARWIN,
            capabilities = RemoteShellCapabilities(usesPowerShell = false, supportsPosix = true, platform = ServerPlatform.DARWIN),
            targets = listOf(parentTarget, blockedHelper),
            sessions = listOf(
                DiscoveredSession(parentTarget, activity = "working", observedAtMs = 1_000L),
                DiscoveredSession(
                    blockedHelper,
                    activity = "blocked",
                    message = "Needs permission",
                    hcParent = "t10",
                    observedAtMs = 2_000L,
                ),
            ),
        )

        val snapshot = HomeInventoryBuilder.build(
            servers = listOf(macServer),
            discoveries = mapOf(macServer.id to discovery),
            connectedServerIds = setOf(macServer.id),
        )
        assertEquals(1, snapshot.needsYou.size)
        assertEquals("Worker-Blocked", snapshot.needsYou.single().title)
        assertEquals(1, snapshot.computers.single().needsYouCount)
    }
}
