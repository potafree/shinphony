package net.potafree.shinphony.feature.screen.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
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
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import net.potafree.shinphony.core.screenproto.HookAppState
import net.potafree.shinphony.core.screenproto.ScreenHostPlatform
import net.potafree.shinphony.design.ShinRadius
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.ShinBadge
import net.potafree.shinphony.design.compose.ShinBadgeTone
import net.potafree.shinphony.design.compose.ShinGroupedRow
import net.potafree.shinphony.design.compose.ShinGroupedSection
import net.potafree.shinphony.design.compose.ShinIcon
import net.potafree.shinphony.design.compose.ShinIconButton
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinPrimaryButton
import net.potafree.shinphony.design.compose.ShinSheetHeader
import net.potafree.shinphony.design.compose.ShinStatusDot
import net.potafree.shinphony.design.compose.ShinStatusTone
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.feature.screen.ScreenConnectionPhase
import net.potafree.shinphony.feature.screen.ScreenSetupAction
import net.potafree.shinphony.feature.screen.ScreenSetupErrorKind
import net.potafree.shinphony.feature.screen.ScreenTransportKind
import net.potafree.shinphony.feature.screen.ScreenUiState
import net.potafree.shinphony.l10n.ShinStrings

/**
 * In-window monochrome Hook App Setup / Status sheet (`Box` overlay — ZERO Popup/Dialog/ModalBottomSheet).
 * Matches iOS `ScreenHostStatusViewController` inset-grouped layout with `ShinSheetHeader`,
 * `ShinGroupedSection` capability rows, `ShinStatusDot`, crisp `ShinIcons`, and primary Connect/Setup CTA.
 */
