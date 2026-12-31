package net.potafree.shinphony.app

import androidx.compose.foundation.background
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
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import net.potafree.shinphony.design.ShinRadius
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.NoRippleIndication
import net.potafree.shinphony.design.compose.ShinAdaptiveModalCard
import net.potafree.shinphony.design.compose.ShinPrimaryButton
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.l10n.ShinStrings
import net.potafree.shinphony.platform.push.NotificationPermissionPrimerModel

/**
 * In-window monochrome pre-permission primer for Android 13+ `POST_NOTIFICATIONS` (`DESIGN.md` D3).
 * Driven by [NotificationPermissionPrimerModel] from `:platform:push`.
 * Renders inside the Activity Window via [ShinAdaptiveModalCard] (Book-hinge clear),
 * NEVER a `Dialog`, `AlertDialog`, or `Popup`.
 */
@Composable
fun NotificationPermissionPromptOverlay(
    model: NotificationPermissionPrimerModel,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
    bookHingeLeftDp: Dp = 0.dp,
    bookHingeWidthDp: Dp = 0.dp,
) {
    val palette = ShinTheme.palette
    val controlShape = RoundedCornerShape(ShinRadius.control.dp)

    ShinAdaptiveModalCard(
        maxWidth = 440.dp,
        cornerRadius = ShinRadius.card.dp,
        bookHingeLeftDp = bookHingeLeftDp,
        bookHingeWidthDp = bookHingeWidthDp,
        onDismiss = {
            model.onLaterTapped()
            onDismiss()
        },
        modifier = modifier.testTag("notification-permission-primer-overlay"),
        cardModifier = Modifier.testTag("notification-permission-primer-card"),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .background(Color(palette.surface))
                .padding(ShinSpacing.lg.dp),
            verticalArrangement = Arrangement.spacedBy(ShinSpacing.md.dp),
        ) {
            Text(
                text = stringResource(ShinStrings.NotifyPermissionTitle.resourceId),
                color = Color(palette.text),
                style = MaterialTheme.typography.titleLarge,
                modifier = Modifier.testTag("notification-primer-title"),
            )
            Text(
                text = stringResource(ShinStrings.NotifyPermissionBody.resourceId),
                color = Color(palette.secondary),
                style = MaterialTheme.typography.bodyMedium,
                modifier = Modifier.testTag("notification-primer-body"),
            )
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.End,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Box(
                    modifier = Modifier
                        .testTag("notification-primer-later")
                        .defaultMinSize(
                            minWidth = ShinSpacing.androidTouch.dp,
                            minHeight = ShinSpacing.androidTouch.dp,
                        )
                        .clip(controlShape)
                        .clickable(
                            interactionSource = remember { MutableInteractionSource() },
                            indication = NoRippleIndication(Color(palette.secondary)),
                            role = Role.Button,
                            onClick = {
                                model.onLaterTapped()
                                onDismiss()
                            },
                        )
                        .padding(horizontal = ShinSpacing.md.dp, vertical = ShinSpacing.sm.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        text = stringResource(ShinStrings.NotifyPermissionNotNow.resourceId),
                        color = Color(palette.secondary),
                        style = MaterialTheme.typography.labelLarge,
                    )
                }
                ShinPrimaryButton(
                    text = stringResource(ShinStrings.NotifyPermissionAllow.resourceId),
                    onClick = {
                        model.onAllowTapped()
                        onDismiss()
                    },
                    modifier = Modifier
                        .padding(start = ShinSpacing.sm.dp)
                        .testTag("notification-primer-allow"),
                )
            }
        }
    }
}
