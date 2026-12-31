package net.potafree.shinphony.feature.terminal.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import net.potafree.shinphony.core.models.terminal.CopyMode
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.NoRippleIndication
import net.potafree.shinphony.design.compose.ShinIcon
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.l10n.ShinStrings

/**
 * In-window non-focusable monochrome pill bar for terminal selection actions.
 * Rendered inside the Activity window (never a Popup or Dialog window).
 */
@Composable
fun SelectionActionOverlay(
    onCopyMode: (CopyMode) -> Unit,
    onReadMessage: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    val pillShape = CircleShape
    val barBg = Color(if (ShinTheme.dark) palette.groupedCard else palette.surface)

    Row(
        modifier = modifier
            .testTag("terminal-selection-action-bar")
            .shadow(elevation = 4.dp, shape = pillShape, clip = false)
            .clip(pillShape)
            .background(barBg)
            .border(0.5.dp, Color(palette.border), pillShape)
            .horizontalScroll(rememberScrollState())
            .padding(horizontal = 4.dp, vertical = 3.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(2.dp),
    ) {
        SelectionActionPillButton(
            text = stringResource(ShinStrings.TerminalSelectionCopy.resourceId),
            icon = ShinIcons.Copy,
            testTag = "selection-action-copy",
            onClick = { onCopyMode(CopyMode.COPY) },
        )
        OverlayHairlineDivider()
        SelectionActionPillButton(
            text = stringResource(ShinStrings.TerminalSelectionCopyOneLine.resourceId),
            icon = null,
            testTag = "selection-action-copy-one-line",
            onClick = { onCopyMode(CopyMode.COPY_AS_ONE_LINE) },
        )
        OverlayHairlineDivider()
        SelectionActionPillButton(
            text = stringResource(ShinStrings.TerminalSelectionCleanCopy.resourceId),
            icon = ShinIcons.Sparkle,
            testTag = "selection-action-clean-copy",
            onClick = { onCopyMode(CopyMode.CLEAN_UP_AND_COPY) },
        )
        OverlayHairlineDivider()
        SelectionActionPillButton(
            text = stringResource(ShinStrings.TerminalSelectionReadMessage.resourceId),
            icon = ShinIcons.MessageSquare,
            testTag = "selection-action-read-message",
            onClick = onReadMessage,
        )
    }
}

@Composable
private fun SelectionActionPillButton(
    text: String,
    icon: ImageVector?,
    testTag: String,
    onClick: () -> Unit,
) {
    val palette = ShinTheme.palette
    val fg = Color(palette.text)
    Row(
        modifier = Modifier
            .testTag(testTag)
            .defaultMinSize(minHeight = 36.dp)
            .clip(CircleShape)
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = NoRippleIndication(fg),
                role = Role.Button,
                onClick = onClick,
            )
            .padding(horizontal = ShinSpacing.md.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        if (icon != null) {
            ShinIcon(
                imageVector = icon,
                contentDescription = null,
                tint = fg,
                size = 14.dp,
            )
        }
        Text(
            text = text,
            color = fg,
            style = ShinTheme.typography.footnote.copy(fontWeight = FontWeight.Medium),
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
private fun OverlayHairlineDivider() {
    Box(
        Modifier
            .width(0.5.dp)
            .height(18.dp)
            .background(Color(ShinTheme.palette.hairline)),
    )
}
