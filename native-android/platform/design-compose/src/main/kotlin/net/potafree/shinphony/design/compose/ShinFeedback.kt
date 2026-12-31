package net.potafree.shinphony.design.compose

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import net.potafree.shinphony.design.ShinRadius
import net.potafree.shinphony.design.ShinSpacing

enum class ShinStatusTone {
    Live,
    NeedsYou,
    Danger,
    Idle,
    Neutral,
}

enum class ShinBadgeTone {
    Neutral,
    Inverse,
    Live,
    NeedsYou,
    Danger,
}

/**
 * Crisp 7dp semantic status indicator with optional static outer halo ring (zero animation/power cost).
 */
@Composable
fun ShinStatusDot(
    tone: ShinStatusTone,
    modifier: Modifier = Modifier,
    size: Dp = 7.dp,
    showRing: Boolean = false,
    contentDescription: String? = null,
) {
    val palette = ShinTheme.palette
    val dotColor = when (tone) {
        ShinStatusTone.Live -> Color(palette.live)
        ShinStatusTone.NeedsYou -> Color(palette.needsYou)
        ShinStatusTone.Danger -> Color(palette.danger)
        ShinStatusTone.Idle -> Color(palette.idle)
        ShinStatusTone.Neutral -> Color(palette.tertiary)
    }
    val semanticsMod = if (contentDescription != null) {
        Modifier.semantics { this.contentDescription = contentDescription }
    } else {
        Modifier
    }
    if (showRing) {
        Box(
            modifier = modifier
                .size(size + 6.dp)
                .clip(CircleShape)
                .background(dotColor.copy(alpha = 0.20f))
                .then(semanticsMod),
            contentAlignment = Alignment.Center,
        ) {
            Box(
                modifier = Modifier
                    .size(size)
                    .clip(CircleShape)
                    .background(dotColor),
            )
        }
    } else {
        Box(
            modifier = modifier
                .size(size)
                .clip(CircleShape)
                .background(dotColor)
                .then(semanticsMod),
        )
    }
}

/**
 * Compact monochrome or restrained semantic pill badge with tabular figures.
 */
