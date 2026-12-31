package net.potafree.shinphony.feature.terminal.ui

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import net.potafree.shinphony.core.models.terminal.CopyMode
import net.potafree.shinphony.design.ShinRadius
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.NoRippleIndication
import net.potafree.shinphony.design.compose.ShinGroupedRow
import net.potafree.shinphony.design.compose.ShinGroupedSection
import net.potafree.shinphony.design.compose.ShinHairline
import net.potafree.shinphony.design.compose.ShinIcon
import net.potafree.shinphony.design.compose.ShinIconButton
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinPrimaryButton
import net.potafree.shinphony.design.compose.ShinSheetHeader
import net.potafree.shinphony.design.compose.ShinStatusDot
import net.potafree.shinphony.design.compose.ShinStatusTone
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.feature.terminal.input.InputMode
import net.potafree.shinphony.feature.terminal.links.TerminalLink
import net.potafree.shinphony.feature.terminal.selection.CopyTextCleanup
import net.potafree.shinphony.l10n.ShinStrings

/**
 * In-window terminal workspace overlay container.
 * Uses ZERO Popup, Dialog, or ModalBottomSheet child windows so IME focus and
 * continuous MotionEvent handoffs stay intact inside the Activity Window.
 */
@Composable
fun TerminalWorkspaceOverlay(
    controller: TerminalWorkspaceController,
    darkChrome: Boolean,
    modifier: Modifier = Modifier,
    keyBarTranslationYPx: Float = 0f,
    clipboardProvider: () -> String? = { null },
    onSwitcher: () -> Unit = {},
    onVoice: () -> Unit = {},
    onAttach: () -> Unit = {},
    onJumpToSession: (String) -> Unit = {},
    onDismissNeedsYou: () -> Unit = { controller.dismissNeedsYouAlert() },
    onOpenUrl: (TerminalLink) -> Unit = {},
    onOpenFile: (TerminalLink) -> Unit = {},
    onNavigateHome: (() -> Unit)? = null,
    onRenameSession: (() -> Unit)? = null,
    onOpenFiles: (() -> Unit)? = null,
    onOpenGit: (() -> Unit)? = null,
    onOpenHostMonitor: (() -> Unit)? = null,
    onOpenRemoteScreen: (() -> Unit)? = null,
    topContentSlot: (@Composable () -> Unit)? = null,
    aboveKeyBarSlot: (@Composable () -> Unit)? = null,
    keyBarHostSlot: (@Composable (Modifier) -> Unit)? = null,
    onTitleTap: (() -> Unit)? = null,
    onPreviousSession: (() -> Unit)? = null,
    onToggleKeyboard: (() -> Unit)? = null,
    isKeyboardVisible: Boolean = false,
    hasNeedsYouBadge: Boolean = false,
    onDisconnect: (() -> Unit)? = null,
    onCloseSession: (() -> Unit)? = null,
    bookHingeLeftDp: Dp = 0.dp,
    bookHingeWidthDp: Dp = 0.dp,
    hasHardwareKeyboard: Boolean = false,
    forceExpandedKeyBarInTabletop: Boolean = false,
    terminalContent: @Composable BoxScope.() -> Unit,
) {
    val state by controller.state.collectAsStateWithLifecycle()
    val hasQuickTools = onOpenFiles != null ||
        onOpenGit != null ||
        onOpenHostMonitor != null ||
        onOpenRemoteScreen != null

    val toggleInputMode: () -> Unit = {
        val next = if (state.inputMode == InputMode.COMPOSING) {
            InputMode.DIRECT
        } else {
            InputMode.COMPOSING
        }
        controller.setInputMode(next)
    }

    ShinTheme(dark = darkChrome) {
        val palette = ShinTheme.palette
        BoxWithConstraints(
            modifier = modifier
                .fillMaxSize()
                .background(Color(palette.background))
                .testTag("terminal-workspace-overlay"),
        ) {
            val isWide = maxWidth >= 600.dp
            val modalPanePadding = computeHingeClearancePadding(
                containerWidth = maxWidth,
                bookHingeLeftDp = bookHingeLeftDp,
                bookHingeWidthDp = bookHingeWidthDp,
                isWide = isWide,
            )

            Column(Modifier.fillMaxSize()) {
                TerminalTopChromeBar(
                    sessionTitle = state.sessionTitle.ifBlank {
                        stringResource(ShinStrings.TerminalDefaultTitle.resourceId)
                    },
                    sessionSubtitle = state.sessionSubtitle,
                    inputMode = state.inputMode,
                    onTitleTap = onTitleTap ?: onSwitcher,
                    onPreviousSession = onPreviousSession,
                    onOpenTools = if (hasQuickTools) {
                        { controller.openToolsSheet() }
                    } else {
                        null
                    },
                    onOpenMoreMenu = {
                        if (state.activeSheet == TerminalOverlaySheet.MORE_MENU) {
                            controller.dismissSheet()
                        } else {
                            controller.openMoreMenuSheet()
                        }
                    },
                    onNavigateHome = onNavigateHome,
                )

                topContentSlot?.invoke()

                Box(
                    modifier = Modifier
                        .weight(1f)
                        .fillMaxWidth(),
                ) {
                    terminalContent()

                    state.needsYouAlert?.let { alert ->
                        val hasBookHinge = bookHingeLeftDp > 0.dp && bookHingeWidthDp > 0.dp
                        NeedsYouCapsuleOverlay(
                            alert = alert,
                            onJumpToSession = { controller.jumpToNeedsYouAlert(onJumpToSession) },
                            onDismiss = onDismissNeedsYou,
                            bookHingeLeftDp = bookHingeLeftDp,
                            bookHingeWidthDp = bookHingeWidthDp,
                            modifier = Modifier
                                .align(Alignment.TopCenter)
                                .padding(
                                    horizontal = if (hasBookHinge) 0.dp else ShinSpacing.lg.dp,
                                    vertical = ShinSpacing.sm.dp,
                                ),
                        )
                    }

                    Column(
                        modifier = Modifier
                            .align(Alignment.BottomCenter)
                            .fillMaxWidth()
                            .graphicsLayer { translationY = keyBarTranslationYPx }
                            .padding(
                                start = modalPanePadding.start,
                                end = modalPanePadding.end,
                                top = ShinSpacing.sm.dp,
                                bottom = ShinSpacing.sm.dp,
                            ),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp),
                    ) {
                        aboveKeyBarSlot?.invoke()
                        if (state.isTrackpadActive) {
                            TrackpadHintPill()
                        }
                        if (state.selectionRange != null) {
                            SelectionActionOverlay(
                                onCopyMode = { mode -> controller.performCopy(mode) },
                                onReadMessage = { controller.openReadMessage() },
                            )
                        }
                        state.activeLink?.let { link ->
                            TerminalLinkActionOverlay(
                                link = link,
                                onOpenUrl = { target ->
                                    controller.dismissLinkActions()
                                    onOpenUrl(target)
                                },
                                onOpenFile = { target ->
                                    controller.dismissLinkActions()
                                    onOpenFile(target)
                                },
                                onCopyLink = { controller.copyActiveLink() },
                                onDismiss = { controller.dismissLinkActions() },
                                adaptiveModal = isWide,
                                modifier = if (isWide) Modifier.widthIn(max = 560.dp) else Modifier,
                            )
                        }
                        state.pendingPaste?.let { pending ->
                            PasteConfirmationOverlay(
                                pending = pending,
                                onConfirm = { controller.confirmPendingPaste() },
                                onCancel = { controller.dismissPendingPaste() },
                                adaptiveModal = isWide,
                                modifier = if (isWide) Modifier.widthIn(max = 560.dp) else Modifier,
                            )
                        }
                    }
                }

                if (keyBarHostSlot != null) {
                    keyBarHostSlot(Modifier.fillMaxWidth())
                } else {
                    val metrics = controller.cursorCellMetrics()
                    TerminalKeyBar(
                        config = state.keyBarConfig,
                        modifierHolds = state.modifierHolds,
                        onItemTap = { item ->
                            controller.triggerKeyBarItem(
                                item = item,
                                clipboardText = clipboardProvider(),
                                onAttach = onAttach,
                            )
                        },
                        onModifierLongPress = { mod -> controller.lockModifier(mod) },
                        onPinnedActionTap = { action ->
                            controller.triggerPinnedAction(
                                action = action,
                                onSwitcher = onSwitcher,
                                onVoice = onVoice,
                            )
                        },
                        onTrackpadCursorSteps = { steps -> controller.dispatchTrackpadSteps(steps) },
                        onTrackpadActiveChanged = { active -> controller.setTrackpadActive(active) },
                        trackpadCellWidthPx = metrics.cellWidthPx,
                        trackpadCellHeightPx = metrics.cellHeightPx,
                        isPrimaryScreen = controller.isPrimaryScreen(),
                        isKeyboardVisible = isKeyboardVisible,
                        onToggleKeyboard = onToggleKeyboard,
                        hasNeedsYouBadge = hasNeedsYouBadge || state.needsYouAlert != null,
                        centresKeys = isWide,
                        hasHardwareKeyboard = hasHardwareKeyboard,
                        forceExpandedInTabletop = forceExpandedKeyBarInTabletop,
                        modifier = Modifier.graphicsLayer { translationY = keyBarTranslationYPx },
                    )
                }
            }

            // Anchored compact More DropdownMenu (leaves live terminal visible underneath, zero Popup window).
            if (state.activeSheet == TerminalOverlaySheet.MORE_MENU) {
                Box(
                    modifier = Modifier
                        .fillMaxSize()
                        .clickable(
                            interactionSource = remember { MutableInteractionSource() },
                            indication = null,
                            onClick = { controller.dismissSheet() },
                        ),
                )
                TerminalMoreDropdownMenu(
                    inputMode = state.inputMode,
                    onOpenFiles = onOpenFiles?.let { action ->
                        {
                            controller.dismissSheet()
                            action()
                        }
                    },
                    onOpenGit = onOpenGit?.let { action ->
                        {
                            controller.dismissSheet()
                            action()
                        }
                    },
                    onOpenHostMonitor = onOpenHostMonitor?.let { action ->
                        {
                            controller.dismissSheet()
                            action()
                        }
                    },
                    onOpenRemoteScreen = onOpenRemoteScreen?.let { action ->
                        {
                            controller.dismissSheet()
                            action()
                        }
                    },
                    onPaste = {
                        controller.dismissSheet()
                        clipboardProvider()?.let { controller.requestPaste(it) }
                    },
                    onOpenKeyBarReorder = { controller.openKeyBarReorderSheet() },
                    onRenameSession = onRenameSession?.let { action ->
                        {
                            controller.dismissSheet()
                            action()
                        }
                    },
                    onOpenAppearance = { controller.openAppearanceSheet() },
                    onOpenReadMessage = { controller.openReadMessage() },
                    onOpenCleanUpCopy = { controller.openCleanUpCopySheet() },
                    onToggleInputMode = {
                        toggleInputMode()
                        controller.dismissSheet()
                    },
                    onDisconnect = onDisconnect?.let { action ->
                        {
                            controller.dismissSheet()
                            action()
                        }
                    },
                    onCloseSession = onCloseSession?.let { action ->
                        {
                            controller.dismissSheet()
                            action()
                        }
                    },
                    modifier = Modifier
                        .align(Alignment.TopEnd)
                        .padding(top = 54.dp, end = 8.dp),
                )
            } else if (state.activeSheet != TerminalOverlaySheet.NONE) {
                // In-window sheet layer (never creates a separate Android Window).
                Box(
                    modifier = Modifier
                        .fillMaxSize()
                        .background(Color.Black.copy(alpha = if (darkChrome) 0.52f else 0.30f))
                        .clickable(
                            interactionSource = remember { MutableInteractionSource() },
                            indication = null,
                            onClick = { controller.dismissSheet() },
                        ),
                )
                Box(
                    modifier = Modifier
                        .align(if (isWide) Alignment.Center else Alignment.BottomCenter)
                        .fillMaxWidth()
                        .then(
                            if (isWide) {
                                Modifier.padding(
                                    start = modalPanePadding.start,
                                    end = modalPanePadding.end,
                                    top = ShinSpacing.xl.dp,
                                    bottom = ShinSpacing.xl.dp,
                                )
                            } else {
                                Modifier
                            },
                        ),
                    contentAlignment = if (isWide) Alignment.Center else Alignment.BottomCenter,
                ) {
                    val modalModifier = if (isWide) {
                        Modifier.widthIn(max = 560.dp)
                    } else {
                        Modifier
                    }
                    when (state.activeSheet) {
                        TerminalOverlaySheet.APPEARANCE -> TerminalAppearanceSheet(
                            appearance = state.appearance,
                            isDarkChrome = darkChrome,
                            onUpdateAppearance = { transform -> controller.updateAppearance(transform) },
                            onDismiss = { controller.dismissSheet() },
                            adaptiveModal = isWide,
                            modifier = modalModifier,
                        )
                        TerminalOverlaySheet.READ_MESSAGE -> ReadMessageSheet(
                            segments = state.readMessageSegments,
                            onCopyMessage = { controller.copyReadMessage() },
                            onDismiss = { controller.dismissSheet() },
                            adaptiveModal = isWide,
                            modifier = modalModifier,
                        )
                        TerminalOverlaySheet.KEYBAR_REORDER -> KeyBarReorderSheet(
                            config = state.keyBarConfig,
                            onMoveAction = { from, to -> controller.reorderKeyBarAction(from, to) },
                            onResetDefault = { controller.resetKeyBarConfig() },
                            onDismiss = { controller.dismissSheet() },
                            adaptiveModal = isWide,
                            customActions = state.keyBarConfig.customActions,
                            onSaveCustomAction = { action -> controller.saveCustomAction(action) },
                            onDeleteCustomAction = { id -> controller.deleteCustomAction(id) },
                            bookHingeLeftDp = bookHingeLeftDp,
                            bookHingeWidthDp = bookHingeWidthDp,
                            modifier = modalModifier,
                        )
                        TerminalOverlaySheet.TOOLS -> if (hasQuickTools) {
                            TerminalToolsSheet(
                                onOpenFiles = onOpenFiles?.let { action ->
                                    {
                                        controller.dismissSheet()
                                        action()
                                    }
                                },
                                onOpenGit = onOpenGit?.let { action ->
                                    {
                                        controller.dismissSheet()
                                        action()
                                    }
                                },
                                onOpenHostMonitor = onOpenHostMonitor?.let { action ->
                                    {
                                        controller.dismissSheet()
                                        action()
                                    }
                                },
                                onOpenRemoteScreen = onOpenRemoteScreen?.let { action ->
                                    {
                                        controller.dismissSheet()
                                        action()
                                    }
                                },
                                onRenameSession = onRenameSession?.let { action ->
                                    {
                                        controller.dismissSheet()
                                        action()
                                    }
                                },
                                onDismiss = { controller.dismissSheet() },
                                adaptiveModal = isWide,
                                modifier = modalModifier,
                            )
                        }
                        TerminalOverlaySheet.CLEAN_UP_COPY -> TerminalCleanUpCopySheet(
                            rawText = state.selectedText.ifBlank { state.readMessageSource },
                            onCopyMode = { mode ->
                                controller.performCopy(mode)
                                controller.dismissSheet()
                            },
                            onDismiss = { controller.dismissSheet() },
                            adaptiveModal = isWide,
                            modifier = modalModifier,
                        )
                        TerminalOverlaySheet.MORE_MENU,
                        TerminalOverlaySheet.NONE,
                        -> Unit
                    }
                }
            }
        }
    }
}

