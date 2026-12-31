package net.potafree.shinphony.core.routing

import net.potafree.shinphony.core.models.session.OpenSessionRecord
import net.potafree.shinphony.core.models.session.SessionProvider
import net.potafree.shinphony.core.models.session.SessionTarget
import net.potafree.shinphony.core.models.session.SessionTitleSanitizer

sealed interface RenameTarget {
    data class OpenSession(val sessionId: String) : RenameTarget
    data class DurableTarget(val serverId: String, val target: SessionTarget) : RenameTarget
}

data class HomeRenameItem(
    val rowId: String,
    val serverId: String? = null,
    val isFinishedHistory: Boolean = false,
    val isPushOnly: Boolean = false,
    val mux: String? = null,
    val sessionName: String? = null,
    val windowName: String? = null,
    val rawTitle: String? = null,
    val target: SessionTarget? = null,
    val fallbackTitle: String = "",
)

/**
 * Resolves which backing target a Home row's Rename action edits (exact iOS PR #1064 parity).
 */
object HomeRenameResolver {
    const val PUSH_GROUP_PREFIX: String = "push:"
    const val HISTORY_PREFIX: String = "history:"

    fun canRename(
        item: HomeRenameItem,
        openSessions: List<OpenSessionRecord> = emptyList(),
        targets: List<DiscoveredTarget> = emptyList(),
    ): Boolean = resolve(item, openSessions, targets) != null

    fun resolve(
        item: HomeRenameItem,
        openSessions: List<OpenSessionRecord>,
        targets: List<DiscoveredTarget>,
    ): RenameTarget? {
        if (item.isFinishedHistory || item.rowId.startsWith(HISTORY_PREFIX)) {
            return null
        }
        if (item.rowId.startsWith(PUSH_GROUP_PREFIX)) {
            return null
        }

        // First consult HomeRouting directly (open tab or live discovered target).
        when (val action = HomeRouting.route(item.rowId, item.serverId, openSessions, targets)) {
            is HomeRouteAction.FocusOpenSession -> return RenameTarget.OpenSession(action.sessionId)
            is HomeRouteAction.AttachTarget -> return RenameTarget.DurableTarget(action.serverId, action.target)
            is HomeRouteAction.OpenServer, HomeRouteAction.None -> Unit
        }

        // Match open sessions via multiplexer/session/window semantics (including live tmux windows).
        val matchingOpen = openSessions.firstOrNull { session ->
            val target = session.target ?: return@firstOrNull false
            if (item.serverId != null && session.serverId != item.serverId) return@firstOrNull false
            matchesAgentTarget(item, target, session.title)
        }
        if (matchingOpen != null) {
            return RenameTarget.OpenSession(matchingOpen.id)
        }

        // Match live (non-finished) targets including nested `.hc` helpers.
        val matchingTarget = targets.firstOrNull { candidate ->
            if (candidate.isFinished) return@firstOrNull false
            if (item.serverId != null && candidate.serverId != item.serverId) return@firstOrNull false
            candidate.id == item.rowId || matchesAgentTarget(item, candidate.target, candidate.rawTitle)
        }
        if (matchingTarget != null) {
            val picked = SessionRouting.pick(matchingTarget.serverId, matchingTarget.target, openSessions)
            return when (picked) {
                is HomeRouteAction.FocusOpenSession -> RenameTarget.OpenSession(picked.sessionId)
                is HomeRouteAction.AttachTarget -> RenameTarget.DurableTarget(picked.serverId, picked.target)
                is HomeRouteAction.OpenServer, HomeRouteAction.None -> null
            }
        }

        // Direct durable target supplied on item (unless push-only with no match).
        if (!item.isPushOnly && item.target != null && item.serverId != null) {
            val picked = SessionRouting.pick(item.serverId, item.target, openSessions)
            return when (picked) {
                is HomeRouteAction.FocusOpenSession -> RenameTarget.OpenSession(picked.sessionId)
                is HomeRouteAction.AttachTarget -> RenameTarget.DurableTarget(picked.serverId, picked.target)
                is HomeRouteAction.OpenServer, HomeRouteAction.None -> null
            }
        }
        return null
    }

    /**
     * Exact port of iOS `AgentConversation.matchesTarget(multiplexer:name:title:)`.
     */
    fun matchesAgentTarget(item: HomeRenameItem, target: SessionTarget, title: String? = null): Boolean {
        val mux = item.mux ?: return false
        val name = target.name
        if (name.isEmpty() || target.provider.rawValue != mux) return false
        return when (mux) {
            "hc" -> {
                val candidate = item.windowName?.takeIf { it.isNotEmpty() } ?: item.sessionName
                name == candidate
            }
            "tmux" -> {
                val session = item.sessionName
                val window = item.windowName
                if (session == null || name == session) {
                    window.isNullOrEmpty() || title == window
                } else {
                    window != null && name == window
                }
            }
            "rex" -> !item.windowName.isNullOrEmpty() && name == item.windowName
            else -> item.sessionName == null || name == item.sessionName
        }
    }

    fun prefillTitle(
        resolved: RenameTarget,
        openSessions: List<OpenSessionRecord>,
        customTitles: Map<String, Map<String, String>> = emptyMap(),
        liveTargets: List<DiscoveredTarget> = emptyList(),
        fallbackTitle: String = "",
    ): String = when (resolved) {
        is RenameTarget.OpenSession -> {
            val session = openSessions.firstOrNull { it.id == resolved.sessionId } ?: return fallbackTitle
            if (session.hasCustomTitle) {
                session.title
            } else {
                val target = session.target
                val saved = target?.let {
                    SessionTitleSanitizer.customTitle(it, customTitles[session.serverId].orEmpty())
                }
                when {
                    saved != null -> saved
                    target?.provider == SessionProvider.TMUX -> {
                        SessionDisplayTitle.boundedName(target.name)
                            ?: session.title.takeIf { it.isNotBlank() && !SessionDisplayTitle.isShellNoise(it) }
                            ?: fallbackTitle
                    }
                    else -> {
                        val live = target?.let { t ->
                            liveTargets.firstOrNull {
                                !it.isFinished &&
                                    it.serverId == session.serverId &&
                                    SessionDisplayTitle.sameVerifiedHcBinding(t, it.target)
                            }
                        }
                        SessionDisplayTitle.resolve(
                            openTitle = session.title,
                            hasCustomTitle = session.hasCustomTitle,
                            customTitle = saved,
                            target = target,
                            liveTarget = live?.target,
                            liveHcNameKnown = live?.hcNameKnown ?: false,
                            agent = live?.agent,
                        ).primary.ifEmpty { fallbackTitle }
                    }
                }
            }
        }
        is RenameTarget.DurableTarget -> {
            val saved = SessionTitleSanitizer.customTitle(
                resolved.target,
                customTitles[resolved.serverId].orEmpty(),
            )
            when {
                saved != null -> saved
                resolved.target.provider == SessionProvider.TMUX -> resolved.target.name
                else -> {
                    val live = liveTargets.firstOrNull {
                        !it.isFinished &&
                            it.serverId == resolved.serverId &&
                            SessionDisplayTitle.sameVerifiedHcBinding(resolved.target, it.target)
                    }
                    SessionDisplayTitle.resolve(
                        customTitle = saved,
                        target = resolved.target,
                        liveTarget = live?.target,
                        liveHcNameKnown = live?.hcNameKnown ?: false,
                        agent = live?.agent,
                    ).primary.ifEmpty { fallbackTitle }
                }
            }
        }
    }
}
