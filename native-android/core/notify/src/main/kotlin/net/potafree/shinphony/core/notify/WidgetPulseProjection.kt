package net.potafree.shinphony.core.notify

import java.security.MessageDigest
import net.potafree.shinphony.core.models.notification.NotificationPreviewMode
import net.potafree.shinphony.core.models.session.SessionTarget
import net.potafree.shinphony.core.routing.SessionDisplayTitle

data class WidgetPulseRow(
    val id: String,
    val target: SessionTarget? = null,
    val title: String,
    val rawTitle: String? = null,
    val agent: String? = null,
    val activity: String? = null,
    val updatedAtMs: Long = 0L,
    val isFinished: Boolean = false,
    val directory: String? = null,
    val mux: String? = null,
    val sessionName: String? = null,
    val windowName: String? = null,
    val liveTarget: SessionTarget? = null,
    val liveHcNameKnown: Boolean = false,
    val openTitle: String? = null,
    val hasCustomTitle: Boolean? = null,
    val customTitle: String? = null,
    val helpers: List<WidgetPulseRow> = emptyList(),
)

data class WidgetPulsePushEntry(
    val id: String,
    val serverId: String,
    val mux: String? = null,
    val session: String? = null,
    val window: String? = null,
    val title: String,
    val agent: String? = null,
    val lane: PushLane = PushLane.NEEDS_YOU,
    val updatedAtMs: Long = 0L,
    val directory: String? = null,
) {
    /**
     * Exact iOS PR #1064 R3 deduplication match:
     * for `.tmux`, compares against the window's original [rawTitle] rather than the user's renamed display title.
     */
    fun matchesTarget(multiplexer: String?, name: String?, rawTitle: String?): Boolean {
        if (multiplexer.isNullOrEmpty() || name.isNullOrEmpty() || multiplexer != mux) return false
        return when (mux) {
            "hc" -> {
                val candidate = if (window.isNullOrEmpty()) session else window
                name == candidate
            }
            "tmux" -> {
                if (session == null || name == session) {
                    window.isNullOrEmpty() || rawTitle == window
                } else {
                    !window.isNullOrEmpty() && name == window
                }
            }
            "rex" -> !window.isNullOrEmpty() && name == window
            else -> session == null || name == session
        }
    }
}

data class WidgetPulseHostInput(
    val serverId: String,
    val serverName: String,
    val rows: List<WidgetPulseRow>,
    val pendingNeedsYou: List<WidgetPulsePushEntry> = emptyList(),
)

data class WidgetPulseHostSummary(
    val hostId: String,
    val name: String,
    val working: Int,
    val needsYou: Int,
    val failed: Int,
)

data class WidgetPulseItem(
    val id: String,
    val hostId: String,
    val lane: PushLane,
    val agent: String?,
    val title: String,
    val project: String?,
    val updatedAtMs: Long,
)

data class WidgetPulseSnapshot(
    val updatedAtMs: Long,
    val privateMode: Boolean,
    val needsYouCount: Int,
    val workingCount: Int,
    val failedCount: Int,
    val completedCount: Int,
    val hosts: List<WidgetPulseHostSummary>,
    val items: List<WidgetPulseItem>,
    val previewMode: NotificationPreviewMode = if (privateMode) NotificationPreviewMode.PRIVATE else NotificationPreviewMode.FULL,
)

/**
 * Pure projection for Glance Home Widget matching iOS `WidgetPulseProjection`
 * and iOS PR #1064 R3 deduplication (never double-counting renamed `.tmux` windows).
 */
object WidgetPulseProjection {
    const val MAX_HOSTS: Int = 3
    const val MAX_ITEMS: Int = 4
    private const val PUSH_GROUP_PREFIX = "push:"

