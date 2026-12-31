package net.potafree.shinphony.feature.settings

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.hoverable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsHoveredAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.PointerIcon
import androidx.compose.ui.input.pointer.pointerHoverIcon
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import net.potafree.shinphony.design.ShinRadius
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.NoRippleIndication
import net.potafree.shinphony.design.compose.ShinBadge
import net.potafree.shinphony.design.compose.ShinBadgeTone
import net.potafree.shinphony.design.compose.ShinDestructiveButton
import net.potafree.shinphony.design.compose.ShinGroupedRow
import net.potafree.shinphony.design.compose.ShinGroupedSection
import net.potafree.shinphony.design.compose.ShinHairline
import net.potafree.shinphony.design.compose.ShinIcon
import net.potafree.shinphony.design.compose.ShinIconButton
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinSecondaryButton
import net.potafree.shinphony.design.compose.ShinSwitchControl
import net.potafree.shinphony.design.compose.ShinTextField
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.design.compose.ShinTopBar
import net.potafree.shinphony.l10n.ShinStrings

internal val SettingsReadableMaxWidth = 640.dp

@Composable
internal fun SettingsHairline(
    modifier: Modifier = Modifier,
    startIndent: Dp = 0.dp,
) {
    ShinHairline(
        modifier = modifier,
        startIndent = startIndent,
    )
}

@Composable
internal fun SettingsTopHeader(
    title: String,
    onBack: () -> Unit,
    backTestTag: String,
    modifier: Modifier = Modifier,
    backLabel: String = stringResource(ShinStrings.SettingsBack.resourceId),
    showBottomHairline: Boolean = false,
    showBackButton: Boolean = true,
    containerColor: Color = Color(ShinTheme.palette.groupedBackground),
    trailingActions: @Composable RowScope.() -> Unit = {},
) {
    ShinTopBar(
        title = title,
        containerColor = containerColor,
        windowInsets = WindowInsets(0),
        leadingAction = if (showBackButton) {
            {
                ShinIconButton(
                    icon = ShinIcons.Back,
                    contentDescription = backLabel,
                    onClick = onBack,
                    elevated = true,
                    modifier = Modifier
                        .pointerHoverIcon(PointerIcon.Hand)
                        .testTag(backTestTag),
                )
            }
        } else {
            null
        },
        trailingActions = trailingActions,
        showBottomHairline = showBottomHairline,
        modifier = modifier.testTag("settings-top-bar"),
    )
}

@Composable
internal fun SettingsSectionHeader(
    title: String,
    modifier: Modifier = Modifier,
) {
    Text(
        text = title,
        color = Color(ShinTheme.palette.secondary),
        style = ShinTheme.typography.sectionHeader,
        maxLines = 1,
        overflow = TextOverflow.Ellipsis,
        modifier = modifier.padding(start = ShinSpacing.lg.dp, end = ShinSpacing.lg.dp, bottom = 2.dp),
    )
}

@Composable
internal fun SettingsNavRow(
    title: String,
    value: String? = null,
    subtitle: String? = null,
    leadingIcon: ImageVector? = null,
    leadingIconInBadge: Boolean = leadingIcon != null,
    showDivider: Boolean = false,
    onClick: () -> Unit,
    testTag: String,
    modifier: Modifier = Modifier,
    selected: Boolean = false,
    sidebarStyle: Boolean = false,
) {
    val palette = ShinTheme.palette
    val hoverSource = remember { MutableInteractionSource() }
    val isHovered by hoverSource.collectIsHoveredAsState()
    val hoverColor = Color(palette.text).copy(alpha = if (ShinTheme.dark) 0.06f else 0.04f)

    if (sidebarStyle) {
        val rowShape = RoundedCornerShape(10.dp)
        val bgColor = when {
            selected -> Color(palette.raised)
            isHovered -> hoverColor
            else -> Color.Transparent
        }
        val dividerIndent = if (leadingIcon != null && leadingIconInBadge) 56.dp else ShinSpacing.lg.dp

        Column(modifier = modifier.fillMaxWidth()) {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 4.dp, vertical = 2.dp),
            ) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .defaultMinSize(minHeight = ShinSpacing.androidTouch.dp)
                        .clip(rowShape)
                        .background(bgColor)
                        .hoverable(hoverSource)
                        .pointerHoverIcon(PointerIcon.Hand)
                        .clickable(
                            interactionSource = remember { MutableInteractionSource() },
                            indication = NoRippleIndication(Color(palette.text)),
                            role = Role.Button,
                            onClick = onClick,
                        )
                        .semantics { this.selected = selected }
                        .padding(horizontal = 10.dp, vertical = 8.dp)
                        .testTag(testTag),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    if (leadingIcon != null) {
                        if (leadingIconInBadge) {
                            Box(
                                modifier = Modifier
                                    .size(28.dp)
                                    .clip(RoundedCornerShape(ShinRadius.badge.dp))
                                    .background(
                                        Color(
                                            if (selected) palette.surface else palette.pillBackground,
                                        ),
                                    ),
                                contentAlignment = Alignment.Center,
                            ) {
                                ShinIcon(
                                    imageVector = leadingIcon,
                                    contentDescription = null,
                                    tint = Color(palette.text),
                                    size = 16.dp,
                                )
                            }
                        } else {
                            ShinIcon(
                                imageVector = leadingIcon,
                                contentDescription = null,
                                tint = Color(palette.text),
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
                            color = Color(palette.text),
                            style = ShinTheme.typography.rowTitle.copy(
                                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                            ),
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        if (!subtitle.isNullOrBlank()) {
                            Text(
                                text = subtitle,
                                color = Color(palette.secondary),
                                style = ShinTheme.typography.footnote,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    }

                    if (!value.isNullOrBlank()) {
                        Text(
                            text = value,
                            color = Color(if (selected) palette.text else palette.secondary),
                            style = ShinTheme.typography.footnote,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.widthIn(max = 108.dp),
                        )
                    }
                }
            }
            if (showDivider) {
                ShinHairline(startIndent = dividerIndent)
            }
        }
        return
    }

    ShinGroupedRow(
        title = title,
        subtitle = subtitle?.takeIf { it.isNotBlank() },
        value = value?.takeIf { it.isNotBlank() },
        leadingIcon = leadingIcon,
        leadingIconInBadge = leadingIconInBadge,
        showChevron = true,
        showDivider = showDivider,
        onClick = onClick,
        modifier = modifier
            .background(if (isHovered) hoverColor else Color.Transparent)
            .hoverable(hoverSource)
            .pointerHoverIcon(PointerIcon.Hand)
            .testTag(testTag),
    )
}

