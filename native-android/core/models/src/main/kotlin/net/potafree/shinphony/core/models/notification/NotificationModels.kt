package net.potafree.shinphony.core.models.notification

import java.net.URI

enum class NotificationPreviewMode(val rawValue: String) {
    FULL("full"),
    GENERIC("generic"),
    PRIVATE("private"),
    ;

    companion object {
        fun byRawValue(raw: String?): NotificationPreviewMode {
            val normalized = raw?.trim()?.lowercase() ?: return FULL
            return entries.firstOrNull { it.rawValue == normalized } ?: FULL
        }
    }
}

data class PushRelayBinding(
    val relayUrl: String,
    val deviceId: String,
    val fcmTokenHash: String,
    val registeredAtEpochMs: Long,
    val transport: String = DEFAULT_TRANSPORT,
) {
    val isValid: Boolean
        get() = isValidRelayUrl(relayUrl) &&
            deviceId.isNotBlank() &&
            fcmTokenHash.isNotBlank() &&
            transport.isNotBlank()

    fun normalized(): PushRelayBinding = copy(
        relayUrl = normalizeRelayUrl(relayUrl),
        deviceId = deviceId.trim(),
        fcmTokenHash = fcmTokenHash.trim(),
        registeredAtEpochMs = registeredAtEpochMs.coerceAtLeast(0L),
        transport = transport.trim().ifEmpty { DEFAULT_TRANSPORT },
    )

    companion object {
        const val DEFAULT_TRANSPORT: String = "fcm"

        fun normalizeRelayUrl(raw: String): String =
            raw.trim().trimEnd('/')

        fun isValidRelayUrl(raw: String): Boolean {
            val normalized = normalizeRelayUrl(raw)
            if (normalized.isEmpty() || normalized.any { it.isWhitespace() }) return false
            val uri = runCatching { URI(normalized) }.getOrNull() ?: return false
            if (uri.userInfo != null) return false
            val scheme = uri.scheme?.lowercase() ?: return false
            val host = uri.host?.lowercase()?.takeIf { it.isNotEmpty() } ?: return false
            val port = uri.port
            if (port != -1 && port !in 1..65535) return false
            return when (scheme) {
                "https" -> true
                "http" -> isLoopbackHost(host)
                else -> false
            }
        }

        private fun isLoopbackHost(host: String): Boolean {
            val bare = if (host.startsWith("[") && host.endsWith("]") && host.length >= 2) {
                host.substring(1, host.length - 1)
            } else {
                host
            }
            return bare == "localhost" || bare == "127.0.0.1" || bare == "::1"
        }
    }
}

data class RelayInventoryItem(
    val sessionKey: String,
    val title: String,
    val state: String,
    val summary: String = "",
    val updatedAtEpochMs: Long = 0L,
) {
    fun normalized(): RelayInventoryItem = copy(
        sessionKey = sessionKey.trim(),
        title = title.trim(),
        state = state.trim(),
        summary = summary.trim(),
        updatedAtEpochMs = updatedAtEpochMs.coerceAtLeast(0L),
    )
}

data class RelayOfflineInventorySnapshot(
    val serverId: String,
    val capturedAtEpochMs: Long,
    val items: List<RelayInventoryItem>,
) {
    fun normalized(): RelayOfflineInventorySnapshot = copy(
        serverId = serverId.trim(),
        capturedAtEpochMs = capturedAtEpochMs.coerceAtLeast(0L),
        items = items.map { it.normalized() }.filter { it.sessionKey.isNotEmpty() },
    )
}
