package net.potafree.shinphony.core.routing

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class QuickSwitcherModelTest {
    private val peers = listOf(
        QuickSwitcherPeer(id = "p1", title = "Alpha", hostName = "mac", isCurrent = true, lastFocusedMs = 300L),
        QuickSwitcherPeer(id = "p2", title = "Beta", hostName = "mac", isCurrent = false, lastFocusedMs = 200L),
        QuickSwitcherPeer(id = "p3", title = "Gamma", hostName = "linux", isCurrent = false, lastFocusedMs = 100L),
    )

    @Test
    fun `short tap under 180ms toggles sheet or cycles MRU`() {
        val sheetState = QuickSwitcherState(activePeerId = "p1", peers = peers, tapAction = SwitcherTapAction.TOGGLE_SHEET)
        val down = QuickSwitcherModel.onPointerDown(sheetState, nowMs = 1000L)
        assertEquals(SwitcherInteractionMode.PENDING, down.state.mode)

        val tickEarly = QuickSwitcherModel.evaluateHold(down.state, nowMs = 1179L)
        assertEquals(SwitcherInteractionMode.PENDING, tickEarly.state.mode)
        assertEquals(QuickSwitcherEvent.None, tickEarly.event)

        val upShort = QuickSwitcherModel.onPointerUp(tickEarly.state, nowMs = 1179L)
        assertEquals(SwitcherInteractionMode.IDLE, upShort.state.mode)
        assertEquals(QuickSwitcherEvent.ToggleSheet, upShort.event)
        assertTrue(upShort.state.isSheetOpen)

        val mruState = QuickSwitcherState(activePeerId = "p1", peers = peers, tapAction = SwitcherTapAction.CYCLE_MRU)
        val mruDown = QuickSwitcherModel.onPointerDown(mruState, nowMs = 2000L)
        val mruUp = QuickSwitcherModel.onPointerUp(mruDown.state, nowMs = 2120L)
        assertEquals(QuickSwitcherEvent.CycleMru("p2"), mruUp.event)
        assertEquals("p2", mruUp.state.activePeerId)
    }

    @Test
    fun `hold at or above 180ms enters scrub mode highlights peer and commits on release`() {
        val initial = QuickSwitcherState(activePeerId = "p1", peers = peers)
        val down = QuickSwitcherModel.onPointerDown(initial, nowMs = 1000L)

        val held = QuickSwitcherModel.onTick(down.state, nowMs = 1180L)
        assertEquals(SwitcherInteractionMode.SCRUBBING, held.state.mode)
        assertEquals("p2", held.state.highlightedPeerId)
        assertEquals(QuickSwitcherEvent.ScrubBegan("p2"), held.event)

        val moved = QuickSwitcherModel.onPointerMove(held.state, nowMs = 1240L, peerIdUnderPointer = "p3")
        assertEquals("p3", moved.state.highlightedPeerId)
        assertEquals(QuickSwitcherEvent.ScrubMoved("p3"), moved.event)

        val released = QuickSwitcherModel.onPointerUp(moved.state, nowMs = 1300L, peerIdUnderPointer = "p3")
        assertEquals(SwitcherInteractionMode.IDLE, released.state.mode)
        assertEquals("p3", released.state.activePeerId)
        assertNull(released.state.highlightedPeerId)

        val commitEvent = released.event as QuickSwitcherEvent.CommitPeer
        assertEquals("p3", commitEvent.peerId)
        assertEquals("p1", commitEvent.crossFade.outgoingSnapshotId)
        assertEquals("p3", commitEvent.crossFade.incomingSnapshotId)
        assertEquals(1300L, commitEvent.crossFade.startedAtMs)
        assertEquals(200L, commitEvent.crossFade.durationMs)
    }

    @Test
    fun `pointer cancel resets scrubbing cleanly without committing`() {
        val initial = QuickSwitcherState(activePeerId = "p1", peers = peers)
        val down = QuickSwitcherModel.onPointerDown(initial, nowMs = 1000L)
        val held = QuickSwitcherModel.evaluateHold(down.state, nowMs = 1200L)
        val cancelled = QuickSwitcherModel.onPointerCancel(held.state)

        assertEquals(SwitcherInteractionMode.IDLE, cancelled.state.mode)
        assertEquals("p1", cancelled.state.activePeerId)
        assertNull(cancelled.state.highlightedPeerId)
        assertEquals(QuickSwitcherEvent.ScrubCancelled, cancelled.event)
    }

    @Test
    fun `cross fade transition tracks 200ms progress and returns null once complete`() {
        val fade = CrossFadeTransitionState(
            outgoingSnapshotId = "p1",
            incomingSnapshotId = "p3",
            startedAtMs = 500L,
            durationMs = 200L,
        )
        assertEquals(0f, fade.progress(500L))
        assertFalse(fade.isComplete(500L))
        assertEquals(0.5f, fade.progress(600L))
        assertFalse(fade.isComplete(600L))
        assertNull(fade.progress(700L))
        assertTrue(fade.isComplete(700L))
        assertNull(fade.progress(900L))

        val stateWithFade = QuickSwitcherState(activePeerId = "p3", crossFade = fade, peers = peers)
        assertEquals(fade, QuickSwitcherModel.advanceCrossFade(stateWithFade, nowMs = 650L).crossFade)
        assertNull(QuickSwitcherModel.advanceCrossFade(stateWithFade, nowMs = 700L).crossFade)
    }
}
