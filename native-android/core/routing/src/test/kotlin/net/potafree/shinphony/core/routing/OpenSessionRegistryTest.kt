package net.potafree.shinphony.core.routing

import net.potafree.shinphony.core.models.session.OpenSessionRecord
import net.potafree.shinphony.core.models.session.SessionProvider
import net.potafree.shinphony.core.models.session.SessionTarget
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class OpenSessionRegistryTest {
    private fun hcTarget(
        name: String = "t1",
        hcName: String? = null,
        hcSpace: String? = "Core",
        directory: String? = "/home/dev/app",
        hcTitle: String? = "Agent prompt leak",
        hcCreatedMs: Long? = 1000L,
    ) = SessionTarget(
        provider = SessionProvider.HC,
        identity = "",
        name = name,
        directory = directory,
        hcName = hcName,
        hcSpace = hcSpace,
        hcSocket = "/run/hc.sock",
        hcCoreId = "core-1",
        hcCreatedMs = hcCreatedMs,
        hcTitle = hcTitle,
    )

    @Test
    fun `openOrFocus reuses existing matching target and tracks LRU and surface swap token`() {
        var state = OpenSessionRegistryState()
        val t1 = hcTarget(name = "t1", hcName = "Builder")
        val t2 = hcTarget(name = "t2", hcName = "Tester")

        state = OpenSessionRegistry.openOrFocus(state, "tab-1", "srv-1", t1, serverName = "Mac")
        assertEquals("tab-1", state.activeId)
        assertNull(state.previousId)
        assertEquals(listOf("tab-1"), state.lruOrder)
        assertEquals("Builder", state.sessions.single().title)
        assertEquals(1L, state.surfaceHostSwapToken)

        state = OpenSessionRegistry.openOrFocus(state, "tab-2", "srv-1", t2, serverName = "Mac")
        assertEquals("tab-2", state.activeId)
        assertEquals("tab-1", state.previousId)
        assertEquals(listOf("tab-2", "tab-1"), state.lruOrder)
        assertEquals(2L, state.surfaceHostSwapToken)

        // Opening the same target again must reuse tab-1 instead of creating tab-3.
        state = OpenSessionRegistry.openOrFocus(state, "tab-3", "srv-1", t1, serverName = "Mac")
        assertEquals(2, state.sessions.size)
        assertEquals("tab-1", state.activeId)
        assertEquals("tab-2", state.previousId)
        assertEquals(listOf("tab-1", "tab-2"), state.lruOrder)
        assertEquals(3L, state.surfaceHostSwapToken)
    }

    @Test
    fun `switchTo and close maintain LRU order and swap token`() {
        var state = OpenSessionRegistryState()
        state = OpenSessionRegistry.openOrFocus(state, "a", "srv-1", hcTarget("t1", "One"))
        state = OpenSessionRegistry.openOrFocus(state, "b", "srv-1", hcTarget("t2", "Two"))
        state = OpenSessionRegistry.openOrFocus(state, "c", "srv-1", hcTarget("t3", "Three"))
        val tokenBeforeNoOp = state.surfaceHostSwapToken

        // Switching to already-active tab is a no-op on swap token.
        state = OpenSessionRegistry.switchTo(state, "c")
        assertEquals(tokenBeforeNoOp, state.surfaceHostSwapToken)

        state = OpenSessionRegistry.switchTo(state, "a")
        assertEquals("a", state.activeId)
        assertEquals("c", state.previousId)
        assertEquals(listOf("a", "c", "b"), state.lruOrder)
        assertEquals(tokenBeforeNoOp + 1, state.surfaceHostSwapToken)

        // Closing active promotes next MRU tab ("c").
        state = OpenSessionRegistry.close(state, "a")
        assertEquals("c", state.activeId)
        assertNull(state.previousId)
        assertEquals(listOf("c", "b"), state.lruOrder)
        assertEquals(tokenBeforeNoOp + 2, state.surfaceHostSwapToken)
    }

    @Test
    fun `rename sets hasCustomTitle and rejects blank or control-only titles`() {
        var state = OpenSessionRegistryState()
        state = OpenSessionRegistry.openOrFocus(state, "a", "srv-1", hcTarget("t1", "Original"))
        assertFalse(state.sessions.single().hasCustomTitle)

        state = OpenSessionRegistry.rename(state, "a", "\u0007   \n")
        assertEquals("Original", state.sessions.single().title)
        assertFalse(state.sessions.single().hasCustomTitle)

        state = OpenSessionRegistry.rename(state, "a", "  Renamed Tab  ")
        assertEquals("Renamed Tab", state.sessions.single().title)
        assertTrue(state.sessions.single().hasCustomTitle)
    }

    @Test
    fun `updateLiveTarget and reconcileRemoteTargets never overwrite title with hcTitle or clobber custom title`() {
        var state = OpenSessionRegistryState()
        val initial1 = hcTarget(name = "t1", hcName = null, hcSpace = "Core", hcTitle = "Old prompt")
        val initial2 = hcTarget(name = "t2", hcName = "Named", hcSpace = "Core", hcTitle = "Prompt two")
        state = OpenSessionRegistry.openOrFocus(state, "a", "srv-1", initial1)
        state = OpenSessionRegistry.openOrFocus(state, "b", "srv-1", initial2)
        state = OpenSessionRegistry.rename(state, "b", "User Manual Title")

        val updated1 = initial1.copy(hcName = "Herdr Live Name", hcTitle = "NEW AUTO HC TITLE MUST NOT WIN")
        val updated2 = initial2.copy(hcName = "New Herdr Name", hcTitle = "ANOTHER AUTO HC TITLE")
        state = OpenSessionRegistry.reconcileRemoteTargets(
            state = state,
            serverId = "srv-1",
            liveTargets = listOf(
                DiscoveredTarget(id = "d1", serverId = "srv-1", target = updated1, hcNameKnown = true),
                DiscoveredTarget(id = "d2", serverId = "srv-1", target = updated2, hcNameKnown = true),
            ),
        )

        val tabA = state.sessions.first { it.id == "a" }
        val tabB = state.sessions.first { it.id == "b" }
        assertEquals("Herdr Live Name", tabA.title)
        assertFalse(tabA.hasCustomTitle)
        assertEquals("User Manual Title", tabB.title)
        assertTrue(tabB.hasCustomTitle)
    }

    @Test
    fun `applyCustomTitle sets or clears custom title and falls back to name-first resolution`() {
        var state = OpenSessionRegistryState(
            sessions = listOf(
                OpenSessionRecord(
                    id = "a",
                    serverId = "srv-1",
                    title = "Core",
                    target = hcTarget(name = "t1", hcName = "Deployer", hcSpace = "Core", hcTitle = "Never"),
                    hasCustomTitle = false,
                ),
            ),
            activeId = "a",
            lruOrder = listOf("a"),
        )
        val t1 = state.sessions.single().target!!

        state = OpenSessionRegistry.applyCustomTitle(state, "srv-1", t1, "Pinned Release")
        assertEquals("Pinned Release", state.sessions.single().title)
        assertTrue(state.sessions.single().hasCustomTitle)

        state = OpenSessionRegistry.applyCustomTitle(state, "srv-1", t1, null)
        assertEquals("Deployer", state.sessions.single().title)
        assertFalse(state.sessions.single().hasCustomTitle)
    }
}
