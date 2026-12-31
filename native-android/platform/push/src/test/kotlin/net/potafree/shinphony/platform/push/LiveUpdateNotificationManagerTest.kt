package net.potafree.shinphony.platform.push

import android.app.Notification
import android.app.NotificationManager
import android.content.Context
import androidx.test.core.app.ApplicationProvider
import net.potafree.shinphony.core.models.notification.NotificationPreviewMode
import net.potafree.shinphony.core.notify.LiveUpdatePhase
import net.potafree.shinphony.core.notify.LiveUpdateSnapshot
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class LiveUpdateNotificationManagerTest {

    private lateinit var context: Context
    private lateinit var manager: NotificationManager

    @Before
    fun setUp() {
        context = ApplicationProvider.getApplicationContext()
        manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        LiveUpdateNotificationManager.resetForTesting()
    }

    @After
    fun tearDown() {
        LiveUpdateNotificationManager.resetForTesting()
    }

    private fun sampleSnapshot(
        phase: LiveUpdatePhase = LiveUpdatePhase.WORKING,
        title: String = "Build runner",
        subtitle: String? = "Mac mini · Claude Code",
        progressPercent: Int? = 65,
        isIndeterminate: Boolean = false,
        activeCount: Int = 2,
        needsYouCount: Int = 0,
        privateMode: Boolean = false,
    ): LiveUpdateSnapshot = LiveUpdateSnapshot(
        title = title,
        subtitle = subtitle,
        phase = phase,
        progressPercent = progressPercent,
        isIndeterminate = isIndeterminate,
        activeCount = activeCount,
        needsYouCount = needsYouCount,
        workingCount = if (phase == LiveUpdatePhase.WORKING) activeCount - needsYouCount else 0,
        errorCount = if (phase == LiveUpdatePhase.ERROR) 1 else 0,
        routeUri = "shinphony://session?serverId=srv-1&target=hc%3Aalpha&provider=hc",
        agent = "Claude Code",
        serverId = "srv-1",
        updatedAtMs = 1_700_000_000_000L,
        privateMode = privateMode,
    )

    @Test
    fun createsDefaultImportanceSilentLiveUpdateChannelAndHighImportanceNeedsYouChannel() {
        PushChannels.ensureChannels(context, PushDisplayCopy())

        val liveChannel = manager.getNotificationChannel(PushChannels.CHANNEL_LIVE_UPDATE)
        val needsYouChannel = manager.getNotificationChannel(PushChannels.CHANNEL_NEEDS_YOU)
        assertNotNull(liveChannel)
        assertNotNull(needsYouChannel)
        assertEquals(NotificationManager.IMPORTANCE_DEFAULT, liveChannel.importance)
        assertNull(liveChannel.sound)
        assertFalse(liveChannel.shouldVibrate())
        assertFalse(liveChannel.shouldShowLights())
        assertEquals(NotificationManager.IMPORTANCE_HIGH, needsYouChannel.importance)
    }

    @Test
    fun cancelsNotificationWhenSnapshotIsNullOrIdle() {
        assertTrue(LiveUpdateNotificationManager.update(context, sampleSnapshot(), PushDisplayCopy()))
        assertEquals(1, shadowOf(manager).allNotifications.size)

        assertTrue(LiveUpdateNotificationManager.update(context, null, PushDisplayCopy()))
        assertEquals(0, shadowOf(manager).allNotifications.size)

        assertTrue(LiveUpdateNotificationManager.update(context, sampleSnapshot(), PushDisplayCopy()))
        assertEquals(1, shadowOf(manager).allNotifications.size)

        assertTrue(
            LiveUpdateNotificationManager.update(
                context,
                sampleSnapshot(phase = LiveUpdatePhase.IDLE, activeCount = 0),
                PushDisplayCopy(),
            ),
        )
        assertEquals(0, shadowOf(manager).allNotifications.size)
    }

    @Test
    fun api35FallbackBuildsOngoingMonochromeNotificationWithProgressBar() {
        LiveUpdateNotificationManager.sdkIntProvider = { 35 }
        val copy = PushDisplayCopy()
        val notification = LiveUpdateNotificationManager.buildNotification(
            context = context,
            snapshot = sampleSnapshot(progressPercent = 42, isIndeterminate = false),
            copy = copy,
        )

        assertTrue((notification.flags and Notification.FLAG_ONGOING_EVENT) != 0)
        assertEquals("Build runner", notification.extras.getString(Notification.EXTRA_TITLE))
        assertEquals("Mac mini · Claude Code", notification.extras.getString(Notification.EXTRA_TEXT))
        assertEquals(42, notification.extras.getInt(Notification.EXTRA_PROGRESS))
        assertEquals(100, notification.extras.getInt(Notification.EXTRA_PROGRESS_MAX))
        assertFalse(notification.extras.getBoolean(Notification.EXTRA_PROGRESS_INDETERMINATE))
        assertFalse(notification.extras.getBoolean(LiveUpdateNotificationManager.EXTRA_REQUEST_PROMOTED_ONGOING))
        assertNotNull(notification.contentIntent)
    }

    @Test
    fun api36UsesPromotedOngoingExtraAndShortCriticalText() {
        LiveUpdateNotificationManager.sdkIntProvider = { 36 }
        val copy = PushDisplayCopy()
        val snapshot = sampleSnapshot(
            phase = LiveUpdatePhase.NEEDS_YOU,
            progressPercent = 80,
            activeCount = 3,
            needsYouCount = 1,
        )

        val request = LiveUpdateNotificationManager.buildNotificationRequest(
            context = context,
            snapshot = snapshot,
            copy = copy,
            canPromote = true,
        )
        assertTrue(request.promotedOngoingRequested)
        assertEquals("!1", request.shortCriticalText)
        assertEquals(80, request.progressPercent)
        assertFalse(request.indeterminate)
        assertTrue(request.ongoing)
    }

    @Test
    fun privateModeHidesSessionTitleAndSubtitle() {
        val copy = PushDisplayCopy(
            liveUpdateTitle = "Live agent status",
            liveUpdatePrivateText = "Activity hidden",
        )
        val notification = LiveUpdateNotificationManager.buildNotification(
            context = context,
            snapshot = sampleSnapshot(privateMode = true, title = "Secret Project"),
            copy = copy,
        )

        assertEquals("Live agent status", notification.extras.getString(Notification.EXTRA_TITLE))
        assertEquals("Activity hidden", notification.extras.getString(Notification.EXTRA_TEXT))
        assertFalse(notification.extras.getString(Notification.EXTRA_TITLE).orEmpty().contains("Secret Project"))
        assertNull(notification.extras.getString(Notification.EXTRA_SUB_TEXT))
    }

    @Test
    fun nonPrivateLiveUpdateSetsVisibilityPrivateAndRedactedPublicVersionAndChannelsRefreshLocale() {
        val copy = PushDisplayCopy(
            channelNeedsYouName = "Needs you",
            liveUpdateTitle = "Live agent status",
            liveUpdatePrivateText = "Activity hidden",
        )
        val notification = LiveUpdateNotificationManager.buildNotification(
            context = context,
            snapshot = sampleSnapshot(privateMode = false, title = "Confidential Task"),
            copy = copy,
        )
        assertEquals(Notification.VISIBILITY_PRIVATE, notification.visibility)
        assertNotNull("Expected redacted publicVersion on Live Update", notification.publicVersion)
        assertEquals("Live agent status", notification.publicVersion.extras.getString(Notification.EXTRA_TITLE))
        assertEquals("Activity hidden", notification.publicVersion.extras.getString(Notification.EXTRA_TEXT))

        // Channel names must refresh after locale change (no early return skipping createNotificationChannel).
        PushChannels.ensureChannels(context, copy)
        assertEquals("Needs you", manager.getNotificationChannel(PushChannels.CHANNEL_NEEDS_YOU).name.toString())
        val localizedCopy = copy.copy(channelNeedsYouName = "需要你处理")
        PushChannels.ensureChannels(context, localizedCopy)
        assertEquals("需要你处理", manager.getNotificationChannel(PushChannels.CHANNEL_NEEDS_YOU).name.toString())
    }

    @Test
    fun previewModeGenericAndPrivateRedactLiveUpdateAndStatusBarChip() {
        LiveUpdateNotificationManager.sdkIntProvider = { 36 }
        val copy = PushDisplayCopy(
            liveUpdateTitle = "Live agent status",
            liveUpdatePrivateText = "Activity hidden",
            previewGenericNeedsYouTitle = "Session needs attention",
        )
        val snapshot = sampleSnapshot(
            phase = LiveUpdatePhase.NEEDS_YOU,
            title = "Secret Session",
            subtitle = "Mac mini · Secret body",
            activeCount = 2,
            needsYouCount = 1,
            privateMode = false,
        )

        val genericReq = LiveUpdateNotificationManager.buildNotificationRequest(
            context = context,
            snapshot = snapshot,
            copy = copy,
            canPromote = true,
            previewMode = NotificationPreviewMode.GENERIC,
        )
        assertEquals("Session needs attention", genericReq.title)
        assertEquals("srv-1", genericReq.contentText)
        assertFalse(genericReq.title.contains("Secret Session"))
        assertFalse(genericReq.contentText.contains("Secret body"))

        val privateReq = LiveUpdateNotificationManager.buildNotificationRequest(
            context = context,
            snapshot = snapshot,
            copy = copy,
            canPromote = true,
            previewMode = NotificationPreviewMode.PRIVATE,
        )
        assertEquals("Live agent status", privateReq.title)
        assertEquals("Activity hidden", privateReq.contentText)
        assertNull(privateReq.shortCriticalText)
        assertNull(privateReq.routeUri)
        assertNull(privateReq.progressPercent)
        assertFalse(privateReq.title.contains("srv-1"))
        assertFalse(privateReq.contentText.contains("srv-1"))
    }
}
