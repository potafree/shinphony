package net.potafree.shinphony.feature.home

import android.graphics.Bitmap
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import net.potafree.shinphony.core.inventory.HomeInventorySnapshot
import net.potafree.shinphony.core.inventory.HomeSessionCard
import net.potafree.shinphony.core.inventory.TreeConversation
import net.potafree.shinphony.core.models.session.OpenSessionRecord
import net.potafree.shinphony.core.models.session.SessionTarget
import net.potafree.shinphony.core.models.session.SessionTitleSanitizer
import net.potafree.shinphony.core.routing.DiscoveredTarget
import net.potafree.shinphony.core.routing.HomeRenameItem
import net.potafree.shinphony.core.routing.HomeRenameResolver
import net.potafree.shinphony.core.routing.HomeRouteAction
import net.potafree.shinphony.core.routing.HomeRouting
import net.potafree.shinphony.core.routing.OpenSessionRegistry
import net.potafree.shinphony.core.routing.OpenSessionRegistryState
import net.potafree.shinphony.core.routing.QuickSwitcherEvent
import net.potafree.shinphony.core.routing.QuickSwitcherModel
import net.potafree.shinphony.core.routing.QuickSwitcherPeer
import net.potafree.shinphony.core.routing.QuickSwitcherState
import net.potafree.shinphony.core.routing.RenameTarget
import net.potafree.shinphony.core.routing.SwitcherInteractionMode

data class HomeSnapshotThumbnail(
    val capturedAtMs: Long,
    val previewLines: List<String> = emptyList(),
    val bitmap: Bitmap? = null,
)

data class ActiveRenameSession(
    val item: HomeRenameItem,
    val target: RenameTarget,
    val draftTitle: String,
)

data class HomeUiState(
    val snapshot: HomeInventorySnapshot = HomeInventorySnapshot(),
    val openSessions: List<OpenSessionRecord> = emptyList(),
    val discoveredTargets: List<DiscoveredTarget> = emptyList(),
    val customTitles: Map<String, Map<String, String>> = emptyMap(),
    val selectedComputerId: String? = null,
    val quickSwitcher: QuickSwitcherState = QuickSwitcherState(),
    val activeRename: ActiveRenameSession? = null,
    val nowMs: Long = 0L,
    val thumbnails: Map<String, HomeSnapshotThumbnail> = emptyMap(),
)

/**
 * Pure state controller for `:feature:home` exposing a single [StateFlow] observed via
 * `collectAsStateWithLifecycle`. Zero timers, zero polling loops.
 */
