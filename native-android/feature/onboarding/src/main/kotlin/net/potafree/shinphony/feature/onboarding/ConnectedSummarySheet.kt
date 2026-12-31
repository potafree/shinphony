package net.potafree.shinphony.feature.onboarding

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import net.potafree.shinphony.core.models.server.ServerProfile
import net.potafree.shinphony.core.models.server.SshAuthMethod
import net.potafree.shinphony.design.compose.ShinAdaptiveModalCard
import net.potafree.shinphony.design.compose.ShinBadge
import net.potafree.shinphony.design.compose.ShinGroupedSection
import net.potafree.shinphony.design.compose.ShinIcon
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinPrimaryButton
import net.potafree.shinphony.design.compose.ShinSecondaryButton
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.l10n.ShinStrings

@Composable
fun ConnectedSummarySheet(
    server: ServerProfile,
    pushEnabled: Boolean,
    onEnablePush: () -> Unit,
    onOpenTerminal: () -> Unit,
    onDone: () -> Unit,
    modifier: Modifier = Modifier,
    bookHingeLeftDp: Dp = 0.dp,
    bookHingeWidthDp: Dp = 0.dp,
) {
    val palette = ShinTheme.palette
    val auth = when (server.authMethod) {
        SshAuthMethod.PASSWORD -> ShinStrings.ServerAuthPassword
        SshAuthMethod.PRIVATE_KEY -> ShinStrings.ServerAuthPrivateKey
        SshAuthMethod.DEVICE_KEY -> ShinStrings.ServerAuthDeviceKey
    }
    ShinAdaptiveModalCard(
        bookHingeLeftDp = bookHingeLeftDp,
        bookHingeWidthDp = bookHingeWidthDp,
        onDismiss = onDone,
        modifier = modifier,
        cardModifier = Modifier.testTag("connected-summary-sheet"),
    ) {
        OnboardingSummaryHeader(title = stringResource(ShinStrings.ConnectedSheetTitle.resourceId))
        Column(
            modifier = Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState()).padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(24.dp),
        ) {
            Column(
                modifier = Modifier.fillMaxWidth().padding(vertical = 8.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Box(
                    Modifier.size(64.dp).background(Color(palette.accent), CircleShape),
                    contentAlignment = Alignment.Center,
                ) {
                    ShinIcon(ShinIcons.Check, contentDescription = null, tint = Color(palette.onAccent), size = 32.dp)
                }
                Text(server.name, style = ShinTheme.typography.headline, color = Color(palette.text), textAlign = TextAlign.Center)
                Text(server.address, style = ShinTheme.typography.monoMeta, color = Color(palette.secondary), textAlign = TextAlign.Center)
                ShinBadge(text = stringResource(auth.resourceId))
                Text(
                    stringResource(ShinStrings.ConnectedSheetSubtitle.resourceId),
                    style = ShinTheme.typography.subheadline,
                    color = Color(palette.secondary),
                    textAlign = TextAlign.Center,
                )
            }
            ShinGroupedSection(showBorder = !ShinTheme.dark) {
                Row(
                    Modifier.fillMaxWidth().padding(16.dp),
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    ShinIcon(ShinIcons.Bell, contentDescription = null)
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Text(
                            stringResource(ShinStrings.ConnectedSheetPushTitle.resourceId),
                            color = Color(palette.text),
                            style = ShinTheme.typography.rowTitle,
                        )
                        Text(
                            stringResource(ShinStrings.ConnectedSheetPushBody.resourceId),
                            color = Color(palette.secondary),
                            style = ShinTheme.typography.subheadline,
                        )
                    }
                }
                Box(Modifier.fillMaxWidth().padding(start = 12.dp, end = 12.dp, bottom = 12.dp)) {
                    if (pushEnabled) {
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                            ShinIcon(ShinIcons.Check, contentDescription = null, tint = Color(palette.text))
                            ShinBadge(text = stringResource(ShinStrings.ConnectedSheetPushEnabled.resourceId))
                        }
                    } else {
                        ShinSecondaryButton(
                            text = stringResource(ShinStrings.ConnectedSheetEnablePush.resourceId),
                            onClick = onEnablePush,
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                }
            }
        }
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            ShinPrimaryButton(
                text = stringResource(ShinStrings.ConnectedSheetOpenTerminal.resourceId),
                onClick = onOpenTerminal,
                modifier = Modifier.fillMaxWidth(),
            )
            ShinSecondaryButton(
                text = stringResource(ShinStrings.ConnectedSheetDone.resourceId),
                onClick = onDone,
                modifier = Modifier.fillMaxWidth(),
            )
        }
    }
}
