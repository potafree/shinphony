package net.potafree.shinphony.feature.terminal.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import net.potafree.shinphony.core.models.VoicePreviewState
import net.potafree.shinphony.design.ShinRadius
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.NoRippleIndication
import net.potafree.shinphony.design.compose.ShinAdaptiveModalCard
import net.potafree.shinphony.design.compose.ShinHairline
import net.potafree.shinphony.design.compose.ShinIcon
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinModalMaxWidth
import net.potafree.shinphony.design.compose.ShinSegmentedControl
import net.potafree.shinphony.design.compose.ShinSheetHeader
import net.potafree.shinphony.design.compose.ShinStatusDot
import net.potafree.shinphony.design.compose.ShinStatusTone
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.l10n.ShinStrings

/**
 * In-window monochrome dictation review modal modeled on iOS VoicePreviewSheetViewController.
 * Uses ShinAdaptiveModalCard (<=560dp + Book hinge clearance), ZERO OS Dialog/Popup windows,
 * and ZERO timers.
 */
@Composable
fun VoicePreviewSheet(
    state: VoicePreviewState,
    onToggleRewritten: (Boolean) -> Unit,
    onSend: (String) -> Unit,
    onRerecord: () -> Unit,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
    targetLabel: String? = null,
    onTextChanged: ((String) -> Unit)? = null,
    bookHingeLeftDp: Dp = 0.dp,
    bookHingeWidthDp: Dp = 0.dp,
) {
    val palette = ShinTheme.palette
    var rawDraft by remember(state.rawTranscript) { mutableStateOf(state.rawTranscript) }
    var rewrittenDraft by remember(state.rewrittenTranscript) {
        mutableStateOf(state.rewrittenTranscript.orEmpty())
    }
    var editorFocused by remember { mutableStateOf(false) }

    val showingRewritten = state.useRewritten && state.rewrittenTranscript != null
    val activeText = if (showingRewritten) rewrittenDraft else rawDraft
    val showModeToggle = state.rewrittenTranscript != null || state.isRewriting
    val canSend = !state.isRewriting && activeText.trim().isNotEmpty()
    val editorLabel = stringResource(ShinStrings.VoicePreviewEditHint.resourceId)

    ShinAdaptiveModalCard(
        maxWidth = ShinModalMaxWidth,
        bookHingeLeftDp = bookHingeLeftDp,
        bookHingeWidthDp = bookHingeWidthDp,
        onDismiss = onDismiss,
        modifier = modifier,
        cardModifier = Modifier.testTag("voice-preview-sheet"),
        maxHeight = 640.dp,
    ) {
        ShinSheetHeader(
            title = stringResource(ShinStrings.VoicePreviewTitle.resourceId),
            dismissLabel = stringResource(ShinStrings.TerminalCancel.resourceId),
            onDismiss = onDismiss,
        )

        Column(
            modifier = Modifier
                .fillMaxWidth()
                .weight(1f, fill = false)
                .verticalScroll(rememberScrollState())
                .padding(horizontal = ShinSpacing.lg.dp, vertical = ShinSpacing.md.dp),
            verticalArrangement = Arrangement.spacedBy(ShinSpacing.md.dp),
        ) {
            if (!targetLabel.isNullOrBlank()) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                    modifier = Modifier.testTag("voice-preview-target"),
                ) {
                    ShinIcon(
                        imageVector = ShinIcons.Terminal,
                        contentDescription = null,
                        tint = Color(palette.secondary),
                        size = 14.dp,
                    )
                    Text(
                        text = targetLabel,
                        color = Color(palette.secondary),
                        style = ShinTheme.typography.monoMeta,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }

            if (showModeToggle) {
                ShinSegmentedControl(
                    options = listOf(
                        stringResource(ShinStrings.VoicePreviewRaw.resourceId),
                        stringResource(ShinStrings.VoicePreviewRewritten.resourceId),
                    ),
                    selectedIndex = if (state.useRewritten) 1 else 0,
                    onSelect = { index -> onToggleRewritten(index == 1) },
                    enabled = !state.isRewriting && state.rewrittenTranscript != null,
                    modifier = Modifier.testTag("voice-preview-mode-toggle"),
                )
            }

            if (state.isRewriting) {
                val bannerShape = RoundedCornerShape(ShinRadius.control.dp)
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(bannerShape)
                        .background(Color(palette.pillBackground))
                        .border(0.5.dp, Color(palette.hairline), bannerShape)
                        .padding(horizontal = ShinSpacing.md.dp, vertical = 10.dp)
                        .testTag("voice-preview-rewriting-banner"),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp),
                ) {
                    ShinStatusDot(tone = ShinStatusTone.Live, size = 7.dp, showRing = true)
                    ShinIcon(
                        imageVector = ShinIcons.Sparkle,
                        contentDescription = null,
                        tint = Color(palette.text),
                        size = 15.dp,
                    )
                    Text(
                        text = stringResource(ShinStrings.VoicePreviewRewriting.resourceId),
                        color = Color(palette.text),
                        style = ShinTheme.typography.subheadline,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }

            Column(
                modifier = Modifier.fillMaxWidth(),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Text(
                    text = editorLabel,
                    color = Color(palette.secondary),
                    style = ShinTheme.typography.sectionHeader,
                )

                val editorShape = RoundedCornerShape(ShinRadius.card.dp)
                val editorBg = Color(if (ShinTheme.dark) palette.groupedCard else palette.surface)
                val borderColor = Color(if (editorFocused) palette.accent else palette.border)
                val borderWidth = if (editorFocused) 1.5.dp else 0.5.dp
                val textStyle = ShinTheme.typography.body.copy(
                    color = Color(if (state.isRewriting) palette.tertiary else palette.text),
                )

                BasicTextField(
                    value = activeText,
                    onValueChange = { updated ->
                        if (showingRewritten) {
                            rewrittenDraft = updated
                        } else {
                            rawDraft = updated
                        }
                        onTextChanged?.invoke(updated)
                    },
                    enabled = !state.isRewriting,
                    textStyle = textStyle,
                    cursorBrush = SolidColor(Color(palette.accent)),
                    modifier = Modifier
                        .fillMaxWidth()
                        .testTag("voice-preview-editor")
                        .semantics { contentDescription = editorLabel }
                        .onFocusChanged { editorFocused = it.isFocused },
                    decorationBox = { innerTextField ->
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .heightIn(min = 144.dp, max = 240.dp)
                                .clip(editorShape)
                                .background(editorBg)
                                .border(borderWidth, borderColor, editorShape)
                                .padding(ShinSpacing.md.dp),
                            contentAlignment = Alignment.TopStart,
                        ) {
                            if (activeText.isEmpty()) {
                                Text(
                                    text = editorLabel,
                                    color = Color(palette.tertiary),
                                    style = ShinTheme.typography.body,
                                )
                            }
                            innerTextField()
                        }
                    },
                )
            }

            val errorMessage = state.errorMessage
            if (!errorMessage.isNullOrBlank()) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .testTag("voice-preview-error"),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    ShinIcon(
                        imageVector = ShinIcons.Warning,
                        contentDescription = null,
                        tint = Color(palette.danger),
                        size = 15.dp,
                    )
                    Text(
                        text = errorMessage,
                        color = Color(palette.danger),
                        style = ShinTheme.typography.footnote,
                    )
                }
            }
        }

        ShinHairline()

        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = ShinSpacing.lg.dp, vertical = ShinSpacing.md.dp),
            horizontalArrangement = Arrangement.spacedBy(ShinSpacing.md.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            TerminalSecondaryPillButton(
                text = stringResource(ShinStrings.VoicePreviewRerecord.resourceId),
                leadingIcon = ShinIcons.Mic,
                onClick = onRerecord,
                modifier = Modifier
                    .weight(1f)
                    .testTag("voice-preview-rerecord"),
            )

            TerminalPrimaryPillButton(
                text = stringResource(ShinStrings.VoicePreviewSend.resourceId),
                leadingIcon = ShinIcons.CornerDownLeft,
                enabled = canSend,
                onClick = { onSend(activeText) },
                modifier = Modifier
                    .weight(1f)
                    .testTag("voice-preview-send"),
            )
        }
    }
}

