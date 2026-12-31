package net.potafree.shinphony.core.notify

import net.potafree.shinphony.core.models.notification.NotificationPreviewMode
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class PushPreviewFormatterTest {
    private val samplePush = DeliveredPush(
        id = "evt-42",
        serverId = "mac-mini",
        targetIdentity = "hc:alpha",
        provider = "hc",
        lane = PushLane.NEEDS_YOU,
        title = "Approve production deployment",
        body = "Run migration 0042 on primary database?",
        windowName = "deploy-window",
        createdAtMs = 1_700_000_000_000L,
        routeUri = DeliveredPush.buildRouteUri("mac-mini", "hc:alpha", "hc"),
        session = "alpha",
        category = "approval_required",
    )

    @Test
    fun fullModeShowsClippedTitleBodySubTextAndDeepLink() {
        val preview = PushPreviewFormatter.format(
            push = samplePush,
            mode = NotificationPreviewMode.FULL,
        )
        assertEquals("Approve production deployment", preview.title)
        assertEquals("Run migration 0042 on primary database?", preview.body)
        assertEquals("deploy-window", preview.subText)
        assertEquals(samplePush.routeUri, preview.routeUri)
        assertFalse(preview.redacted)
    }

    @Test
    fun fullModeClipsOversizedTextAndStripsUnsafeControlChars() {
        val dirtyPush = samplePush.copy(
            title = "Title\u0000\u202E " + "T".repeat(500),
            body = "Body\u001B[31m " + "B".repeat(1_500),
            windowName = "Win\u007F " + "W".repeat(200),
        )
        val preview = PushPreviewFormatter.format(
            push = dirtyPush,
            mode = NotificationPreviewMode.FULL,
        )
        assertTrue(preview.title.length <= DeliveredPush.MAX_TITLE_LENGTH)
        assertTrue(preview.body.length <= DeliveredPush.MAX_BODY_LENGTH)
        assertNotNull(preview.subText)
        assertTrue(preview.subText!!.length <= DeliveredPush.MAX_WINDOW_NAME_LENGTH)
        assertFalse(preview.title.contains('\u0000'))
        assertFalse(preview.title.contains('\u202E'))
        assertFalse(preview.body.contains('\u001B'))
        assertFalse(preview.subText!!.contains('\u007F'))
    }

    @Test
    fun genericModeShowsSanitizedLaneTitleAndHostLabelWithoutMessageBody() {
        val preview = PushPreviewFormatter.format(
            push = samplePush,
            mode = NotificationPreviewMode.GENERIC,
            hostLabel = "Studio Mac",
        )
        assertEquals("Session needs attention", preview.title)
        assertEquals("Studio Mac", preview.body)
        assertNull(preview.subText)
        assertEquals(samplePush.routeUri, preview.routeUri)
        assertTrue(preview.redacted)
        assertFalse(preview.title.contains("Approve production deployment"))
        assertFalse(preview.body.contains("migration 0042"))
        assertFalse(preview.body.contains("deploy-window"))
    }

    @Test
    fun genericModeMapsAllLanesDeterministicallyAndFallsBackToServerId() {
        val copy = PushPreviewCopy(
            genericNeedsYouTitle = "Needs attention",
            genericErrorTitle = "Error occurred",
            genericWorkingTitle = "Working now",
            genericDoneTitle = "Task done",
        )
        assertEquals(
            "Needs attention",
            PushPreviewFormatter.format(samplePush.copy(lane = PushLane.NEEDS_YOU), NotificationPreviewMode.GENERIC, copy).title,
        )
        assertEquals(
            "Error occurred",
            PushPreviewFormatter.format(samplePush.copy(lane = PushLane.ERROR), NotificationPreviewMode.GENERIC, copy).title,
        )
        assertEquals(
            "Working now",
            PushPreviewFormatter.format(samplePush.copy(lane = PushLane.WORKING), NotificationPreviewMode.GENERIC, copy).title,
        )
        val donePreview = PushPreviewFormatter.format(
            push = samplePush.copy(lane = PushLane.DONE),
            mode = NotificationPreviewMode.GENERIC,
            copy = copy,
        )
        assertEquals("Task done", donePreview.title)
        assertEquals("mac-mini", donePreview.body)
    }

    @Test
    fun privateModeHidesHostSessionTitleWindowAndBodyAndRoutesHome() {
        val preview = PushPreviewFormatter.format(
            push = samplePush,
            mode = NotificationPreviewMode.PRIVATE,
            hostLabel = "Studio Mac",
        )
        assertEquals("Shinphony", preview.title)
        assertEquals("Activity hidden", preview.body)
        assertNull(preview.subText)
        assertEquals(PushPreviewFormatter.HOME_ROUTE_URI, preview.routeUri)
        assertTrue(preview.redacted)

        val combined = "${preview.title} ${preview.body} ${preview.subText.orEmpty()} ${preview.routeUri}"
        assertFalse(combined.contains("mac-mini"))
        assertFalse(combined.contains("Studio Mac"))
        assertFalse(combined.contains("Approve production"))
        assertFalse(combined.contains("migration 0042"))
        assertFalse(combined.contains("deploy-window"))
        assertFalse(combined.contains("alpha"))
    }
}
