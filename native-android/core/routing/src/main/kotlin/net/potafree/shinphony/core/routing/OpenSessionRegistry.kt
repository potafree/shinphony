package net.potafree.shinphony.core.routing

import net.potafree.shinphony.core.models.session.OpenSessionRecord
import net.potafree.shinphony.core.models.session.SessionProvider
import net.potafree.shinphony.core.models.session.SessionTarget
import net.potafree.shinphony.core.models.session.SessionTitleSanitizer

data class OpenSessionRegistryState(
    val sessions: List<OpenSessionRecord> = emptyList(),
    val activeId: String? = null,
    val previousId: String? = null,
    val lruOrder: List<String> = emptyList(),
    val surfaceHostSwapToken: Long = 0L,
)

/**
 * Pure, immutable state transitions for open terminal tabs.
 * Maintains LRU order, active/previous tab IDs, a monotonic single-surface swap token,
 * and Name-First title integrity (never allowing `hcTitle` to overwrite an open tab's title).
 */
object OpenSessionRegistry {
    fun openOrFocus(
        state: OpenSessionRegistryState,
        sessionId: String,
        serverId: String,
        target: SessionTarget? = null,
        customTitle: String? = null,
        serverName: String = serverId,
        focus: Boolean = true,
        nowIso: String? = null,
    ): OpenSessionRegistryState {
        val existing = if (target != null) {
            SessionRouting.findMatchingOpenSession(serverId, target, state.sessions)
        } else {
            state.sessions.firstOrNull { it.id == sessionId }
        }

        val cleanedCustom = SessionTitleSanitizer.sanitize(customTitle)
        if (existing != null) {
            val updated = existing.copy(
                title = cleanedCustom ?: existing.title,
                hasCustomTitle = if (cleanedCustom != null) true else existing.hasCustomTitle,
                target = if (target != null && existing.target == null) target else existing.target,
                lastOpenedAtIso = if (focus && nowIso != null) nowIso else existing.lastOpenedAtIso,
            )
            val sessions = state.sessions.map { if (it.id == existing.id) updated else it }
            val next = state.copy(sessions = sessions)
            return if (focus) promote(next, existing.id) else next
        }

        val resolvedTitle = cleanedCustom ?: SessionDisplayTitle.resolve(
            target = target,
            serverName = serverName,
        ).primary
        val record = OpenSessionRecord(
            id = sessionId,
            serverId = serverId,
            title = resolvedTitle,
            target = target,
            hasCustomTitle = cleanedCustom != null,
            lastOpenedAtIso = nowIso,
            showOnHome = true,
        )
        val next = state.copy(
            sessions = state.sessions + record,
            lruOrder = if (focus) listOf(sessionId) + state.lruOrder else state.lruOrder + sessionId,
        )
        return when {
            focus -> promote(next, sessionId)
            next.activeId == null -> next.copy(
                activeId = sessionId,
                surfaceHostSwapToken = next.surfaceHostSwapToken + 1L,
            )
            else -> next
        }
    }

    fun switchTo(
        state: OpenSessionRegistryState,
        sessionId: String,
        nowIso: String? = null,
    ): OpenSessionRegistryState {
        if (state.sessions.none { it.id == sessionId }) return state
        val sessions = if (nowIso != null) {
            state.sessions.map { if (it.id == sessionId) it.copy(lastOpenedAtIso = nowIso) else it }
        } else {
            state.sessions
        }
        return promote(state.copy(sessions = sessions), sessionId)
    }

    fun close(
        state: OpenSessionRegistryState,
        sessionId: String,
    ): OpenSessionRegistryState {
        if (state.sessions.none { it.id == sessionId }) return state
        val remainingSessions = state.sessions.filterNot { it.id == sessionId }
        val remainingLru = state.lruOrder.filterNot { it == sessionId }
        val nextActive = if (state.activeId == sessionId) {
            remainingLru.firstOrNull { id -> remainingSessions.any { it.id == id } }
                ?: remainingSessions.firstOrNull()?.id
        } else {
            state.activeId
        }
        val nextPrevious = state.previousId?.takeIf { prev ->
            prev != sessionId && prev != nextActive && remainingSessions.any { it.id == prev }
        }
        val swapped = nextActive != state.activeId
        return state.copy(
            sessions = remainingSessions,
            activeId = nextActive,
            previousId = nextPrevious,
            lruOrder = remainingLru,
            surfaceHostSwapToken = if (swapped) state.surfaceHostSwapToken + 1L else state.surfaceHostSwapToken,
        )
    }

