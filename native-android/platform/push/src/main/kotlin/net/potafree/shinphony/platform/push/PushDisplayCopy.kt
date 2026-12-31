package net.potafree.shinphony.platform.push

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.Uri
import net.potafree.shinphony.core.notify.PushPreviewCopy

/**
 * Localized UI copy passed into `:platform:push` so this module stays free of `:platform:l10n`.
 */
data class PushDisplayCopy(
    val channelNeedsYouName: String = "Needs you",
    val channelDoneName: String = "Completed",
    val channelErrorName: String = "Errors",
    val channelWorkingName: String = "Working",
    val channelLiveUpdateName: String = "Live agent status",
    val liveUpdateTitle: String = "Live agent status",
    val liveUpdateCountFormat: String = "%1\$d active",
    val liveUpdatePrivateText: String = "Activity hidden",
    val widgetTitle: String = "Session pulse",
    val widgetEmpty: String = "All quiet",
    val widgetNeedsYouCountFormat: String = "%1\$d waiting",
    val widgetWorkingCountFormat: String = "%1\$d working",
    val previewGenericNeedsYouTitle: String = "Session needs attention",
    val previewGenericErrorTitle: String = "Session encountered an error",
    val previewGenericWorkingTitle: String = "Session working",
    val previewGenericDoneTitle: String = "Session completed",
    val previewPrivateTitle: String = "Shinphony",
    val previewPrivateBody: String = liveUpdatePrivateText,
) {
    fun toPreviewCopy(): PushPreviewCopy = PushPreviewCopy(
        genericNeedsYouTitle = previewGenericNeedsYouTitle,
        genericErrorTitle = previewGenericErrorTitle,
        genericWorkingTitle = previewGenericWorkingTitle,
        genericDoneTitle = previewGenericDoneTitle,
        privateTitle = previewPrivateTitle,
        privateBody = previewPrivateBody,
    )

    fun formatLiveUpdateCount(count: Int): String = safeFormat(liveUpdateCountFormat, count, "$count active")

    fun formatWidgetNeedsYouCount(count: Int): String = safeFormat(widgetNeedsYouCountFormat, count, "$count waiting")

    fun formatWidgetWorkingCount(count: Int): String = safeFormat(widgetWorkingCountFormat, count, "$count working")

    private fun safeFormat(pattern: String, value: Int, fallback: String): String =
        try {
            String.format(pattern, value)
        } catch (_: IllegalArgumentException) {
            fallback
        }
}

object PushChannels {
    const val CHANNEL_NEEDS_YOU: String = "shinphony_push_needs_you"
    const val CHANNEL_ERROR: String = "shinphony_push_error"
    const val CHANNEL_DONE: String = "shinphony_push_done"
    const val CHANNEL_WORKING: String = "shinphony_push_working"
    const val CHANNEL_LIVE_UPDATE: String = "shinphony_live_update"

    const val MONOCHROME_ACCENT: Int = 0xFF1F1F1F.toInt()

    fun ensureChannels(context: Context, copy: PushDisplayCopy) {
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
        createIfMissing(
            manager = manager,
            id = CHANNEL_NEEDS_YOU,
            name = copy.channelNeedsYouName,
            importance = NotificationManager.IMPORTANCE_HIGH,
            showBadge = true,
        )
        createIfMissing(
            manager = manager,
            id = CHANNEL_ERROR,
            name = copy.channelErrorName,
            importance = NotificationManager.IMPORTANCE_HIGH,
            showBadge = true,
        )
        createIfMissing(
            manager = manager,
            id = CHANNEL_DONE,
            name = copy.channelDoneName,
            importance = NotificationManager.IMPORTANCE_DEFAULT,
            showBadge = false,
        )
        createIfMissing(
            manager = manager,
            id = CHANNEL_WORKING,
            name = copy.channelWorkingName,
            importance = NotificationManager.IMPORTANCE_LOW,
            showBadge = false,
        )
        createIfMissing(
            manager = manager,
            id = CHANNEL_LIVE_UPDATE,
            name = copy.channelLiveUpdateName,
            importance = NotificationManager.IMPORTANCE_DEFAULT,
            showBadge = false,
            silent = true,
        )
    }

    private fun createIfMissing(
        manager: NotificationManager,
        id: String,
        name: String,
        importance: Int,
        showBadge: Boolean,
        silent: Boolean = importance <= NotificationManager.IMPORTANCE_LOW,
    ) {
        val channel = NotificationChannel(id, name, importance).apply {
            setShowBadge(showBadge)
            enableLights(false)
            if (silent) {
                setSound(null, null)
                enableVibration(false)
            }
        }
        manager.createNotificationChannel(channel)
    }
}

internal object PushIntents {
    fun buildDeepLinkPendingIntent(
        context: Context,
        requestCode: Int,
        routeUri: String?,
        factory: ((Context, String?) -> Intent)? = null,
    ): PendingIntent {
        val intent = if (factory != null) {
            factory(context, routeUri)
        } else if (!routeUri.isNullOrBlank()) {
            Intent(Intent.ACTION_VIEW, Uri.parse(routeUri)).apply {
                setPackage(context.packageName)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            }
        } else {
            buildLaunchIntent(context)
        }
        return PendingIntent.getActivity(
            context,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    fun buildLaunchIntent(context: Context): Intent {
        val resolved = context.packageManager?.getLaunchIntentForPackage(context.packageName)
        return (resolved ?: Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER).setPackage(context.packageName))
            .apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            }
    }
}
