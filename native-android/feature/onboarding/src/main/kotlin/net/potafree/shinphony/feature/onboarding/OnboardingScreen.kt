package net.potafree.shinphony.feature.onboarding

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import net.potafree.shinphony.core.pairing.PairingStage
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.ShinAdaptiveModalCard
import net.potafree.shinphony.design.compose.ShinBookPane
import net.potafree.shinphony.design.compose.ShinIcon
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinPrimaryButton
import net.potafree.shinphony.design.compose.ShinReadableWidth
import net.potafree.shinphony.design.compose.ShinStatusDot
import net.potafree.shinphony.design.compose.ShinStatusTone
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.l10n.ShinStrings

@Composable
fun OnboardingScreen(
    controller: OnboardingController,
    onPaired: (PairingStage.Completed) -> Unit,
    onServerSaved: (SavedServerDraft) -> Unit,
    onServerDeleted: ((String) -> Unit)? = null,
    onClose: () -> Unit,
    modifier: Modifier = Modifier,
    onSelectDeviceKey: (() -> Unit)? = null,
    onCopyDevicePublicKey: ((String) -> Unit)? = null,
    bookHingeLeftDp: Dp = 0.dp,
    bookHingeWidthDp: Dp = 0.dp,
    onImportOpenSsh: (() -> Unit)? = null,
    onScanQrPhoto: (() -> Unit)? = null,
) {
    val state by controller.uiState.collectAsStateWithLifecycle()
    val palette = ShinTheme.palette

    LaunchedEffect(state.pairingStage) {
        val stage = state.pairingStage
        if (stage is PairingStage.Completed) {
            onPaired(stage)
        }
    }

    Box(
        modifier = modifier
            .fillMaxSize()
            .background(Color(palette.groupedBackground)),
    ) {
        ShinBookPane(
            bookHingeLeftDp = bookHingeLeftDp,
            bookHingeWidthDp = bookHingeWidthDp,
            contentAlignment = Alignment.TopCenter,
        ) {
            Box(Modifier.widthIn(max = ShinReadableWidth).fillMaxSize()) {
                when (state.route) {
                    OnboardingRoute.QR_SCANNER -> {
                        QrScannerScreen(
                            onQrCodeScanned = controller::onQrCodeScanned,
                            onManualSetupClick = { controller.openManualForm() },
                            onImportOpenSsh = onImportOpenSsh,
                            onScanQrPhoto = onScanQrPhoto,
                            onClose = onClose,
                            scannerActive = state.pairingStage is PairingStage.Idle ||
                                state.pairingStage is PairingStage.Cancelled ||
                                state.pairingStage is PairingStage.Failed,
                        )
                    }
                    OnboardingRoute.MANUAL_FORM -> {
                        ServerFormScreen(
                            state = state.formState,
                            onStateChange = controller::updateForm,
                            onSave = {
                                controller.submitForm()?.let(onServerSaved)
                            },
                            onDelete = state.formState.editingServerId?.let { id ->
                                onServerDeleted?.let { deleteFn -> { deleteFn(id) } }
                            },
                            onCancel = {
                                if (state.formState.isEditing) onClose() else controller.openQrScanner()
                            },
                            onSelectDeviceKey = onSelectDeviceKey,
                            onCopyDevicePublicKey = onCopyDevicePublicKey,
                        )
                    }
                }
            }
        }

        when (val stage = state.pairingStage) {
            is PairingStage.VerifySas -> {
                PairingVerificationSheet(
                    stage = stage,
                    onConfirm = controller::confirmSas,
                    onRetry = controller::retryPairing,
                    onCancel = controller::cancelPairing,
                    bookHingeLeftDp = bookHingeLeftDp,
                    bookHingeWidthDp = bookHingeWidthDp,
                )
            }
            is PairingStage.FetchingHello, is PairingStage.SendingGrant -> {
                StatusBannerOverlay(
                    message = stringResource(ShinStrings.OnboardingPairingConnecting.resourceId),
                    actionLabel = null,
                    onAction = null,
                    tone = BannerTone.INFO,
                    bookHingeLeftDp = bookHingeLeftDp,
                    bookHingeWidthDp = bookHingeWidthDp,
                )
            }
            is PairingStage.Failed -> {
                StatusBannerOverlay(
                    message = stringResource(ShinStrings.OnboardingPairingFailed.resourceId),
                    actionLabel = stringResource(ShinStrings.OnboardingPairingRetry.resourceId),
                    onAction = controller::retryPairing,
                    tone = BannerTone.ERROR,
                    bookHingeLeftDp = bookHingeLeftDp,
                    bookHingeWidthDp = bookHingeWidthDp,
                )
            }
            is PairingStage.Completed -> {
                StatusBannerOverlay(
                    message = stringResource(ShinStrings.OnboardingPairingSuccess.resourceId),
                    actionLabel = null,
                    onAction = null,
                    tone = BannerTone.SUCCESS,
                    bookHingeLeftDp = bookHingeLeftDp,
                    bookHingeWidthDp = bookHingeWidthDp,
                )
            }
            is PairingStage.Idle, is PairingStage.Cancelled -> Unit
        }
    }
}

private enum class BannerTone { INFO, SUCCESS, ERROR }

@Composable
private fun StatusBannerOverlay(
    message: String,
    actionLabel: String?,
    onAction: (() -> Unit)?,
    tone: BannerTone,
    bookHingeLeftDp: Dp = 0.dp,
    bookHingeWidthDp: Dp = 0.dp,
) {
    val palette = ShinTheme.palette
    ShinAdaptiveModalCard(
        bookHingeLeftDp = bookHingeLeftDp,
        bookHingeWidthDp = bookHingeWidthDp,
        onDismiss = {},
        showScrim = false,
        cardModifier = Modifier.testTag("onboarding-status-banner"),
    ) {
        Column(
            modifier = Modifier.fillMaxWidth().padding(ShinSpacing.lg.dp),
            verticalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp),
        ) {
            Row(
                horizontalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                when (tone) {
                    BannerTone.ERROR -> ShinIcon(
                        imageVector = ShinIcons.Warning,
                        contentDescription = null,
                        tint = Color(palette.danger),
                        size = 18.dp,
                    )
                    BannerTone.SUCCESS -> ShinIcon(
                        imageVector = ShinIcons.Check,
                        contentDescription = null,
                        tint = Color(palette.live),
                        size = 18.dp,
                    )
                    BannerTone.INFO -> ShinStatusDot(
                        tone = ShinStatusTone.NeedsYou,
                        size = 8.dp,
                        showRing = true,
                    )
                }
                Text(
                    text = message,
                    color = Color(if (tone == BannerTone.ERROR) palette.danger else palette.text),
                    style = ShinTheme.typography.subheadline,
                    modifier = Modifier.weight(1f),
                )
            }
            if (actionLabel != null && onAction != null) {
                ShinPrimaryButton(
                    text = actionLabel,
                    onClick = onAction,
                    leadingIcon = ShinIcons.Refresh,
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        }
    }
}
