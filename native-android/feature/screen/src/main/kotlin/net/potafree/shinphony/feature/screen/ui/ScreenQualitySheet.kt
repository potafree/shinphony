package net.potafree.shinphony.feature.screen.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import net.potafree.shinphony.core.screenproto.ScreenQualityPreset
import net.potafree.shinphony.design.ShinRadius
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.ShinGroupedRow
import net.potafree.shinphony.design.compose.ShinGroupedSection
import net.potafree.shinphony.design.compose.ShinHairline
import net.potafree.shinphony.design.compose.ShinIcon
import net.potafree.shinphony.design.compose.ShinIconButton
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinSegmentedControl
import net.potafree.shinphony.design.compose.ShinSheetHeader
import net.potafree.shinphony.design.compose.ShinStatusDot
import net.potafree.shinphony.design.compose.ShinStatusTone
import net.potafree.shinphony.design.compose.ShinSwitchControl
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.feature.screen.ScreenTransportKind
import net.potafree.shinphony.feature.screen.ScreenUiState
import net.potafree.shinphony.l10n.ShinStrings

/**
 * In-window monochrome Video Quality & UDP Fast Path sheet (`Box` overlay — ZERO Popup/Dialog/ModalBottomSheet).
 * Built with `ShinSheetHeader` + `ShinGroupedSection` preset rows + `ShinSegmentedControl` transport selector.
 */
