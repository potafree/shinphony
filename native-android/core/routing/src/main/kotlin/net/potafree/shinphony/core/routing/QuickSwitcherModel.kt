package net.potafree.shinphony.core.routing

data class QuickSwitcherPeer(
    val id: String,
    val title: String,
    val hostName: String,
    val isCurrent: Boolean = false,
    val isConnected: Boolean = true,
    val needsYou: Boolean = false,
    val harness: String? = null,
    val address: String? = null,
    val disambiguator: String? = null,
    val lastFocusedMs: Long = 0L,
)

enum class SwitcherInteractionMode {
    IDLE,
    PENDING,
    SCRUBBING,
}

enum class SwitcherTapAction {
    TOGGLE_SHEET,
    CYCLE_MRU,
}

/**
 * `#1041` 200 ms peer cross-fade snapshot transition state.
 * Pure virtual-clock model: returns `null` once complete so the UI runs 0 idle animation frames.
 */
data class CrossFadeTransitionState(
    val outgoingSnapshotId: String,
    val incomingSnapshotId: String,
    val startedAtMs: Long,
    val durationMs: Long = QuickSwitcherModel.CROSS_FADE_DURATION_MS,
) {
    fun progress(nowMs: Long): Float? {
        if (durationMs <= 0L) return null
        val elapsed = nowMs - startedAtMs
        if (elapsed < 0L) return 0f
        if (elapsed >= durationMs) return null
        return elapsed.toFloat() / durationMs.toFloat()
    }

    fun isComplete(nowMs: Long): Boolean = progress(nowMs) == null
}

sealed interface QuickSwitcherEvent {
    data object None : QuickSwitcherEvent
    data object ToggleSheet : QuickSwitcherEvent
    data class CycleMru(val targetPeerId: String) : QuickSwitcherEvent
    data class ScrubBegan(val highlightedPeerId: String?) : QuickSwitcherEvent
    data class ScrubMoved(val highlightedPeerId: String?) : QuickSwitcherEvent
    data class CommitPeer(
        val peerId: String,
        val crossFade: CrossFadeTransitionState,
    ) : QuickSwitcherEvent
    data object ScrubCancelled : QuickSwitcherEvent
}

data class QuickSwitcherState(
    val mode: SwitcherInteractionMode = SwitcherInteractionMode.IDLE,
    val pointerDownAtMs: Long? = null,
    val highlightedPeerId: String? = null,
    val activePeerId: String? = null,
    val isSheetOpen: Boolean = false,
    val crossFade: CrossFadeTransitionState? = null,
    val peers: List<QuickSwitcherPeer> = emptyList(),
    val tapAction: SwitcherTapAction = SwitcherTapAction.TOGGLE_SHEET,
)

data class QuickSwitcherStep(
    val state: QuickSwitcherState,
    val event: QuickSwitcherEvent = QuickSwitcherEvent.None,
)

/**
 * Virtual-clock 180 ms hold-and-scrub Quick Switcher state machine + `#1041` 200 ms cross-fade.
 * Uses explicit `nowMs: Long` parameters (zero timers, zero polling loops).
 */
object QuickSwitcherModel {
    const val HOLD_THRESHOLD_MS: Long = 180L
    const val CROSS_FADE_DURATION_MS: Long = 200L

    fun onPointerDown(
        state: QuickSwitcherState,
        nowMs: Long,
        initialPeerId: String? = null,
    ): QuickSwitcherStep = QuickSwitcherStep(
        state = state.copy(
            mode = SwitcherInteractionMode.PENDING,
            pointerDownAtMs = nowMs,
            highlightedPeerId = initialPeerId,
        ),
        event = QuickSwitcherEvent.None,
    )

    fun evaluateHold(
        state: QuickSwitcherState,
        nowMs: Long,
    ): QuickSwitcherStep {
        val downAt = state.pointerDownAtMs ?: return QuickSwitcherStep(state)
        if (state.mode != SwitcherInteractionMode.PENDING) return QuickSwitcherStep(state)
        if (nowMs - downAt < HOLD_THRESHOLD_MS) return QuickSwitcherStep(state)
        val initialHighlight = state.highlightedPeerId ?: topMruPeerId(state)
        return QuickSwitcherStep(
            state = state.copy(
                mode = SwitcherInteractionMode.SCRUBBING,
                highlightedPeerId = initialHighlight,
            ),
            event = QuickSwitcherEvent.ScrubBegan(initialHighlight),
        )
    }

    fun onTick(
        state: QuickSwitcherState,
        nowMs: Long,
    ): QuickSwitcherStep = evaluateHold(state, nowMs)