@Composable
private fun TrackpadHintPill() {
    val palette = ShinTheme.palette
    val pillShape = CircleShape
    Row(
        modifier = Modifier
            .testTag("terminal-trackpad-hint-pill")
            .clip(pillShape)
            .background(Color(palette.groupedCard))
            .border(0.5.dp, Color(palette.border), pillShape)
            .padding(horizontal = ShinSpacing.md.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        ShinIcon(
            imageVector = ShinIcons.Touchpad,
            contentDescription = null,
            tint = Color(palette.secondary),
            size = 14.dp,
        )
        Text(
            text = stringResource(ShinStrings.TerminalCursorTrackpadHint.resourceId),
            color = Color(palette.secondary),
            style = ShinTheme.typography.footnote.copy(fontWeight = FontWeight.Medium),
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

/**
 * Razor-sharp 1:1 iOS Terminal Top Bar (matching terminal-active.png & TerminalTopBar.swift):
 * Single compact row: [< Back | Title + status dot subtitle | [>_ up/down] Switcher/Tools pill | ... More].
 * Tap title -> opens Session Switcher; Long-press title -> switches to previous session with LongPress haptic.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun TerminalTopChromeBar(
    sessionTitle: String,
    sessionSubtitle: String,
    inputMode: InputMode,
    onTitleTap: () -> Unit,
    onPreviousSession: (() -> Unit)? = null,
    onOpenTools: (() -> Unit)? = null,
    onOpenMoreMenu: () -> Unit,
    onNavigateHome: (() -> Unit)? = null,
) {
    val palette = ShinTheme.palette
    val haptic = LocalHapticFeedback.current
    val modeLabel = when (inputMode) {
        InputMode.COMPOSING -> stringResource(ShinStrings.TerminalModeComposing.resourceId)
        InputMode.DIRECT -> stringResource(ShinStrings.TerminalModeDirect.resourceId)
    }
    val subtitleLine = sessionSubtitle.ifBlank { modeLabel }
    val switcherActionLabel = stringResource(ShinStrings.HomeQuickSwitcher.resourceId)

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .background(Color(palette.background))
            .testTag("terminal-top-bar"),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .defaultMinSize(minHeight = 52.dp)
                .padding(
                    start = if (onNavigateHome != null) 4.dp else ShinSpacing.lg.dp,
                    end = 6.dp,
                    top = 3.dp,
                    bottom = 3.dp,
                ),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            if (onNavigateHome != null) {
                ShinIconButton(
                    icon = ShinIcons.Back,
                    contentDescription = stringResource(ShinStrings.Workspace.resourceId),
                    onClick = onNavigateHome,
                    elevated = false,
                    iconSize = 20.dp,
                    modifier = Modifier.testTag("top-bar-workspace"),
                )
            }

            Column(
                modifier = Modifier
                    .weight(1f)
                    .defaultMinSize(minHeight = ShinSpacing.touch.dp)
                    .clip(RoundedCornerShape(ShinRadius.control.dp))
                    .semantics {
                        if (onPreviousSession != null) {
                            customActions = listOf(
                                CustomAccessibilityAction(label = switcherActionLabel) {
                                    onPreviousSession()
                                    true
                                },
                            )
                        }
                    }
                    .combinedClickable(
                        interactionSource = remember { MutableInteractionSource() },
                        indication = NoRippleIndication(Color(palette.text)),
                        role = Role.Button,
                        onClick = onTitleTap,
                        onLongClick = onPreviousSession?.let { switchPrevious ->
                            {
                                haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                                switchPrevious()
                            }
                        },
                    )
                    .padding(horizontal = 4.dp, vertical = 3.dp)
                    .testTag("top-bar-title"),
                verticalArrangement = Arrangement.spacedBy(1.dp, Alignment.CenterVertically),
            ) {
                Text(
                    text = sessionTitle,
                    color = Color(palette.text),
                    style = ShinTheme.typography.headline,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    ShinStatusDot(
                        tone = ShinStatusTone.Live,
                        size = 7.dp,
                        modifier = Modifier.testTag("top-bar-status-dot"),
                    )
                    Text(
                        text = subtitleLine,
                        color = Color(palette.secondary),
                        style = ShinTheme.typography.monoMeta,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }

            if (onOpenTools != null) {
                TerminalToolsIconPill(
                    contentDescription = stringResource(ShinStrings.TerminalToolsAction.resourceId),
                    onClick = onOpenTools,
                    modifier = Modifier.testTag("top-bar-tools"),
                )
            }

            ShinIconButton(
                icon = ShinIcons.More,
                contentDescription = stringResource(ShinStrings.TerminalMoreActions.resourceId),
                onClick = onOpenMoreMenu,
                elevated = false,
                iconSize = 20.dp,
                modifier = Modifier.testTag("top-bar-more"),
            )
        }
        ShinHairline()
    }
}

@Composable
private fun TerminalToolsIconPill(
    contentDescription: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    val pillBg = Color(palette.pillBackground)
    val hairline = Color(palette.border)
    Box(
        modifier = modifier
            .defaultMinSize(minWidth = ShinSpacing.androidTouch.dp, minHeight = ShinSpacing.androidTouch.dp)
            .clip(CircleShape)
            .semantics { this.contentDescription = contentDescription }
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = NoRippleIndication(Color(palette.text)),
                role = Role.Button,
                onClick = onClick,
            ),
        contentAlignment = Alignment.Center,
    ) {
        Row(
            modifier = Modifier
                .defaultMinSize(minHeight = 36.dp)
                .clip(CircleShape)
                .background(pillBg)
                .border(0.5.dp, hairline, CircleShape)
                .padding(horizontal = 11.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            ShinIcon(
                imageVector = ShinIcons.Terminal,
                contentDescription = null,
                tint = Color(palette.text),
                size = 16.dp,
            )
            ShinIcon(
                imageVector = ShinIcons.ChevronUpDown,
                contentDescription = null,
                tint = Color(palette.secondary),
                size = 13.dp,
            )
        }
    }
}

private data class DropdownActionEntry(
    val title: String,
    val value: String? = null,
    val icon: ImageVector,
    val destructive: Boolean = false,
    val testTag: String,
    val onClick: () -> Unit,
)

/**
 * Compact anchored monochrome dropdown menu opened from the top bar More (...) button,
 * matching iOS TerminalTopBar.swift:363-432 exact inline-grouped section order separated by
 * crisp 0.5dp hairlines, leaving the live terminal visible underneath.
 */
@Composable
private fun TerminalMoreDropdownMenu(
    inputMode: InputMode,
    onOpenFiles: (() -> Unit)?,
    onOpenGit: (() -> Unit)?,
    onOpenHostMonitor: (() -> Unit)?,
    onOpenRemoteScreen: (() -> Unit)?,
    onPaste: () -> Unit,
    onOpenKeyBarReorder: () -> Unit,
    onRenameSession: (() -> Unit)?,
    onOpenAppearance: () -> Unit,
    onOpenReadMessage: () -> Unit,
    onOpenCleanUpCopy: () -> Unit,
    onToggleInputMode: () -> Unit,
    onDisconnect: (() -> Unit)?,
    onCloseSession: (() -> Unit)?,
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    val menuShape = RoundedCornerShape(14.dp)
    val menuBg = Color(if (ShinTheme.dark) palette.surface else palette.groupedCard)
    val borderColor = Color(palette.border)

    val modeLabel = when (inputMode) {
        InputMode.COMPOSING -> stringResource(ShinStrings.TerminalModeComposing.resourceId)
        InputMode.DIRECT -> stringResource(ShinStrings.TerminalModeDirect.resourceId)
    }

    // Group 1: Host/Tools
    val hostToolsGroup = buildList {
        if (onOpenFiles != null) {
            add(
                DropdownActionEntry(
                    title = stringResource(ShinStrings.FilesTitle.resourceId),
                    icon = ShinIcons.Folder,
                    testTag = "more-menu-files",
                    onClick = onOpenFiles,
                ),
            )
        }
        if (onOpenGit != null) {
            add(
                DropdownActionEntry(
                    title = stringResource(ShinStrings.GitTitle.resourceId),
                    icon = ShinIcons.GitBranch,
                    testTag = "more-menu-git",
                    onClick = onOpenGit,
                ),
            )
        }
        if (onOpenHostMonitor != null) {
            add(
                DropdownActionEntry(
                    title = stringResource(ShinStrings.MonitorTitle.resourceId),
                    icon = ShinIcons.Activity,
                    testTag = "more-menu-monitor",
                    onClick = onOpenHostMonitor,
                ),
            )
        }
        if (onOpenRemoteScreen != null) {
            add(
                DropdownActionEntry(
                    title = stringResource(ShinStrings.ScreenTitle.resourceId),
                    icon = ShinIcons.RemoteScreen,
                    testTag = "more-menu-screen",
                    onClick = onOpenRemoteScreen,
                ),
            )
        }
    }

    // Group 2: Input
    val inputGroup = listOf(
        DropdownActionEntry(
            title = stringResource(ShinStrings.TerminalKeyPaste.resourceId),
            icon = ShinIcons.Paste,
            testTag = "more-menu-paste",
            onClick = onPaste,
        ),
        DropdownActionEntry(
            title = stringResource(ShinStrings.TerminalKeyBarReorderTitle.resourceId),
            icon = ShinIcons.Sliders,
            testTag = "more-menu-keybar-reorder",
            onClick = onOpenKeyBarReorder,
        ),
    )

    // Group 3: Session
    val sessionGroup = buildList {
        if (onRenameSession != null) {
            add(
                DropdownActionEntry(
                    title = stringResource(ShinStrings.HomeRenameSession.resourceId),
                    icon = ShinIcons.Edit,
                    testTag = "more-menu-rename",
                    onClick = onRenameSession,
                ),
            )
        }
        add(
            DropdownActionEntry(
                title = stringResource(ShinStrings.TerminalAppearanceAction.resourceId),
                icon = ShinIcons.Sun,
                testTag = "more-menu-appearance",
                onClick = onOpenAppearance,
            ),
        )
        add(
            DropdownActionEntry(
                title = stringResource(ShinStrings.TerminalReadMessageAction.resourceId),
                icon = ShinIcons.MessageSquare,
                testTag = "more-menu-read-message",
                onClick = onOpenReadMessage,
            ),
        )
        add(
            DropdownActionEntry(
                title = stringResource(ShinStrings.TerminalSelectionCleanCopy.resourceId),
                icon = ShinIcons.Sparkle,
                testTag = "more-menu-clean-copy",
                onClick = onOpenCleanUpCopy,
            ),
        )
        add(
            DropdownActionEntry(
                title = stringResource(ShinStrings.TerminalInputMode.resourceId),
                value = modeLabel,
                icon = ShinIcons.Terminal,
                testTag = "more-menu-input-mode",
                onClick = onToggleInputMode,
            ),
        )
    }

    // Group 4: Session lifecycle
    val lifecycleGroup = buildList {
        if (onDisconnect != null) {
            add(
                DropdownActionEntry(
                    title = stringResource(ShinStrings.ScreenDisconnect.resourceId),
                    icon = ShinIcons.Disconnect,
                    testTag = "more-menu-disconnect",
                    onClick = onDisconnect,
                ),
            )
        }
        if (onCloseSession != null) {
            add(
                DropdownActionEntry(
                    title = stringResource(ShinStrings.HomeCloseTab.resourceId),
                    icon = ShinIcons.Close,
                    destructive = true,
                    testTag = "more-menu-close",
                    onClick = onCloseSession,
                ),
            )
        }
    }

    val sections = listOf(hostToolsGroup, inputGroup, sessionGroup, lifecycleGroup).filter { it.isNotEmpty() }

    Column(
        modifier = modifier
            .width(236.dp)
            .heightIn(max = 580.dp)
            .shadow(elevation = 10.dp, shape = menuShape, clip = false)
            .clip(menuShape)
            .background(menuBg)
            .border(0.5.dp, borderColor, menuShape)
            .verticalScroll(rememberScrollState())
            .testTag("terminal-more-dropdown"),
    ) {
        sections.forEachIndexed { sectionIndex, entries ->
            if (sectionIndex > 0) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(0.5.dp)
                        .background(borderColor)
                        .testTag("more-menu-section-divider-$sectionIndex"),
                )
            }
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(vertical = 3.dp),
            ) {
                entries.forEach { entry ->
                    TerminalMoreDropdownRow(entry = entry)
                }
            }
        }
    }
}

@Composable
private fun TerminalMoreDropdownRow(entry: DropdownActionEntry) {
    val palette = ShinTheme.palette
    val fgColor = Color(if (entry.destructive) palette.danger else palette.text)
    val iconTint = Color(if (entry.destructive) palette.danger else palette.secondary)

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .defaultMinSize(minHeight = 42.dp)
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = NoRippleIndication(fgColor),
                role = Role.Button,
                onClick = entry.onClick,
            )
            .padding(horizontal = 14.dp, vertical = 9.dp)
            .testTag(entry.testTag),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Text(
            text = entry.title,
            color = fgColor,
            style = ShinTheme.typography.subheadline.copy(
                fontWeight = if (entry.destructive) FontWeight.Medium else FontWeight.Normal,
            ),
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
        if (!entry.value.isNullOrBlank()) {
            Text(
                text = entry.value,
                color = Color(palette.secondary),
                style = ShinTheme.typography.caption,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        ShinIcon(
            imageVector = entry.icon,
            contentDescription = null,
            tint = iconTint,
            size = 16.dp,
        )
    }
}

private data class SheetActionEntry(
    val title: String,
    val subtitle: String? = null,
    val value: String? = null,
    val icon: ImageVector,
    val testTag: String,
    val onClick: () -> Unit,
)

/**
 * In-window monochrome quick-tools sheet for active remote terminal sessions.
 * Uses ZERO Popup, Dialog, or ModalBottomSheet child windows.
 */
@Composable
private fun TerminalToolsSheet(
    onOpenFiles: (() -> Unit)?,
    onOpenGit: (() -> Unit)?,
    onOpenHostMonitor: (() -> Unit)?,
    onOpenRemoteScreen: (() -> Unit)?,
    onRenameSession: (() -> Unit)?,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
    adaptiveModal: Boolean = false,
) {
    val palette = ShinTheme.palette
    val sheetShape = if (adaptiveModal) {
        RoundedCornerShape(20.dp)
    } else {
        RoundedCornerShape(topStart = ShinRadius.sheet.dp, topEnd = ShinRadius.sheet.dp)
    }
    val sheetBg = Color(palette.groupedBackground)
    val borderMod = if (adaptiveModal || !ShinTheme.dark) {
        Modifier.border(0.5.dp, Color(palette.hairline), sheetShape)
    } else {
        Modifier
    }

    val actions = buildList {
        if (onOpenFiles != null) {
            add(
                SheetActionEntry(
                    title = stringResource(ShinStrings.FilesTitle.resourceId),
                    subtitle = stringResource(ShinStrings.TerminalToolFilesDesc.resourceId),
                    icon = ShinIcons.Folder,
                    testTag = "terminal-tool-files",
                    onClick = onOpenFiles,
                ),
            )
        }
        if (onOpenGit != null) {
            add(
                SheetActionEntry(
                    title = stringResource(ShinStrings.GitTitle.resourceId),
                    subtitle = stringResource(ShinStrings.TerminalToolGitDesc.resourceId),
                    icon = ShinIcons.GitBranch,
                    testTag = "terminal-tool-git",
                    onClick = onOpenGit,
                ),
            )
        }
        if (onOpenHostMonitor != null) {
            add(
                SheetActionEntry(
                    title = stringResource(ShinStrings.MonitorTitle.resourceId),
                    subtitle = stringResource(ShinStrings.TerminalToolMonitorDesc.resourceId),
                    icon = ShinIcons.Activity,
                    testTag = "terminal-tool-monitor",
                    onClick = onOpenHostMonitor,
                ),
            )
        }
        if (onOpenRemoteScreen != null) {
            add(
                SheetActionEntry(
                    title = stringResource(ShinStrings.ScreenTitle.resourceId),
                    subtitle = stringResource(ShinStrings.TerminalToolScreenDesc.resourceId),
                    icon = ShinIcons.RemoteScreen,
                    testTag = "terminal-tool-screen",
                    onClick = onOpenRemoteScreen,
                ),
            )
        }
        if (onRenameSession != null) {
            add(
                SheetActionEntry(
                    title = stringResource(ShinStrings.HomeRenameSession.resourceId),
                    icon = ShinIcons.Edit,
                    testTag = "terminal-tool-rename",
                    onClick = onRenameSession,
                ),
            )
        }
    }

    Column(
        modifier = modifier
            .fillMaxWidth()
            .heightIn(max = 540.dp)
            .clip(sheetShape)
            .background(sheetBg)
            .then(borderMod)
            .testTag("terminal-tools-sheet"),
    ) {
        ShinSheetHeader(
            title = stringResource(ShinStrings.TerminalToolsTitle.resourceId),
            actionLabel = stringResource(ShinStrings.TerminalDone.resourceId),
            onAction = onDismiss,
        )

        Column(
            modifier = Modifier
                .fillMaxWidth()
                .weight(1f, fill = false)
                .verticalScroll(rememberScrollState())
                .padding(ShinSpacing.lg.dp),
            verticalArrangement = Arrangement.spacedBy(ShinSpacing.md.dp),
        ) {
            ShinGroupedSection {
                actions.forEachIndexed { index, entry ->
                    ShinGroupedRow(
                        title = entry.title,
                        subtitle = entry.subtitle,
                        leadingIcon = entry.icon,
                        leadingIconInBadge = true,
                        showChevron = true,
                        showDivider = index < actions.lastIndex,
                        onClick = entry.onClick,
                        modifier = Modifier.testTag(entry.testTag),
                    )
                }
            }
        }
    }
}

/**
 * In-window Clean Up & Copy preview sheet matching iOS CleanUpCopyPanel proportions.
 */
@Composable
private fun TerminalCleanUpCopySheet(
    rawText: String,
    onCopyMode: (CopyMode) -> Unit,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
    adaptiveModal: Boolean = false,
) {
    val palette = ShinTheme.palette
    val sheetShape = if (adaptiveModal) {
        RoundedCornerShape(20.dp)
    } else {
        RoundedCornerShape(topStart = ShinRadius.sheet.dp, topEnd = ShinRadius.sheet.dp)
    }
    val sheetBg = Color(palette.groupedBackground)
    val borderMod = if (adaptiveModal || !ShinTheme.dark) {
        Modifier.border(0.5.dp, Color(palette.hairline), sheetShape)
    } else {
        Modifier
    }

    val modes = listOf(CopyMode.CLEAN_UP_AND_COPY, CopyMode.COPY_AS_ONE_LINE, CopyMode.COPY)
    var selectedModeIndex by remember { mutableIntStateOf(0) }
    val activeMode = modes[selectedModeIndex]
    val preview = remember(rawText, activeMode) {
        if (rawText.isBlank()) "" else CopyTextCleanup.format(rawText, activeMode, 80)
    }

    Column(
        modifier = modifier
            .fillMaxWidth()
            .heightIn(max = 560.dp)
            .clip(sheetShape)
            .background(sheetBg)
            .then(borderMod)
            .testTag("terminal-cleanup-copy-sheet"),
    ) {
        ShinSheetHeader(
            title = stringResource(ShinStrings.TerminalSelectionCleanCopy.resourceId),
            dismissContentDescription = stringResource(ShinStrings.TerminalCancel.resourceId),
            onDismiss = onDismiss,
            actionLabel = stringResource(ShinStrings.TerminalSelectionCopy.resourceId),
            onAction = { onCopyMode(activeMode) },
            actionEnabled = preview.isNotBlank(),
        )

        Column(
            modifier = Modifier
                .fillMaxWidth()
                .weight(1f, fill = false)
                .verticalScroll(rememberScrollState())
                .padding(ShinSpacing.lg.dp),
            verticalArrangement = Arrangement.spacedBy(ShinSpacing.lg.dp),
        ) {
            val modeLabels = listOf(
                stringResource(ShinStrings.TerminalSelectionCleanCopy.resourceId),
                stringResource(ShinStrings.TerminalSelectionCopyOneLine.resourceId),
                stringResource(ShinStrings.TerminalSelectionCopy.resourceId),
            )
            ShinGroupedSection(
                modifier = Modifier.testTag("cleanup-copy-mode-section"),
            ) {
                modeLabels.forEachIndexed { index, label ->
                    val isSelected = index == selectedModeIndex
                    ShinGroupedRow(
                        title = label,
                        trailingContent = {
                            if (isSelected) {
                                ShinIcon(
                                    imageVector = ShinIcons.Check,
                                    contentDescription = stringResource(ShinStrings.TerminalAppearanceSelectedMarker.resourceId),
                                    tint = Color(palette.text),
                                    size = 16.dp,
                                )
                            }
                        },
                        showChevron = false,
                        showDivider = index < modeLabels.lastIndex,
                        onClick = { selectedModeIndex = index },
                    )
                }
            }

            ShinGroupedSection(
                header = stringResource(ShinStrings.TerminalReadMessagePlainLabel.resourceId),
            ) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(ShinSpacing.md.dp),
                ) {
                    Text(
                        text = preview.ifBlank {
                            stringResource(ShinStrings.TerminalReadMessageEmpty.resourceId)
                        },
                        color = Color(if (preview.isBlank()) palette.secondary else palette.text),
                        style = ShinTheme.typography.monoMeta.copy(
                            fontFamily = if (preview.isBlank()) FontFamily.Default else FontFamily.Monospace,
                        ),
                    )
                }
            }

            ShinPrimaryButton(
                text = stringResource(ShinStrings.TerminalSelectionCopy.resourceId),
                leadingIcon = ShinIcons.Copy,
                enabled = preview.isNotBlank(),
                onClick = { onCopyMode(activeMode) },
                modifier = Modifier
                    .fillMaxWidth()
                    .testTag("cleanup-copy-confirm"),
            )
        }
    }
}

