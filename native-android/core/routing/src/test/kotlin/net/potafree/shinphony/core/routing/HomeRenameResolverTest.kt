package net.potafree.shinphony.core.routing

import net.potafree.shinphony.core.models.session.OpenSessionRecord
import net.potafree.shinphony.core.models.session.SessionProvider
import net.potafree.shinphony.core.models.session.SessionTarget
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class HomeRenameResolverTest {
    private val tmuxTarget = SessionTarget(
        provider = SessionProvider.TMUX,
        identity = "",
        name = "work",
        tmuxServerPid = 100,
        tmuxSessionId = "$2",
        tmuxSessionCreated = 500L,
    )

    private val hcHelperTarget = SessionTarget(
        provider = SessionProvider.HC,
        identity = "",
        name = "t9",
        hcName = null,
        hcSpace = "Research",
        directory = "/home/dev/research",
        hcSocket = "/run/hc.sock",
        hcCoreId = "core-1",
        hcCreatedMs = 2000L,
        hcTitle = "Auto generated agent prompt MUST NOT leak",
    )

    @Test
    fun `canRename returns false for finished history and unplaced push rows`() {
        val history = HomeRenameItem(
            rowId = "history:srv-1/t1",
            serverId = "srv-1",
            isFinishedHistory = true,
            target = hcHelperTarget,
        )
        val pushOnly = HomeRenameItem(
            rowId = "push:evt-123",
            serverId = "srv-1",
            isPushOnly = true,
            rawTitle = "Build finished",
        )
        assertFalse(HomeRenameResolver.canRename(history))
        assertNull(HomeRenameResolver.resolve(history, emptyList(), emptyList()))
        assertFalse(HomeRenameResolver.canRename(pushOnly))
        assertNull(HomeRenameResolver.resolve(pushOnly, emptyList(), emptyList()))
    }

    @Test
    fun `resolves open tmux tab matched via window name and prefill never uses raw zsh over custom title`() {
        val openTmux = OpenSessionRecord(
            id = "tab-tmux",
            serverId = "srv-1",
            title = "zsh",
            target = tmuxTarget,
            hasCustomTitle = false,
        )
        val item = HomeRenameItem(
            rowId = "agent-tmux-win",
            serverId = "srv-1",
            mux = "tmux",
            sessionName = "work",
            windowName = "zsh",
            rawTitle = "zsh",
        )

        assertTrue(HomeRenameResolver.canRename(item, listOf(openTmux), emptyList()))
        val resolved = HomeRenameResolver.resolve(item, listOf(openTmux), emptyList())
        assertEquals(RenameTarget.OpenSession("tab-tmux"), resolved)

        // With custom title stored, prefill uses the custom title rather than "zsh".
        val customTitles = mapOf("srv-1" to mapOf(tmuxTarget.canonicalIdentity to "Deploy Console"))
        assertEquals(
            "Deploy Console",
            HomeRenameResolver.prefillTitle(resolved!!, listOf(openTmux), customTitles),
        )

        // Without custom title, prefill prefers tmux session name "work" over raw shell command "zsh".
        assertEquals(
            "work",
            HomeRenameResolver.prefillTitle(resolved, listOf(openTmux), emptyMap()),
        )
    }

    @Test
    fun `resolves closed nested hc helper as durable target and prefill uses name-first title`() {
        val helperDiscovered = DiscoveredTarget(
            id = "helper-t9",
            serverId = "srv-1",
            target = hcHelperTarget,
            isHelper = true,
            parentId = "root-t1",
            mux = "hc",
            windowName = "t9",
        )
        val item = HomeRenameItem(
            rowId = "helper-t9",
            serverId = "srv-1",
            mux = "hc",
            windowName = "t9",
            fallbackTitle = "Auto generated agent prompt MUST NOT leak",
        )

        assertTrue(HomeRenameResolver.canRename(item, emptyList(), listOf(helperDiscovered)))
        val resolved = HomeRenameResolver.resolve(item, emptyList(), listOf(helperDiscovered))
        assertEquals(RenameTarget.DurableTarget("srv-1", hcHelperTarget), resolved)
        assertEquals(
            "Research",
            HomeRenameResolver.prefillTitle(
                resolved = resolved!!,
                openSessions = emptyList(),
                liveTargets = listOf(helperDiscovered),
                fallbackTitle = "Auto generated agent prompt MUST NOT leak",
            ),
        )
    }
}
