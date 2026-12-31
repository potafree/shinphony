package net.potafree.shinphony.core.notify

import net.potafree.shinphony.core.models.notification.NotificationPreviewMode
import net.potafree.shinphony.core.models.session.SessionTarget
import net.potafree.shinphony.core.routing.SessionDisplayTitle

enum class LiveUpdatePhase(val priorityRank: Int) {
    NEEDS_YOU(0),
    ERROR(1),
    WORKING(2),
    DONE(3),
    IDLE(4),
}

data class LiveUpdateCandidate(
    val id: String,
    val serverId: String,
    val serverName: String,
    val target: SessionTarget? = null,
    val liveTarget: SessionTarget? = null,
    val liveHcNameKnown: Boolean = false,
    val openTitle: String? = null,
    val hasCustomTitle: Boolean? = null,
    val customTitle: String? = null,
    val agent: String? = null,
    val activity: String? = null,
    val rawTitle: String? = null,
    val progressPercent: Int? = null,
    val updatedAtMs: Long = 0L,
    val isFinished: Boolean = false,
)

data class LiveUpdateSnapshot(
    val title: String,
    val subtitle: String?,
    val phase: LiveUpdatePhase,
    val progressPercent: Int?,
    val isIndeterminate: Boolean,
    val activeCount: Int,
    val needsYouCount: Int,
    val workingCount: Int,
    val errorCount: Int,
    val routeUri: String?,
    val agent: String?,
    val serverId: String?,
    val updatedAtMs: Long,
    val privateMode: Boolean,
    val serverName: String? = null,
    val previewMode: NotificationPreviewMode = if (privateMode) NotificationPreviewMode.PRIVATE else NotificationPreviewMode.FULL,
) {
    fun isContentEqual(other: LiveUpdateSnapshot): Boolean =
        copy(updatedAtMs = 0L) == other.copy(updatedAtMs = 0L)

    fun hasUrgentTransition(from: LiveUpdateSnapshot): Boolean =
        needsYouCount != from.needsYouCount ||
            errorCount != from.errorCount ||
            (from.phase == LiveUpdatePhase.IDLE && phase != LiveUpdatePhase.IDLE) ||
            (from.activeCount > 0 && activeCount == 0) ||
            privateMode != from.privateMode ||
            previewMode != from.previewMode
}

/**
 * Pure projection for Android 16 Promoted Live Updates.
 * Resolves visible titles via Name-First [SessionDisplayTitle] and never leaks raw `hcTitle`.
 */
object LiveUpdateProjection {
    const val DEFAULT_NON_URGENT_COALESCE_MS: Long = 5_000L
    const val DEFAULT_IDENTICAL_FORCE_REFRESH_MS: Long = 60_000L