    fun onPointerMove(
        state: QuickSwitcherState,
        nowMs: Long,
        peerIdUnderPointer: String?,
    ): QuickSwitcherStep {
        val promoted = if (state.mode == SwitcherInteractionMode.PENDING) {
            evaluateHold(state, nowMs)
        } else {
            QuickSwitcherStep(state)
        }
        val current = promoted.state
        if (current.mode != SwitcherInteractionMode.SCRUBBING) return promoted
        if (peerIdUnderPointer == current.highlightedPeerId && promoted.event !is QuickSwitcherEvent.ScrubBegan) {
            return promoted
        }
        val next = current.copy(highlightedPeerId = peerIdUnderPointer)
        return QuickSwitcherStep(
            state = next,
            event = if (promoted.event is QuickSwitcherEvent.ScrubBegan && peerIdUnderPointer == null) {
                promoted.event
            } else {
                QuickSwitcherEvent.ScrubMoved(peerIdUnderPointer)
            },
        )
    }

    fun onPointerUp(
        state: QuickSwitcherState,
        nowMs: Long,
        peerIdUnderPointer: String? = state.highlightedPeerId,
    ): QuickSwitcherStep {
        if (state.mode == SwitcherInteractionMode.IDLE) {
            return QuickSwitcherStep(state)
        }
        val promoted = if (state.mode == SwitcherInteractionMode.PENDING) {
            evaluateHold(state, nowMs).state
        } else {
            state
        }

        // Short tap (< 180 ms).
        if (promoted.mode == SwitcherInteractionMode.PENDING) {
            val reset = promoted.copy(
                mode = SwitcherInteractionMode.IDLE,
                pointerDownAtMs = null,
                highlightedPeerId = null,
            )
            return when (promoted.tapAction) {
                SwitcherTapAction.TOGGLE_SHEET -> QuickSwitcherStep(
                    state = reset.copy(isSheetOpen = !reset.isSheetOpen),
                    event = QuickSwitcherEvent.ToggleSheet,
                )
                SwitcherTapAction.CYCLE_MRU -> {
                    val nextPeerId = topMruPeerId(reset)
                        ?: return QuickSwitcherStep(state = reset, event = QuickSwitcherEvent.None)
                    val fade = createCrossFade(reset.activePeerId, nextPeerId, nowMs)
                    QuickSwitcherStep(
                        state = reset.copy(
                            activePeerId = nextPeerId,
                            crossFade = fade,
                        ),
                        event = QuickSwitcherEvent.CycleMru(nextPeerId),
                    )
                }
            }
        }

        // Release from scrub mode: commit highlighted peer (or peer under pointer).
        val chosen = peerIdUnderPointer ?: promoted.highlightedPeerId
        val reset = promoted.copy(
            mode = SwitcherInteractionMode.IDLE,
            pointerDownAtMs = null,
            highlightedPeerId = null,
        )
        if (chosen == null) {
            return QuickSwitcherStep(state = reset, event = QuickSwitcherEvent.ScrubCancelled)
        }
        val fade = createCrossFade(promoted.activePeerId ?: chosen, chosen, nowMs)
        return QuickSwitcherStep(
            state = reset.copy(
                activePeerId = chosen,
                crossFade = fade,
                isSheetOpen = false,
            ),
            event = QuickSwitcherEvent.CommitPeer(peerId = chosen, crossFade = fade),
        )
    }

    fun onPointerCancel(
        state: QuickSwitcherState,
    ): QuickSwitcherStep {
        val wasScrubbing = state.mode == SwitcherInteractionMode.SCRUBBING
        val reset = state.copy(
            mode = SwitcherInteractionMode.IDLE,
            pointerDownAtMs = null,
            highlightedPeerId = null,
        )
        return QuickSwitcherStep(
            state = reset,
            event = if (wasScrubbing) QuickSwitcherEvent.ScrubCancelled else QuickSwitcherEvent.None,
        )
    }

    fun advanceCrossFade(
        state: QuickSwitcherState,
        nowMs: Long,
    ): QuickSwitcherState {
        val fade = state.crossFade ?: return state
        return if (fade.isComplete(nowMs)) state.copy(crossFade = null) else state
    }

    private fun topMruPeerId(state: QuickSwitcherState): String? {
        val currentId = state.activePeerId
        return state.peers
            .filter { !it.isCurrent && it.id != currentId }
            .sortedWith(
                compareBy<QuickSwitcherPeer> {
                    when {
                        it.needsYou -> 0
                        it.isConnected -> 1
                        else -> 2
                    }
                }.thenByDescending { it.lastFocusedMs },
            )
            .firstOrNull()
            ?.id
    }

    private fun createCrossFade(
        outgoingId: String?,
        incomingId: String,
        startedAtMs: Long,
    ): CrossFadeTransitionState = CrossFadeTransitionState(
        outgoingSnapshotId = outgoingId ?: incomingId,
        incomingSnapshotId = incomingId,
        startedAtMs = startedAtMs,
        durationMs = CROSS_FADE_DURATION_MS,
    )
}
