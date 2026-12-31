package net.potafree.shinphony.feature.terminal.ui

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.update
import net.potafree.shinphony.core.hcformat.HcDocumentSegment
import net.potafree.shinphony.core.hcformat.HcMessageFormatter
import net.potafree.shinphony.core.models.terminal.CopyMode
import net.potafree.shinphony.core.models.terminal.KeyBarConfig
import net.potafree.shinphony.core.models.terminal.KeyBarItem
import net.potafree.shinphony.core.models.terminal.LockableModifier
import net.potafree.shinphony.core.models.terminal.ModifierHold
import net.potafree.shinphony.core.models.terminal.ModifierLock
import net.potafree.shinphony.core.models.terminal.PasteDecision
import net.potafree.shinphony.core.models.terminal.PasteSafety
import net.potafree.shinphony.core.models.terminal.TerminalAccessoryAction
import net.potafree.shinphony.core.models.terminal.TerminalAppearance
import net.potafree.shinphony.core.models.terminal.TerminalCustomAction
import net.potafree.shinphony.core.models.terminal.TerminalKeyEncoder
import net.potafree.shinphony.core.models.terminal.TerminalSelectionRange
import net.potafree.shinphony.feature.terminal.bridge.TerminalHostBridge
import net.potafree.shinphony.feature.terminal.input.CursorSteps
import net.potafree.shinphony.feature.terminal.input.CursorTrackpadTracker
import net.potafree.shinphony.feature.terminal.input.InputMode
import net.potafree.shinphony.feature.terminal.input.PendingPasteConfirmation
import net.potafree.shinphony.feature.terminal.links.TerminalLink
import net.potafree.shinphony.feature.terminal.selection.CopyTextCleanup

enum class TerminalOverlaySheet {
    NONE,
    APPEARANCE,
    READ_MESSAGE,
    KEYBAR_REORDER,
    TOOLS,
    MORE_MENU,
    CLEAN_UP_COPY,
}

data class TerminalUiState(
    val sessionTitle: String = "",
    val sessionSubtitle: String = "",
    val inputMode: InputMode = InputMode.COMPOSING,
    val keyBarConfig: KeyBarConfig = TerminalWorkspaceController.defaultKeyBarConfig(),
    val modifierHolds: Map<LockableModifier, ModifierHold> = emptyMap(),
    val appearance: TerminalAppearance = TerminalAppearance.DEFAULT,
    val selectionRange: TerminalSelectionRange? = null,
    val selectedText: String = "",
    val pendingPaste: PendingPasteConfirmation? = null,
    val activeLink: TerminalLink? = null,
    val needsYouAlert: NeedsYouAlert? = null,
    val isTrackpadActive: Boolean = false,
    val activeSheet: TerminalOverlaySheet = TerminalOverlaySheet.NONE,
    val readMessageSource: String = "",
    val readMessageSegments: List<HcDocumentSegment> = emptyList(),
    val composingText: String = "",
    val isDarkChrome: Boolean = false,
)

