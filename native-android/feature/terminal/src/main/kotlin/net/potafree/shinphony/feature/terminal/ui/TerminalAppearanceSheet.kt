package net.potafree.shinphony.feature.terminal.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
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
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import java.util.Locale
import net.potafree.shinphony.core.models.terminal.BuiltInTerminalThemes
import net.potafree.shinphony.core.models.terminal.TerminalAppearance
import net.potafree.shinphony.core.models.terminal.TerminalCursorStyle
import net.potafree.shinphony.core.models.terminal.TerminalFontCatalog
import net.potafree.shinphony.core.models.terminal.TerminalFrameRateMode
import net.potafree.shinphony.core.models.terminal.TerminalPaletteChoice
import net.potafree.shinphony.design.ShinRadius
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.NoRippleIndication
import net.potafree.shinphony.design.compose.ShinGroupedRow
import net.potafree.shinphony.design.compose.ShinGroupedSection
import net.potafree.shinphony.design.compose.ShinHairline
import net.potafree.shinphony.design.compose.ShinIcon
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinSegmentedControl
import net.potafree.shinphony.design.compose.ShinSheetHeader
import net.potafree.shinphony.design.compose.ShinSwitchControl
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.l10n.ShinStrings

private const val GLYPH_MINUS = "\u2212"
private const val GLYPH_PLUS = "+"

/**
 * In-window monochrome sheet for configuring Terminal Appearance:
 * palette swatches, 4 bundled Nerd Fonts, font size stepper, cursor style/blink, and frame rate.
 * Uses iOS ShinSheetHeader + ShinGroupedSection + ShinSegmentedControl + ShinIcons.
 */