@Composable
internal fun TerminalSecondaryPillButton(
    text: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    leadingIcon: androidx.compose.ui.graphics.vector.ImageVector? = null,
) {
    val palette = ShinTheme.palette
    val fg = Color(if (enabled) palette.text else palette.tertiary)
    val bg = Color(if (ShinTheme.dark) palette.raised else palette.surface)

    Row(
        modifier = modifier
            .defaultMinSize(minWidth = ShinSpacing.androidTouch.dp, minHeight = ShinSpacing.androidTouch.dp)
            .clip(CircleShape)
            .background(bg)
            .border(0.5.dp, Color(palette.hairline), CircleShape)
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = NoRippleIndication(fg),
                enabled = enabled,
                role = Role.Button,
                onClick = onClick,
            )
            .padding(horizontal = ShinSpacing.lg.dp, vertical = ShinSpacing.md.dp),
        horizontalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp, Alignment.CenterHorizontally),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (leadingIcon != null) {
            ShinIcon(
                imageVector = leadingIcon,
                contentDescription = null,
                tint = fg,
                size = 17.dp,
            )
        }
        Text(
            text = text,
            color = fg,
            style = ShinTheme.typography.buttonLabel,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

/**
 * Monochrome inverse pill CTA (CircleShape, >=48dp touch target) matching iOS prominent glass pill buttons.
 */
@Composable
internal fun TerminalPrimaryPillButton(
    text: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    leadingIcon: androidx.compose.ui.graphics.vector.ImageVector? = null,
) {
    val palette = ShinTheme.palette
    val fg = Color(if (enabled) palette.onAccent else palette.tertiary)
    val bg = Color(if (enabled) palette.accent else palette.raised)
    val disabledBorder = if (enabled) Modifier else Modifier.border(0.5.dp, Color(palette.hairline), CircleShape)

    Row(
        modifier = modifier
            .defaultMinSize(minWidth = ShinSpacing.androidTouch.dp, minHeight = ShinSpacing.androidTouch.dp)
            .clip(CircleShape)
            .background(bg)
            .then(disabledBorder)
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = NoRippleIndication(fg),
                enabled = enabled,
                role = Role.Button,
                onClick = onClick,
            )
            .padding(horizontal = ShinSpacing.lg.dp, vertical = ShinSpacing.md.dp),
        horizontalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp, Alignment.CenterHorizontally),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (leadingIcon != null) {
            ShinIcon(
                imageVector = leadingIcon,
                contentDescription = null,
                tint = fg,
                size = 17.dp,
            )
        }
        Text(
            text = text,
            color = fg,
            style = ShinTheme.typography.buttonLabel,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}