class HomeController(
    initialState: HomeUiState = HomeUiState(),
    private val onRenameCommitted: (RenameTarget, String) -> Unit = { _, _ -> },
    private val onPinToggled: (HomeSessionCard, Boolean) -> Unit = { _, _ -> },
    private val onCloseTab: (String) -> Unit = {},
    private val onRoute: (HomeRouteAction) -> Unit = {},
    private val onAddComputer: () -> Unit = {},
    private val onConnectSshManually: () -> Unit = {},
    private val onEditComputer: (String) -> Unit = {},
    private val onRefreshComputer: (String) -> Unit = {},
    private val onNewShell: (String) -> Unit = {},
) {
    private val _state = MutableStateFlow(initialState)
    val state: StateFlow<HomeUiState> = _state.asStateFlow()

    fun updateInventory(
        snapshot: HomeInventorySnapshot,
        openSessions: List<OpenSessionRecord>,
        discoveredTargets: List<DiscoveredTarget>,
        customTitles: Map<String, Map<String, String>>,
        peers: List<QuickSwitcherPeer>,
        activePeerId: String?,
        nowMs: Long,
        thumbnails: Map<String, HomeSnapshotThumbnail>? = null,
    ) {
        _state.update { current ->
            current.copy(
                snapshot = snapshot,
                openSessions = openSessions,
                discoveredTargets = discoveredTargets,
                customTitles = customTitles,
                nowMs = nowMs,
                thumbnails = thumbnails ?: current.thumbnails,
                quickSwitcher = current.quickSwitcher.copy(
                    peers = peers,
                    activePeerId = activePeerId,
                ),
            )
        }
    }

    fun putThumbnail(key: String, thumbnail: HomeSnapshotThumbnail) {
        _state.update { current ->
            val updated = LinkedHashMap(current.thumbnails)
            updated[key] = thumbnail
            current.copy(thumbnails = updated)
        }
    }

    fun beginRenameOpenSession(
        sessionId: String,
        serverId: String,
        target: SessionTarget?,
        fallbackTitle: String,
    ): Boolean {
        val current = _state.value
        val item = HomeRenameItem(
            rowId = "${HomeRouting.OPEN_TAB_PREFIX}$sessionId",
            serverId = serverId,
            target = target,
            fallbackTitle = fallbackTitle,
        )
        val resolved = RenameTarget.OpenSession(sessionId)
        val prefill = HomeRenameResolver.prefillTitle(
            resolved = resolved,
            openSessions = current.openSessions,
            customTitles = current.customTitles,
            liveTargets = current.discoveredTargets,
            fallbackTitle = fallbackTitle,
        )
        _state.update {
            it.copy(
                activeRename = ActiveRenameSession(
                    item = item,
                    target = resolved,
                    draftTitle = prefill,
                ),
            )
        }
        return true
    }

    fun canRename(card: HomeSessionCard): Boolean {
        val current = _state.value
        return HomeRenameResolver.canRename(
            item = card.toRenameItem(),
            openSessions = current.openSessions,
            targets = current.discoveredTargets,
        )
    }

    fun beginRename(card: HomeSessionCard): Boolean {
        val current = _state.value
        val item = card.toRenameItem()
        val resolved = HomeRenameResolver.resolve(
            item = item,
            openSessions = current.openSessions,
            targets = current.discoveredTargets,
        ) ?: return false
        val prefill = HomeRenameResolver.prefillTitle(
            resolved = resolved,
            openSessions = current.openSessions,
            customTitles = current.customTitles,
            liveTargets = current.discoveredTargets,
            fallbackTitle = card.title,
        )
        _state.update {
            it.copy(
                activeRename = ActiveRenameSession(
                    item = item,
                    target = resolved,
                    draftTitle = prefill,
                ),
            )
        }
        return true
    }

    fun updateRenameDraft(title: String) {
        _state.update { current ->
            val active = current.activeRename ?: return@update current
            current.copy(activeRename = active.copy(draftTitle = title))
        }
    }

    fun commitRename(): Boolean {
        val current = _state.value
        val active = current.activeRename ?: return false
        val sanitized = SessionTitleSanitizer.sanitize(active.draftTitle) ?: return false

        val nextState = when (val target = active.target) {
            is RenameTarget.OpenSession -> {
                val updatedRegistry = OpenSessionRegistry.rename(
                    state = OpenSessionRegistryState(sessions = current.openSessions),
                    sessionId = target.sessionId,
                    newTitle = sanitized,
                )
                current.copy(
                    openSessions = updatedRegistry.sessions,
                    activeRename = null,
                )
            }
            is RenameTarget.DurableTarget -> {
                val updatedMap = current.customTitles.toMutableMap()
                val serverTitles = updatedMap[target.serverId]?.toMutableMap() ?: LinkedHashMap()
                serverTitles[SessionTitleSanitizer.targetKey(target.target)] = sanitized
                updatedMap[target.serverId] = serverTitles
                val updatedRegistry = OpenSessionRegistry.applyCustomTitle(
                    state = OpenSessionRegistryState(sessions = current.openSessions),
                    serverId = target.serverId,
                    target = target.target,
                    customTitle = sanitized,
                )
                current.copy(
                    openSessions = updatedRegistry.sessions,
                    customTitles = updatedMap,
                    activeRename = null,
                )
            }
        }
        _state.value = nextState
        onRenameCommitted(active.target, sanitized)
        return true
    }

    fun cancelRename() {
        _state.update { it.copy(activeRename = null) }
    }

    fun togglePin(card: HomeSessionCard) {
        onPinToggled(card, !card.isPinned)
    }

    fun closeTab(card: HomeSessionCard) {
        val sessionId = card.openSessionId ?: return
        closeOpenSessionById(sessionId)
    }

    fun closeOpenSessionById(sessionId: String) {
        _state.update { current ->
            val updated = OpenSessionRegistry.close(
                state = OpenSessionRegistryState(sessions = current.openSessions),
                sessionId = sessionId,
            )
            current.copy(
                openSessions = updated.sessions,
                quickSwitcher = current.quickSwitcher.copy(
                    peers = current.quickSwitcher.peers.filterNot { it.id == sessionId },
                ),
            )
        }
        onCloseTab(sessionId)
    }

    fun beginRenamePeer(peer: QuickSwitcherPeer): Boolean {
        val current = _state.value
        val matchingCard = (current.snapshot.needsYou +
            current.snapshot.continueWorking +
            current.snapshot.pinned +
            current.snapshot.working)
            .firstOrNull { it.openSessionId == peer.id || it.id == peer.id }
        if (matchingCard != null && beginRename(matchingCard)) {
            closeQuickSwitcher()
            return true
        }
        val openSession = current.openSessions.firstOrNull { it.id == peer.id }
        if (openSession != null) {
            closeQuickSwitcher()
            return beginRenameOpenSession(
                sessionId = openSession.id,
                serverId = openSession.serverId,
                target = openSession.target,
                fallbackTitle = openSession.title.ifBlank { peer.title },
            )
        }
        return false
    }

    fun closePeer(peer: QuickSwitcherPeer) {
        val current = _state.value
        val matchingCard = (current.snapshot.needsYou +
            current.snapshot.continueWorking +
            current.snapshot.pinned +
            current.snapshot.working)
            .firstOrNull { it.openSessionId == peer.id || it.id == peer.id }
        val openId = matchingCard?.openSessionId
            ?: current.openSessions.firstOrNull { it.id == peer.id }?.id
            ?: peer.id
        closeOpenSessionById(openId)
    }

    fun selectCard(card: HomeSessionCard): HomeRouteAction {
        val current = _state.value
        val selectionId = card.openSessionId?.let { "${HomeRouting.OPEN_TAB_PREFIX}$it" } ?: card.id
        val action = HomeRouting.route(
            selection = selectionId,
            serverId = card.serverId,
            openSessions = current.openSessions,
            discoveredTargets = current.discoveredTargets,
        )
        onRoute(action)
        return action
    }

    fun selectComputer(serverId: String?) {
        _state.update { current ->
            current.copy(selectedComputerId = if (current.selectedComputerId == serverId) null else serverId)
        }
    }

    fun requestAddComputer() {
        onAddComputer()
    }

    fun requestConnectSshManually() {
        onConnectSshManually()
    }

    fun requestEditComputer(serverId: String) {
        onEditComputer(serverId)
    }

    fun requestRefreshComputer(serverId: String) {
        onRefreshComputer(serverId)
    }

    fun requestNewShell(serverId: String) {
        onNewShell(serverId)
    }

    fun selectConversation(conv: TreeConversation): HomeRouteAction {
        val current = _state.value
        val selectionId = conv.openSessionId?.let { "${HomeRouting.OPEN_TAB_PREFIX}$it" } ?: conv.id
        val action = HomeRouting.route(
            selection = selectionId,
            serverId = conv.serverId,
            openSessions = current.openSessions,
            discoveredTargets = current.discoveredTargets,
        )
        val effective = if (action is HomeRouteAction.None && conv.target != null && !conv.isFinished) {
            HomeRouteAction.AttachTarget(conv.serverId, conv.target!!)
        } else {
            action
        }
        if (effective !is HomeRouteAction.None) {
            onRoute(effective)
        }
        return effective
    }

    fun openQuickSwitcher() {
        _state.update { current ->
            current.copy(quickSwitcher = current.quickSwitcher.copy(isSheetOpen = true))
        }
    }

    fun closeQuickSwitcher() {
        _state.update { current ->
            current.copy(
                quickSwitcher = current.quickSwitcher.copy(
                    isSheetOpen = false,
                    mode = SwitcherInteractionMode.IDLE,
                    pointerDownAtMs = null,
                    highlightedPeerId = null,
                ),
            )
        }
    }

    fun onSwitcherPointerDown(nowMs: Long, initialPeerId: String? = null): QuickSwitcherEvent {
        val step = QuickSwitcherModel.onPointerDown(_state.value.quickSwitcher, nowMs, initialPeerId)
        _state.update { it.copy(quickSwitcher = step.state, nowMs = nowMs) }
        return step.event
    }

    fun onSwitcherEvaluateHold(nowMs: Long): QuickSwitcherEvent {
        val step = QuickSwitcherModel.evaluateHold(_state.value.quickSwitcher, nowMs)
        _state.update { it.copy(quickSwitcher = step.state, nowMs = nowMs) }
        return step.event
    }

    fun onSwitcherPointerMove(nowMs: Long, peerIdUnderPointer: String?): QuickSwitcherEvent {
        val step = QuickSwitcherModel.onPointerMove(_state.value.quickSwitcher, nowMs, peerIdUnderPointer)
        _state.update { it.copy(quickSwitcher = step.state, nowMs = nowMs) }
        return step.event
    }

    fun onSwitcherPointerUp(nowMs: Long, peerIdUnderPointer: String? = null): QuickSwitcherEvent {
        val current = _state.value.quickSwitcher
        val step = QuickSwitcherModel.onPointerUp(
            state = current,
            nowMs = nowMs,
            peerIdUnderPointer = peerIdUnderPointer ?: current.highlightedPeerId,
        )
        _state.update { it.copy(quickSwitcher = step.state, nowMs = nowMs) }
        when (val evt = step.event) {
            is QuickSwitcherEvent.CommitPeer -> routePeerId(evt.peerId)
            is QuickSwitcherEvent.CycleMru -> routePeerId(evt.targetPeerId)
            else -> Unit
        }
        return step.event
    }

    fun onSwitcherPointerCancel(): QuickSwitcherEvent {
        val step = QuickSwitcherModel.onPointerCancel(_state.value.quickSwitcher)
        _state.update { it.copy(quickSwitcher = step.state) }
        return step.event
    }

    fun selectSwitcherPeer(peerId: String, nowMs: Long): QuickSwitcherEvent {
        val current = _state.value.quickSwitcher
        val down = QuickSwitcherModel.onPointerDown(current, nowMs, initialPeerId = peerId).state
        val scrubbing = down.copy(mode = SwitcherInteractionMode.SCRUBBING, highlightedPeerId = peerId)
        val step = QuickSwitcherModel.onPointerUp(scrubbing, nowMs, peerIdUnderPointer = peerId)
        _state.update { it.copy(quickSwitcher = step.state, nowMs = nowMs) }
        if (step.event is QuickSwitcherEvent.CommitPeer) {
            routePeerId(peerId)
        }
        return step.event
    }

    fun advanceClock(nowMs: Long) {
        _state.update { current ->
            current.copy(
                nowMs = nowMs,
                quickSwitcher = QuickSwitcherModel.advanceCrossFade(current.quickSwitcher, nowMs),
            )
        }
    }

    private fun routePeerId(peerId: String) {
        val current = _state.value
        val action = HomeRouting.route(
            selection = peerId,
            openSessions = current.openSessions,
            discoveredTargets = current.discoveredTargets,
        )
        if (action !is HomeRouteAction.None) {
            onRoute(action)
        }
    }
}

internal fun HomeSessionCard.toRenameItem(): HomeRenameItem {
    val rowId = when {
        isFinished || id.startsWith(HomeRenameResolver.HISTORY_PREFIX) -> id
        isPushOnly || id.startsWith(HomeRenameResolver.PUSH_GROUP_PREFIX) -> id
        openSessionId != null -> "${HomeRouting.OPEN_TAB_PREFIX}$openSessionId"
        else -> id
    }
    return HomeRenameItem(
        rowId = rowId,
        serverId = serverId,
        isFinishedHistory = isFinished,
        isPushOnly = isPushOnly,
        mux = mux,
        sessionName = sessionName,
        windowName = windowName,
        rawTitle = rawTitle,
        target = target,
        fallbackTitle = title,
    )
}

internal fun formatRelativeDuration(elapsedMs: Long): String {
    val clamped = elapsedMs.coerceAtLeast(0L)
    val seconds = clamped / 1_000L
    return when {
        seconds < 60L -> "${seconds.coerceAtLeast(1L)}s"
        seconds < 3_600L -> "${seconds / 60L}m"
        seconds < 86_400L -> "${seconds / 3_600L}h"
        else -> "${seconds / 86_400L}d"
    }
}
