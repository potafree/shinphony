package net.potafree.shinphony.core.notify

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class PresenceAndLedgerTest {
    private fun push(
        id: String,
        serverId: String = "srv-1",
        targetIdentity: String = "tmux:main",
        lane: PushLane = PushLane.NEEDS_YOU,
        createdAtMs: Long = 10_000L,
        session: String? = "sess-1",
    ) = DeliveredPush(
        id = id,
        serverId = serverId,
        targetIdentity = targetIdentity,
        provider = "tmux",
        lane = lane,
        title = "Title $id",
        body = "Body $id",
        windowName = "dev",
        createdAtMs = createdAtMs,
        routeUri = DeliveredPush.buildRouteUri(serverId, targetIdentity, "tmux"),
        session = session,
    )

    @Test
    fun presenceTrackerSuppressesVisibleSessionAndFailsOpenOnBackgroundOrExpiry() {
        val tracker = NotificationPresenceTracker(leaseTtlMs = 30_000L)
        val p1 = push("e1", serverId = "srv-1", targetIdentity = "tmux:main", session = "sess-1")
        val pOther = push("e2", serverId = "srv-1", targetIdentity = "tmux:other", session = "sess-2")
        val pOtherServer = push("e3", serverId = "srv-2", targetIdentity = "tmux:main", session = "sess-1")

        assertFalse(tracker.shouldSuppress(p1, nowMs = 1_000L))

        tracker.onFocus(serverId = "srv-1", targetIdentity = "tmux:main", session = "sess-1", nowMs = 1_000L)
        assertTrue(tracker.shouldSuppress(p1, nowMs = 20_000L))
        assertFalse(tracker.shouldSuppress(pOther, nowMs = 20_000L))
        assertFalse(tracker.shouldSuppress(pOtherServer, nowMs = 20_000L))
        assertNotNull(tracker.currentSession(nowMs = 31_000L))

        // Expired lease fails open
        assertFalse(tracker.shouldSuppress(p1, nowMs = 31_001L))
        assertNull(tracker.currentSession(nowMs = 31_001L))

        // Heartbeat renews lease
        tracker.onFocus(serverId = "srv-1", targetIdentity = "tmux:main", session = "sess-1", nowMs = 40_000L)
        tracker.onHeartbeat(nowMs = 60_000L)
        assertTrue(tracker.shouldSuppress(p1, nowMs = 85_000L))

        // Clock skew backwards fails open
        assertFalse(tracker.shouldSuppress(p1, nowMs = 59_000L))

        // Background clears immediately
        tracker.onBackground()
        assertFalse(tracker.shouldSuppress(p1, nowMs = 85_000L))

        // Event-driven non-expiring foreground mode (0 timers/heartbeats) stays active at +60s and +10m until blur/background.
        val eventDriven = NotificationPresenceTracker(leaseTtlMs = NotificationPresenceTracker.NO_EXPIRY_TTL_MS)
        eventDriven.onFocus(serverId = "srv-1", targetIdentity = "tmux:main", session = "sess-1", nowMs = 1_000L)
        assertTrue(eventDriven.shouldSuppress(p1, nowMs = 61_000L))
        assertTrue(eventDriven.shouldSuppress(p1, nowMs = 601_000L))
        eventDriven.onBlur()
        assertFalse(eventDriven.shouldSuppress(p1, nowMs = 601_001L))
    }

    @Test
    fun ledgerComputesIdsToClearOnFocusAndDeduplicatesAndPrunes() {
        val ledger = DeliveredNotificationLedger(maxEntries = 3, maxAgeMs = 100_000L)
        ledger.record(push("a", targetIdentity = "tmux:main", session = "s1", createdAtMs = 1_000L), nowMs = 1_000L)
        ledger.record(push("a", targetIdentity = "tmux:main", session = "s1", createdAtMs = 1_000L), nowMs = 2_000L)
        ledger.record(push("b", targetIdentity = "tmux:other", session = "s2", createdAtMs = 3_000L), nowMs = 3_000L)
        ledger.record(push("c", targetIdentity = "tmux:main", session = "s1", createdAtMs = 4_000L), nowMs = 4_000L)
        assertEquals(3, ledger.active().size)

        // Focus on tmux:main clears both "a" and "c"
        val toClear = ledger.idsToClearOnFocus(serverId = "srv-1", targetIdentity = "tmux:main", nowMs = 5_000L)
        assertEquals(listOf("a", "c"), toClear)
        ledger.markCleared(toClear)
        assertEquals(listOf("b"), ledger.active().map { it.id })

        // Max entries drops oldest
        ledger.record(push("d", createdAtMs = 6_000L), nowMs = 6_000L)
        ledger.record(push("e", createdAtMs = 7_000L), nowMs = 7_000L)
        ledger.record(push("f", createdAtMs = 8_000L), nowMs = 8_000L)
        assertEquals(listOf("d", "e", "f"), ledger.active().map { it.id })

        // Pruning removes expired by explicit nowMs
        val pruned = ledger.pruneExpired(nowMs = 106_500L)
        assertEquals(listOf("d"), pruned)
        assertEquals(listOf("e", "f"), ledger.active().map { it.id })
    }

    @Test
    fun ledgerFollowsB10ClearRuleOnSessionNews() {
        val ledger = DeliveredNotificationLedger()
        ledger.record(push("ask-old", lane = PushLane.NEEDS_YOU, session = "s1", createdAtMs = 10_000L), nowMs = 10_000L)
        ledger.record(push("ask-tie", lane = PushLane.NEEDS_YOU, session = "s2", createdAtMs = 20_000L), nowMs = 20_000L)
        ledger.record(push("done-msg", lane = PushLane.DONE, session = "s1", createdAtMs = 10_000L), nowMs = 10_000L)
        ledger.record(push("ask-still", lane = PushLane.NEEDS_YOU, session = "s3", createdAtMs = 10_000L), nowMs = 10_000L)
        ledger.record(push("ask-no-sess", lane = PushLane.NEEDS_YOU, session = null, createdAtMs = 10_000L), nowMs = 10_000L)

        val cleared = ledger.idsToClearForNews(
            news = listOf(
                SessionStateNews("srv-1", "s1", atMs = 15_000L, needsYou = false),
                SessionStateNews("srv-1", "s2", atMs = 20_000L, needsYou = false),
                SessionStateNews("srv-1", "s3", atMs = 15_000L, needsYou = true),
            ),
            nowMs = 25_000L,
        )
        assertEquals(listOf("ask-old"), cleared)
    }
}