@Composable
fun ShinBadge(
    text: String,
    modifier: Modifier = Modifier,
    tone: ShinBadgeTone = ShinBadgeTone.Neutral,
    leadingDot: Boolean = false,
) {
    val palette = ShinTheme.palette
    val isDark = ShinTheme.dark
    val (bg, fg, borderColor, dotTone) = when (tone) {
        ShinBadgeTone.Neutral -> Quad(
            Color(palette.pillBackground),
            Color(palette.text),
            Color(palette.hairline),
            ShinStatusTone.Neutral,
        )
        ShinBadgeTone.Inverse -> Quad(
            Color(palette.accent),
            Color(palette.onAccent),
            Color.Transparent,
            ShinStatusTone.Neutral,
        )
        ShinBadgeTone.Live -> Quad(
            Color(palette.live).copy(alpha = if (isDark) 0.16f else 0.11f),
            Color(palette.live),
            Color(palette.live).copy(alpha = 0.25f),
            ShinStatusTone.Live,
        )
        ShinBadgeTone.NeedsYou -> Quad(
            Color(palette.needsYou).copy(alpha = if (isDark) 0.18f else 0.11f),
            Color(palette.needsYou),
            Color(palette.needsYou).copy(alpha = 0.28f),
            ShinStatusTone.NeedsYou,
        )
        ShinBadgeTone.Danger -> Quad(
            Color(palette.danger).copy(alpha = if (isDark) 0.16f else 0.10f),
            Color(palette.danger),
            Color(palette.danger).copy(alpha = 0.25f),
            ShinStatusTone.Danger,
        )
    }

    Row(
        modifier = modifier
            .clip(CircleShape)
            .background(bg)
            .then(if (borderColor != Color.Transparent) Modifier.border(0.5.dp, borderColor, CircleShape) else Modifier)
            .padding(horizontal = 8.dp, vertical = 3.dp),
        horizontalArrangement = Arrangement.spacedBy(5.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (leadingDot) {
            ShinStatusDot(tone = dotTone, size = 5.dp)
        }
        Text(
            text = text,
            color = fg,
            style = ShinTheme.typography.badgeLabel,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

/**
 * Labelled input matching DESIGN.md R26 and iOS ShinTextField: label strictly ABOVE the field
 * (zero Material floating label), clean rounded border, focus ring, and optional error line below.
 */
@Composable
fun ShinTextField(
    value: String,
    onValueChange: (String) -> Unit,
    label: String,
    modifier: Modifier = Modifier,
    placeholder: String? = null,
    errorText: String? = null,
    helperText: String? = null,
    enabled: Boolean = true,
    readOnly: Boolean = false,
    singleLine: Boolean = true,
    monospace: Boolean = false,
    isPassword: Boolean = false,
    leadingIcon: ImageVector? = null,
    trailingContent: (@Composable () -> Unit)? = null,
    keyboardOptions: KeyboardOptions = KeyboardOptions.Default,
    keyboardActions: KeyboardActions = KeyboardActions.Default,
    inputTestTag: String? = null,
) {
    val palette = ShinTheme.palette
    var focused by remember { mutableStateOf(false) }
    val shape = RoundedCornerShape(ShinRadius.control.dp)
    val borderWidth = if (focused || errorText != null) 1.5.dp else 0.5.dp
    val borderColor = when {
        errorText != null -> Color(palette.danger)
        focused -> Color(palette.accent)
        else -> Color(palette.border)
    }
    val containerColor = Color(
        if (ShinTheme.dark) palette.groupedCard else palette.surface,
    )
    val textStyle = (if (monospace) ShinTheme.typography.monoMeta.copy(fontSize = ShinTheme.typography.subheadline.fontSize) else ShinTheme.typography.rowTitle)
        .copy(color = Color(if (enabled) palette.text else palette.tertiary))
    val tagModifier = if (inputTestTag != null) Modifier.testTag(inputTestTag) else Modifier

    Column(
        modifier = modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Text(
            text = label,
            color = Color(if (enabled) palette.secondary else palette.tertiary),
            style = ShinTheme.typography.sectionHeader,
        )

        BasicTextField(
            value = value,
            onValueChange = onValueChange,
            enabled = enabled,
            readOnly = readOnly,
            singleLine = singleLine,
            textStyle = textStyle,
            cursorBrush = SolidColor(Color(palette.accent)),
            visualTransformation = if (isPassword) PasswordVisualTransformation() else VisualTransformation.None,
            keyboardOptions = keyboardOptions,
            keyboardActions = keyboardActions,
            modifier = Modifier
                .fillMaxWidth()
                .then(tagModifier)
                .semantics { contentDescription = label }
                .onFocusChanged { focused = it.isFocused },
            decorationBox = { innerTextField ->
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .defaultMinSize(minHeight = ShinSpacing.androidTouch.dp)
                        .clip(shape)
                        .background(containerColor)
                        .border(borderWidth, borderColor, shape)
                        .padding(horizontal = ShinSpacing.md.dp, vertical = 12.dp),
                    horizontalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    if (leadingIcon != null) {
                        ShinIcon(
                            imageVector = leadingIcon,
                            contentDescription = null,
                            tint = Color(if (enabled) palette.secondary else palette.tertiary),
                            size = 18.dp,
                        )
                    }
                    Box(modifier = Modifier.weight(1f), contentAlignment = Alignment.CenterStart) {
                        if (value.isEmpty() && placeholder != null) {
                            Text(
                                text = placeholder,
                                color = Color(palette.tertiary),
                                style = textStyle.copy(color = Color(palette.tertiary)),
                                maxLines = if (singleLine) 1 else Int.MAX_VALUE,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                        innerTextField()
                    }
                    if (trailingContent != null) {
                        trailingContent()
                    }
                }
            },
        )

        if (errorText != null) {
            Row(
                horizontalArrangement = Arrangement.spacedBy(6.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                ShinIcon(
                    imageVector = ShinIcons.Warning,
                    contentDescription = null,
                    tint = Color(palette.danger),
                    size = 14.dp,
                )
                Text(
                    text = errorText,
                    color = Color(palette.danger),
                    style = ShinTheme.typography.caption,
                )
            }
        } else if (helperText != null) {
            Text(
                text = helperText,
                color = Color(palette.tertiary),
                style = ShinTheme.typography.caption,
            )
        }
    }
}

private data class Quad<A, B, C, D>(val a: A, val b: B, val c: C, val d: D)