private data class HorizontalPanePadding(
    val start: Dp,
    val end: Dp,
)

/**
 * Computes horizontal start/end padding for centered adaptive modals and floating cards so they
 * stay strictly clear of a vertical Book fold crease (`[bookHingeLeftDp, bookHingeLeftDp + bookHingeWidthDp]`),
 * anchoring inside the widest unobstructed pane (ties go to the right pane per INTERACTION_MAP.md §12.2).
 */
private fun computeHingeClearancePadding(
    containerWidth: Dp,
    bookHingeLeftDp: Dp,
    bookHingeWidthDp: Dp,
    isWide: Boolean,
): HorizontalPanePadding {
    val base = if (isWide) ShinSpacing.xl.dp else ShinSpacing.md.dp
    if (bookHingeLeftDp <= 0.dp || bookHingeWidthDp <= 0.dp || bookHingeLeftDp >= containerWidth) {
        return HorizontalPanePadding(start = base, end = base)
    }
    val hingeRight = (bookHingeLeftDp + bookHingeWidthDp).coerceAtMost(containerWidth)
    val leftPaneWidth = bookHingeLeftDp
    val rightPaneWidth = (containerWidth - hingeRight).coerceAtLeast(0.dp)
    val paneMargin = ShinSpacing.lg.dp
    return if (rightPaneWidth >= leftPaneWidth) {
        HorizontalPanePadding(
            start = hingeRight + paneMargin,
            end = paneMargin,
        )
    } else {
        HorizontalPanePadding(
            start = paneMargin,
            end = (containerWidth - bookHingeLeftDp) + paneMargin,
        )
    }
}
