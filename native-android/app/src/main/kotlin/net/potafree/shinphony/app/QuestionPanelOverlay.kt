package net.potafree.shinphony.app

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
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import net.potafree.shinphony.core.notify.QuestionAvailability
import net.potafree.shinphony.design.ShinRadius
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.NoRippleIndication
import net.potafree.shinphony.design.compose.ShinAdaptiveModalCard
import net.potafree.shinphony.design.compose.ShinPrimaryButton
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.l10n.ShinStrings
import net.potafree.shinphony.platform.push.QuestionPanelController

/**
 * In-window monochrome Quick-Reply question overlay (`DESIGN.md` D3).
 * Driven by [QuestionPanelController] from `:platform:push`.
 * Renders inside the Activity Window via [ShinAdaptiveModalCard] (Book-hinge clear),
 * NEVER a `Dialog`, `AlertDialog`, or `Popup`.
 */
@Composable
fun QuestionPanelOverlay(
    controller: QuestionPanelController,
    onOpenTerminal: () -> Unit,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
    bookHingeLeftDp: Dp = 0.dp,
    bookHingeWidthDp: Dp = 0.dp,
) {
    val palette = ShinTheme.palette
    val controlShape = RoundedCornerShape(ShinRadius.control.dp)

    val state by controller.state.collectAsStateWithLifecycle()

    ShinAdaptiveModalCard(
        maxWidth = 460.dp,
        cornerRadius = ShinRadius.card.dp,
        bookHingeLeftDp = bookHingeLeftDp,
        bookHingeWidthDp = bookHingeWidthDp,
        onDismiss = {
            controller.cancel()
            onDismiss()
        },
        modifier = modifier.testTag("question-panel-overlay"),
        cardModifier = Modifier.testTag("question-panel-card"),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .background(Color(palette.surface))
                .padding(ShinSpacing.lg.dp)
                .verticalScroll(rememberScrollState()),
            verticalArrangement = Arrangement.spacedBy(ShinSpacing.md.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    Text(
                        text = stringResource(ShinStrings.NotifyQuestionTitle.resourceId),
                        color = Color(palette.text),
                        style = MaterialTheme.typography.titleLarge,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    val subtitle = state.contextText?.takeIf { it.isNotBlank() } ?: state.target
                    if (subtitle.isNotBlank()) {
                        Text(
                            text = subtitle,
                            color = Color(palette.secondary),
                            style = MaterialTheme.typography.labelMedium.copy(fontFamily = FontFamily.Monospace),
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
                Box(
                    modifier = Modifier
                        .testTag("question-panel-close")
                        .defaultMinSize(minWidth = ShinSpacing.androidTouch.dp, minHeight = ShinSpacing.androidTouch.dp)
                        .clip(controlShape)
                        .clickable(
                            interactionSource = remember { MutableInteractionSource() },
                            indication = NoRippleIndication(Color(palette.secondary)),
                            role = Role.Button,
                            onClick = {
                                controller.cancel()
                                onDismiss()
                            },
                        )
                        .padding(horizontal = ShinSpacing.sm.dp, vertical = ShinSpacing.xs.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        text = stringResource(ShinStrings.TerminalClose.resourceId),
                        color = Color(palette.secondary),
                        style = MaterialTheme.typography.labelLarge,
                    )
                }
            }

            Text(
                text = state.question.text,
                color = Color(palette.text),
                style = MaterialTheme.typography.bodyLarge.copy(fontWeight = FontWeight.Medium),
                modifier = Modifier.testTag("question-panel-text"),
            )

            if (state.question.multiple) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(controlShape)
                        .background(Color(palette.raised))
                        .border(0.5.dp, Color(palette.hairline), controlShape)
                        .padding(ShinSpacing.md.dp),
                ) {
                    Text(
                        text = state.question.body,
                        color = Color(palette.secondary),
                        style = MaterialTheme.typography.bodyMedium,
                    )
                }
            } else {
                if (state.question.options.isNotEmpty()) {
                    Column(
                        modifier = Modifier.fillMaxWidth(),
                        verticalArrangement = Arrangement.spacedBy(ShinSpacing.xs.dp),
                    ) {
                        state.question.options.forEachIndexed { index, optionLabel ->
                            val isSelected = state.selectedOptionIndex == index
                            val optionText = "${index + 1}. $optionLabel"
                            val enabled = !state.sent && state.isAnswerable
                            val fg = Color(if (isSelected) palette.onAccent else palette.text)
                            val bg = Color(if (isSelected) palette.accent else palette.raised)
                            Box(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .defaultMinSize(minHeight = ShinSpacing.androidTouch.dp)
                                    .clip(controlShape)
                                    .background(bg)
                                    .border(0.5.dp, Color(palette.hairline), controlShape)
                                    .clickable(
                                        interactionSource = remember { MutableInteractionSource() },
                                        indication = NoRippleIndication(fg),
                                        enabled = enabled,
                                        role = Role.Button,
                                        onClick = {
                                            controller.sendOption(index)
                                        },
                                    )
                                    .padding(horizontal = ShinSpacing.md.dp, vertical = ShinSpacing.sm.dp)
                                    .testTag("question-option-$index"),
                                contentAlignment = Alignment.CenterStart,
                            ) {
                                Text(
                                    text = optionText,
                                    color = if (enabled || isSelected) fg else Color(palette.tertiary),
                                    style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.Medium),
                                )
                            }
                        }
                    }
                }

                // Custom reply input + Send button
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Box(
                        modifier = Modifier
                            .weight(1f)
                            .defaultMinSize(minHeight = ShinSpacing.androidTouch.dp)
                            .clip(controlShape)
                            .background(Color(palette.raised))
                            .border(0.5.dp, Color(palette.hairline), controlShape)
                            .padding(horizontal = ShinSpacing.md.dp, vertical = ShinSpacing.sm.dp),
                        contentAlignment = Alignment.CenterStart,
                    ) {
                        if (state.customReplyDraft.isEmpty()) {
                            Text(
                                text = stringResource(ShinStrings.NotifyQuestionReplyHint.resourceId),
                                color = Color(palette.tertiary),
                                style = MaterialTheme.typography.bodyMedium,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                        BasicTextField(
                            value = state.customReplyDraft,
                            onValueChange = { next ->
                                controller.updateDraft(next)
                            },
                            enabled = !state.sent && state.isAnswerable,
                            singleLine = true,
                            textStyle = MaterialTheme.typography.bodyMedium.copy(color = Color(palette.text)),
                            cursorBrush = SolidColor(Color(palette.text)),
                            modifier = Modifier
                                .fillMaxWidth()
                                .testTag("question-custom-reply-input"),
                        )
                    }
                    ShinPrimaryButton(
                        text = stringResource(ShinStrings.NotifyQuestionSend.resourceId),
                        onClick = {
                            controller.sendCustomReply()
                        },
                        enabled = state.isSendEnabled,
                        modifier = Modifier.testTag("question-custom-reply-send"),
                    )
                }
            }

            if (state.sent) {
                Text(
                    text = stringResource(ShinStrings.NotifyQuestionSent.resourceId),
                    color = Color(palette.secondary),
                    style = MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.Medium),
                    modifier = Modifier.testTag("question-sent-banner"),
                )
            } else if (state.availability == QuestionAvailability.SESSION_ENDED) {
                Text(
                    text = stringResource(ShinStrings.NotifyQuestionSessionEnded.resourceId),
                    color = Color(palette.danger),
                    style = MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.Medium),
                    modifier = Modifier.testTag("question-session-ended-banner"),
                )
            } else if (state.availability == QuestionAvailability.RECONNECT ||
                state.availability == QuestionAvailability.UNLOCK
            ) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .defaultMinSize(minHeight = ShinSpacing.androidTouch.dp)
                        .clip(controlShape)
                        .background(Color(palette.raised))
                        .border(0.5.dp, Color(palette.hairline), controlShape)
                        .clickable(
                            interactionSource = remember { MutableInteractionSource() },
                            indication = NoRippleIndication(Color(palette.text)),
                            role = Role.Button,
                            onClick = {
                                controller.connect()
                            },
                        )
                        .padding(horizontal = ShinSpacing.md.dp, vertical = ShinSpacing.sm.dp)
                        .testTag("question-reconnect-button"),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        text = stringResource(ShinStrings.ServerFailureRetry.resourceId),
                        color = Color(palette.text),
                        style = MaterialTheme.typography.labelLarge,
                    )
                }
            }

            // "Open terminal" escape hatch
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .defaultMinSize(minHeight = ShinSpacing.androidTouch.dp)
                    .clip(controlShape)
                    .background(Color(palette.raised))
                    .border(0.5.dp, Color(palette.hairline), controlShape)
                    .clickable(
                        interactionSource = remember { MutableInteractionSource() },
                        indication = NoRippleIndication(Color(palette.text)),
                        role = Role.Button,
                        onClick = onOpenTerminal,
                    )
                    .padding(horizontal = ShinSpacing.md.dp, vertical = ShinSpacing.sm.dp)
                    .testTag("question-open-terminal-button"),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    text = stringResource(ShinStrings.NotifyQuestionOpenTerminal.resourceId),
                    color = Color(palette.text),
                    style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.Medium),
                )
            }
        }
    }
}