@Composable
internal fun SettingsSwitchRow(
    title: String,
    description: String,
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit,
    testTag: String,
    modifier: Modifier = Modifier,
    leadingIcon: ImageVector? = null,
    showDivider: Boolean = false,
) {
    val palette = ShinTheme.palette
    val hoverSource = remember { MutableInteractionSource() }
    val isHovered by hoverSource.collectIsHoveredAsState()
    val hoverColor = Color(palette.text).copy(alpha = if (ShinTheme.dark) 0.06f else 0.04f)

    ShinGroupedRow(
        title = title,
        subtitle = description.takeIf { it.isNotBlank() },
        leadingIcon = leadingIcon,
        leadingIconInBadge = leadingIcon != null,
        trailingContent = {
            ShinSwitchControl(
                checked = checked,
                onCheckedChange = null,
            )
        },
        showChevron = false,
        showDivider = showDivider,
        onClick = { onCheckedChange(!checked) },
        modifier = modifier
            .background(if (isHovered) hoverColor else Color.Transparent)
            .hoverable(hoverSource)
            .pointerHoverIcon(PointerIcon.Hand)
            .testTag(testTag),
    )
}

@Composable
internal fun SettingsOptionRow(
    title: String,
    subtitle: String? = null,
    selected: Boolean,
    onClick: () -> Unit,
    testTag: String,
    modifier: Modifier = Modifier,
    leadingIcon: ImageVector? = null,
    showDivider: Boolean = false,
) {
    val palette = ShinTheme.palette
    val hoverSource = remember { MutableInteractionSource() }
    val isHovered by hoverSource.collectIsHoveredAsState()
    val hoverColor = Color(palette.text).copy(alpha = if (ShinTheme.dark) 0.06f else 0.04f)

    ShinGroupedRow(
        title = title,
        subtitle = subtitle?.takeIf { it.isNotBlank() },
        leadingIcon = leadingIcon,
        leadingIconInBadge = leadingIcon != null,
        trailingContent = {
            if (selected) {
                ShinIcon(
                    imageVector = ShinIcons.Check,
                    contentDescription = null,
                    tint = Color(palette.text),
                    size = 18.dp,
                )
            }
        },
        showChevron = false,
        showDivider = showDivider,
        onClick = onClick,
        modifier = modifier
            .background(if (isHovered) hoverColor else Color.Transparent)
            .hoverable(hoverSource)
            .pointerHoverIcon(PointerIcon.Hand)
            .testTag(testTag),
    )
}

/**
 * Exact visual match to `ShinSegmentedControl` with per-segment testTag support for existing interaction tests.
 */
