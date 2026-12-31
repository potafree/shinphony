package net.potafree.shinphony.core.notify

import java.net.URLEncoder

enum class PushLane(val wireValue: String, val priorityRank: Int) {
    NEEDS_YOU("needs_you", 0),
    ERROR("error", 1),
    WORKING("working", 2),
    DONE("done", 3),
    ;

    val needsYou: Boolean
        get() = this == NEEDS_YOU

    companion object {
        fun fromCategoryOrStatus(category: String?, status: String?): PushLane {
            return when (category?.trim()?.lowercase()) {
                "question", "approval_required", "approval", "attention", "needs_attention", "blocked" -> NEEDS_YOU
                "error", "failed" -> ERROR
                "task_started", "session_started", "working" -> WORKING
                "task_complete", "completed", "session_ended", "done" -> DONE
                else -> when (status?.trim()?.lowercase()) {
                    "attention", "needs_you", "blocked", "question", "approval" -> NEEDS_YOU
                    "failed", "error" -> ERROR
                    "working", "running" -> WORKING
                    else -> DONE
                }
            }
        }
    }
}

/**
 * Android FCM push registration payload. Intentionally omits Apple-only JWS / purchase-proof fields.
 */
data class PushRegistrationSpec(
    val token: String,
    val serverIds: List<String> = emptyList(),
    val transport: String = TRANSPORT_FCM,
    val appBundleId: String? = null,
    val lanePrefix: String = "",
) {
    fun isValid(): Boolean =
        transport == TRANSPORT_FCM &&
            FCM_TOKEN_REGEX.matches(token) &&
            serverIds.all { IDENTIFIER_REGEX.matches(it) } &&
            (lanePrefix.isEmpty() || LANE_PREFIX_REGEX.matches(lanePrefix))

    fun requireValid() {
        require(transport == TRANSPORT_FCM) { "Unsupported push transport" }
        require(FCM_TOKEN_REGEX.matches(token)) { "Invalid FCM registration token format" }
        require(serverIds.all { IDENTIFIER_REGEX.matches(it) }) { "Invalid server identifier in registration spec" }
        require(lanePrefix.isEmpty() || LANE_PREFIX_REGEX.matches(lanePrefix)) { "Invalid relay lane prefix" }
    }

    override fun toString(): String =
        "PushRegistrationSpec(transport=$transport, tokenLen=${token.length}, serverCount=${serverIds.size}, lanePrefix=$lanePrefix)"

    companion object {
        const val TRANSPORT_FCM: String = "fcm"
        val FCM_TOKEN_REGEX: Regex = Regex("^[A-Za-z0-9_:-]{32,4096}$")
        val IDENTIFIER_REGEX: Regex = Regex("^[A-Za-z0-9_-]{1,64}$")
        private val LANE_PREFIX_REGEX: Regex = Regex("^/[a-z0-9_-]{1,32}$")
    }
}

data class DeliveredPush(
    val id: String,
    val serverId: String,
    val targetIdentity: String,
    val provider: String,
    val lane: PushLane,
    val title: String,
    val body: String,
    val windowName: String? = null,
    val createdAtMs: Long,
    val routeUri: String,
    val session: String? = null,
    val eventId: String? = null,
    val category: String? = null,
) {
    fun isValid(): Boolean =
        PushRegistrationSpec.IDENTIFIER_REGEX.matches(id) &&
            PushRegistrationSpec.IDENTIFIER_REGEX.matches(serverId) &&
            targetIdentity.length in 1..MAX_IDENTITY_LENGTH &&
            provider.length in 1..MAX_PROVIDER_LENGTH &&
            title.length <= MAX_TITLE_LENGTH &&
            body.length <= MAX_BODY_LENGTH &&
            (windowName == null || windowName.length <= MAX_WINDOW_NAME_LENGTH) &&
            createdAtMs > 0L &&
            routeUri.startsWith(ROUTE_SCHEME_PREFIX) &&
            routeUri.length <= MAX_ROUTE_URI_LENGTH

    override fun toString(): String =
        "DeliveredPush(id=$id, serverId=$serverId, provider=$provider, lane=$lane, title=[REDACTED], body=[REDACTED])"

    companion object {
        const val ROUTE_SCHEME_PREFIX: String = "shinphony://session?"
        const val MAX_IDENTITY_LENGTH: Int = 512
        const val MAX_PROVIDER_LENGTH: Int = 32
        const val MAX_TITLE_LENGTH: Int = 400
        const val MAX_BODY_LENGTH: Int = 1_200
        const val MAX_WINDOW_NAME_LENGTH: Int = 128
        const val MAX_ROUTE_URI_LENGTH: Int = 1_024

        fun buildRouteUri(
            serverId: String,
            targetIdentity: String,
            provider: String,
        ): String {
            val encodedServer = URLEncoder.encode(serverId, Charsets.UTF_8)
            val encodedTarget = URLEncoder.encode(targetIdentity, Charsets.UTF_8)
            val encodedProvider = URLEncoder.encode(provider, Charsets.UTF_8)
            return "${ROUTE_SCHEME_PREFIX}serverId=$encodedServer&target=$encodedTarget&provider=$encodedProvider"
        }
    }
}
