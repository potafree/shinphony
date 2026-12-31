package net.potafree.shinphony.core.notify

data class SessionStateNews(
    val serverId: String,
    val session: String,
    val atMs: Long,
    val needsYou: Boolean,
)

/**
 * Pure ledger of delivered notifications supporting:
 * - deduplication by notification `id`
 * - bounded capacity and explicit-[nowMs] TTL pruning
 * - clearing delivered IDs on session focus
 * - iOS B10 rule clearing strictly older `NEEDS_YOU` notices when trusted newer news says `!needsYou`
 */
class DeliveredNotificationLedger(
    val maxEntries: Int = DEFAULT_MAX_ENTRIES,
    val maxAgeMs: Long = DEFAULT_MAX_AGE_MS,
) {
    private val entries = LinkedHashMap<String, DeliveredPush>()

    fun record(push: DeliveredPush, nowMs: Long) {
        pruneExpired(nowMs)
        if (entries.containsKey(push.id)) {
            return
        }
        entries[push.id] = push
        while (entries.size > maxEntries) {
            val oldestKey = entries.entries.minByOrNull { it.value.createdAtMs }?.key ?: break
            entries.remove(oldestKey)
        }
    }

    fun active(): List<DeliveredPush> = entries.values.toList()

    fun pruneExpired(nowMs: Long): List<String> {
        val expired = entries.values
            .filter { (nowMs - it.createdAtMs) > maxAgeMs }
            .map { it.id }
        for (id in expired) {
            entries.remove(id)
        }
        return expired
    }

    fun idsToClearOnFocus(
        serverId: String,
        targetIdentity: String,
        session: String? = null,
        nowMs: Long,
    ): List<String> {
        pruneExpired(nowMs)
        val normalizedSession = session?.takeIf { it.isNotBlank() }
        return entries.values
            .filter { push ->
                push.serverId == serverId && (
                    push.targetIdentity == targetIdentity ||
                        (normalizedSession != null && push.session == normalizedSession)
                    )
            }
            .map { it.id }
    }

    fun idsToClearForNews(
        news: List<SessionStateNews>,
        nowMs: Long,
    ): List<String> {
        pruneExpired(nowMs)
        val latest = HashMap<Pair<String, String>, Pair<Long, Boolean>>()
        for (item in news) {
            val key = item.serverId to item.session
            val existing = latest[key]
            // Tie between asking and not asking counts as asking (keep).
            if (existing == null || item.atMs > existing.first || (item.atMs == existing.first && item.needsYou)) {
                latest[key] = item.atMs to item.needsYou
            }
        }
        return entries.values
            .filter { notice ->
                if (!notice.lane.needsYou) return@filter false
                val session = notice.session ?: return@filter false
                val newest = latest[notice.serverId to session] ?: return@filter false
                if (newest.second) return@filter false
                notice.createdAtMs < newest.first
            }
            .map { it.id }
    }

    fun markCleared(ids: Collection<String>) {
        for (id in ids) {
            entries.remove(id)
        }
    }

    companion object {
        const val DEFAULT_MAX_ENTRIES: Int = 200
        const val DEFAULT_MAX_AGE_MS: Long = 7L * 24L * 3600L * 1000L
    }
}