    fun rename(
        state: OpenSessionRegistryState,
        sessionId: String,
        newTitle: String,
    ): OpenSessionRegistryState {
        val sanitized = SessionTitleSanitizer.sanitize(newTitle) ?: return state
        if (state.sessions.none { it.id == sessionId }) return state
        val sessions = state.sessions.map { session ->
            if (session.id == sessionId) {
                session.copy(title = sanitized, hasCustomTitle = true)
            } else {
                session
            }
        }
        return state.copy(sessions = sessions)
    }

    fun applyCustomTitle(
        state: OpenSessionRegistryState,
        serverId: String,
        target: SessionTarget,
        customTitle: String?,
        serverName: String = serverId,
    ): OpenSessionRegistryState {
        val sanitized = SessionTitleSanitizer.sanitize(customTitle)
        var changed = false
        val sessions = state.sessions.map { session ->
            if (session.serverId != serverId || !SessionRouting.samePane(session.target, target)) {
                return@map session
            }
            changed = true
            if (sanitized != null) {
                session.copy(title = sanitized, hasCustomTitle = true)
            } else {
                val fallback = SessionDisplayTitle.resolve(
                    hasCustomTitle = false,
                    target = session.target,
                    serverName = serverName,
                ).primary
                session.copy(title = fallback, hasCustomTitle = false)
            }
        }
        return if (changed) state.copy(sessions = sessions) else state
    }

    fun updateLiveTarget(
        state: OpenSessionRegistryState,
        serverId: String,
        liveTarget: SessionTarget,
        liveHcNameKnown: Boolean = false,
        agent: String? = null,
        serverName: String = serverId,
    ): OpenSessionRegistryState {
        var changed = false
        val sessions = state.sessions.map { session ->
            val saved = session.target
            if (session.serverId != serverId || saved == null) return@map session
            val matches = if (saved.provider == SessionProvider.HC) {
                SessionDisplayTitle.sameVerifiedHcBinding(saved, liveTarget)
            } else {
                saved.canonicalIdentity == liveTarget.canonicalIdentity
            }
            if (!matches) return@map session

            val mergedTarget = saved.copy(
                hcName = if (liveHcNameKnown) liveTarget.hcName else saved.hcName,
                hcSpace = liveTarget.hcSpace ?: saved.hcSpace,
                directory = liveTarget.directory ?: saved.directory,
                hcTitle = liveTarget.hcTitle ?: saved.hcTitle,
            )
            // STRICT INVARIANT: never overwrite custom titles, and never use hcTitle for display title.
            val nextTitle = if (session.hasCustomTitle) {
                session.title
            } else if (mergedTarget.provider == SessionProvider.HC) {
                SessionDisplayTitle.resolve(
                    hasCustomTitle = false,
                    target = mergedTarget,
                    liveTarget = liveTarget,
                    liveHcNameKnown = liveHcNameKnown,
                    agent = agent,
                    serverName = serverName,
                ).primary
            } else {
                session.title
            }
            if (mergedTarget != saved || nextTitle != session.title) {
                changed = true
                session.copy(target = mergedTarget, title = nextTitle)
            } else {
                session
            }
        }
        return if (changed) state.copy(sessions = sessions) else state
    }

    fun reconcileRemoteTargets(
        state: OpenSessionRegistryState,
        serverId: String,
        liveTargets: List<DiscoveredTarget>,
        serverName: String = serverId,
    ): OpenSessionRegistryState {
        var current = state
        for (discovered in liveTargets) {
            if (discovered.serverId != serverId || discovered.isFinished) continue
            current = updateLiveTarget(
                state = current,
                serverId = serverId,
                liveTarget = discovered.target,
                liveHcNameKnown = discovered.hcNameKnown,
                agent = discovered.agent,
                serverName = serverName,
            )
        }
        return current
    }

    private fun promote(state: OpenSessionRegistryState, sessionId: String): OpenSessionRegistryState {
        val nextLru = listOf(sessionId) + state.lruOrder.filterNot { it == sessionId }
        if (state.activeId == sessionId) {
            return state.copy(lruOrder = nextLru)
        }
        return state.copy(
            activeId = sessionId,
            previousId = state.activeId,
            lruOrder = nextLru,
            surfaceHostSwapToken = state.surfaceHostSwapToken + 1L,
        )
    }
}
