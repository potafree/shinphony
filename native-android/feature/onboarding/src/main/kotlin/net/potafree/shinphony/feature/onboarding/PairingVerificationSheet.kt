package net.potafree.shinphony.feature.onboarding

import android.content.ClipData
import android.content.ClipboardManager
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import net.potafree.shinphony.core.pairing.PairingStage
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.ShinActionPill
import net.potafree.shinphony.design.compose.ShinAdaptiveModalCard
import net.potafree.shinphony.design.compose.ShinGroupedRow
import net.potafree.shinphony.design.compose.ShinGroupedSection
import net.potafree.shinphony.design.compose.ShinIconButton
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinPrimaryButton
import net.potafree.shinphony.design.compose.ShinSecondaryButton
import net.potafree.shinphony.design.compose.ShinSheetHeader
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.l10n.ShinStrings

/**
 * In-window monochrome SAS verification sheet (zero child Dialog/Popup windows).
 * Matches iOS `onboarding-pairing-confirm.png` with `ShinSheetHeader`, grouped host rows,
 * copyable SSH host fingerprint card, and prominent 6-digit tabular confirmation code.
 */
@Composable
fun PairingVerificationSheet(
    stage: PairingStage.VerifySas,
    onConfirm: () -> Unit,
    onRetry: () -> Unit,
    onCancel: () -> Unit,
    modifier: Modifier = Modifier,
    bookHingeLeftDp: Dp = 0.dp,
    bookHingeWidthDp: Dp = 0.dp,
) {
    val context = LocalContext.current
    val palette = ShinTheme.palette
    val isDark = ShinTheme.dark
    val formattedSas = if (stage.code6Digits.length == 6) {
        "${stage.code6Digits.substring(0, 3)} ${stage.code6Digits.substring(3, 6)}"
    } else {
        stage.code6Digits
    }
    var fingerprintCopied by remember { mutableStateOf(false) }

    ShinAdaptiveModalCard(
        maxWidth = 520.dp,
        bookHingeLeftDp = bookHingeLeftDp,
        bookHingeWidthDp = bookHingeWidthDp,
        onDismiss = onCancel,
        modifier = modifier.testTag("pairing-sas-overlay"),
        cardModifier = Modifier.testTag("pairing-sas-sheet"),
    ) {
        ShinSheetHeader(
            title = stringResource(ShinStrings.OnboardingSasTitle.resourceId),
            showHandle = true,
            showBottomHairline = true,
            trailingAction = {
                ShinActionPill(
                    label = stringResource(ShinStrings.TerminalCancel.resourceId),
                    onClick = onCancel,
                    modifier = Modifier.testTag("sas-cancel-button"),
                )
            },
            modifier = Modifier.testTag("sas-sheet-header"),
        )

        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = ShinSpacing.lg.dp, vertical = ShinSpacing.lg.dp),
            verticalArrangement = Arrangement.spacedBy(ShinSpacing.lg.dp),
        ) {
            ShinGroupedSection(
                header = stringResource(ShinStrings.HomeComputers.resourceId),
                showBorder = !isDark,
                modifier = Modifier.testTag("sas-host-section"),
            ) {
                ShinGroupedRow(
                    title = stringResource(ShinStrings.ServerName.resourceId),
                    value = stage.hostSummary.name,
                    leadingIcon = ShinIcons.Computer,
                    showDivider = true,
                )
                ShinGroupedRow(
                    title = stringResource(ShinStrings.OnboardingHostAddress.resourceId),
                    value = "${stage.hostSummary.address}:${stage.hostSummary.port}",
                    leadingIcon = ShinIcons.Globe,
                    showDivider = true,
                )
                ShinGroupedRow(
                    title = stringResource(ShinStrings.ServerUsername.resourceId),
                    value = stage.hostSummary.username,
                    leadingIcon = ShinIcons.Key,
                    showDivider = false,
                )
            }

            ShinGroupedSection(
                header = stringResource(ShinStrings.SettingsSshKeyFingerprint.resourceId),
                showBorder = !isDark,
            ) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(start = ShinSpacing.lg.dp, end = 6.dp, top = 8.dp, bottom = 8.dp),
                    horizontalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        text = stage.hostSummary.primaryFingerprint,
                        color = Color(palette.text),
                        style = ShinTheme.typography.monoMeta,
                        modifier = Modifier.weight(1f),
                    )
                    ShinIconButton(
                        icon = if (fingerprintCopied) ShinIcons.Check else ShinIcons.Copy,
                        contentDescription = stringResource(ShinStrings.SettingsKnownHostsCopyFp.resourceId),
                        onClick = {
                            val clipboard = context.getSystemService(ClipboardManager::class.java)
                            clipboard?.setPrimaryClip(
                                ClipData.newPlainText("ssh-fingerprint", stage.hostSummary.primaryFingerprint),
                            )
                            fingerprintCopied = true
                        },
                        tint = Color(if (fingerprintCopied) palette.live else palette.text),
                        elevated = true,
                        modifier = Modifier.testTag("sas-fingerprint-copy"),
                    )
                }
            }

            ShinGroupedSection(
                footer = stringResource(ShinStrings.OnboardingSasHint.resourceId),
                showBorder = !isDark,
            ) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(vertical = ShinSpacing.xl.dp, horizontal = ShinSpacing.lg.dp)
                        .testTag("sas-code-display"),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        text = formattedSas,
                        color = Color(palette.text),
                        fontFamily = FontFamily.Monospace,
                        fontWeight = FontWeight.Bold,
                        fontSize = 34.sp,
                        letterSpacing = 5.sp,
                        textAlign = TextAlign.Center,
                    )
                }
            }

            Column(
                modifier = Modifier.fillMaxWidth(),
                verticalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp),
            ) {
                ShinPrimaryButton(
                    text = stringResource(ShinStrings.OnboardingSasConfirm.resourceId),
                    onClick = onConfirm,
                    leadingIcon = ShinIcons.Check,
                    modifier = Modifier
                        .fillMaxWidth()
                        .testTag("sas-confirm-button"),
                )
                ShinSecondaryButton(
                    text = stringResource(ShinStrings.OnboardingPairingRetry.resourceId),
                    onClick = onRetry,
                    leadingIcon = ShinIcons.Refresh,
                    modifier = Modifier
                        .fillMaxWidth()
                        .testTag("sas-retry-button"),
                )
            }
        }
    }
}