@Composable
fun ScreenQualitySheet(
    state: ScreenUiState,
    onSelectPreset: (ScreenQualityPreset) -> Unit,
    onToggleUdp: (Boolean) -> Unit,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
    bookHingeLeftDp: Dp = 0.dp,
    bookHingeWidthDp: Dp = 0.dp,
) {
    val palette = ShinTheme.palette
    val isDark = ShinTheme.dark
    val sheetShape = RoundedCornerShape(
        topStart = ShinRadius.sheet.dp,
        topEnd = ShinRadius.sheet.dp,
        bottomStart = ShinRadius.card.dp,
        bottomEnd = ShinRadius.card.dp,
    )
    val sheetBg = Color(palette.groupedBackground)

    val presets = remember {
        listOf(
            ScreenQualityPreset.AUTO to ShinStrings.ScreenQualityAuto,
            ScreenQualityPreset.SHARP to ShinStrings.ScreenQualitySharp,
            ScreenQualityPreset.BALANCED to ShinStrings.ScreenQualityBalanced,
            ScreenQualityPreset.DATA_SAVER to ShinStrings.ScreenQualityDataSaver,
        )
    }

    BoxWithConstraints(
        modifier = modifier
            .fillMaxSize()
            .testTag("screen-quality-sheet"),
    ) {
        val isCenteredCard = maxWidth.value >= ScreenHingePlacement.CENTERED_SHEET_MIN_WIDTH_DP
        val hasBookHinge = bookHingeWidthDp > 0.dp &&
            bookHingeLeftDp < maxWidth &&
            (bookHingeLeftDp + bookHingeWidthDp) > 0.dp
        val slot = if (hasBookHinge) {
            ScreenHingePlacement.widestHorizontalSlot(
                viewWidthDp = maxWidth.value,
                bookHingeLeftDp = bookHingeLeftDp.value,
                bookHingeWidthDp = bookHingeWidthDp.value,
            )
        } else {
            ScreenHorizontalSlot(0f, maxWidth.value)
        }
        val effectiveShape = if (isCenteredCard) RoundedCornerShape(20.dp) else sheetShape
        val cardMaxWidth = if (isCenteredCard) 560.dp else 520.dp

        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(Color.Black.copy(alpha = if (isDark) 0.56f else 0.30f))
                .clickable(
                    interactionSource = remember { MutableInteractionSource() },
                    indication = null,
                    onClick = onDismiss,
                ),
        )

        Box(
            modifier = Modifier
                .offset(x = slot.startDp.dp)
                .width(slot.widthDp.dp)
                .fillMaxHeight(),
        ) {
            Column(
                modifier = Modifier
                    .align(if (isCenteredCard) Alignment.Center else Alignment.BottomCenter)
                    .widthIn(max = cardMaxWidth)
                    .fillMaxWidth()
                    .padding(horizontal = ShinSpacing.md.dp, vertical = ShinSpacing.md.dp)
                    .clip(effectiveShape)
                    .background(sheetBg)
                    .border(0.5.dp, Color(palette.hairline), effectiveShape)
                    .testTag("screen-quality-card"),
            ) {
            ShinSheetHeader(
                title = stringResource(ShinStrings.ScreenToolbarQuality.resourceId),
                trailingAction = {
                    ShinIconButton(
                        icon = ShinIcons.Check,
                        contentDescription = stringResource(ShinStrings.TerminalClose.resourceId),
                        onClick = onDismiss,
                        elevated = true,
                        iconSize = 18.dp,
                        modifier = Modifier.testTag("screen-quality-close"),
                    )
                },
                modifier = Modifier.testTag("screen-quality-header"),
            )

            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState())
                    .padding(horizontal = ShinSpacing.lg.dp, vertical = ShinSpacing.md.dp),
                verticalArrangement = Arrangement.spacedBy(ShinSpacing.md.dp),
            ) {
                // Quality preset grouped rows
                ShinGroupedSection(
                    modifier = Modifier.testTag("screen-quality-presets-section"),
                ) {
                    presets.forEachIndexed { index, (preset, labelRes) ->
                        val selected = state.qualityPreset == preset
                        val limits = preset.resolveLimits(
                            maxScreenSidePixels = maxOf(state.frameWidth, state.frameHeight, 1704),
                        )
                        val mbps = limits.maxBitsPerSecond / 1_000_000
                        val meta = "$mbps Mbps \u00B7 ${limits.maxFps} fps"

                        ShinGroupedRow(
                            title = stringResource(labelRes.resourceId),
                            value = meta,
                            leadingIcon = ShinIcons.Sliders,
                            leadingIconInBadge = true,
                            trailingContent = {
                                Box(
                                    modifier = Modifier.size(18.dp),
                                    contentAlignment = Alignment.Center,
                                ) {
                                    if (selected) {
                                        ShinIcon(
                                            imageVector = ShinIcons.Check,
                                            contentDescription = null,
                                            tint = Color(palette.text),
                                            size = 18.dp,
                                        )
                                    }
                                }
                            },
                            showChevron = false,
                            showDivider = index < presets.lastIndex,
                            onClick = { onSelectPreset(preset) },
                            modifier = Modifier.testTag("screen-quality-option-${preset.name.lowercase()}"),
                        )
                    }
                }

                // Transport & Display section (UDP switch + segmented transport + live resolution)
                ShinGroupedSection {
                    ShinGroupedRow(
                        title = stringResource(ShinStrings.ScreenToolbarUdp.resourceId),
                        leadingIcon = ShinIcons.Activity,
                        leadingIconInBadge = true,
                        leadingIconTint = Color(
                            if (state.transportKind == ScreenTransportKind.UDP_ACTIVE) {
                                palette.live
                            } else {
                                palette.text
                            },
                        ),
                        trailingContent = {
                            ShinSwitchControl(
                                checked = state.udpEnabled,
                                onCheckedChange = null,
                            )
                        },
                        showChevron = false,
                        showDivider = true,
                        onClick = { onToggleUdp(!state.udpEnabled) },
                        modifier = Modifier.testTag("screen-quality-udp-switch"),
                    )

                    Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = ShinSpacing.lg.dp, vertical = 10.dp),
                    ) {
                        ShinSegmentedControl(
                            options = listOf(
                                stringResource(ShinStrings.ScreenToolbarSshOnly.resourceId),
                                stringResource(ShinStrings.ScreenToolbarUdpActive.resourceId),
                            ),
                            selectedIndex = if (state.udpEnabled) 1 else 0,
                            onSelect = { index -> onToggleUdp(index == 1) },
                            modifier = Modifier.testTag("screen-quality-transport-segmented"),
                        )
                    }

                    if (state.frameWidth > 0 && state.frameHeight > 0) {
                        ShinHairline(startIndent = 56.dp)
                        ShinGroupedRow(
                            title = stringResource(ShinStrings.ScreenTitle.resourceId),
                            value = "${state.frameWidth}\u00D7${state.frameHeight}",
                            leadingContent = {
                                ShinStatusDot(
                                    tone = if (state.transportKind == ScreenTransportKind.UDP_ACTIVE) {
                                        ShinStatusTone.Live
                                    } else {
                                        ShinStatusTone.Idle
                                    },
                                    size = 7.dp,
                                )
                            },
                            showChevron = false,
                        )
                    }
                }
            }
            }
        }
    }
}