@Composable
fun TerminalAppearanceSheet(
    appearance: TerminalAppearance,
    isDarkChrome: Boolean,
    onUpdateAppearance: ((TerminalAppearance) -> TerminalAppearance) -> Unit,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
    adaptiveModal: Boolean = false,
) {
    val palette = ShinTheme.palette
    val sheetShape = if (adaptiveModal) {
        RoundedCornerShape(20.dp)
    } else {
        RoundedCornerShape(topStart = ShinRadius.sheet.dp, topEnd = ShinRadius.sheet.dp)
    }
    val sheetBg = Color(palette.groupedBackground)
    val topBorder = if (adaptiveModal || !ShinTheme.dark) {
        Modifier.border(0.5.dp, Color(palette.hairline), sheetShape)
    } else {
        Modifier
    }

    val cursorStyles = TerminalCursorStyle.entries
    val cursorLabels = cursorStyles.map { style ->
        when (style) {
            TerminalCursorStyle.BLOCK -> stringResource(ShinStrings.TerminalAppearanceCursorBlock.resourceId)
            TerminalCursorStyle.BAR -> stringResource(ShinStrings.TerminalAppearanceCursorBar.resourceId)
            TerminalCursorStyle.UNDERLINE -> stringResource(ShinStrings.TerminalAppearanceCursorUnderline.resourceId)
        }
    }
    val frameRateModes = TerminalFrameRateMode.entries
    val frameRateLabels = frameRateModes.map { mode ->
        when (mode) {
            TerminalFrameRateMode.AUTO -> stringResource(ShinStrings.TerminalAppearanceFrameRateAuto.resourceId)
            TerminalFrameRateMode.HZ_60 -> stringResource(ShinStrings.TerminalAppearanceFrameRate60.resourceId)
            TerminalFrameRateMode.HZ_120 -> stringResource(ShinStrings.TerminalAppearanceFrameRate120.resourceId)
        }
    }

    Column(
        modifier = modifier
            .fillMaxWidth()
            .heightIn(max = 760.dp)
            .clip(sheetShape)
            .background(sheetBg)
            .then(topBorder)
            .testTag("terminal-appearance-sheet"),
    ) {
        ShinSheetHeader(
            title = stringResource(ShinStrings.TerminalAppearanceTitle.resourceId),
            actionLabel = stringResource(ShinStrings.TerminalDone.resourceId),
            onAction = onDismiss,
        )

        Column(
            modifier = Modifier
                .fillMaxWidth()
                .weight(1f, fill = false)
                .verticalScroll(rememberScrollState())
                .padding(horizontal = ShinSpacing.lg.dp, vertical = ShinSpacing.md.dp),
            verticalArrangement = Arrangement.spacedBy(ShinSpacing.lg.dp),
        ) {
            // Palette section: 2-row horizontally scrollable swatch cards.
            ShinGroupedSection(
                header = stringResource(ShinStrings.TerminalAppearancePaletteSection.resourceId),
            ) {
                val choices = TerminalPaletteChoice.entries
                val topRow = choices.filterIndexed { idx, _ -> idx % 2 == 0 }
                val bottomRow = choices.filterIndexed { idx, _ -> idx % 2 == 1 }
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .horizontalScroll(rememberScrollState())
                        .padding(ShinSpacing.md.dp),
                    verticalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp),
                ) {
                    Row(horizontalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp)) {
                        topRow.forEach { choice ->
                            PaletteSwatchRow(
                                choice = choice,
                                isDarkChrome = isDarkChrome,
                                isSelected = appearance.palette == choice,
                                onClick = { onUpdateAppearance { it.copy(palette = choice) } },
                            )
                        }
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp)) {
                        bottomRow.forEach { choice ->
                            PaletteSwatchRow(
                                choice = choice,
                                isDarkChrome = isDarkChrome,
                                isSelected = appearance.palette == choice,
                                onClick = { onUpdateAppearance { it.copy(palette = choice) } },
                            )
                        }
                    }
                }
            }

            // Font section: bundled Nerd Font pills + hairline + font size stepper row.
            ShinGroupedSection(
                header = stringResource(ShinStrings.TerminalAppearanceFontSection.resourceId),
            ) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(ShinSpacing.md.dp),
                    verticalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp),
                ) {
                    TerminalFontCatalog.bundledFonts.chunked(2).forEach { pair ->
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp),
                        ) {
                            pair.forEach { font ->
                                FontChoicePill(
                                    label = font.displayName,
                                    selected = appearance.fontFamily == font,
                                    testTag = "font-${font.resourceName}",
                                    onClick = { onUpdateAppearance { it.copy(fontFamily = font) } },
                                    modifier = Modifier.weight(1f),
                                )
                            }
                            if (pair.size == 1) {
                                Box(Modifier.weight(1f))
                            }
                        }
                    }
                }

                ShinHairline(startIndent = ShinSpacing.lg.dp)

                FontSizeStepperRow(
                    fontSize = appearance.fontSize,
                    onDecrease = {
                        onUpdateAppearance {
                            it.copy(fontSize = it.fontSize - TerminalAppearance.FONT_SIZE_STEP)
                        }
                    },
                    onIncrease = {
                        onUpdateAppearance {
                            it.copy(fontSize = it.fontSize + TerminalAppearance.FONT_SIZE_STEP)
                        }
                    },
                )
            }

            // Cursor section: ShinSegmentedControl + ShinGroupedRow toggle.
            ShinGroupedSection(
                header = stringResource(ShinStrings.TerminalAppearanceCursorSection.resourceId),
            ) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = ShinSpacing.md.dp, vertical = ShinSpacing.md.dp),
                ) {
                    ShinSegmentedControl(
                        options = cursorLabels,
                        selectedIndex = cursorStyles.indexOf(appearance.cursorStyle).coerceAtLeast(0),
                        onSelect = { idx ->
                            val chosen = cursorStyles[idx]
                            onUpdateAppearance { it.copy(cursorStyle = chosen) }
                        },
                        modifier = Modifier.testTag("cursor-segmented"),
                    )
                }

                ShinHairline(startIndent = ShinSpacing.lg.dp)

                ShinGroupedRow(
                    title = stringResource(ShinStrings.TerminalAppearanceCursorBlink.resourceId),
                    trailingContent = {
                        ShinSwitchControl(
                            checked = appearance.cursorBlink,
                            onCheckedChange = { enabled ->
                                onUpdateAppearance { it.copy(cursorBlink = enabled) }
                            },
                            enforceMinTouchTarget = false,
                        )
                    },
                    onClick = {
                        onUpdateAppearance { it.copy(cursorBlink = !it.cursorBlink) }
                    },
                    showChevron = false,
                )
            }

            // Frame rate section: ShinSegmentedControl.
            ShinGroupedSection(
                header = stringResource(ShinStrings.TerminalAppearanceFrameRateSection.resourceId),
            ) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(ShinSpacing.md.dp),
                ) {
                    ShinSegmentedControl(
                        options = frameRateLabels,
                        selectedIndex = frameRateModes.indexOf(appearance.frameRateMode).coerceAtLeast(0),
                        onSelect = { idx ->
                            val chosen = frameRateModes[idx]
                            onUpdateAppearance { it.copy(frameRateMode = chosen) }
                        },
                        modifier = Modifier.testTag("fps-segmented"),
                    )
                }
            }
        }
    }
}

