package net.potafree.shinphony.core.routing

import net.potafree.shinphony.core.models.session.HomePinRecord
import net.potafree.shinphony.core.models.session.OpenSessionRecord
import net.potafree.shinphony.core.models.session.SessionProvider
import net.potafree.shinphony.core.models.session.SessionTarget
import net.potafree.shinphony.core.models.session.SessionTitleSanitizer

sealed interface HomeRouteAction {
    data class FocusOpenSession(val sessionId: String) : HomeRouteAction
    data class AttachTarget(val serverId: String, val target: SessionTarget) : HomeRouteAction
    data class OpenServer(val serverId: String) : HomeRouteAction
    data object None : HomeRouteAction
}

data class DiscoveredTarget(
    val id: String,
    val serverId: String,
    val target: SessionTarget,
    val isFinished: Boolean = false,
    val isHelper: Boolean = false,
    val parentId: String? = null,
    val mux: String = target.provider.rawValue,
    val sessionName: String? = null,
    val windowName: String? = null,
    val rawTitle: String? = null,
    val hcNameKnown: Boolean = false,
    val agent: String? = null,
)

sealed interface HomeSelection {
    data class OpenTab(val sessionId: String) : HomeSelection
    data class TargetRow(val selectionId: String, val serverId: String? = null) : HomeSelection
    data class PinRow(val pin: HomePinRecord) : HomeSelection
    data class HistoryRow(val serverId: String, val target: SessionTarget) : HomeSelection
    data class NewSession(val serverId: String) : HomeSelection
    data class ServerRow(val serverId: String) : HomeSelection
}

object SessionRouting {
    /**
     * Returns whether two targets represent the same remote pane.
     * Matches exact canonical identity, or for `.hc`/`.tmux` partial incarnation keys via [SessionTitleSanitizer].
     */
    fun samePane(a: SessionTarget?, b: SessionTarget): Boolean {
        if (a == null || a.provider != b.provider) return false
        val idA = a.canonicalIdentity
        val idB = b.canonicalIdentity
        if (idA == idB) return true
        return when (a.provider) {
            SessionProvider.HC, SessionProvider.TMUX ->
                SessionTitleSanitizer.matchesPartialKey(idA, b) ||
                    SessionTitleSanitizer.matchesPartialKey(idB, a)
            SessionProvider.REX, SessionProvider.SSH -> false
        }
    }

    fun findMatchingOpenSession(
        serverId: String,
        target: SessionTarget,
        openSessions: List<OpenSessionRecord>,
    ): OpenSessionRecord? = openSessions.firstOrNull { session ->
        session.serverId == serverId && samePane(session.target, target)
    }

    fun pick(
        serverId: String,
        target: SessionTarget,
        openSessions: List<OpenSessionRecord>,
    ): HomeRouteAction {
        val open = findMatchingOpenSession(serverId, target, openSessions)
        return if (open != null) {
            HomeRouteAction.FocusOpenSession(open.id)
        } else {
            HomeRouteAction.AttachTarget(serverId, target)
        }
    }
}

object HomeRouting {
    const val NEW_SESSION_PREFIX: String = "new-session:"
    const val OPEN_TAB_PREFIX: String = "tab:"
    const val SERVER_PREFIX: String = "server:"

    fun route(
        selection: HomeSelection,
        openSessions: List<OpenSessionRecord>,
        discoveredTargets: List<DiscoveredTarget>,
        knownServerIds: Set<String>? = null,
    ): HomeRouteAction {
        fun serverAllowed(serverId: String): Boolean =
            knownServerIds == null || serverId in knownServerIds

        return when (selection) {
            is HomeSelection.OpenTab -> {
                if (openSessions.any { it.id == selection.sessionId }) {
                    HomeRouteAction.FocusOpenSession(selection.sessionId)
                } else {
                    HomeRouteAction.None
                }
            }
            is HomeSelection.TargetRow -> {
                val match = discoveredTargets.firstOrNull { candidate ->
                    candidate.id == selection.selectionId &&
                        (selection.serverId == null || candidate.serverId == selection.serverId) &&
                        !candidate.isFinished
                } ?: return HomeRouteAction.None
                if (!serverAllowed(match.serverId)) return HomeRouteAction.None
                SessionRouting.pick(match.serverId, match.target, openSessions)
            }
            is HomeSelection.PinRow -> {
                val pin = selection.pin
                if (!serverAllowed(pin.serverId)) return HomeRouteAction.None
                val openMatch = openSessions.firstOrNull { session ->
                    session.serverId == pin.serverId &&
                        session.target?.let { target ->
                            target.canonicalIdentity == pin.targetIdentity ||
                                SessionTitleSanitizer.matchesPartialKey(pin.targetIdentity, target)
                        } == true
                }
                if (openMatch != null) return HomeRouteAction.FocusOpenSession(openMatch.id)

                val discovered = discoveredTargets.firstOrNull { candidate ->
                    candidate.serverId == pin.serverId &&
                        !candidate.isFinished &&
                        (candidate.target.canonicalIdentity == pin.targetIdentity ||
                            SessionTitleSanitizer.matchesPartialKey(pin.targetIdentity, candidate.target))
                } ?: return HomeRouteAction.None
                // Never override display title with hcTitle; keep target metadata untouched.
                HomeRouteAction.AttachTarget(discovered.serverId, discovered.target)
            }
            is HomeSelection.HistoryRow -> {
                if (!serverAllowed(selection.serverId)) return HomeRouteAction.None
                val openMatch = SessionRouting.findMatchingOpenSession(
                    selection.serverId,
                    selection.target,
                    openSessions,
                )
                if (openMatch != null) {
                    HomeRouteAction.FocusOpenSession(openMatch.id)
                } else {
                    HomeRouteAction.AttachTarget(selection.serverId, selection.target)
                }
            }
            is HomeSelection.NewSession -> {
                if (selection.serverId.isNotEmpty() && serverAllowed(selection.serverId)) {
                    HomeRouteAction.OpenServer(selection.serverId)
                } else {
                    HomeRouteAction.None
                }
            }
            is HomeSelection.ServerRow -> {
                if (selection.serverId.isNotEmpty() && serverAllowed(selection.serverId)) {
                    HomeRouteAction.OpenServer(selection.serverId)
                } else {
                    HomeRouteAction.None
                }
            }
        }
    }

    fun route(
        selection: String,
        serverId: String? = null,
        openSessions: List<OpenSessionRecord>,
        discoveredTargets: List<DiscoveredTarget>,
        knownServerIds: Set<String>? = null,
    ): HomeRouteAction {
        if (selection.startsWith(NEW_SESSION_PREFIX)) {
            val id = selection.removePrefix(NEW_SESSION_PREFIX)
            return route(HomeSelection.NewSession(id), openSessions, discoveredTargets, knownServerIds)
        }
        if (selection.startsWith(SERVER_PREFIX)) {
            val id = selection.removePrefix(SERVER_PREFIX)
            return route(HomeSelection.ServerRow(id), openSessions, discoveredTargets, knownServerIds)
        }
        val sessionId = selection.removePrefix(OPEN_TAB_PREFIX)
        if (openSessions.any { it.id == sessionId }) {
            return HomeRouteAction.FocusOpenSession(sessionId)
        }
        return route(HomeSelection.TargetRow(selection, serverId), openSessions, discoveredTargets, knownServerIds)
    }
}