    fun build(
        candidates: List<LiveUpdateCandidate>,
        privateMode: Boolean = false,
        nowMs: Long,
        previewMode: NotificationPreviewMode = if (privateMode) NotificationPreviewMode.PRIVATE else NotificationPreviewMode.FULL,
    ): LiveUpdateSnapshot {
        val effectiveMode = if (privateMode) NotificationPreviewMode.PRIVATE else previewMode
        val isPrivate = effectiveMode == NotificationPreviewMode.PRIVATE
        var needsYouCount = 0
        var workingCount = 0
        var errorCount = 0

        val active = candidates.mapNotNull { candidate ->
            val phase = phaseForActivity(candidate.activity) ?: return@mapNotNull null
            if (candidate.isFinished && phase != LiveUpdatePhase.NEEDS_YOU && phase != LiveUpdatePhase.ERROR) {
                return@mapNotNull null
            }
            when (phase) {
                LiveUpdatePhase.NEEDS_YOU -> needsYouCount++
                LiveUpdatePhase.ERROR -> errorCount++
                LiveUpdatePhase.WORKING -> workingCount++
                LiveUpdatePhase.DONE, LiveUpdatePhase.IDLE -> Unit
            }
            candidate to phase
        }

        val activeCount = needsYouCount + errorCount + workingCount
        val winner = active.minWithOrNull(
            compareBy<Pair<LiveUpdateCandidate, LiveUpdatePhase>> { it.second.priorityRank }
                .thenByDescending { it.first.updatedAtMs }
                .thenBy { it.first.id },
        )

        if (winner == null) {
            return LiveUpdateSnapshot(
                title = "",
                subtitle = null,
                phase = LiveUpdatePhase.IDLE,
                progressPercent = null,
                isIndeterminate = false,
                activeCount = 0,
                needsYouCount = 0,
                workingCount = 0,
                errorCount = 0,
                routeUri = null,
                agent = null,
                serverId = null,
                updatedAtMs = nowMs,
                privateMode = isPrivate,
                serverName = null,
                previewMode = effectiveMode,
            )
        }

        val (candidate, phase) = winner
        val clampedProgress = candidate.progressPercent?.coerceIn(0, 100)
        val isIndeterminate = clampedProgress == null && phase == LiveUpdatePhase.WORKING

        if (isPrivate) {
            return LiveUpdateSnapshot(
                title = "",
                subtitle = null,
                phase = phase,
                progressPercent = null,
                isIndeterminate = isIndeterminate,
                activeCount = activeCount,
                needsYouCount = needsYouCount,
                workingCount = workingCount,
                errorCount = errorCount,
                routeUri = null,
                agent = null,
                serverId = candidate.serverId,
                updatedAtMs = nowMs,
                privateMode = true,
                serverName = null,
                previewMode = NotificationPreviewMode.PRIVATE,
            )
        }

        val displayTitle = SessionDisplayTitle.resolve(
            openTitle = candidate.openTitle,
            hasCustomTitle = candidate.hasCustomTitle,
            customTitle = candidate.customTitle,
            target = candidate.target,
            liveTarget = candidate.liveTarget,
            liveHcNameKnown = candidate.liveHcNameKnown,
            agent = candidate.agent,
            serverName = candidate.serverName,
        )

        val routeUri = candidate.target?.let { target ->
            DeliveredPush.buildRouteUri(
                serverId = candidate.serverId,
                targetIdentity = target.canonicalIdentity,
                provider = target.provider.rawValue,
            )
        }

        val subtitleParts = buildList {
            if (candidate.serverName.isNotBlank()) add(candidate.serverName)
            addAll(displayTitle.metadata)
        }

        return LiveUpdateSnapshot(
            title = if (effectiveMode == NotificationPreviewMode.GENERIC) "" else displayTitle.primary,
            subtitle = if (effectiveMode == NotificationPreviewMode.GENERIC) {
                candidate.serverName.takeIf { it.isNotBlank() }
            } else {
                subtitleParts.takeIf { it.isNotEmpty() }?.joinToString(" · ")
            },
            phase = phase,
            progressPercent = if (effectiveMode == NotificationPreviewMode.GENERIC) null else clampedProgress,
            isIndeterminate = isIndeterminate,
            activeCount = activeCount,
            needsYouCount = needsYouCount,
            workingCount = workingCount,
            errorCount = errorCount,
            routeUri = routeUri,
            agent = if (effectiveMode == NotificationPreviewMode.GENERIC) null else displayTitle.harness,
            serverId = candidate.serverId,
            updatedAtMs = nowMs,
            privateMode = false,
            serverName = candidate.serverName.takeIf { it.isNotBlank() },
            previewMode = effectiveMode,
        )
    }

    /**
     * Pure coalescing gate matching iOS `LiveActivityLocalBoard.shouldApplyUpdate` using explicit [nowMs].
     */
    fun shouldApplyUpdate(
        previous: LiveUpdateSnapshot?,
        next: LiveUpdateSnapshot,
        lastAppliedAtMs: Long?,
        nowMs: Long,
        force: Boolean = false,
        nonUrgentCoalesceMs: Long = DEFAULT_NON_URGENT_COALESCE_MS,
        identicalForceRefreshMs: Long = DEFAULT_IDENTICAL_FORCE_REFRESH_MS,
    ): Boolean {
        if (previous == null) {
            return !(next.phase == LiveUpdatePhase.IDLE && next.activeCount == 0)
        }
        if (previous.isContentEqual(next)) {
            return force && (nowMs - (lastAppliedAtMs ?: 0L)) >= identicalForceRefreshMs
        }
        if (next.hasUrgentTransition(from = previous)) return true
        if (force) return true
        if (lastAppliedAtMs == null) return true
        return (nowMs - lastAppliedAtMs) >= nonUrgentCoalesceMs
    }

    private fun phaseForActivity(activity: String?): LiveUpdatePhase? = when (activity?.trim()?.lowercase()) {
        "attention", "blocked", "question", "approval", "needs_you", "approval_required" -> LiveUpdatePhase.NEEDS_YOU
        "failed", "error" -> LiveUpdatePhase.ERROR
        "working", "running", "task_started" -> LiveUpdatePhase.WORKING
        "done", "completed", "task_complete" -> LiveUpdatePhase.DONE
        else -> null
    }
}