@Composable
private fun PaletteSwatchRow(
    choice: TerminalPaletteChoice,
    isDarkChrome: Boolean,
    isSelected: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val chrome = ShinTheme.palette
    val resolved = BuiltInTerminalThemes.byChoice(choice, isDarkChrome)
    val shape = RoundedCornerShape(ShinRadius.control.dp)
    val bgColor = if (isSelected) Color(chrome.accentSubtle) else Color(chrome.pillBackground)
    val borderMod = if (isSelected) {
        Modifier.border(1.5.dp, Color(chrome.accent), shape)
    } else {
        Modifier.border(0.5.dp, Color(chrome.hairline), shape)
    }
    val label = if (choice == TerminalPaletteChoice.AUTOMATIC) {
        stringResource(ShinStrings.TerminalAppearancePaletteAutomatic.resourceId)
    } else {
        choice.displayName
    }

    Row(
        modifier = modifier
            .testTag("palette-${choice.rawValue}")
            .defaultMinSize(minWidth = 152.dp, minHeight = 40.dp)
            .clip(shape)
            .background(bgColor)
            .then(borderMod)
            .semantics { selected = isSelected }
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = NoRippleIndication(Color(chrome.text)),
                role = Role.RadioButton,
                onClick = onClick,
            )
            .padding(horizontal = 10.dp, vertical = 7.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Row(
            modifier = Modifier
                .clip(RoundedCornerShape(6.dp))
                .background(Color(resolved.background))
                .border(0.5.dp, Color(chrome.hairline), RoundedCornerShape(6.dp))
                .padding(horizontal = 5.dp, vertical = 5.dp),
            horizontalArrangement = Arrangement.spacedBy(3.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Box(Modifier.size(6.dp).clip(CircleShape).background(Color(resolved.foreground)))
            Box(Modifier.size(6.dp).clip(CircleShape).background(Color(resolved.cursor)))
        }
        Text(
            text = label,
            color = Color(if (isSelected) chrome.text else chrome.secondary),
            style = ShinTheme.typography.footnote.copy(
                fontWeight = if (isSelected) FontWeight.SemiBold else FontWeight.Normal,
            ),
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        if (isSelected) {
            ShinIcon(
                imageVector = ShinIcons.Check,
                contentDescription = stringResource(ShinStrings.TerminalAppearanceSelectedMarker.resourceId),
                tint = Color(chrome.text),
                size = 14.dp,
            )
        }
    }
}

@Composable
private fun FontChoicePill(
    label: String,
    selected: Boolean,
    testTag: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val palette = ShinTheme.palette
    val shape = RoundedCornerShape(ShinRadius.control.dp)
    val bgColor = if (selected) Color(palette.accentSubtle) else Color(palette.pillBackground)
    val borderMod = if (selected) {
        Modifier.border(1.5.dp, Color(palette.accent), shape)
    } else {
        Modifier.border(0.5.dp, Color(palette.hairline), shape)
    }

    Row(
        modifier = modifier
            .testTag(testTag)
            .defaultMinSize(minHeight = 40.dp)
            .clip(shape)
            .background(bgColor)
            .then(borderMod)
            .semantics { this.selected = selected }
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = NoRippleIndication(Color(palette.text)),
                role = Role.RadioButton,
                onClick = onClick,
            )
            .padding(horizontal = 10.dp, vertical = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterHorizontally),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            text = label,
            color = Color(if (selected) palette.text else palette.secondary),
            style = ShinTheme.typography.footnote.copy(
                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                fontFamily = FontFamily.Monospace,
            ),
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        if (selected) {
            ShinIcon(
                imageVector = ShinIcons.Check,
                contentDescription = null,
                tint = Color(palette.text),
                size = 13.dp,
            )
        }
    }
}

@Composable
private fun FontSizeStepperRow(
    fontSize: Double,
    onDecrease: () -> Unit,
    onIncrease: () -> Unit,
) {
    val palette = ShinTheme.palette
    val formattedSize = String.format(Locale.US, "%.1f", fontSize)
    val canDecrease = fontSize > TerminalAppearance.MIN_FONT_SIZE
    val canIncrease = fontSize < TerminalAppearance.MAX_FONT_SIZE

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .defaultMinSize(minHeight = ShinSpacing.androidTouch.dp)
            .padding(horizontal = ShinSpacing.lg.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.SpaceBetween,
    ) {
        Text(
            text = stringResource(ShinStrings.TerminalAppearanceFontSize.resourceId),
            color = Color(palette.text),
            style = ShinTheme.typography.rowTitle,
        )
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp),
        ) {
            StepperButton(
                glyph = GLYPH_MINUS,
                description = stringResource(ShinStrings.TerminalAppearanceFontDecrease.resourceId),
                enabled = canDecrease,
                testTag = "font-size-decrease",
                onClick = onDecrease,
            )
            Text(
                text = stringResource(ShinStrings.TerminalAppearanceFontSizeValue.resourceId, formattedSize),
                color = Color(palette.text),
                style = ShinTheme.typography.monoMeta.copy(fontWeight = FontWeight.SemiBold),
            )
            StepperButton(
                glyph = GLYPH_PLUS,
                description = stringResource(ShinStrings.TerminalAppearanceFontIncrease.resourceId),
                enabled = canIncrease,
                testTag = "font-size-increase",
                onClick = onIncrease,
            )
        }
    }
}

@Composable
private fun StepperButton(
    glyph: String,
    description: String,
    enabled: Boolean,
    testTag: String,
    onClick: () -> Unit,
) {
    val palette = ShinTheme.palette
    val shape = RoundedCornerShape(10.dp)
    val fg = Color(if (enabled) palette.text else palette.tertiary)
    Box(
        modifier = Modifier
            .testTag(testTag)
            .defaultMinSize(minWidth = ShinSpacing.touch.dp, minHeight = ShinSpacing.touch.dp)
            .semantics { contentDescription = description }
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = NoRippleIndication(fg),
                enabled = enabled,
                role = Role.Button,
                onClick = onClick,
            ),
        contentAlignment = Alignment.Center,
    ) {
        Box(
            modifier = Modifier
                .size(34.dp)
                .clip(shape)
                .background(Color(palette.pillBackground))
                .border(0.5.dp, Color(palette.hairline), shape),
            contentAlignment = Alignment.Center,
        ) {
            Text(
                text = glyph,
                color = fg,
                style = ShinTheme.typography.headline,
            )
        }
    }
}
