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
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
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
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import net.potafree.shinphony.design.ShinRadius
import net.potafree.shinphony.design.ShinSpacing

/**
 * Clean iOS-grade top bar respecting Android edge-to-edge safe insets and 48dp touch targets.
 */
@Composable
fun ShinTopBar(
    title: String,
    modifier: Modifier = Modifier,
    subtitle: String? = null,
    statusTone: ShinStatusTone? = null,
    onBackClick: (() -> Unit)? = null,
    backContentDescription: String? = null,
    leadingAction: (@Composable () -> Unit)? = null,
    trailingActions: @Composable RowScope.() -> Unit = {},
    showBottomHairline: Boolean = true,
    containerColor: Color = Color(ShinTheme.palette.background),
    windowInsets: WindowInsets = WindowInsets.statusBars,
) {
    val palette = ShinTheme.palette
    val hasLeading = leadingAction != null || onBackClick != null

    Column(
        modifier = modifier
            .fillMaxWidth()
            .background(containerColor)
            .windowInsetsPadding(windowInsets),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .defaultMinSize(minHeight = 56.dp)
                .padding(
                    start = if (hasLeading) 6.dp else ShinSpacing.lg.dp,
                    end = 6.dp,
                    top = 4.dp,
                    bottom = 4.dp,
                ),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            if (leadingAction != null) {
                leadingAction()
            } else if (onBackClick != null) {
                ShinIconButton(
                    icon = ShinIcons.Back,
                    contentDescription = backContentDescription,
                    onClick = onBackClick,
                    elevated = true,
                )
            }

            Column(
                modifier = Modifier
                    .weight(1f)
                    .padding(horizontal = 4.dp),
                verticalArrangement = Arrangement.spacedBy(1.dp),
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    if (statusTone != null) {
                        ShinStatusDot(tone = statusTone, size = 7.dp)
                    }
                    Text(
                        text = title,
                        color = Color(palette.text),
                        style = if (subtitle == null) ShinTheme.typography.screenTitle else ShinTheme.typography.headline,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                if (subtitle != null) {
                    Text(
                        text = subtitle,
                        color = Color(palette.secondary),
                        style = ShinTheme.typography.monoMeta,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }

            Row(
                verticalAlignment = Alignment.CenterVertically,
                content = trailingActions,
            )
        }
        if (showBottomHairline) {
            ShinHairline()
        }
    }
}

/**
 * Centered 36x4dp subtle drag handle pill + iOS-proportioned header row with compact rounded pill
 * Cancel/Close button on left, centered SemiBold title, and optional right action button.
 */
@Composable
fun ShinSheetHeader(
    title: String,
    modifier: Modifier = Modifier,
    dismissLabel: String? = null,
    dismissContentDescription: String? = null,
    onDismiss: (() -> Unit)? = null,
    actionLabel: String? = null,
    onAction: (() -> Unit)? = null,
    actionEnabled: Boolean = true,
    trailingAction: (@Composable () -> Unit)? = null,
    showHandle: Boolean = true,
    showBottomHairline: Boolean = true,
) {
    val palette = ShinTheme.palette
    Column(modifier = modifier.fillMaxWidth()) {
        if (showHandle) {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(top = 6.dp, bottom = 0.dp),
                contentAlignment = Alignment.Center,
            ) {
                Box(
                    modifier = Modifier
                        .size(width = 36.dp, height = 4.dp)
                        .clip(CircleShape)
                        .background(Color(palette.tertiary).copy(alpha = 0.36f)),
                )
            }
        }
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .defaultMinSize(minHeight = ShinSpacing.androidTouch.dp)
                .padding(horizontal = ShinSpacing.md.dp),
        ) {
            if (onDismiss != null) {
                Box(modifier = Modifier.align(Alignment.CenterStart)) {
                    if (dismissLabel != null) {
                        ShinActionPill(
                            label = dismissLabel,
                            onClick = onDismiss,
                        )
                    } else {
                        ShinIconButton(
                            icon = ShinIcons.Close,
                            contentDescription = dismissContentDescription,
                            onClick = onDismiss,
                            elevated = true,
                            iconSize = 16.dp,
                        )
                    }
                }
            }

            Text(
                text = title,
                color = Color(palette.text),
                style = ShinTheme.typography.headline,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                textAlign = TextAlign.Center,
                modifier = Modifier
                    .align(Alignment.Center)
                    .padding(horizontal = 88.dp),
            )

            Box(modifier = Modifier.align(Alignment.CenterEnd)) {
                if (trailingAction != null) {
                    trailingAction()
                } else if (actionLabel != null && onAction != null) {
                    ShinActionPill(
                        label = actionLabel,
                        onClick = onAction,
                        enabled = actionEnabled,
                        selected = actionEnabled,
                    )
                }
            }
        }
        if (showBottomHairline) {
            ShinHairline()
        }
    }
}

/**
 * Exact iOS rounded track + elevated active pill segmented control.
 */
