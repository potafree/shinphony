package net.potafree.shinphony.core.notify

import net.potafree.shinphony.core.models.notification.NotificationPreviewMode

data class PushPreviewCopy(
    val genericNeedsYouTitle: String = "Session needs attention",
    val genericErrorTitle: String = "Session encountered an error",
    val genericWorkingTitle: String = "Session working",
    val genericDoneTitle: String = "Session completed",
    val privateTitle: String = "Shinphony",
    val privateBody: String = "Activity hidden",
)

data class FormattedPushPreview(
    val title: String,
    val body: String,
    val subText: String?,
    val routeUri: String,
    val redacted: Boolean,
)

/**
 * Pure, deterministic formatter applying [NotificationPreviewMode] to a [DeliveredPush].
 * - [NotificationPreviewMode.FULL]: clipped title, body, subText, and deep link.
 * - [NotificationPreviewMode.GENERIC]: sanitized lane title + host label, omitting body & window metadata.
 * - [NotificationPreviewMode.PRIVATE]: strictly generic app copy with zero host/session/body and home route.
 */
object PushPreviewFormatter {
    const val HOME_ROUTE_URI: String = "shinphony://home"

    fun format(
        push: DeliveredPush,
        mode: NotificationPreviewMode,
        copy: PushPreviewCopy = PushPreviewCopy(),
        hostLabel: String? = null,
    ): FormattedPushPreview = when (mode) {
        NotificationPreviewMode.FULL -> {
            val safeTitle = sanitizeAndClip(push.title, DeliveredPush.MAX_TITLE_LENGTH)
                .ifBlank { genericLaneTitle(push.lane, copy) }
            val safeBody = sanitizeAndClip(push.body, DeliveredPush.MAX_BODY_LENGTH)
            val safeSubText = push.windowName
                ?.let { sanitizeAndClip(it, DeliveredPush.MAX_WINDOW_NAME_LENGTH) }
                ?.takeIf { it.isNotBlank() }
            FormattedPushPreview(
                title = safeTitle,
                body = safeBody,
                subText = safeSubText,
                routeUri = push.routeUri,
                redacted = false,
            )
        }
        NotificationPreviewMode.GENERIC -> {
            val resolvedHost = hostLabel?.takeIf { it.isNotBlank() } ?: push.serverId
            val safeHost = sanitizeAndClip(resolvedHost, DeliveredPush.MAX_WINDOW_NAME_LENGTH)
            FormattedPushPreview(
                title = genericLaneTitle(push.lane, copy),
                body = safeHost,
                subText = null,
                routeUri = push.routeUri,
                redacted = true,
            )
        }
        NotificationPreviewMode.PRIVATE -> FormattedPushPreview(
            title = copy.privateTitle.ifBlank { "Shinphony" },
            body = copy.privateBody.ifBlank { "Activity hidden" },
            subText = null,
            routeUri = HOME_ROUTE_URI,
            redacted = true,
        )
    }

    fun genericLaneTitle(lane: PushLane, copy: PushPreviewCopy = PushPreviewCopy()): String = when (lane) {
        PushLane.NEEDS_YOU -> copy.genericNeedsYouTitle
        PushLane.ERROR -> copy.genericErrorTitle
        PushLane.WORKING -> copy.genericWorkingTitle
        PushLane.DONE -> copy.genericDoneTitle
    }

    internal fun sanitizeAndClip(raw: String, maxChars: Int): String {
        if (raw.isEmpty() || maxChars <= 0) return ""
        val sb = StringBuilder(minOf(raw.length, maxChars))
        var i = 0
        while (i < raw.length && sb.length < maxChars) {
            val cp = raw.codePointAt(i)
            val charCount = Character.charCount(cp)
            val disallowed = isUnsafeScalar(cp)
            if (!disallowed) {
                if (sb.length + charCount > maxChars) break
                sb.appendCodePoint(cp)
            }
            i += charCount
        }
        return sb.toString().trim()
    }

    internal fun isUnsafeScalar(codePoint: Int): Boolean =
        codePoint in 0x00..0x08 ||
            codePoint in 0x0B..0x1F ||
            codePoint == 0x7F ||
            codePoint in 0x80..0x9F ||
            codePoint in 0x202A..0x202E ||
            codePoint in 0x2066..0x2069
}
