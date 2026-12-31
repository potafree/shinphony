package net.potafree.shinphony.core.routing

import net.potafree.shinphony.core.models.session.SessionProvider
import net.potafree.shinphony.core.models.session.SessionTarget
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class SessionDisplayTitleTest {
    private fun hcTarget(
        name: String = "t1",
        hcName: String? = null,
        hcSpace: String? = null,
        directory: String? = null,
        hcTitle: String? = "Fix the flaky login test in CI right now",
        hcSocket: String? = "/run/hc.sock",
        hcCoreId: String? = "core-alpha",
        hcCreatedMs: Long? = 1000L,
    ) = SessionTarget(
        provider = SessionProvider.HC,
        identity = "",
        name = name,
        directory = directory,
        hcName = hcName,
        hcSpace = hcSpace,
        hcSocket = hcSocket,
        hcCoreId = hcCoreId,
        hcCreatedMs = hcCreatedMs,
        hcTitle = hcTitle,
        hcSession = "default",
    )

    @Test
    fun `hc precedence prefers manual Shinphony rename over hcName hcSpace folder and address`() {
        val target = hcTarget(
            name = "t7",
            hcName = "Herdr Name",
            hcSpace = "Space Alpha",
            directory = "/home/dev/shinphony",
            hcTitle = "Codex auto prompt title MUST NOT APPEAR",
        )
        val fromOpen = SessionDisplayTitle.resolve(
            openTitle = "  My Custom Tab  ",
            hasCustomTitle = true,
            customTitle = "Persisted Custom",
            target = target,
        )
        assertEquals("My Custom Tab", fromOpen.primary)

        val fromStore = SessionDisplayTitle.resolve(
            openTitle = "Codex auto prompt title MUST NOT APPEAR",
            hasCustomTitle = false,
            customTitle = "Persisted Custom",
            target = target,
        )
        assertEquals("Persisted Custom", fromStore.primary)
    }

    @Test
    fun `hc precedence falls through hcName then hcSpace then folder then address and never leaks hcTitle`() {
        val withHcName = hcTarget(
            name = "t1",
            hcName = "API Worker",
            hcSpace = "Backend",
            directory = "/home/dev/api",
            hcTitle = "Claude: refactor oauth middleware",
        )
        assertEquals("API Worker", SessionDisplayTitle.resolve(target = withHcName).primary)

        val withLiveHcName = hcTarget(
            name = "t1",
            hcName = "Live Bot",
            hcSpace = "Backend",
            directory = "/home/dev/api",
            hcTitle = "AGY prompt text",
        )
        assertEquals(
            "Live Bot",
            SessionDisplayTitle.resolve(
                target = withHcName,
                liveTarget = withLiveHcName,
                liveHcNameKnown = true,
            ).primary,
        )

        // When live snapshot explicitly confirms hcName is cleared, fall through to hcSpace (not stale target.hcName).
        val clearedLive = withHcName.copy(hcName = null)
        assertEquals(
            "Backend",
            SessionDisplayTitle.resolve(
                target = withHcName,
                liveTarget = clearedLive,
                liveHcNameKnown = true,
            ).primary,
        )

        // Mismatched incarnation must NOT contaminate title from liveTarget.
        val wrongIncarnation = withHcName.copy(hcName = "Wrong Bot", hcCreatedMs = 9999L)
        assertEquals(
            "API Worker",
            SessionDisplayTitle.resolve(
                target = withHcName,
                liveTarget = wrongIncarnation,
                liveHcNameKnown = true,
            ).primary,
        )

        val withSpaceOnly = hcTarget(
            name = "t2",
            hcName = null,
            hcSpace = "Design System",
            directory = "/home/dev/ui",
            hcTitle = "Summarize PR diff",
        )
        assertEquals("Design System", SessionDisplayTitle.resolve(target = withSpaceOnly).primary)

        val withPosixFolder = hcTarget(
            name = "t3",
            hcName = null,
            hcSpace = null,
            directory = "/home/dev/mobile-app/",
            hcTitle = "Write unit tests",
        )
        assertEquals("mobile-app", SessionDisplayTitle.resolve(target = withPosixFolder).primary)

        val withWindowsFolder = hcTarget(
            name = "t4",
            hcName = null,
            hcSpace = null,
            directory = "C:\\work\\hook-daemon\\",
            hcTitle = "Check build logs",
        )
        assertEquals("hook-daemon", SessionDisplayTitle.resolve(target = withWindowsFolder).primary)

        val addressFallback = hcTarget(
            name = "t5",
            hcName = null,
            hcSpace = null,
            directory = null,
            hcTitle = "Run cargo test now",
        )
        assertEquals("t5", SessionDisplayTitle.resolve(target = addressFallback).primary)

        // Even when openTitle equals an old hcTitle with hasCustomTitle=null, HC never uses it.
        assertEquals(
            "t5",
            SessionDisplayTitle.resolve(
                openTitle = "Run cargo test now",
                hasCustomTitle = null,
                target = addressFallback,
            ).primary,
        )
    }

    @Test
    fun `non hc providers resolve manual rename then target name then folder`() {
        val tmux = SessionTarget(
            provider = SessionProvider.TMUX,
            identity = "",
            name = "dev-server",
            directory = "/home/dev/repo",
            tmuxServerPid = 42,
            tmuxSessionId = "$1",
            tmuxSessionCreated = 100L,
        )
        assertEquals("Custom Tmux", SessionDisplayTitle.resolve(customTitle = "Custom Tmux", target = tmux).primary)
        assertEquals("dev-server", SessionDisplayTitle.resolve(target = tmux).primary)

        val blankNameSsh = SessionTarget(
            provider = SessionProvider.SSH,
            identity = "",
            name = "",
            directory = "/srv/logs",
        )
        assertEquals("logs", SessionDisplayTitle.resolve(target = blankNameSsh).primary)
        assertEquals("prod", SessionDisplayTitle.resolve(target = null, serverName = "prod").primary)
    }

    @Test
    fun `boundedName rejects control and bidi characters`() {
        assertNull(SessionDisplayTitle.boundedName("bad\u0000name"))
        assertNull(SessionDisplayTitle.boundedName("rtl\u202Eoverride"))
        assertNull(SessionDisplayTitle.boundedName("iso\u2066mark"))
        assertNull(SessionDisplayTitle.boundedName("   "))
        assertNull(SessionDisplayTitle.boundedName("a".repeat(513)))
        assertEquals("clean", SessionDisplayTitle.boundedName("  clean  "))
    }

    @Test
    fun `disambiguate appends address only for colliding same space same harness siblings`() {
        val s1 = SessionDisplayTitle.Sibling(
            id = "a",
            title = SessionDisplayTitle(primary = "Workspace", harness = "Codex"),
            host = "mac-box",
            address = "t1",
            space = "Workspace",
        )
        val s2 = SessionDisplayTitle.Sibling(
            id = "b",
            title = SessionDisplayTitle(primary = "Workspace", harness = "Codex"),
            host = "mac-box",
            address = "t2",
            space = "Workspace",
        )
        val s3 = SessionDisplayTitle.Sibling(
            id = "c",
            title = SessionDisplayTitle(primary = "Workspace", harness = "Claude Code"),
            host = "mac-box",
            address = "t3",
            space = "Workspace",
        )
        val unique = SessionDisplayTitle.Sibling(
            id = "d",
            title = SessionDisplayTitle(primary = "Solo", harness = "Codex"),
            host = "mac-box",
            address = "t4",
            space = "Solo",
        )
        val out = SessionDisplayTitle.disambiguate(listOf(s1, s2, s3, unique))
        assertEquals("t1", out.getValue("a").disambiguator)
        assertEquals("t2", out.getValue("b").disambiguator)
        assertNull(out.getValue("c").disambiguator)
        assertNull(out.getValue("d").disambiguator)

        // Different hosts use host name as disambiguator.
        val crossHost = SessionDisplayTitle.disambiguate(
            listOf(s1, s2.copy(host = "linux-box")),
        )
        assertEquals("mac-box", crossHost.getValue("a").disambiguator)
        assertEquals("linux-box", crossHost.getValue("b").disambiguator)

        // Identical host and address use ordinal suffix.
        val sameAddr = SessionDisplayTitle.disambiguate(
            listOf(s1, s2.copy(address = "t1")),
        )
        assertEquals("t1 #1", sameAddr.getValue("a").disambiguator)
        assertEquals("t1 #2", sameAddr.getValue("b").disambiguator)
    }

    @Test
    fun `harness metadata avoids duplicating primary badge text`() {
        assertNull(SessionDisplayTitle.secondaryHarness("Claude Code", beside = "Claude Code — Auth"))
        assertEquals("Codex", SessionDisplayTitle.secondaryHarness("Codex", beside = "Backend"))
        assertTrue(SessionDisplayTitle.matchesHarness("agy", "antigravity"))
        assertFalse(SessionDisplayTitle.matchesHarness("zsh", "zsh"))
    }
}
