package net.potafree.shinphony.feature.home

import net.potafree.shinphony.core.inventory.HomeInventorySnapshot
import net.potafree.shinphony.core.inventory.HomeSessionCard
import net.potafree.shinphony.core.models.session.OpenSessionRecord
import net.potafree.shinphony.core.models.session.SessionProvider
import net.potafree.shinphony.core.models.session.SessionTarget
import net.potafree.shinphony.core.routing.DiscoveredTarget
import net.potafree.shinphony.core.routing.QuickSwitcherEvent
import net.potafree.shinphony.core.routing.QuickSwitcherModel
import net.potafree.shinphony.core.routing.QuickSwitcherPeer
import net.potafree.shinphony.core.routing.QuickSwitcherState
import net.potafree.shinphony.core.routing.RenameTarget
import net.potafree.shinphony.core.routing.SwitcherInteractionMode
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class HomeControllerTest {

    @Test
    fun `canRename hides Rename on finished history and unplaced push rows`() {
        val controller = HomeController()
        val finishedCard = HomeSessionCard(
            id = "history:srv-1/t9",
            serverId = "srv-1",
            serverName = "Mac",
            title = "Old Run",
            isFinished = true,
        )
        val pushCard = HomeSessionCard(
            id = "push:srv-1/orphan",
            serverId = "srv-1",
            serverName = "Mac",
            title = "Mac",
            isPushOnly = true,
        )
        assertFalse(controller.canRename(finishedCard))
        assertFalse(controller.canRename(pushCard))
        assertFalse(controller.beginRename(finishedCard))
        assertFalse(controller.beginRename(pushCard))
    }

    @Test
    fun `beginRename prefills Name-First display title and emits OpenSession vs DurableTarget`() {
        val hcTarget = SessionTarget(
            provider = SessionProvider.HC,
            identity = SessionTarget.hcIdentity("default", "/tmp/hc.sock", "c1", "t1", 100L),
            name = "t1",
            directory = "/srv/work/android",
            hcName = "Home UI",
            hcSocket = "/tmp/hc.sock",
            hcCoreId = "c1",
            hcCreatedMs = 100L,
            hcTitle = "Codex — auto prompt title must never leak",
        )
        val durableTarget = SessionTarget(
            provider = SessionProvider.TMUX,
            identity = SessionTarget.tmuxIdentity(123, "\$1", 999L),
            name = "build-box",
            tmuxServerPid = 123,
            tmuxSessionId = "\$1",
            tmuxSessionCreated = 999L,
        )
        val openSession = OpenSessionRecord(
            id = "tab-1",
            serverId = "srv-1",
            title = "Home UI",
            target = hcTarget,
        )
        val openCard = HomeSessionCard(
            id = hcTarget.canonicalIdentity,
            serverId = "srv-1",
            serverName = "Mac",
            title = "Home UI",
            target = hcTarget,
            openSessionId = "tab-1",
            isOpen = true,
        )
        val durableCard = HomeSessionCard(
            id = durableTarget.canonicalIdentity,
            serverId = "srv-1",
            serverName = "Mac",
            title = "build-box",
            target = durableTarget,
            isOpen = false,
        )

        val committed = mutableListOf<Pair<RenameTarget, String>>()
        val controller = HomeController(
            initialState = HomeUiState(
                snapshot = HomeInventorySnapshot(continueWorking = listOf(openCard, durableCard)),
                openSessions = listOf(openSession),
                discoveredTargets = listOf(
                    DiscoveredTarget(id = hcTarget.canonicalIdentity, serverId = "srv-1", target = hcTarget, hcNameKnown = true),
                    DiscoveredTarget(id = durableTarget.canonicalIdentity, serverId = "srv-1", target = durableTarget),
                ),
            ),
            onRenameCommitted = { target, title -> committed += target to title },
        )

        assertTrue(controller.canRename(openCard))
        assertTrue(controller.beginRename(openCard))
        assertEquals("Home UI", controller.state.value.activeRename?.draftTitle)
        assertEquals(RenameTarget.OpenSession("tab-1"), controller.state.value.activeRename?.target)
        controller.updateRenameDraft("Android Home v2")
        assertTrue(controller.commitRename())
        assertEquals(RenameTarget.OpenSession("tab-1") to "Android Home v2", committed.last())
        assertNull(controller.state.value.activeRename)

        assertTrue(controller.canRename(durableCard))
        assertTrue(controller.beginRename(durableCard))
        assertEquals("build-box", controller.state.value.activeRename?.draftTitle)
        assertEquals(
            RenameTarget.DurableTarget("srv-1", durableTarget),
            controller.state.value.activeRename?.target,
        )
        controller.updateRenameDraft("CI Runner")
        assertTrue(controller.commitRename())
        assertEquals(
            RenameTarget.DurableTarget("srv-1", durableTarget) to "CI Runner",
            committed.last(),
        )
    }

    @Test
    fun `quick switcher drives 180ms hold-and-scrub highlight and 200ms peer cross-fade`() {
        val peers = listOf(
            QuickSwitcherPeer(id = "tab-1", title = "Home UI", hostName = "Mac", isCurrent = true, lastFocusedMs = 300L),
            QuickSwitcherPeer(id = "tab-2", title = "SSH Core", hostName = "Mac", needsYou = true, lastFocusedMs = 200L),
            QuickSwitcherPeer(id = "tab-3", title = "Linux Box", hostName = "Ubuntu", lastFocusedMs = 100L),
        )
        val controller = HomeController(
            initialState = HomeUiState(
                quickSwitcher = QuickSwitcherState(activePeerId = "tab-1", peers = peers),
                nowMs = 1_000L,
            ),
        )

        controller.onSwitcherPointerDown(nowMs = 1_000L)
        assertEquals(SwitcherInteractionMode.PENDING, controller.state.value.quickSwitcher.mode)

        val holdEvent = controller.onSwitcherEvaluateHold(nowMs = 1_000L + QuickSwitcherModel.HOLD_THRESHOLD_MS)
        assertTrue(holdEvent is QuickSwitcherEvent.ScrubBegan)
        assertEquals(SwitcherInteractionMode.SCRUBBING, controller.state.value.quickSwitcher.mode)
        assertEquals("tab-2", controller.state.value.quickSwitcher.highlightedPeerId)

        val moveEvent = controller.onSwitcherPointerMove(nowMs = 1_220L, peerIdUnderPointer = "tab-3")
        assertEquals(QuickSwitcherEvent.ScrubMoved("tab-3"), moveEvent)
        assertEquals("tab-3", controller.state.value.quickSwitcher.highlightedPeerId)

        val commitEvent = controller.onSwitcherPointerUp(nowMs = 1_250L, peerIdUnderPointer = "tab-3")
        assertTrue(commitEvent is QuickSwitcherEvent.CommitPeer)
        val crossFade = controller.state.value.quickSwitcher.crossFade
        assertNotNull(crossFade)
        assertEquals(0.5f, crossFade!!.progress(1_350L)!!, 0.01f)

        controller.advanceClock(1_250L + QuickSwitcherModel.CROSS_FADE_DURATION_MS)
        assertNull(controller.state.value.quickSwitcher.crossFade)
    }
}
