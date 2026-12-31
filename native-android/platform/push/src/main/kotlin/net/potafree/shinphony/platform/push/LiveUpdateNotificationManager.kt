package net.potafree.shinphony.platform.push

import android.app.Notification
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import androidx.annotation.RequiresApi
import androidx.core.app.NotificationCompat
import net.potafree.shinphony.core.models.notification.NotificationPreviewMode
import net.potafree.shinphony.core.notify.LiveUpdatePhase
import net.potafree.shinphony.core.notify.LiveUpdateSnapshot

/**
 * Immutable description of a Live Update notification request for deterministic unit testing across API levels.
 */
data class LiveUpdateNotificationRequest(
    val title: String,
    val contentText: String,
    val shortCriticalText: String?,
    val progressPercent: Int?,
    val indeterminate: Boolean,
    val ongoing: Boolean,
    val promotedOngoingRequested: Boolean,
    val usesProgressStyle: Boolean,
    val routeUri: String?,
)

/**
 * Manages the ongoing Live Update notification:
 * - On Android 16 (API 36+): uses `Notification.ProgressStyle`, `setShortCriticalText(...)`,
 *   `setOngoing(true)`, and the `android.requestPromotedOngoing` extra (checking `canPostPromotedNotifications()`).
 * - On API 30-35: renders a clean monochrome ongoing notification with standard progress bar.
 */
object LiveUpdateNotificationManager {
    const val LIVE_UPDATE_NOTIFICATION_ID: Int = 4201
    const val EXTRA_REQUEST_PROMOTED_ONGOING: String = "android.requestPromotedOngoing"
    private const val LIVE_UPDATE_REQUEST_CODE: Int = 4201

    @Volatile
    internal var sdkIntProvider: () -> Int = { Build.VERSION.SDK_INT }

    @Volatile
    internal var launchIntentFactory: ((Context, String?) -> Intent)? = null

    fun update(
        context: Context,
        snapshot: LiveUpdateSnapshot?,
        copy: PushDisplayCopy = PushDisplayCopy(),
        previewMode: NotificationPreviewMode? = null,
    ): Boolean {
        PushChannels.ensureChannels(context, copy)
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return false

        if (snapshot == null || (snapshot.phase == LiveUpdatePhase.IDLE && snapshot.activeCount == 0)) {
            manager.cancel(LIVE_UPDATE_NOTIFICATION_ID)
            return true
        }

        val canPromote = if (sdkIntProvider() >= 36 && Build.VERSION.SDK_INT >= 36) {
            canPostPromotedNotificationsApi36(manager)
        } else {
            false
        }
        val notification = buildNotification(
            context = context,
            snapshot = snapshot,
            copy = copy,
            canPromote = canPromote,
            previewMode = previewMode,
        )
        return try {
            manager.notify(LIVE_UPDATE_NOTIFICATION_ID, notification)
            true
        } catch (_: SecurityException) {
            false
        }
    }

    fun buildNotificationRequest(
        context: Context,
        snapshot: LiveUpdateSnapshot,
        copy: PushDisplayCopy = PushDisplayCopy(),
        canPromote: Boolean = false,
        previewMode: NotificationPreviewMode? = null,
    ): LiveUpdateNotificationRequest {
        val sdkInt = sdkIntProvider()
        val effectiveMode = previewMode ?: snapshot.previewMode
        val title: String
        val content: String
        val routeUri: String?
        val progress: Int?
        val indeterminate: Boolean
        val shortCriticalText: String?

        when (effectiveMode) {
            NotificationPreviewMode.PRIVATE -> {
                title = copy.liveUpdateTitle
                content = copy.liveUpdatePrivateText
                routeUri = null
                progress = null
                indeterminate = snapshot.isIndeterminate
                shortCriticalText = null
            }
            NotificationPreviewMode.GENERIC -> {
                title = when (snapshot.phase) {
                    LiveUpdatePhase.NEEDS_YOU -> copy.previewGenericNeedsYouTitle
                    LiveUpdatePhase.ERROR -> copy.previewGenericErrorTitle
                    LiveUpdatePhase.WORKING -> copy.previewGenericWorkingTitle
                    LiveUpdatePhase.DONE, LiveUpdatePhase.IDLE -> copy.previewGenericDoneTitle
                }
                content = snapshot.serverName?.takeIf { it.isNotBlank() }
                    ?: snapshot.serverId?.takeIf { it.isNotBlank() }
                    ?: copy.formatLiveUpdateCount(snapshot.activeCount)
                routeUri = snapshot.routeUri
                progress = null
                indeterminate = snapshot.isIndeterminate
                shortCriticalText = when {
                    snapshot.needsYouCount > 0 -> "!${snapshot.needsYouCount}"
                    snapshot.activeCount > 0 -> snapshot.activeCount.toString()
                    else -> null
                }?.take(7)
            }
            NotificationPreviewMode.FULL -> {
                title = snapshot.title.ifBlank { copy.liveUpdateTitle }
                content = snapshot.subtitle?.takeIf { it.isNotBlank() } ?: copy.formatLiveUpdateCount(snapshot.activeCount)
                routeUri = snapshot.routeUri
                progress = snapshot.progressPercent?.coerceIn(0, 100)
                indeterminate = snapshot.isIndeterminate
                shortCriticalText = when {
                    snapshot.needsYouCount > 0 -> "!${snapshot.needsYouCount}"
                    snapshot.activeCount > 0 -> snapshot.activeCount.toString()
                    else -> null
                }?.take(7)
            }
        }

        val isApi36 = sdkInt >= 36
        return LiveUpdateNotificationRequest(
            title = title,
            contentText = content,
            shortCriticalText = shortCriticalText,
            progressPercent = progress,
            indeterminate = indeterminate,
            ongoing = true,
            promotedOngoingRequested = isApi36 && canPromote,
            usesProgressStyle = isApi36,
            routeUri = routeUri,
        )
    }