@Composable
internal fun <T> SettingsSegmentedBar(
    options: List<Pair<T, String>>,
    selected: T,
    onSelect: (T) -> Unit,
    tagFor: (T) -> String,
    modifier: Modifier = Modifier,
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
        for ((value, label) in options) {
            val isSelected = value == selected
            val fg = if (isSelected) Color(palette.text) else Color(palette.secondary)
            Box(
                modifier = Modifier
                    .weight(1f)
                    .defaultMinSize(minHeight = ShinSpacing.touch.dp)
                    .clip(pillShape)
                    .then(
                        if (isSelected) {
                            Modifier
                                .background(Color(palette.segmentActive))
                                .border(0.5.dp, Color(palette.hairline), pillShape)
                        } else {
                            Modifier
                        },
                    )
                    .selectable(
                        selected = isSelected,
                        role = Role.Tab,
                        interactionSource = remember { MutableInteractionSource() },
                        indication = NoRippleIndication(fg),
                        onClick = { if (!isSelected) onSelect(value) },
                    )
                    .padding(horizontal = 10.dp, vertical = 6.dp)
                    .testTag(tagFor(value)),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    text = label,
                    color = fg,
                    style = ShinTheme.typography.footnote.copy(
                        fontSize = ShinTheme.typography.subheadline.fontSize,
                        fontWeight = if (isSelected) FontWeight.SemiBold else FontWeight.Normal,
                    ),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    textAlign = TextAlign.Center,
                )
            }
        }
    }
}

@Composable
internal fun SettingsSecondaryButton(
    text: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    destructive: Boolean = false,
    leadingIcon: ImageVector? = null,
) {
    if (destructive) {
        ShinDestructiveButton(
            text = text,
            onClick = onClick,
            enabled = enabled,
            leadingIcon = leadingIcon,
            modifier = modifier,
        )
    } else {
        ShinSecondaryButton(
            text = text,
            onClick = onClick,
            enabled = enabled,
            leadingIcon = leadingIcon,
            modifier = modifier,
        )
    }
}

@Composable
internal fun SettingsTextField(
    label: String,
    value: String,
    onValueChange: (String) -> Unit,
    modifier: Modifier = Modifier,
    placeholder: String = "",
    monospace: Boolean = false,
    singleLine: Boolean = true,
    isPassword: Boolean = false,
    leadingIcon: ImageVector? = null,
    trailingContent: (@Composable () -> Unit)? = null,
    errorText: String? = null,
    keyboardOptions: KeyboardOptions = KeyboardOptions.Default,
    isError: Boolean = false,
    testTag: String = "",
) {
    ShinTextField(
        value = value,
        onValueChange = onValueChange,
        label = label,
        modifier = modifier,
        placeholder = placeholder.takeIf { it.isNotEmpty() },
        errorText = errorText ?: if (isError) "" else null,
        singleLine = singleLine,
        monospace = monospace,
        isPassword = isPassword,
        leadingIcon = leadingIcon,
        trailingContent = trailingContent,
        keyboardOptions = keyboardOptions,
        inputTestTag = testTag.takeIf { it.isNotEmpty() },
    )
}

@Composable
internal fun SettingsBadge(
    text: String,
    inverted: Boolean = false,
    tone: ShinBadgeTone? = null,
    leadingDot: Boolean = false,
    modifier: Modifier = Modifier,
) {
    ShinBadge(
        text = text,
        tone = tone ?: if (inverted) ShinBadgeTone.Inverse else ShinBadgeTone.Neutral,
        leadingDot = leadingDot,
        modifier = modifier,
    )
}

@Composable
internal fun SettingsInlineConfirmOverlay(
    message: String,
    confirmLabel: String,
    cancelLabel: String,
    onConfirm: () -> Unit,
    onCancel: () -> Unit,
    overlayTestTag: String,
    confirmTestTag: String,
    cancelTestTag: String,
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    Box(
        modifier = modifier
            .background(Color.Black.copy(alpha = if (ShinTheme.dark) 0.62f else 0.34f))
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = null,
                onClick = onCancel,
            )
            .padding(ShinSpacing.lg.dp)
            .testTag(overlayTestTag),
        contentAlignment = Alignment.Center,
    ) {
        ShinGroupedSection(
            showBorder = true,
            modifier = Modifier
                .widthIn(max = 560.dp)
                .fillMaxWidth()
                .clickable(
                    interactionSource = remember { MutableInteractionSource() },
                    indication = null,
                    onClick = {},
                )
                .testTag("settings-confirm-card"),
        ) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(ShinSpacing.lg.dp),
                verticalArrangement = Arrangement.spacedBy(ShinSpacing.md.dp),
            ) {
                Row(
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                    verticalAlignment = Alignment.Top,
                ) {
                    ShinIcon(
                        imageVector = ShinIcons.Warning,
                        contentDescription = null,
                        tint = Color(palette.danger),
                        size = 20.dp,
                    )
                    Text(
                        text = message,
                        color = Color(palette.text),
                        style = ShinTheme.typography.callout,
                        modifier = Modifier.weight(1f),
                    )
                }
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp),
                ) {
                    ShinSecondaryButton(
                        text = cancelLabel,
                        onClick = onCancel,
                        modifier = Modifier
                            .weight(1f)
                            .testTag(cancelTestTag),
                    )
                    ShinDestructiveButton(
                        text = confirmLabel,
                        onClick = onConfirm,
                        filled = true,
                        modifier = Modifier
                            .weight(1f)
                            .testTag(confirmTestTag),
                    )
                }
            }
        }
    }
}
