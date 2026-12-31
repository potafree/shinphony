package net.potafree.shinphony.feature.onboarding

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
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
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import net.potafree.shinphony.design.ShinRadius
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.NoRippleIndication
import net.potafree.shinphony.design.compose.ShinAdaptiveModalCard
import net.potafree.shinphony.design.compose.ShinBadge
import net.potafree.shinphony.design.compose.ShinBadgeTone
import net.potafree.shinphony.design.compose.ShinGroupedRow
import net.potafree.shinphony.design.compose.ShinGroupedSection
import net.potafree.shinphony.design.compose.ShinIcon
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinPrimaryButton
import net.potafree.shinphony.design.compose.ShinSecondaryButton
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.l10n.ShinStrings

/**
 * Inline monochrome connection failure diagnosis overlay (zero Material3 Dialog/Popup/ModalBottomSheet).
 * Matches iOS `server-connection-failure.png` with centered warning emblem, grouped info card,
 * and stacked recovery actions.
 */
@Composable
fun ConnectionFailureOverlay(
    diagnosis: ConnectionFailureDiagnosis,
    onRetry: () -> Unit,
    onEditServer: () -> Unit,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
    bookHingeLeftDp: Dp = 0.dp,
    bookHingeWidthDp: Dp = 0.dp,
) {
    val palette = ShinTheme.palette
    val isDark = ShinTheme.dark
    val isWarning = diagnosis.cause == ConnectionFailureCause.HOST_KEY_MISMATCH
    val accentColor = Color(if (isWarning) palette.warning else palette.danger)
    val badgeTone = if (isWarning) ShinBadgeTone.NeedsYou else ShinBadgeTone.Danger

    ShinAdaptiveModalCard(
        maxWidth = 440.dp,
        bookHingeLeftDp = bookHingeLeftDp,
        bookHingeWidthDp = bookHingeWidthDp,
        onDismiss = onDismiss,
        modifier = modifier.testTag("connection-failure-overlay"),
    ) {
        Column(
            modifier = Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(ShinSpacing.xl.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(ShinSpacing.lg.dp),
        ) {
            Column(
                modifier = Modifier.fillMaxWidth(),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp),
            ) {
                Box(
                    modifier = Modifier
                        .size(56.dp)
                        .clip(RoundedCornerShape(16.dp))
                        .background(accentColor.copy(alpha = if (isDark) 0.16f else 0.10f))
                        .border(0.5.dp, accentColor.copy(alpha = 0.28f), RoundedCornerShape(16.dp))
                        .testTag("connection-failure-icon"),
                    contentAlignment = Alignment.Center,
                ) {
                    ShinIcon(
                        imageVector = ShinIcons.Warning,
                        contentDescription = null,
                        tint = accentColor,
                        size = 28.dp,
                    )
                }

                Text(
                    text = stringResource(diagnosis.titleRes.resourceId),
                    color = Color(palette.text),
                    style = ShinTheme.typography.title2,
                    textAlign = TextAlign.Center,
                )

                Text(
                    text = stringResource(diagnosis.messageRes.resourceId),
                    color = Color(palette.secondary),
                    style = ShinTheme.typography.subheadline,
                    textAlign = TextAlign.Center,
                )
            }

            ShinGroupedSection(
                showBorder = !isDark,
                modifier = Modifier.testTag("connection-failure-info-card"),
            ) {
                if (diagnosis.serverName.isNotBlank()) {
                    ShinGroupedRow(
                        title = stringResource(ShinStrings.ServerName.resourceId),
                        value = diagnosis.serverName,
                        leadingIcon = ShinIcons.Computer,
                        showDivider = true,
                    )
                }
                ShinGroupedRow(
                    title = stringResource(ShinStrings.SettingsDiagnosticsTitle.resourceId),
                    leadingIcon = ShinIcons.Info,
                    trailingContent = {
                        ShinBadge(
                            text = diagnosis.detailCode,
                            tone = badgeTone,
                            leadingDot = true,
                        )
                    },
                    showDivider = false,
                )
            }

            Column(
                modifier = Modifier.fillMaxWidth(),
                verticalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp),
            ) {
                if (diagnosis.offersRetry) {
                    ShinPrimaryButton(
                        text = stringResource(ShinStrings.ServerFailureRetry.resourceId),
                        onClick = onRetry,
                        leadingIcon = ShinIcons.Refresh,
                        modifier = Modifier
                            .fillMaxWidth()
                            .testTag("connection-failure-retry"),
                    )
                }

                if (diagnosis.offersEditServer) {
                    ShinSecondaryButton(
                        text = stringResource(ShinStrings.ServerFailureEditServer.resourceId),
                        onClick = onEditServer,
                        leadingIcon = ShinIcons.Edit,
                        modifier = Modifier
                            .fillMaxWidth()
                            .testTag("connection-failure-edit"),
                    )
                }

                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .defaultMinSize(minHeight = ShinSpacing.androidTouch.dp)
                        .clip(RoundedCornerShape(ShinRadius.control.dp))
                        .clickable(
                            interactionSource = remember { MutableInteractionSource() },
                            indication = NoRippleIndication(Color(palette.secondary)),
                            role = Role.Button,
                            onClick = onDismiss,
                        )
                        .testTag("connection-failure-dismiss"),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        text = stringResource(ShinStrings.TerminalClose.resourceId),
                        color = Color(palette.secondary),
                        style = ShinTheme.typography.buttonLabel,
                    )
                }
            }
        }
    }
}
