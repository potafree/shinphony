package net.potafree.shinphony.core.notify

import net.potafree.shinphony.core.models.session.SessionProvider
import net.potafree.shinphony.core.models.session.SessionTarget
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class LiveUpdateAndWidgetProjectionTest {
    @Test
    fun liveUpdateUsesNameFirstTitleAndNeverLeaksHcTitle() {
        val hcTarget = SessionTarget(
            provider = SessionProvider.HC,
            identity = "",
            name = "t4",
            directory = "/work/billing-api",
            hcName = null,
            hcSpace = "Payments",
            hcSocket = "/run/hc.sock",
            hcCoreId = "core-1",
            hcCreatedMs = 1234L,
            hcTitle = "SECRET AUTO GENERATED PROMPT TITLE",
            hcSession = "default",
        )
        val snapshot = LiveUpdateProjection.build(
            candidates = listOf(
                LiveUpdateCandidate(
                    id = "c1",
                    serverId = "studio",
                    serverName = "Studio",
                    target = hcTarget,
                    agent = "claude",
                    activity = "approval",
                    rawTitle = "SECRET AUTO GENERATED PROMPT TITLE",
                    progressPercent = 42,
                    updatedAtMs = 5_000L,
                ),
            ),
            privateMode = false,
            nowMs = 6_000L,
        )
        assertEquals(LiveUpdatePhase.NEEDS_YOU, snapshot.phase)
        assertEquals("Payments", snapshot.title)
        assertFalse(snapshot.title.contains("SECRET AUTO"))
        assertEquals(42, snapshot.progressPercent)
        assertFalse(snapshot.isIndeterminate)
        assertEquals(1, snapshot.activeCount)
        assertEquals(1, snapshot.needsYouCount)
        assertTrue(snapshot.routeUri!!.startsWith("shinphony://session?"))
    }

    @Test
    fun liveUpdateClampsProgressAndHandlesIndeterminateAndPrivateMode() {
        val working = LiveUpdateProjection.build(
            candidates = listOf(
                LiveUpdateCandidate(
                    id = "w1",
                    serverId = "studio",
                    serverName = "Studio",
                    target = SessionTarget(SessionProvider.TMUX, "tmux:dev", "dev"),
                    agent = "codex",
                    activity = "working",
                    progressPercent = null,
                    updatedAtMs = 1_000L,
                ),
                LiveUpdateCandidate(
                    id = "w2",
                    serverId = "studio",
                    serverName = "Studio",
                    target = SessionTarget(SessionProvider.TMUX, "tmux:ops", "ops"),
                    agent = "pi",
                    activity = "working",
                    progressPercent = 150,
                    updatedAtMs = 500L,
                ),
            ),
            privateMode = false,
            nowMs = 2_000L,
        )
        assertEquals(LiveUpdatePhase.WORKING, working.phase)
        assertNull(working.progressPercent)
        assertTrue(working.isIndeterminate)
        assertEquals(2, working.workingCount)

        val priv = LiveUpdateProjection.build(
            candidates = listOf(
                LiveUpdateCandidate(
                    id = "n1",
                    serverId = "studio",
                    serverName = "Studio",
                    target = SessionTarget(SessionProvider.TMUX, "tmux:secret", "secret-prod"),
                    agent = "claude",
                    activity = "question",
                    updatedAtMs = 3_000L,
                ),
            ),
            privateMode = true,
            nowMs = 4_000L,
        )
        assertTrue(priv.privateMode)
        assertEquals("", priv.title)
        assertNull(priv.agent)
        assertEquals(1, priv.needsYouCount)
    }

    @Test
    fun liveUpdateCoalescesNonUrgentUpdatesAndBypassesForUrgentTransitions() {
        val working = LiveUpdateProjection.build(
            candidates = listOf(
                LiveUpdateCandidate("1", "s1", "S1", activity = "working", updatedAtMs = 1_000L),
            ),
            nowMs = 1_000L,
        )
        val workingProgress = LiveUpdateProjection.build(
            candidates = listOf(
                LiveUpdateCandidate("1", "s1", "S1", activity = "working", progressPercent = 50, updatedAtMs = 2_000L),
            ),
            nowMs = 2_000L,
        )
        val urgent = LiveUpdateProjection.build(
            candidates = listOf(
                LiveUpdateCandidate("1", "s1", "S1", activity = "approval", updatedAtMs = 2_500L),
            ),
            nowMs = 2_500L,
        )
        assertFalse(LiveUpdateProjection.shouldApplyUpdate(working, workingProgress, lastAppliedAtMs = 1_000L, nowMs = 3_000L))
        assertTrue(LiveUpdateProjection.shouldApplyUpdate(working, workingProgress, lastAppliedAtMs = 1_000L, nowMs = 6_500L))
        assertTrue(LiveUpdateProjection.shouldApplyUpdate(working, urgent, lastAppliedAtMs = 1_000L, nowMs = 1_500L))
    }

    @Test
    fun widgetPulseMatchesPr1064R3DeduplicationForRenamedTmuxWindow() {
        // Renamed tmux window: display title is "Billing Review", while rawTitle is original window name "api-window".
        val renamedTmuxTarget = SessionTarget(
            provider = SessionProvider.TMUX,
            identity = "tmux:[100,\"\$1\",500]",
            name = "work",
            tmuxServerPid = 100,
            tmuxSessionId = "\$1",
            tmuxSessionCreated = 500L,
        )
        val row = WidgetPulseRow(
            id = "row-tmux-1",
            target = renamedTmuxTarget,
            title = "Billing Review",
            rawTitle = "api-window",
            agent = "claude",
            activity = "approval",
            updatedAtMs = 10_000L,
            mux = "tmux",
            sessionName = "work",
            windowName = "api-window",
        )
        val pushForSameRenamedWindow = WidgetPulsePushEntry(
            id = "push-1",
            serverId = "studio",
            mux = "tmux",
            session = "work",
            window = "api-window",
            title = "Claude needs approval",
            agent = "claude",
            lane = PushLane.NEEDS_YOU,
            updatedAtMs = 11_000L,
        )
        val pushForDifferentWindow = WidgetPulsePushEntry(
            id = "push-2",
            serverId = "studio",
            mux = "tmux",
            session = "work",
            window = "other-window",
            title = "Codex question",
            agent = "codex",
            lane = PushLane.NEEDS_YOU,
            updatedAtMs = 9_000L,
        )

        val snapshot = WidgetPulseProjection.build(
            hosts = listOf(
                WidgetPulseHostInput(
                    serverId = "studio",
                    serverName = "Studio",
                    rows = listOf(row),
                    pendingNeedsYou = listOf(pushForSameRenamedWindow, pushForDifferentWindow),
                ),
            ),
            privateMode = false,
            nowMs = 12_000L,
        )

        // R3: push-1 matches row via rawTitle == "api-window" and MUST NOT be double-counted!
        assertEquals(2, snapshot.needsYouCount)
        assertEquals(2, snapshot.items.size)
        assertEquals("Billing Review", snapshot.items[0].title)
        assertEquals("Codex question", snapshot.items[1].title)
    }

    @Test
    fun widgetPulseCapsHostsAt3ItemsAt4AndSupportsPrivateModeAndAgentCodes() {
        val hosts = listOf(
            WidgetPulseHostInput("working", "Working", listOf(WidgetPulseRow("1", null, "W", "W", "codex", "working", 10L))),
            WidgetPulseHostInput("quiet", "Quiet", emptyList()),
            WidgetPulseHostInput("failed", "Failed", listOf(WidgetPulseRow("2", null, "F", "F", "agy", "failed", 20L))),
            WidgetPulseHostInput("urgent", "Urgent", listOf(
                WidgetPulseRow("3", null, "U1", "U1", "claude", "approval", 30L),
                WidgetPulseRow("4", null, "U2", "U2", "pi", "question", 40L),
                WidgetPulseRow("5", null, "D1", "D1", "dsh", "done", 50L),
                WidgetPulseRow("6", null, "W2", "W2", "omp", "working", 60L),
            )),
        )
        val snapshot = WidgetPulseProjection.build(hosts = hosts, privateMode = false, nowMs = 1_000L)
        assertEquals(listOf("urgent", "failed", "working"), snapshot.hosts.map { it.hostId })
        assertEquals(4, snapshot.items.size)
        assertEquals(2, snapshot.needsYouCount)
        assertEquals(1, snapshot.failedCount)
        assertEquals(2, snapshot.workingCount)
        assertEquals(1, snapshot.completedCount)
        assertEquals(4, snapshot.items.map { it.id }.toSet().size)

        val priv = WidgetPulseProjection.build(hosts = hosts, privateMode = true, nowMs = 1_000L)
        assertTrue(priv.privateMode)
        assertTrue(priv.items.isEmpty())
        assertTrue(priv.hosts.isEmpty(), "PRIVATE mode must hide host names as well as session items")
        assertEquals(2, priv.needsYouCount)

        // P1-E: GENERIC mode hides session titles and project names while keeping host names & counts
        val generic = WidgetPulseProjection.build(
            hosts = hosts,
            privateMode = false,
            nowMs = 1_000L,
            previewMode = net.potafree.shinphony.core.models.notification.NotificationPreviewMode.GENERIC,
        )
        assertFalse(generic.privateMode)
        assertEquals(3, generic.hosts.size)
        assertTrue(generic.items.all { it.project == null && it.agent == null })
        assertFalse(generic.items.any { it.title == "U1" || it.title == "U2" })

        // P1-E: Switching FULL -> GENERIC on LiveUpdateSnapshot changes content equality & triggers urgent transition
        val fullLive = LiveUpdateProjection.build(
            candidates = listOf(LiveUpdateCandidate("1", "s1", "Prod Box", openTitle = "Secret Task", activity = "working", updatedAtMs = 1_000L)),
            nowMs = 1_000L,
            previewMode = net.potafree.shinphony.core.models.notification.NotificationPreviewMode.FULL,
        )
        val genericLive = LiveUpdateProjection.build(
            candidates = listOf(LiveUpdateCandidate("1", "s1", "Prod Box", openTitle = "Secret Task", activity = "working", updatedAtMs = 1_500L)),
            nowMs = 1_500L,
            previewMode = net.potafree.shinphony.core.models.notification.NotificationPreviewMode.GENERIC,
        )
        assertFalse(fullLive.isContentEqual(genericLive))
        assertTrue(genericLive.hasUrgentTransition(fullLive))
        assertEquals("Prod Box", genericLive.serverName)
        assertEquals("", genericLive.title)
    }
}
