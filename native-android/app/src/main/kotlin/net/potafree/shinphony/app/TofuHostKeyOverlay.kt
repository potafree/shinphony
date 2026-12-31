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
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import net.potafree.shinphony.design.ShinRadius
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.NoRippleIndication
import net.potafree.shinphony.design.compose.ShinAdaptiveModalCard
import net.potafree.shinphony.design.compose.ShinPrimaryButton
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.l10n.ShinStrings

/**
 * In-window monochrome TOFU Host Key verification overlay (`DESIGN.md` D3 + Carbon P0-3).
 * Renders inside the main Activity Window via [ShinAdaptiveModalCard] (Book-hinge clear),
 * NEVER a `Dialog`, `AlertDialog`, or `Popup`.
 */
@Composable
fun TofuHostKeyOverlay(
    prompt: PendingTofuPrompt,
    onTrust: () -> Unit,
    onReject: () -> Unit,
    modifier: Modifier = Modifier,
    bookHingeLeftDp: Dp = 0.dp,
    bookHingeWidthDp: Dp = 0.dp,
) {
    val palette = ShinTheme.palette
    val isMismatch = prompt is PendingTofuPrompt.HostKeyMismatch

    val hostDisplay = if (prompt.hostKey.port == 22) {
        prompt.hostKey.host
    } else {
        "${prompt.hostKey.host}:${prompt.hostKey.port}"
    }

    ShinAdaptiveModalCard(
        maxWidth = 440.dp,
        cornerRadius = ShinRadius.card.dp,
        bookHingeLeftDp = bookHingeLeftDp,
        bookHingeWidthDp = bookHingeWidthDp,
        onDismiss = onReject,
        modifier = modifier.testTag("tofu-host-key-overlay"),
        cardModifier = Modifier
            .testTag("tofu-host-key-card")
            .then(
                if (isMismatch) {
                    Modifier.border(1.dp, Color(palette.danger), RoundedCornerShape(ShinRadius.card.dp))
                } else {
                    Modifier
                },
            ),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .background(Color(palette.surface))
                .padding(ShinSpacing.lg.dp),
            verticalArrangement = Arrangement.spacedBy(ShinSpacing.md.dp),
        ) {
            when (prompt) {
                is PendingTofuPrompt.UnknownHost -> {
                    Text(
                        text = stringResource(ShinStrings.TofuUnknownTitle.resourceId),
                        color = Color(palette.text),
                        style = MaterialTheme.typography.titleLarge,
                        modifier = Modifier.testTag("tofu-unknown-title"),
                    )
                    Text(
                        text = stringResource(
                            ShinStrings.TofuUnknownMessage.resourceId,
                            hostDisplay,
                            prompt.hostKey.fingerprintSha256,
                        ),
                        color = Color(palette.secondary),
                        style = MaterialTheme.typography.bodyMedium,
                    )
                    val keyTypeLabel = prompt.hostKey.keyType
                    if (keyTypeLabel.isNotBlank()) {
                        Text(
                            text = keyTypeLabel,
                            color = Color(palette.tertiary),
                            style = MaterialTheme.typography.labelMedium.copy(fontFamily = FontFamily.Monospace),
                        )
                    }
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.End,
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Box(
                            modifier = Modifier
                                .testTag("tofu-reject-button")
                                .defaultMinSize(
                                    minWidth = ShinSpacing.androidTouch.dp,
                                    minHeight = ShinSpacing.androidTouch.dp,
                                )
                                .clip(RoundedCornerShape(ShinRadius.control.dp))
                                .clickable(
                                    interactionSource = remember { MutableInteractionSource() },
                                    indication = NoRippleIndication(Color(palette.text)),
                                    role = Role.Button,
                                    onClick = onReject,
                                )
                                .padding(horizontal = ShinSpacing.md.dp, vertical = ShinSpacing.sm.dp),
                            contentAlignment = Alignment.Center,
                        ) {
                            Text(
                                text = stringResource(ShinStrings.TofuReject.resourceId),
                                color = Color(palette.secondary),
                                style = MaterialTheme.typography.labelLarge,
                            )
                        }
                        ShinPrimaryButton(
                            text = stringResource(ShinStrings.TofuTrustHost.resourceId),
                            onClick = onTrust,
                            modifier = Modifier
                                .padding(start = ShinSpacing.sm.dp)
                                .testTag("tofu-trust-button"),
                        )
                    }
                }

                is PendingTofuPrompt.HostKeyMismatch -> {
                    Text(
                        text = stringResource(ShinStrings.TofuMismatchTitle.resourceId),
                        color = Color(palette.danger),
                        style = MaterialTheme.typography.titleLarge,
                        modifier = Modifier.testTag("tofu-mismatch-title"),
                    )
                    Text(
                        text = stringResource(
                            ShinStrings.TofuMismatchMessage.resourceId,
                            hostDisplay,
                        ),
                        color = Color(palette.secondary),
                        style = MaterialTheme.typography.bodyMedium,
                    )
                    val fingerprintLines = "${prompt.expected.fingerprintSha256}\n${prompt.hostKey.fingerprintSha256}"
                    Text(
                        text = fingerprintLines,
                        color = Color(palette.text),
                        style = MaterialTheme.typography.labelMedium.copy(fontFamily = FontFamily.Monospace),
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(ShinRadius.control.dp))
                            .background(Color(palette.raised))
                            .padding(ShinSpacing.sm.dp),
                    )
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.End,
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        ShinPrimaryButton(
                            text = stringResource(ShinStrings.TofuReject.resourceId),
                            onClick = onReject,
                            modifier = Modifier.testTag("tofu-mismatch-dismiss"),
                        )
                    }
                }
            }
        }
    }
}
