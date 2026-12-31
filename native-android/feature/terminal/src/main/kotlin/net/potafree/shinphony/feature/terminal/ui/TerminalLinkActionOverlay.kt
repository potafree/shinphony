package net.potafree.shinphony.feature.terminal.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import net.potafree.shinphony.design.ShinRadius
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.ShinIcon
import net.potafree.shinphony.design.compose.ShinIconButton
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinPrimaryButton
import net.potafree.shinphony.design.compose.ShinSecondaryButton
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.feature.terminal.links.TerminalLink
import net.potafree.shinphony.l10n.ShinStrings

/**
 * In-window monochrome action card anchored above the KeyBar when a user taps
 * a URL or file path in the terminal buffer. Never creates a Popup or Dialog window.
 */
@Composable
fun TerminalLinkActionOverlay(
    link: TerminalLink,
    onOpenUrl: (TerminalLink) -> Unit,
    onOpenFile: (TerminalLink) -> Unit,
    onCopyLink: (TerminalLink) -> Unit,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
    adaptiveModal: Boolean = false,
) {
    val palette = ShinTheme.palette
    val cardShape = RoundedCornerShape(if (adaptiveModal) 20.dp else ShinRadius.card.dp)
    val previewShape = RoundedCornerShape(ShinRadius.control.dp)
    val cardBg = Color(if (ShinTheme.dark) palette.groupedCard else palette.surface)
    val previewBg = Color(palette.pillBackground)
    val cardBorderColor = Color(if (adaptiveModal) palette.hairline else palette.border)

    Column(
        modifier = modifier
            .fillMaxWidth()
            .shadow(elevation = 6.dp, shape = cardShape, clip = false)
            .clip(cardShape)
            .background(cardBg)
            .border(0.5.dp, cardBorderColor, cardShape)
            .padding(ShinSpacing.md.dp)
            .testTag("terminal-link-action-overlay"),
        verticalArrangement = Arrangement.spacedBy(ShinSpacing.md.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp),
        ) {
            Row(
                modifier = Modifier
                    .weight(1f)
                    .clip(previewShape)
                    .background(previewBg)
                    .border(0.5.dp, Color(palette.hairline), previewShape)
                    .padding(horizontal = ShinSpacing.md.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp),
            ) {
                ShinIcon(
                    imageVector = if (link.isFileLink) ShinIcons.FileText else ShinIcons.Link,
                    contentDescription = null,
                    tint = Color(palette.secondary),
                    size = 16.dp,
                )
                Text(
                    text = link.text,
                    color = Color(palette.text),
                    style = ShinTheme.typography.monoMeta.copy(fontFamily = FontFamily.Monospace),
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }

            ShinIconButton(
                icon = ShinIcons.Close,
                contentDescription = stringResource(ShinStrings.TerminalClose.resourceId),
                onClick = onDismiss,
                elevated = true,
                iconSize = 15.dp,
                modifier = Modifier.testTag("link-action-dismiss"),
            )
        }

        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            val primaryText = if (link.isFileLink) {
                stringResource(ShinStrings.TerminalLinkOpenFile.resourceId)
            } else {
                stringResource(ShinStrings.TerminalLinkOpen.resourceId)
            }
            val primaryTag = if (link.isFileLink) "link-action-open-file" else "link-action-open-url"
            val primaryIcon = if (link.isFileLink) ShinIcons.FileText else ShinIcons.Globe

            ShinPrimaryButton(
                text = primaryText,
                leadingIcon = primaryIcon,
                onClick = {
                    if (link.isFileLink) onOpenFile(link) else onOpenUrl(link)
                },
                modifier = Modifier
                    .weight(1f)
                    .testTag(primaryTag),
            )

            ShinSecondaryButton(
                text = stringResource(ShinStrings.TerminalLinkCopy.resourceId),
                leadingIcon = ShinIcons.Copy,
                onClick = { onCopyLink(link) },
                modifier = Modifier
                    .weight(1f)
                    .testTag("link-action-copy"),
            )
        }
    }
}