class TerminalWorkspaceController(
    private val bridge: TerminalHostBridge,
    initialTitle: String = "",
    initialDarkChrome: Boolean = false,
    initialKeyBarConfig: KeyBarConfig = defaultKeyBarConfig(),
    initialAppearance: TerminalAppearance = TerminalAppearance.DEFAULT,
    private val onCopyToClipboard: (String) -> Unit = {},
    private val onAppearanceChanged: (TerminalAppearance) -> Unit = {},
    private val onKeyBarConfigChanged: (KeyBarConfig) -> Unit = {},
) {
    val modifierLock: ModifierLock = ModifierLock()

    private val _state = MutableStateFlow(
        TerminalUiState(
            sessionTitle = initialTitle,
            keyBarConfig = initialKeyBarConfig.withNormalized(),
            appearance = initialAppearance,
            isDarkChrome = initialDarkChrome,
        ),
    )
    val state: StateFlow<TerminalUiState> = _state

    fun tapModifier(modifier: LockableModifier, atMs: Long) {
        modifierLock.tap(modifier, atMs)
        syncModifierHolds()
    }

    fun lockModifier(modifier: LockableModifier) {
        modifierLock.lock(modifier)
        syncModifierHolds()
    }

    fun triggerKeyBarItem(
        item: KeyBarItem,
        clipboardText: String? = null,
        atMs: Long = System.currentTimeMillis(),
        onAttach: () -> Unit = {},
    ) {
        when (item) {
            is KeyBarItem.Modifier -> tapModifier(item.modifier, atMs)
            is KeyBarItem.Action -> when (item.action) {
                TerminalAccessoryAction.PASTE -> clipboardText?.let(::requestPaste)
                TerminalAccessoryAction.ATTACH -> onAttach()
                else -> sendAccessoryAction(item.action)
            }
            is KeyBarItem.Custom -> {
                val custom = _state.value.keyBarConfig.customActions.firstOrNull { it.id == item.id }
                if (custom != null && custom.inputText.isNotEmpty()) {
                    bridge.sendInput(custom.inputText.toByteArray(Charsets.UTF_8))
                }
            }
        }
    }

    fun triggerPinnedAction(
        action: TerminalAccessoryAction,
        onSwitcher: () -> Unit = {},
        onVoice: () -> Unit = {},
    ) {
        when (action) {
            TerminalAccessoryAction.SWITCHER -> onSwitcher()
            TerminalAccessoryAction.VOICE -> onVoice()
            else -> sendAccessoryAction(action)
        }
    }

    fun reorderKeyBarAction(fromIndex: Int, toIndex: Int) {
        val updated = _state.value.keyBarConfig.reorderAction(fromIndex, toIndex)
        _state.update { current ->
            current.copy(keyBarConfig = updated)
        }
        onKeyBarConfigChanged(updated)
    }

    fun resetKeyBarConfig() {
        val updated = defaultKeyBarConfig().withNormalized()
        _state.update { current ->
            current.copy(keyBarConfig = updated)
        }
        onKeyBarConfigChanged(updated)
    }

    fun saveCustomAction(action: TerminalCustomAction) {
        val normalized = action.normalized()
        val current = _state.value.keyBarConfig
        val existingIdx = current.customActions.indexOfFirst { it.id == normalized.id }
        val nextCustom = if (existingIdx >= 0) {
            current.customActions.toMutableList().apply { set(existingIdx, normalized) }
        } else {
            current.customActions + normalized
        }
        val updated = current.copy(customActions = nextCustom).withNormalized()
        _state.update { it.copy(keyBarConfig = updated) }
        onKeyBarConfigChanged(updated)
    }

    fun deleteCustomAction(id: String) {
        val current = _state.value.keyBarConfig
        val updated = current.copy(
            customActions = current.customActions.filterNot { it.id == id },
        ).withNormalized()
        _state.update { it.copy(keyBarConfig = updated) }
        onKeyBarConfigChanged(updated)
    }

    fun requestPaste(text: String) {
        val bracketed = bridge.currentModes().bracketedPaste
        when (PasteSafety.decide(text, bracketed)) {
            PasteDecision.EMPTY -> return
            PasteDecision.SEND -> {
                val encoded = PasteSafety.encodeBytes(text, bracketed)
                if (encoded.isNotEmpty()) {
                    bridge.sendInput(encoded)
                }
            }
            PasteDecision.NEEDS_CONFIRMATION -> {
                _state.update { it.copy(pendingPaste = PendingPasteConfirmation.from(text)) }
            }
        }
    }

    fun confirmPendingPaste() {
        val pending = _state.value.pendingPaste ?: return
        _state.update { it.copy(pendingPaste = null) }
        val encoded = PasteSafety.encodeBytes(pending.text, bridge.currentModes().bracketedPaste)
        if (encoded.isNotEmpty()) {
            bridge.sendInput(encoded)
        }
    }

    fun dismissPendingPaste() {
        _state.update { it.copy(pendingPaste = null) }
    }

    fun showLinkActions(link: TerminalLink) {
        _state.update { it.copy(activeLink = link) }
    }

    fun dismissLinkActions() {
        _state.update { it.copy(activeLink = null) }
    }

    fun copyActiveLink(): String? {
        val link = _state.value.activeLink ?: return null
        val copied = link.copyText
        onCopyToClipboard(copied)
        _state.update { it.copy(activeLink = null) }
        return copied
    }

    fun showNeedsYouAlert(alert: NeedsYouAlert?) {
        _state.update { it.copy(needsYouAlert = alert) }
    }

    fun dismissNeedsYouAlert() {
        _state.update { it.copy(needsYouAlert = null) }
    }

    fun jumpToNeedsYouAlert(onJumpToSession: (String) -> Unit): String? {
        val alert = _state.value.needsYouAlert ?: return null
        _state.update { it.copy(needsYouAlert = null) }
        onJumpToSession(alert.sessionId)
        return alert.sessionId
    }

    fun dispatchTrackpadSteps(steps: CursorSteps) {
        val sequence = CursorTrackpadTracker.encodeSteps(
            steps = steps,
            applicationCursor = bridge.currentModes().applicationCursor,
        )
        if (sequence.isNotEmpty()) {
            bridge.sendInput(sequence.toByteArray(Charsets.UTF_8))
        }
    }

    fun setTrackpadActive(active: Boolean) {
        if (_state.value.isTrackpadActive == active) return
        _state.update { it.copy(isTrackpadActive = active) }
    }

    fun isPrimaryScreen(): Boolean =
        bridge.currentModes().screen == net.potafree.shinphony.core.models.terminal.ScreenBuffer.PRIMARY

    fun cursorCellMetrics() = bridge.cursorMetrics()

    fun updateSelection(range: TerminalSelectionRange?) {
        val normalized = range?.normalized()
        bridge.setSelection(normalized)
        val extracted = if (normalized != null) bridge.extractSelectedText(normalized) else ""
        _state.update { current ->
            current.copy(
                selectionRange = normalized,
                selectedText = extracted,
            )
        }
    }

    fun performCopy(mode: CopyMode): String {
        val raw = _state.value.selectedText
        val formatted = CopyTextCleanup.format(raw, mode, bridge.currentModes().cols)
        onCopyToClipboard(formatted)
        return formatted
    }

    fun openReadMessage(sourceOverride: String? = null) {
        val source = sourceOverride ?: _state.value.selectedText
        val segments = if (source.isBlank()) {
            emptyList()
        } else {
            HcMessageFormatter.parseDocument(source)
        }
        _state.update { current ->
            current.copy(
                readMessageSource = source,
                readMessageSegments = segments,
                activeSheet = TerminalOverlaySheet.READ_MESSAGE,
            )
        }
    }

    fun copyReadMessage(): String {
        val segments = _state.value.readMessageSegments
        val text = if (segments.isEmpty()) {
            _state.value.readMessageSource
        } else {
            segments.joinToString("\n\n") { segment ->
                when (segment) {
                    is HcDocumentSegment.HcMessage -> segment.message.body
                    is HcDocumentSegment.Plain -> segment.text
                }
            }.trim()
        }
        onCopyToClipboard(text)
        return text
    }

    fun openAppearanceSheet() {
        _state.update { it.copy(activeSheet = TerminalOverlaySheet.APPEARANCE) }
    }

    fun openKeyBarReorderSheet() {
        _state.update { it.copy(activeSheet = TerminalOverlaySheet.KEYBAR_REORDER) }
    }

    fun openToolsSheet() {
        _state.update { it.copy(activeSheet = TerminalOverlaySheet.TOOLS) }
    }

    fun openMoreMenuSheet() {
        _state.update { it.copy(activeSheet = TerminalOverlaySheet.MORE_MENU) }
    }

    fun openCleanUpCopySheet() {
        _state.update { it.copy(activeSheet = TerminalOverlaySheet.CLEAN_UP_COPY) }
    }

    fun dismissSheet() {
        _state.update { it.copy(activeSheet = TerminalOverlaySheet.NONE) }
    }

    fun updateAppearance(transform: (TerminalAppearance) -> TerminalAppearance) {
        val updated = transform(_state.value.appearance)
        val isDark = _state.value.isDarkChrome
        _state.update { it.copy(appearance = updated) }
        bridge.applyAppearance(updated, isDark)
        onAppearanceChanged(updated)
    }

    fun setSessionTitle(title: String) {
        _state.update { it.copy(sessionTitle = title) }
    }

    fun setSessionSubtitle(subtitle: String) {
        _state.update { it.copy(sessionSubtitle = subtitle) }
    }

    fun setDarkChrome(isDarkChrome: Boolean) {
        val current = _state.value
        if (current.isDarkChrome == isDarkChrome) return
        _state.update { it.copy(isDarkChrome = isDarkChrome) }
        bridge.applyAppearance(current.appearance, isDarkChrome)
    }

    fun loadPersistedConfig(
        appearance: TerminalAppearance,
        keyBarConfig: KeyBarConfig,
    ) {
        val normalizedKeyBar = keyBarConfig.withNormalized()
        val isDark = _state.value.isDarkChrome
        _state.update {
            it.copy(
                appearance = appearance,
                keyBarConfig = normalizedKeyBar,
            )
        }
        bridge.applyAppearance(appearance, isDark)
    }

    fun setInputMode(mode: InputMode) {
        _state.update { it.copy(inputMode = mode) }
    }

    fun syncComposingText(text: String) {
        _state.update { it.copy(composingText = text) }
    }

    fun syncModifierHolds() {
        val snapshot = LockableModifier.entries.associateWith { modifierLock.holdOf(it) }
        _state.update { it.copy(modifierHolds = snapshot) }
    }

    private fun sendAccessoryAction(action: TerminalAccessoryAction) {
        val held = modifierLock.consume()
        syncModifierHolds()
        val sequence = TerminalKeyEncoder.encodeKeyBarAction(
            action = action,
            held = held,
            applicationCursor = bridge.currentModes().applicationCursor,
        )
        if (sequence.isNotEmpty()) {
            bridge.sendInput(sequence.toByteArray(Charsets.UTF_8))
        }
    }

    companion object {
        fun defaultKeyBarConfig(): KeyBarConfig = KeyBarConfig(
            actions = listOf(
                TerminalAccessoryAction.ESCAPE,
                TerminalAccessoryAction.TAB,
                TerminalAccessoryAction.PASTE,
                TerminalAccessoryAction.SPACE,
                TerminalAccessoryAction.ATTACH,
                TerminalAccessoryAction.ARROW_UP,
                TerminalAccessoryAction.ARROW_DOWN,
                TerminalAccessoryAction.ARROW_LEFT,
                TerminalAccessoryAction.ARROW_RIGHT,
                TerminalAccessoryAction.CTRL_C,
                TerminalAccessoryAction.CTRL_D,
                TerminalAccessoryAction.CTRL_Z,
                TerminalAccessoryAction.CTRL_L,
                TerminalAccessoryAction.BACKSPACE,
                TerminalAccessoryAction.HOME,
                TerminalAccessoryAction.END,
                TerminalAccessoryAction.PAGE_UP,
                TerminalAccessoryAction.PAGE_DOWN,
                TerminalAccessoryAction.TMUX,
            ),
            pinnedActions = TerminalAccessoryAction.defaultPinnedActions,
        )
    }
}