    fun build(
        hosts: List<WidgetPulseHostInput>,
        privateMode: Boolean = false,
        nowMs: Long,
        previewMode: NotificationPreviewMode = if (privateMode) NotificationPreviewMode.PRIVATE else NotificationPreviewMode.FULL,
    ): WidgetPulseSnapshot {
        val effectiveMode = if (privateMode) NotificationPreviewMode.PRIVATE else previewMode
        val isPrivate = effectiveMode == NotificationPreviewMode.PRIVATE
        val isGeneric = effectiveMode == NotificationPreviewMode.GENERIC
        var totalNeedsYou = 0
        var totalWorking = 0
        var totalFailed = 0
        var totalCompleted = 0
        val hostSummaries = mutableListOf<WidgetPulseHostSummary>()
        val items = mutableListOf<WidgetPulseItem>()

        for (hostInput in hosts) {
            if (!PushRegistrationSpec.IDENTIFIER_REGEX.matches(hostInput.serverId)) continue
            var hostWorking = 0
            var hostNeedsYou = 0
            var hostFailed = 0
            val previousCompleted = totalCompleted
            val pending = hostInput.pendingNeedsYou
                .filter { it.serverId == hostInput.serverId && it.lane.needsYou }
                .toMutableList()
            val seen = mutableSetOf<String>()

            fun append(
                id: String,
                lane: PushLane,
                agent: String?,
                title: String,
                project: String?,
                updatedAtMs: Long,
            ) {
                when (lane) {
                    PushLane.NEEDS_YOU -> {
                        hostNeedsYou++
                        totalNeedsYou++
                    }
                    PushLane.ERROR -> {
                        hostFailed++
                        totalFailed++
                    }
                    PushLane.WORKING -> {
                        hostWorking++
                        totalWorking++
                    }
                    PushLane.DONE -> totalCompleted++
                }
                if (!isPrivate) {
                    items += WidgetPulseItem(
                        id = opaqueId(hostInput.serverId, id),
                        hostId = hostInput.serverId,
                        lane = lane,
                        agent = if (isGeneric) null else agentCode(agent),
                        title = if (isGeneric) hostInput.serverName else title,
                        project = if (isGeneric) null else project,
                        updatedAtMs = updatedAtMs,
                    )
                }
            }

            fun visit(row: WidgetPulseRow) {
                if (!seen.add(row.id)) return
                val matching = pending.firstOrNull { entry ->
                    if (row.id == entry.id || row.id == "$PUSH_GROUP_PREFIX${entry.id}") {
                        true
                    } else {
                        val mux = row.target?.provider?.rawValue ?: row.mux
                        val name = row.target?.name ?: row.sessionName
                        entry.matchesTarget(
                            multiplexer = mux,
                            name = name,
                            rawTitle = row.rawTitle,
                        )
                    }
                }
                if (matching != null) {
                    pending.removeAll { it.id == matching.id }
                }
                val lane = if (matching != null) PushLane.NEEDS_YOU else laneForActivity(row.activity)
                if (lane != null && (!row.isFinished || lane == PushLane.NEEDS_YOU)) {
                    val resolvedTitle = if (row.target != null && (row.hasCustomTitle == true || row.customTitle != null || row.target.provider.rawValue == "hc")) {
                        SessionDisplayTitle.resolve(
                            openTitle = row.openTitle,
                            hasCustomTitle = row.hasCustomTitle,
                            customTitle = row.customTitle,
                            target = row.target,
                            liveTarget = row.liveTarget,
                            liveHcNameKnown = row.liveHcNameKnown,
                            agent = row.agent ?: matching?.agent,
                            serverName = hostInput.serverName,
                        ).primary
                    } else {
                        row.title
                    }
                    append(
                        id = row.id,
                        lane = lane,
                        agent = row.agent ?: matching?.agent,
                        title = resolvedTitle,
                        project = lastPathSegment(row.directory ?: row.target?.directory),
                        updatedAtMs = matching?.updatedAtMs ?: row.updatedAtMs,
                    )
                }
                row.helpers.forEach(::visit)
            }

            hostInput.rows.forEach(::visit)
            for (entry in pending) {
                if (!seen.add(entry.id)) continue
                append(
                    id = entry.id,
                    lane = PushLane.NEEDS_YOU,
                    agent = entry.agent,
                    title = entry.title,
                    project = lastPathSegment(entry.directory),
                    updatedAtMs = entry.updatedAtMs,
                )
            }
            if (hostWorking > 0 || hostNeedsYou > 0 || hostFailed > 0 || previousCompleted != totalCompleted) {
                hostSummaries += WidgetPulseHostSummary(
                    hostId = hostInput.serverId,
                    name = hostInput.serverName,
                    working = hostWorking,
                    needsYou = hostNeedsYou,
                    failed = hostFailed,
                )
            }
        }

        val sortedHosts = if (isPrivate) {
            emptyList()
        } else {
            hostSummaries
                .sortedWith(
                    compareByDescending<WidgetPulseHostSummary> { it.needsYou > 0 }
                        .thenByDescending { it.failed > 0 }
                        .thenByDescending { it.working > 0 }
                        .thenBy { it.name.lowercase() },
                )
                .take(MAX_HOSTS)
        }

        val sortedItems = if (isPrivate) {
            emptyList()
        } else {
            items
                .sortedWith(
                    compareBy<WidgetPulseItem> { it.lane.priorityRank }
                        .thenByDescending { it.updatedAtMs }
                        .thenBy { it.id },
                )
                .take(MAX_ITEMS)
        }

        return WidgetPulseSnapshot(
            updatedAtMs = nowMs,
            privateMode = isPrivate,
            needsYouCount = totalNeedsYou,
            workingCount = totalWorking,
            failedCount = totalFailed,
            completedCount = totalCompleted,
            hosts = sortedHosts,
            items = sortedItems,
            previewMode = effectiveMode,
        )
    }

    private fun laneForActivity(activity: String?): PushLane? = when (activity?.trim()?.lowercase()) {
        "attention", "blocked", "question", "approval", "needs_you", "approval_required" -> PushLane.NEEDS_YOU
        "failed", "error" -> PushLane.ERROR
        "working", "running" -> PushLane.WORKING
        "done", "completed", "task_complete" -> PushLane.DONE
        else -> null
    }

    private fun agentCode(raw: String?): String? =
        when (SessionDisplayTitle.harnessAliases(raw).firstOrNull()) {
            "Claude Code" -> "claude"
            "Codex" -> "codex"
            "Antigravity" -> "agy"
            "dsh" -> "dsh"
            "Pi" -> "pi"
            "omp" -> "omp"
            else -> null
        }

    private fun opaqueId(hostId: String, rowId: String): String {
        val digest = MessageDigest.getInstance("SHA-256")
            .digest("$hostId:$rowId".toByteArray(Charsets.UTF_8))
        return buildString(16) {
            for (i in 0 until 8) {
                append(((digest[i].toInt() ushr 4) and 0xF).toString(16))
                append((digest[i].toInt() and 0xF).toString(16))
            }
        }
    }

    private fun lastPathSegment(path: String?): String? {
        if (path.isNullOrBlank()) return null
        return path.split('/', '\\').lastOrNull { it.isNotEmpty() }
    }
}