@Composable
fun ScreenHostStatusSheet(
    state: ScreenUiState,
    offeredAction: ScreenSetupAction?,
    onSetupAction: (ScreenSetupAction) -> Unit,
    onRefresh: () -> Unit,
    onRetry: () -> Unit,
    onDisconnect: () -> Unit,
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

    val statusTone = when {
        state.setupErrorKind != ScreenSetupErrorKind.NONE -> ShinStatusTone.Danger
        state.hookStatus.state == HookAppState.READY -> ShinStatusTone.Live
        state.hookStatus.state == HookAppState.NEEDS_GRANTS ||
            state.hookStatus.state == HookAppState.SWITCHED_OFF ||
            state.hookStatus.state == HookAppState.UPDATE_AVAILABLE -> ShinStatusTone.NeedsYou
        state.hookStatus.state == HookAppState.NO_HOOK ||
            state.hookStatus.state == HookAppState.HOOK_TOO_OLD ||
            state.hookStatus.state == HookAppState.STATE_DIR_ERROR -> ShinStatusTone.Danger
        else -> ShinStatusTone.Idle
    }

    val statusBadgeTone = when (statusTone) {
        ShinStatusTone.Live -> ShinBadgeTone.Live
        ShinStatusTone.NeedsYou -> ShinBadgeTone.NeedsYou
        ShinStatusTone.Danger -> ShinBadgeTone.Danger
        ShinStatusTone.Idle, ShinStatusTone.Neutral -> ShinBadgeTone.Neutral
    }

    val statusRes = when (state.hookStatus.state) {
        HookAppState.READY -> ShinStrings.ScreenStatusReady
        HookAppState.NEEDS_GRANTS -> ShinStrings.ScreenStatusNeedsPermission
        HookAppState.NOT_INSTALLED -> ShinStrings.ScreenStatusNotInstalled
        HookAppState.HOOK_TOO_OLD, HookAppState.NO_HOOK -> ShinStrings.ScreenStatusOldHook
        HookAppState.STATE_DIR_ERROR -> ShinStrings.ScreenStatusStateDirError
        HookAppState.SWITCHED_OFF -> ShinStrings.ScreenSetupEnableSharing
        HookAppState.UPDATE_AVAILABLE -> ShinStrings.ScreenSetupUpdateApp
        HookAppState.ERROR, HookAppState.UNKNOWN -> when (state.phase) {
            ScreenConnectionPhase.CONNECTING, ScreenConnectionPhase.CHECKING -> ShinStrings.ScreenConnecting
            ScreenConnectionPhase.CONNECTED -> ShinStrings.ScreenConnected
            ScreenConnectionPhase.PAUSED -> ShinStrings.ScreenPaused
            ScreenConnectionPhase.DISCONNECTED, ScreenConnectionPhase.IDLE, ScreenConnectionPhase.ERROR ->
                ShinStrings.ScreenDisconnected
        }
    }

    val footerRes = when (state.platform) {
        ScreenHostPlatform.MACOS -> ShinStrings.ScreenFooterMacos
        ScreenHostPlatform.LINUX -> ShinStrings.ScreenFooterLinux
        ScreenHostPlatform.WINDOWS -> ShinStrings.ScreenFooterWindows
        ScreenHostPlatform.UNKNOWN -> null
    }

    val recoveryRes = when (state.setupErrorKind) {
        ScreenSetupErrorKind.TCP_FORWARDING_BLOCKED -> ShinStrings.ScreenStatusTcpForwardingBlocked
        ScreenSetupErrorKind.STATE_DIR_ERROR -> ShinStrings.ScreenStatusStateDirError
        else -> null
    }

    val isConnectedOrPaused = state.phase == ScreenConnectionPhase.CONNECTED || state.phase == ScreenConnectionPhase.PAUSED
    val screenStatus = state.hookStatus.screenStatus
    val showPermissionsRow = screenStatus != null && screenStatus.installed

    BoxWithConstraints(
        modifier = modifier
            .fillMaxSize()
            .testTag("screen-setup-sheet"),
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
                    .testTag("screen-setup-card"),
            ) {
            ShinSheetHeader(
                title = stringResource(ShinStrings.ScreenSetupTitle.resourceId),
                trailingAction = {
                    ShinIconButton(
                        icon = ShinIcons.Check,
                        contentDescription = stringResource(ShinStrings.TerminalClose.resourceId),
                        onClick = onDismiss,
                        elevated = true,
                        iconSize = 18.dp,
                        modifier = Modifier.testTag("screen-setup-close"),
                    )
                },
                modifier = Modifier.testTag("screen-setup-header"),
            )

            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState())
                    .padding(horizontal = ShinSpacing.lg.dp, vertical = ShinSpacing.md.dp),
                verticalArrangement = Arrangement.spacedBy(ShinSpacing.md.dp),
            ) {
                // Host & Capability Inset-Grouped Section
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    ShinGroupedSection(
                        header = state.hostName.takeIf { it.isNotBlank() },
                        modifier = Modifier.testTag("screen-setup-status-section"),
                    ) {
                        val version = state.hookStatus.version?.takeIf { it.isNotBlank() }
                        val statusLabel = stringResource(statusRes.resourceId)
                        ShinGroupedRow(
                            title = stringResource(ShinStrings.ScreenTitle.resourceId),
                            leadingContent = {
                                ShinStatusDot(
                                    tone = statusTone,
                                    size = 8.dp,
                                    showRing = statusTone == ShinStatusTone.Live,
                                    modifier = Modifier.testTag("screen-setup-status-dot"),
                                )
                            },
                            trailingContent = {
                                ShinBadge(
                                    text = if (version != null) "$statusLabel \u00B7 $version" else statusLabel,
                                    tone = statusBadgeTone,
                                )
                            },
                            showDivider = showPermissionsRow || isConnectedOrPaused,
                        )

                        if (screenStatus != null && screenStatus.installed) {
                            val permGranted = screenStatus.screenPermission && screenStatus.inputPermission
                            ShinGroupedRow(
                                title = stringResource(
                                    if (permGranted) {
                                        ShinStrings.ScreenStatusReady.resourceId
                                    } else {
                                        ShinStrings.ScreenStatusNeedsPermission.resourceId
                                    },
                                ),
                                subtitle = screenStatus.desktop?.takeIf { it.isNotBlank() },
                                leadingIcon = ShinIcons.Shield,
                                leadingIconInBadge = true,
                                leadingIconTint = Color(if (permGranted) palette.live else palette.warning),
                                showDivider = isConnectedOrPaused,
                            )
                        }

                        if (isConnectedOrPaused) {
                            val transportRes = if (state.transportKind == ScreenTransportKind.UDP_ACTIVE) {
                                ShinStrings.ScreenToolbarUdpActive
                            } else {
                                ShinStrings.ScreenToolbarSshOnly
                            }
                            ShinGroupedRow(
                                title = stringResource(transportRes.resourceId),
                                value = if (state.frameWidth > 0 && state.frameHeight > 0) {
                                    "${state.frameWidth}\u00D7${state.frameHeight}"
                                } else {
                                    null
                                },
                                leadingIcon = ShinIcons.Activity,
                                leadingIconInBadge = true,
                                leadingIconTint = Color(
                                    if (state.transportKind == ScreenTransportKind.UDP_ACTIVE) {
                                        palette.live
                                    } else {
                                        palette.text
                                    },
                                ),
                            )
                        }
                    }

                    // Platform-specific footer guidance (macOS / Linux / Windows)
                    footerRes?.let { res ->
                        Text(
                            text = stringResource(res.resourceId),
                            color = Color(palette.secondary),
                            style = ShinTheme.typography.footnote,
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = ShinSpacing.lg.dp)
                                .testTag("screen-setup-platform-footer"),
                        )
                    }
                }

                // Actionable recovery notice for AllowTcpForwarding or state-dir errors
                recoveryRes?.let { res ->
                    val noticeShape = RoundedCornerShape(ShinRadius.groupedCard.dp)
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(noticeShape)
                            .background(Color(palette.danger).copy(alpha = if (isDark) 0.14f else 0.08f))
                            .border(0.5.dp, Color(palette.danger).copy(alpha = 0.35f), noticeShape)
                            .padding(ShinSpacing.md.dp)
                            .testTag("screen-setup-recovery-notice"),
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                        verticalAlignment = Alignment.Top,
                    ) {
                        ShinIcon(
                            imageVector = ShinIcons.Warning,
                            contentDescription = null,
                            tint = Color(palette.danger),
                            size = 18.dp,
                        )
                        Text(
                            text = stringResource(res.resourceId),
                            color = Color(palette.danger),
                            style = ShinTheme.typography.footnote,
                            modifier = Modifier.weight(1f),
                        )
                    }
                }

                // Primary Setup or Connect CTA
                val resolvedAction = offeredAction ?: when (state.hookStatus.state) {
                    HookAppState.NOT_INSTALLED -> ScreenSetupAction.INSTALL_APP
                    HookAppState.UPDATE_AVAILABLE -> ScreenSetupAction.UPDATE_APP
                    else -> null
                }
                if (resolvedAction != null) {
                    val actionRes = when (resolvedAction) {
                        ScreenSetupAction.INSTALL_HOOK -> ShinStrings.ScreenSetupInstallHook
                        ScreenSetupAction.INSTALL_APP -> ShinStrings.ScreenSetupInstallApp
                        ScreenSetupAction.UPDATE_APP -> ShinStrings.ScreenSetupUpdateApp
                        ScreenSetupAction.ENABLE_SHARING -> ShinStrings.ScreenSetupEnableSharing
                        ScreenSetupAction.SHOW_PERMISSION_PROMPT -> ShinStrings.ScreenStatusNeedsPermission
                    }
                    ShinPrimaryButton(
                        text = stringResource(actionRes.resourceId),
                        onClick = { onSetupAction(resolvedAction) },
                        enabled = !state.isBusy,
                        leadingIcon = ShinIcons.RemoteScreen,
                        modifier = Modifier
                            .fillMaxWidth()
                            .testTag("screen-setup-primary-action"),
                    )
                } else if (state.hookStatus.state == HookAppState.READY && !isConnectedOrPaused) {
                    ShinPrimaryButton(
                        text = stringResource(ShinStrings.ScreenOpenRemoteScreen.resourceId),
                        onClick = onRetry,
                        enabled = !state.isBusy,
                        leadingIcon = ShinIcons.RemoteScreen,
                        modifier = Modifier
                            .fillMaxWidth()
                            .testTag("screen-setup-connect-action"),
                    )
                }

                // Inset-grouped secondary actions (Check again / Retry / Disconnect)
                ShinGroupedSection {
                    ShinGroupedRow(
                        title = stringResource(ShinStrings.ScreenSetupRefresh.resourceId),
                        leadingIcon = ShinIcons.Refresh,
                        leadingIconInBadge = true,
                        trailingContent = {},
                        enabled = !state.isBusy,
                        showChevron = false,
                        showDivider = true,
                        onClick = onRefresh,
                        modifier = Modifier.testTag("screen-setup-refresh"),
                    )
                    ShinGroupedRow(
                        title = stringResource(ShinStrings.ScreenSetupRetry.resourceId),
                        leadingIcon = ShinIcons.RemoteScreen,
                        leadingIconInBadge = true,
                        trailingContent = {},
                        enabled = !state.isBusy,
                        showChevron = false,
                        showDivider = isConnectedOrPaused,
                        onClick = onRetry,
                        modifier = Modifier.testTag("screen-setup-retry"),
                    )
                    if (isConnectedOrPaused) {
                        ShinGroupedRow(
                            title = stringResource(ShinStrings.ScreenDisconnect.resourceId),
                            leadingIcon = ShinIcons.Disconnect,
                            leadingIconInBadge = true,
                            trailingContent = {},
                            destructive = true,
                            showChevron = false,
                            onClick = onDisconnect,
                            modifier = Modifier.testTag("screen-setup-disconnect"),
                        )
                    }
                }
            }
            }
        }
    }
}

@Composable
fun ScreenSetupSheet(
    state: ScreenUiState,
    offeredAction: ScreenSetupAction?,
    onSetupAction: (ScreenSetupAction) -> Unit,
    onRefresh: () -> Unit,
    onRetry: () -> Unit,
    onDisconnect: () -> Unit,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
) {
    ScreenHostStatusSheet(
        state = state,
        offeredAction = offeredAction,
        onSetupAction = onSetupAction,
        onRefresh = onRefresh,
        onRetry = onRetry,
        onDisconnect = onDisconnect,
        onDismiss = onDismiss,
        modifier = modifier,
    )
}
