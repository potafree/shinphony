package net.potafree.shinphony.core.notify

data class ForegroundSession(
    val serverId: String,
    val targetIdentity: String,
    val session: String? = null,
    val windowName: String? = null,
    val focusedAtMs: Long,
)

/**
 * Pure presence tracker suppressing push alerts for the actively visible foreground session.
 * All TTL checks take explicit [nowMs] with zero background timers or loops.
 */
class NotificationPresenceTracker(
    val leaseTtlMs: Long = DEFAULT_LEASE_TTL_MS,
) {
    private var active: ForegroundSession? = null

    fun onFocus(
        serverId: String,
        targetIdentity: String,
        session: String? = null,
        windowName: String? = null,
        nowMs: Long,
    ) {
        if (serverId.isBlank() || targetIdentity.isBlank()) {
            active = null
            return
        }
        active = ForegroundSession(
            serverId = serverId,
            targetIdentity = targetIdentity,
            session = session?.takeIf { it.isNotBlank() },
            windowName = windowName?.takeIf { it.isNotBlank() },
            focusedAtMs = nowMs,
        )
    }

    fun onHeartbeat(nowMs: Long) {
        val current = active ?: return
        active = current.copy(focusedAtMs = nowMs)
    }

    fun onBlur() {
        active = null
    }

    fun onBackground() {
        active = null
    }

    fun currentSession(nowMs: Long): ForegroundSession? {
        val current = active ?: return null
        val ageMs = nowMs - current.focusedAtMs
        return if (ageMs in 0..leaseTtlMs) current else null
    }

    /**
     * Fails open (`false`) when unfocused, lease expired, or clock skewed backwards.
     */
    fun shouldSuppress(push: DeliveredPush, nowMs: Long): Boolean {
        val current = currentSession(nowMs) ?: return false
        if (push.serverId != current.serverId) return false
        if (push.targetIdentity == current.targetIdentity) return true
        if (current.session != null && push.session == current.session) return true
        return false
    }

    companion object {
        const val DEFAULT_LEASE_TTL_MS: Long = 30_000L
        const val NO_EXPIRY_TTL_MS: Long = Long.MAX_VALUE
    }
}