@Composable
fun ShinSegmentedControl(
    options: List<String>,
    selectedIndex: Int,
    onSelect: (Int) -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
) {
    val palette = ShinTheme.palette
    val trackShape = RoundedCornerShape(10.dp)
    val pillShape = RoundedCornerShape(8.dp)

    Row(
        modifier = modifier
            .fillMaxWidth()
            .defaultMinSize(minHeight = 44.dp)
            .clip(trackShape)
            .background(Color(palette.segmentTrack))
            .border(0.5.dp, Color(palette.hairline), trackShape)
            .padding(3.dp),
        horizontalArrangement = Arrangement.spacedBy(2.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        options.forEachIndexed { index, label ->
            val selected = index == selectedIndex
            val textColor = when {
                !enabled -> Color(palette.tertiary)
                selected -> Color(palette.text)
                else -> Color(palette.secondary)
            }
            Box(
                modifier = Modifier
                    .weight(1f)
                    .defaultMinSize(minHeight = 38.dp)
                    .clip(pillShape)
                    .then(
                        if (selected) {
                            Modifier
                                .background(Color(palette.segmentActive))
                                .border(0.5.dp, Color(palette.hairline), pillShape)
                        } else {
                            Modifier
                        },
                    )
                    .selectable(
                        selected = selected,
                        enabled = enabled,
                        role = Role.Tab,
                        interactionSource = remember { MutableInteractionSource() },
                        indication = NoRippleIndication(Color(palette.text)),
                        onClick = { if (!selected) onSelect(index) },
                    )
                    .padding(horizontal = 10.dp, vertical = 6.dp),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    text = label,
                    color = textColor,
                    style = ShinTheme.typography.footnote.copy(
                        fontSize = ShinTheme.typography.subheadline.fontSize,
                        fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                    ),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    textAlign = TextAlign.Center,
                )
            }
        }
    }
}

/**
 * Centered refined empty state matching iOS D5 home-empty proportions.
 */
@Composable
fun ShinEmptyState(
    icon: ImageVector,
    title: String,
    subtitle: String,
    modifier: Modifier = Modifier,
    primaryActionLabel: String? = null,
    onPrimaryAction: (() -> Unit)? = null,
    primaryActionIcon: ImageVector? = null,
    secondaryActionLabel: String? = null,
    onSecondaryAction: (() -> Unit)? = null,
    compact: Boolean = false,
    extraContent: (@Composable ColumnScope.() -> Unit)? = null,
) {
    val palette = ShinTheme.palette
    val badgeSize = if (compact) 36.dp else 56.dp
    val badgeRadius = if (compact) 10.dp else 16.dp
    val iconSize = if (compact) 18.dp else 26.dp

    Column(
        modifier = modifier
            .fillMaxWidth()
            .padding(
                horizontal = if (compact) ShinSpacing.md.dp else ShinSpacing.xl.dp,
                vertical = if (compact) 10.dp else ShinSpacing.xl.dp,
            ),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(if (compact) 4.dp else ShinSpacing.md.dp),
    ) {
        Box(
            modifier = Modifier
                .size(badgeSize)
                .clip(RoundedCornerShape(badgeRadius))
                .background(Color(palette.pillBackground))
                .border(0.5.dp, Color(palette.hairline), RoundedCornerShape(badgeRadius)),
            contentAlignment = Alignment.Center,
        ) {
            ShinIcon(
                imageVector = icon,
                contentDescription = null,
                tint = Color(palette.text),
                size = iconSize,
            )
        }

        Text(
            text = title,
            color = Color(palette.text),
            style = if (compact) ShinTheme.typography.cardTitle else ShinTheme.typography.title2,
            textAlign = TextAlign.Center,
        )

        Text(
            text = subtitle,
            color = Color(palette.secondary),
            style = if (compact) ShinTheme.typography.rowSubtitle else ShinTheme.typography.subheadline,
            textAlign = TextAlign.Center,
            modifier = Modifier.widthIn(max = 300.dp),
        )

        if (primaryActionLabel != null && onPrimaryAction != null) {
            if (!compact) Spacer(modifier = Modifier.height(4.dp))
            ShinPrimaryButton(
                text = primaryActionLabel,
                onClick = onPrimaryAction,
                leadingIcon = primaryActionIcon,
                modifier = if (compact) Modifier else Modifier.fillMaxWidth().widthIn(max = 280.dp),
            )
        }

        if (secondaryActionLabel != null && onSecondaryAction != null) {
            Box(
                modifier = Modifier
                    .defaultMinSize(minHeight = ShinSpacing.androidTouch.dp)
                    .clip(RoundedCornerShape(ShinRadius.control.dp))
                    .clickable(
                        interactionSource = remember { MutableInteractionSource() },
                        indication = NoRippleIndication(Color(palette.text)),
                        role = Role.Button,
                        onClick = onSecondaryAction,
                    )
                    .padding(horizontal = ShinSpacing.lg.dp, vertical = ShinSpacing.sm.dp),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    text = secondaryActionLabel,
                    color = Color(palette.text),
                    style = ShinTheme.typography.buttonLabel,
                )
            }
        }

        if (extraContent != null) {
            extraContent()
        }
    }
}