    fun buildNotification(
        context: Context,
        snapshot: LiveUpdateSnapshot,
        copy: PushDisplayCopy = PushDisplayCopy(),
        canPromote: Boolean = false,
        previewMode: NotificationPreviewMode? = null,
    ): Notification {
        val request = buildNotificationRequest(
            context = context,
            snapshot = snapshot,
            copy = copy,
            canPromote = canPromote,
            previewMode = previewMode,
        )
        val pendingIntent = PushIntents.buildDeepLinkPendingIntent(
            context = context,
            requestCode = LIVE_UPDATE_REQUEST_CODE,
            routeUri = request.routeUri,
            factory = launchIntentFactory,
        )
        val publicVersion = buildPublicNotification(context, copy)
        return if (Build.VERSION.SDK_INT >= 36 && request.usesProgressStyle) {
            buildApi36Notification(context, request, pendingIntent, publicVersion)
        } else {
            buildCompatNotification(context, request, pendingIntent, publicVersion)
        }
    }

    private fun buildPublicNotification(
        context: Context,
        copy: PushDisplayCopy,
    ): Notification =
        NotificationCompat.Builder(context, PushChannels.CHANNEL_LIVE_UPDATE)
            .setSmallIcon(R.drawable.ic_shinphony_notify)
            .setColor(PushChannels.MONOCHROME_ACCENT)
            .setColorized(false)
            .setContentTitle(copy.liveUpdateTitle)
            .setContentText(copy.liveUpdatePrivateText)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .build()

    @RequiresApi(36)
    private fun canPostPromotedNotificationsApi36(manager: NotificationManager): Boolean =
        try {
            manager.canPostPromotedNotifications()
        } catch (_: RuntimeException) {
            false
        }

    @RequiresApi(36)
    private fun buildApi36Notification(
        context: Context,
        request: LiveUpdateNotificationRequest,
        pendingIntent: android.app.PendingIntent,
        publicVersion: Notification,
    ): Notification {
        val progressStyle = Notification.ProgressStyle()
            .setProgressIndeterminate(request.indeterminate)
            .addProgressSegment(
                Notification.ProgressStyle.Segment(100)
                    .setColor(PushChannels.MONOCHROME_ACCENT),
            )
            .apply {
                val pct = request.progressPercent
                if (!request.indeterminate && pct != null) {
                    setProgress(pct)
                }
            }

        val builder = Notification.Builder(context, PushChannels.CHANNEL_LIVE_UPDATE)
            .setSmallIcon(R.drawable.ic_shinphony_notify)
            .setColor(PushChannels.MONOCHROME_ACCENT)
            .setContentTitle(request.title)
            .setContentText(request.contentText)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setCategory(Notification.CATEGORY_PROGRESS)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setPublicVersion(publicVersion)
            .setContentIntent(pendingIntent)
            .setStyle(progressStyle)
            .apply {
                request.shortCriticalText?.let { setShortCriticalText(it) }
                if (request.promotedOngoingRequested) {
                    addExtras(Bundle().apply { putBoolean(EXTRA_REQUEST_PROMOTED_ONGOING, true) })
                }
            }
        return builder.build()
    }

    private fun buildCompatNotification(
        context: Context,
        request: LiveUpdateNotificationRequest,
        pendingIntent: android.app.PendingIntent,
        publicVersion: Notification,
    ): Notification =
        NotificationCompat.Builder(context, PushChannels.CHANNEL_LIVE_UPDATE)
            .setSmallIcon(R.drawable.ic_shinphony_notify)
            .setColor(PushChannels.MONOCHROME_ACCENT)
            .setColorized(false)
            .setContentTitle(request.title)
            .setContentText(request.contentText)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setCategory(NotificationCompat.CATEGORY_STATUS)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setPublicVersion(publicVersion)
            .setContentIntent(pendingIntent)
            .apply {
                if (request.indeterminate) {
                    setProgress(100, 0, true)
                } else if (request.progressPercent != null) {
                    setProgress(100, request.progressPercent, false)
                }
            }
            .build()

    internal fun resetForTesting() {
        sdkIntProvider = { Build.VERSION.SDK_INT }
        launchIntentFactory = null
    }
}
