package net.potafree.shinphony.design.compose

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import net.potafree.shinphony.design.ShinRadius
import net.potafree.shinphony.design.ShinSpacing

/** Crisp 0.5dp horizontal divider matching iOS hairline semantics. */
@Composable
fun ShinHairline(
    modifier: Modifier = Modifier,
    startIndent: Dp = 0.dp,
    color: Color = Color(ShinTheme.palette.hairline),
) {
    Box(
        modifier = modifier
            .fillMaxWidth()
            .padding(start = startIndent)
            .height(0.5.dp)
            .background(color),
    )
}

/**
 * Exact iOS inset-grouped list card: #FFFFFF on #F5F5F5 in Light, #1F1F1F on #141414 in Dark,
 * 14dp corner radius, optional section header above and footnote footer below.
 */
@Composable
fun ShinGroupedSection(
    modifier: Modifier = Modifier,
    header: String? = null,
    footer: String? = null,
    showBorder: Boolean = false,
    containerColor: Color = Color(ShinTheme.palette.groupedCard),
    content: @Composable ColumnScope.() -> Unit,
) {
    val palette = ShinTheme.palette
    val shape = RoundedCornerShape(ShinRadius.groupedCard.dp)
    val borderMod = if (showBorder) Modifier.border(0.5.dp, Color(palette.hairline), shape) else Modifier

    Column(modifier = modifier.fillMaxWidth()) {
        if (header != null) {
            Text(
                text = header,
                color = Color(palette.secondary),
                style = ShinTheme.typography.sectionHeader,
                modifier = Modifier.padding(start = ShinSpacing.lg.dp, end = ShinSpacing.lg.dp, bottom = 6.dp),
            )
        }
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .clip(shape)
                .background(containerColor)
                .then(borderMod),
            content = content,
        )
        if (footer != null) {
            Text(
                text = footer,
                color = Color(palette.tertiary),
                style = ShinTheme.typography.footnote,
                modifier = Modifier.padding(start = ShinSpacing.lg.dp, end = ShinSpacing.lg.dp, top = 6.dp),
            )
        }
    }
}

/**
 * Inset-grouped list row matching iOS ShinRows: >=48dp touch target, optional leading icon
 * (clean tint or subtle 28dp rounded badge), primary title + optional subtitle, right-aligned
 * secondary value + optional ChevronRight, and 0.5dp inset divider aligned with the label.
 */
@Composable
fun ShinGroupedRow(
    title: String,
    modifier: Modifier = Modifier,
    subtitle: String? = null,
    value: String? = null,
    leadingIcon: ImageVector? = null,
    leadingIconInBadge: Boolean = false,
    leadingIconTint: Color = Color(ShinTheme.palette.text),
    leadingContent: (@Composable () -> Unit)? = null,
    trailingContent: (@Composable () -> Unit)? = null,
    showChevron: Boolean = false,
    showDivider: Boolean = false,
    destructive: Boolean = false,
    enabled: Boolean = true,
    onClick: (() -> Unit)? = null,
) {
    val palette = ShinTheme.palette
    val effectiveChevron = showChevron || (onClick != null && trailingContent == null && !destructive)
    val titleColor = when {
        !enabled -> Color(palette.tertiary)
        destructive -> Color(palette.danger)
        else -> Color(palette.text)
    }
    val subtitleColor = Color(if (enabled) palette.secondary else palette.tertiary)
    val resolvedIconTint = when {
        !enabled -> Color(palette.tertiary)
        destructive -> Color(palette.danger)
        else -> leadingIconTint
    }
    val dividerIndent = when {
        leadingIcon != null && leadingIconInBadge -> 56.dp
        leadingContent != null -> 56.dp
        leadingIcon != null -> 46.dp
        else -> ShinSpacing.lg.dp
    }
    val clickModifier = if (onClick != null) {
        Modifier.clickable(
            interactionSource = remember { MutableInteractionSource() },
            indication = NoRippleIndication(Color(palette.text)),
            enabled = enabled,
            role = Role.Button,
            onClick = onClick,
        )
    } else {
        Modifier
    }

    Column(modifier = modifier.fillMaxWidth()) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .defaultMinSize(minHeight = ShinSpacing.androidTouch.dp)
                .then(clickModifier)
                .padding(horizontal = ShinSpacing.lg.dp, vertical = 10.dp),
            horizontalArrangement = Arrangement.spacedBy(ShinSpacing.md.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (leadingContent != null) {
                Box(
                    modifier = Modifier.size(28.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    leadingContent()
                }
            } else if (leadingIcon != null) {
                if (leadingIconInBadge) {
                    Box(
                        modifier = Modifier
                            .size(28.dp)
                            .clip(RoundedCornerShape(ShinRadius.badge.dp))
                            .background(Color(palette.pillBackground)),
                        contentAlignment = Alignment.Center,
                    ) {
                        ShinIcon(
                            imageVector = leadingIcon,
                            contentDescription = null,
                            tint = resolvedIconTint,
                            size = 16.dp,
                        )
                    }
                } else {
                    ShinIcon(
                        imageVector = leadingIcon,
                        contentDescription = null,
                        tint = resolvedIconTint,
                        size = 18.dp,
                    )
                }
            }

            Column(
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                Text(
                    text = title,
                    color = titleColor,
                    style = ShinTheme.typography.rowTitle,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
                if (subtitle != null) {
                    Text(
                        text = subtitle,
                        color = subtitleColor,
                        style = ShinTheme.typography.rowSubtitle,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }

            if (value != null) {
                Text(
                    text = value,
                    color = Color(palette.secondary),
                    style = ShinTheme.typography.subheadline,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    textAlign = TextAlign.End,
                    modifier = Modifier.widthIn(max = 156.dp),
                )
            }

            if (trailingContent != null) {
                trailingContent()
            }

            if (effectiveChevron) {
                ShinIcon(
                    imageVector = ShinIcons.ChevronRight,
                    contentDescription = null,
                    tint = Color(palette.tertiary),
                    size = 16.dp,
                )
            }
        }
        if (showDivider) {
            ShinHairline(startIndent = dividerIndent)
        }
    }
}
