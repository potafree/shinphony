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
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.selection.toggleable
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
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import net.potafree.shinphony.design.ShinRadius
import net.potafree.shinphony.design.ShinSpacing

@Composable
fun ShinPrimaryButton(
    text: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    leadingIcon: ImageVector? = null,
) {
    val palette = ShinTheme.palette
    val foreground = Color(if (enabled) palette.onAccent else palette.tertiary)
    val background = Color(if (enabled) palette.accent else palette.raised)
    val shape = RoundedCornerShape(ShinRadius.control.dp)
    val disabledBorder = if (enabled) Modifier else Modifier.border(0.5.dp, Color(palette.hairline), shape)
    Row(
        modifier
            .defaultMinSize(minWidth = ShinSpacing.androidTouch.dp, minHeight = ShinSpacing.androidTouch.dp)
            .clip(shape)
            .background(background)
            .then(disabledBorder)
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = NoRippleIndication(foreground),
                enabled = enabled,
                role = Role.Button,
                onClick = onClick,
            )
            .padding(horizontal = ShinSpacing.lg.dp, vertical = ShinSpacing.md.dp),
        horizontalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp, Alignment.CenterHorizontally),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (leadingIcon != null) {
            ShinIcon(
                imageVector = leadingIcon,
                contentDescription = null,
                tint = foreground,
                size = 18.dp,
            )
        }
        Text(
            text = text,
            color = foreground,
            style = ShinTheme.typography.buttonLabel,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
fun ShinSecondaryButton(
    text: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    leadingIcon: ImageVector? = null,
) {
    val palette = ShinTheme.palette
    val foreground = Color(if (enabled) palette.text else palette.tertiary)
    val background = Color(if (ShinTheme.dark) palette.raised else palette.surface)
    val shape = RoundedCornerShape(ShinRadius.control.dp)
    Row(
        modifier
            .defaultMinSize(minWidth = ShinSpacing.androidTouch.dp, minHeight = ShinSpacing.androidTouch.dp)
            .clip(shape)
            .background(background)
            .border(0.5.dp, Color(palette.hairline), shape)
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = NoRippleIndication(foreground),
                enabled = enabled,
                role = Role.Button,
                onClick = onClick,
            )
            .padding(horizontal = ShinSpacing.lg.dp, vertical = ShinSpacing.md.dp),
        horizontalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp, Alignment.CenterHorizontally),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (leadingIcon != null) {
            ShinIcon(
                imageVector = leadingIcon,
                contentDescription = null,
                tint = foreground,
                size = 18.dp,
            )
        }
        Text(
            text = text,
            color = foreground,
            style = ShinTheme.typography.buttonLabel,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
fun ShinDestructiveButton(
    text: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    leadingIcon: ImageVector? = null,
    filled: Boolean = false,
) {
    val palette = ShinTheme.palette
    val danger = Color(palette.danger)
    val shape = RoundedCornerShape(ShinRadius.control.dp)
    val foreground = when {
        !enabled -> Color(palette.tertiary)
        filled -> Color(palette.onAccent)
        else -> danger
    }
    val background = when {
        !enabled -> Color(palette.raised)
        filled -> danger
        else -> danger.copy(alpha = if (ShinTheme.dark) 0.14f else 0.08f)
    }
    val borderColor = when {
        !enabled -> Color(palette.hairline)
        filled -> Color.Transparent
        else -> danger.copy(alpha = if (ShinTheme.dark) 0.30f else 0.24f)
    }
    Row(
        modifier
            .defaultMinSize(minWidth = ShinSpacing.androidTouch.dp, minHeight = ShinSpacing.androidTouch.dp)
            .clip(shape)
            .background(background)
            .then(if (borderColor != Color.Transparent) Modifier.border(0.5.dp, borderColor, shape) else Modifier)
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = NoRippleIndication(foreground),
                enabled = enabled,
                role = Role.Button,
                onClick = onClick,
            )
            .padding(horizontal = ShinSpacing.lg.dp, vertical = ShinSpacing.md.dp),
        horizontalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp, Alignment.CenterHorizontally),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (leadingIcon != null) {
            ShinIcon(
                imageVector = leadingIcon,
                contentDescription = null,
                tint = foreground,
                size = 18.dp,
            )
        }
        Text(
            text = text,
            color = foreground,
            style = ShinTheme.typography.buttonLabel,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
fun ShinIconButton(
    icon: ImageVector,
    contentDescription: String?,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    tint: Color = Color(ShinTheme.palette.text),
    elevated: Boolean = true,
    iconSize: Dp = 18.dp,
) {
    val palette = ShinTheme.palette
    val resolvedTint = if (enabled) tint else Color(palette.tertiary)
    Box(
        modifier = modifier
            .size(ShinSpacing.androidTouch.dp)
            .clip(CircleShape)
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = NoRippleIndication(resolvedTint),
                enabled = enabled,
                role = Role.Button,
                onClick = onClick,
            ),
        contentAlignment = Alignment.Center,
    ) {
        Box(
            modifier = Modifier
                .size(36.dp)
                .clip(CircleShape)
                .then(
                    if (elevated) {
                        Modifier
                            .background(Color(palette.pillBackground))
                            .border(0.5.dp, Color(palette.hairline), CircleShape)
                    } else {
                        Modifier
                    },
                ),
            contentAlignment = Alignment.Center,
        ) {
            ShinIcon(
                imageVector = icon,
                contentDescription = contentDescription,
                tint = resolvedTint,
                size = iconSize,
            )
        }
    }
}

@Composable
fun ShinActionPill(
    label: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    icon: ImageVector? = null,
    enabled: Boolean = true,
    selected: Boolean = false,
    destructive: Boolean = false,
) {
    val palette = ShinTheme.palette
    val danger = Color(palette.danger)
    val foreground = when {
        !enabled -> Color(palette.tertiary)
        selected -> Color(palette.onAccent)
        destructive -> danger
        else -> Color(palette.text)
    }
    val background = when {
        !enabled -> Color(palette.raised)
        selected -> Color(palette.accent)
        destructive -> danger.copy(alpha = if (ShinTheme.dark) 0.14f else 0.08f)
        else -> Color(palette.pillBackground)
    }
    val borderColor = when {
        selected -> Color.Transparent
        destructive && enabled -> danger.copy(alpha = 0.25f)
        else -> Color(palette.hairline)
    }
    Box(
        modifier = modifier
            .defaultMinSize(minHeight = ShinSpacing.androidTouch.dp)
            .clip(CircleShape)
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = NoRippleIndication(foreground),
                enabled = enabled,
                role = Role.Button,
                onClick = onClick,
            ),
        contentAlignment = Alignment.Center,
    ) {
        Row(
            modifier = Modifier
                .defaultMinSize(minHeight = 34.dp)
                .clip(CircleShape)
                .background(background)
                .then(if (borderColor != Color.Transparent) Modifier.border(0.5.dp, borderColor, CircleShape) else Modifier)
                .padding(horizontal = 12.dp, vertical = 6.dp),
            horizontalArrangement = Arrangement.spacedBy(6.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (icon != null) {
                ShinIcon(
                    imageVector = icon,
                    contentDescription = null,
                    tint = foreground,
                    size = 15.dp,
                )
            }
            Text(
                text = label,
                color = foreground,
                style = ShinTheme.typography.footnote.copy(
                    fontWeight = if (selected) ShinTheme.typography.buttonLabel.fontWeight else ShinTheme.typography.rowTitle.fontWeight,
                ),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

@Composable
fun ShinSwitchControl(
    checked: Boolean,
    onCheckedChange: ((Boolean) -> Unit)? = null,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    enforceMinTouchTarget: Boolean = onCheckedChange != null,
) {
    val palette = ShinTheme.palette
    val trackColor = Color(if (checked) palette.text else palette.switchTrackOff)
    val thumbColor = Color(if (checked) palette.onAccent else palette.switchThumbOff)
    val thumbBorder = if (!checked && !ShinTheme.dark) {
        Modifier.border(0.5.dp, Color(palette.hairline), CircleShape)
    } else {
        Modifier
    }
    val interactionModifier = if (onCheckedChange != null) {
        Modifier.toggleable(
            value = checked,
            enabled = enabled,
            role = Role.Switch,
            interactionSource = remember { MutableInteractionSource() },
            indication = NoRippleIndication(Color(palette.text)),
            onValueChange = onCheckedChange,
        )
    } else {
        Modifier
    }
    val sizeModifier = if (enforceMinTouchTarget) {
        Modifier.defaultMinSize(minWidth = ShinSpacing.androidTouch.dp, minHeight = ShinSpacing.androidTouch.dp)
    } else {
        Modifier
    }
    Box(
        modifier = modifier
            .then(sizeModifier)
            .clip(CircleShape)
            .then(interactionModifier),
        contentAlignment = Alignment.Center,
    ) {
        Box(
            Modifier
                .size(width = 48.dp, height = 28.dp)
                .clip(CircleShape)
                .background(trackColor.copy(alpha = if (enabled) 1f else 0.45f))
                .padding(3.dp),
            contentAlignment = if (checked) Alignment.CenterEnd else Alignment.CenterStart,
        ) {
            Box(
                Modifier
                    .size(22.dp)
                    .clip(CircleShape)
                    .background(thumbColor.copy(alpha = if (enabled) 1f else 0.7f))
                    .then(thumbBorder),
            )
        }
    }
}

@Composable
fun ShinSwitch(
    label: String,
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
) {
    val palette = ShinTheme.palette
    Row(
        modifier
            .defaultMinSize(minHeight = ShinSpacing.androidTouch.dp)
            .clip(RoundedCornerShape(ShinRadius.control.dp))
            .toggleable(
                value = checked,
                enabled = enabled,
                role = Role.Switch,
                interactionSource = remember { MutableInteractionSource() },
                indication = NoRippleIndication(Color(palette.text)),
                onValueChange = onCheckedChange,
            )
            .padding(vertical = ShinSpacing.xs.dp),
        horizontalArrangement = Arrangement.spacedBy(ShinSpacing.lg.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            text = label,
            modifier = Modifier.weight(1f),
            color = Color(if (enabled) palette.text else palette.tertiary),
            style = ShinTheme.typography.rowTitle,
        )
        ShinSwitchControl(
            checked = checked,
            onCheckedChange = null,
            enabled = enabled,
        )
    }
}

@Composable
fun ShinCard(
    modifier: Modifier = Modifier,
    content: @Composable ColumnScope.() -> Unit,
) {
    val palette = ShinTheme.palette
    val shape = RoundedCornerShape(ShinRadius.card.dp)
    val border = if (ShinTheme.dark) Modifier else Modifier.border(0.5.dp, Color(palette.hairline), shape)
    Column(
        modifier
            .clip(shape)
            .background(Color(palette.surface))
            .then(border)
            .padding(ShinSpacing.lg.dp),
        verticalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp),
        content = content,
    )
}
