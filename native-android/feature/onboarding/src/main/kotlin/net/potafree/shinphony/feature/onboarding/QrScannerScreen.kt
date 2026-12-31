package net.potafree.shinphony.feature.onboarding

import android.Manifest
import android.content.ClipData
import android.content.ClipboardManager
import android.content.pm.PackageManager
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageProxy
import androidx.camera.core.Preview
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import androidx.lifecycle.compose.LocalLifecycleOwner
import net.potafree.shinphony.design.ShinRadius
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.ShinEmptyState
import net.potafree.shinphony.design.compose.ShinGroupedSection
import net.potafree.shinphony.design.compose.ShinIconButton
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinPrimaryButton
import net.potafree.shinphony.design.compose.ShinSecondaryButton
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.design.compose.ShinTopBar
import net.potafree.shinphony.l10n.ShinStrings
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

private const val PAIR_INSTALL_COMMAND = "curl -fsSL https://shinphony.app/pair"
private const val STEP_INSTALL_INDEX = 1

@Composable
fun QrScannerScreen(
    onQrCodeScanned: (String) -> Unit,
    onManualSetupClick: () -> Unit,
    onClose: () -> Unit,
    modifier: Modifier = Modifier,
    scannerActive: Boolean = true,
    overridePermissionGranted: Boolean? = null,
    onImportOpenSsh: (() -> Unit)? = null,
    onScanQrPhoto: (() -> Unit)? = null,
) {
    val context = LocalContext.current
    val palette = ShinTheme.palette
    val isDark = ShinTheme.dark
    val hasCamera = remember(context) {
        context.packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY)
    }
    var cameraReady by remember { mutableStateOf(true) }

    var hasCameraPermission by remember(context, overridePermissionGranted) {
        mutableStateOf(
            overridePermissionGranted ?: (
                ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) ==
                    PackageManager.PERMISSION_GRANTED
                ),
        )
    }
    var commandCopied by remember { mutableStateOf(false) }

    val permissionLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.RequestPermission(),
    ) { granted ->
        hasCameraPermission = granted
    }

    Column(
        modifier = modifier
            .fillMaxSize()
            .background(Color(palette.groupedBackground))
            .testTag("onboarding-qr-scanner"),
    ) {
        ShinTopBar(
            title = stringResource(ShinStrings.OnboardingTitle.resourceId),
            containerColor = Color(palette.groupedBackground),
            showBottomHairline = true,
            trailingActions = {
                ShinIconButton(
                    icon = ShinIcons.Close,
                    contentDescription = stringResource(ShinStrings.TerminalClose.resourceId),
                    onClick = onClose,
                    elevated = true,
                    iconSize = 16.dp,
                    modifier = Modifier.testTag("qr-scanner-close"),
                )
            },
            modifier = Modifier.testTag("qr-scanner-topbar"),
        )

        Column(
            modifier = Modifier
                .fillMaxWidth()
                .weight(1f)
                .verticalScroll(rememberScrollState())
                .padding(horizontal = ShinSpacing.lg.dp, vertical = ShinSpacing.lg.dp),
            verticalArrangement = Arrangement.spacedBy(ShinSpacing.lg.dp),
        ) {
            // Monochrome step header + copyable Hook install command card (matches onboarding-pairing-install.png)
            Column(verticalArrangement = Arrangement.spacedBy(ShinSpacing.md.dp)) {
                Row(
                    horizontalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Box(
                        modifier = Modifier
                            .size(24.dp)
                            .clip(CircleShape)
                            .background(Color(palette.accent))
                            .testTag("onboarding-step-badge"),
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(
                            text = STEP_INSTALL_INDEX.toString(),
                            color = Color(palette.onAccent),
                            style = ShinTheme.typography.badgeLabel.copy(fontWeight = FontWeight.Bold),
                        )
                    }
                    Text(
                        text = stringResource(ShinStrings.OnboardingScanQr.resourceId),
                        color = Color(palette.text),
                        style = ShinTheme.typography.headline,
                    )
                }

                ShinGroupedSection(
                    showBorder = !isDark,
                    modifier = Modifier.testTag("onboarding-command-card"),
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(start = ShinSpacing.md.dp, end = 4.dp, top = 4.dp, bottom = 4.dp),
                        horizontalArrangement = Arrangement.spacedBy(4.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            text = PAIR_INSTALL_COMMAND,
                            color = Color(palette.text),
                            style = ShinTheme.typography.monoMeta.copy(fontSize = 12.sp),
                            maxLines = 1,
                            softWrap = false,
                            modifier = Modifier
                                .weight(1f)
                                .horizontalScroll(rememberScrollState()),
                        )
                        ShinIconButton(
                            icon = if (commandCopied) ShinIcons.Check else ShinIcons.Copy,
                            contentDescription = stringResource(ShinStrings.TerminalSelectionCopy.resourceId),
                            onClick = {
                                val clipboard = context.getSystemService(ClipboardManager::class.java)
                                clipboard?.setPrimaryClip(ClipData.newPlainText("shinphony-pair", PAIR_INSTALL_COMMAND))
                                commandCopied = true
                            },
                            tint = Color(if (commandCopied) palette.live else palette.text),
                            elevated = true,
                            modifier = Modifier.testTag("onboarding-copy-command"),
                        )
                    }
                }
            }

            if (hasCameraPermission && (hasCamera || overridePermissionGranted == true) && cameraReady) {
                Column(verticalArrangement = Arrangement.spacedBy(ShinSpacing.md.dp)) {
                    Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .aspectRatio(1f)
                            .clip(RoundedCornerShape(ShinRadius.card.dp))
                            .background(Color(palette.raised))
                            .border(0.5.dp, Color(palette.hairline), RoundedCornerShape(ShinRadius.card.dp)),
                        contentAlignment = Alignment.Center,
                    ) {
                        CameraXQrPreview(
                            active = scannerActive,
                            onQrDecoded = onQrCodeScanned,
                            onUnavailable = { cameraReady = false },
                            modifier = Modifier.fillMaxSize(),
                        )
                        Box(
                            modifier = Modifier
                                .fillMaxWidth(0.68f)
                                .aspectRatio(1f)
                                .border(
                                    2.dp,
                                    Color(palette.onAccent).copy(alpha = 0.85f),
                                    RoundedCornerShape(ShinRadius.card.dp),
                                ),
                        )
                    }
                    Text(
                        text = stringResource(ShinStrings.OnboardingScanHint.resourceId),
                        color = Color(palette.secondary),
                        style = ShinTheme.typography.subheadline,
                        textAlign = TextAlign.Center,
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
            } else if (hasCamera && !hasCameraPermission || overridePermissionGranted == false) {
                ShinGroupedSection(
                    showBorder = !isDark,
                    modifier = Modifier.testTag("qr-permission-card"),
                ) {
                    ShinEmptyState(
                        icon = ShinIcons.QrCode,
                        title = stringResource(ShinStrings.OnboardingCameraPermissionTitle.resourceId),
                        subtitle = stringResource(ShinStrings.OnboardingCameraPermissionMessage.resourceId),
                        extraContent = {
                            Spacer(modifier = Modifier.height(4.dp))
                            ShinPrimaryButton(
                                text = stringResource(ShinStrings.OnboardingGrantPermission.resourceId),
                                onClick = { permissionLauncher.launch(Manifest.permission.CAMERA) },
                                leadingIcon = ShinIcons.QrCode,
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .testTag("qr-grant-permission-button"),
                            )
                        },
                    )
                }
            }
        }

        Column(
            modifier = Modifier
                .fillMaxWidth()
                .background(Color(palette.groupedBackground))
                .windowInsetsPadding(WindowInsets.navigationBars)
                .padding(horizontal = ShinSpacing.lg.dp, vertical = ShinSpacing.md.dp),
        ) {
            if (onScanQrPhoto != null && scannerActive) {
                ShinSecondaryButton(
                    text = stringResource(ShinStrings.OnboardingScanQrPhoto.resourceId),
                    onClick = onScanQrPhoto,
                    leadingIcon = ShinIcons.Image,
                    modifier = Modifier.fillMaxWidth().testTag("qr-scan-photo-button"),
                )
                Spacer(modifier = Modifier.height(8.dp))
            }
            if (onImportOpenSsh != null) {
                ShinSecondaryButton(
                    text = stringResource(ShinStrings.OpensshImportTitle.resourceId),
                    onClick = onImportOpenSsh,
                    leadingIcon = ShinIcons.FileText,
                    modifier = Modifier.fillMaxWidth().testTag("qr-import-openssh-button"),
                )
                Spacer(modifier = Modifier.height(8.dp))
            }
            ShinSecondaryButton(
                text = stringResource(ShinStrings.OnboardingManualSetup.resourceId),
                onClick = onManualSetupClick,
                leadingIcon = ShinIcons.Terminal,
                modifier = Modifier
                    .fillMaxWidth()
                    .testTag("qr-manual-setup-button"),
            )
        }
    }
}

@Composable
private fun CameraXQrPreview(
    active: Boolean,
    onQrDecoded: (String) -> Unit,
    onUnavailable: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val context = LocalContext.current
    val lifecycleOwner = LocalLifecycleOwner.current
    val previewView = remember(context) {
        PreviewView(context).apply {
            scaleType = PreviewView.ScaleType.FILL_CENTER
        }
    }
    val mainExecutor = remember(context) { ContextCompat.getMainExecutor(context) }
    val analysisExecutor = remember { Executors.newSingleThreadExecutor() }
    val dispatched = remember { AtomicBoolean(false) }

    DisposableEffect(lifecycleOwner, active, previewView) {
        if (!active) {
            onDispose {}
        } else {
            var disposed = false
            dispatched.set(false)
            val future = ProcessCameraProvider.getInstance(context)
            var boundProvider: ProcessCameraProvider? = null
            val listener = Runnable {
                if (disposed) return@Runnable
                val provider = runCatching { future.get() }.getOrNull()
                if (provider == null) {
                    onUnavailable()
                    return@Runnable
                }
                if (disposed) return@Runnable
                boundProvider = provider
                val preview = Preview.Builder().build().also {
                    it.surfaceProvider = previewView.surfaceProvider
                }
                val analysis = ImageAnalysis.Builder()
                    .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST)
                    .build()
                    .also { useCase ->
                        useCase.setAnalyzer(analysisExecutor) { imageProxy ->
                            analyzeImageProxy(imageProxy) { decoded ->
                                if (!disposed && dispatched.compareAndSet(false, true)) {
                                    mainExecutor.execute { onQrDecoded(decoded) }
                                }
                            }
                        }
                    }
                runCatching {
                    provider.unbindAll()
                    val selector = when {
                        provider.hasCamera(CameraSelector.DEFAULT_BACK_CAMERA) -> CameraSelector.DEFAULT_BACK_CAMERA
                        provider.hasCamera(CameraSelector.DEFAULT_FRONT_CAMERA) -> CameraSelector.DEFAULT_FRONT_CAMERA
                        else -> throw IllegalStateException("No camera available")
                    }
                    provider.bindToLifecycle(
                        lifecycleOwner,
                        selector,
                        preview,
                        analysis,
                    )
                }.onFailure { onUnavailable() }
            }
            future.addListener(listener, mainExecutor)

            onDispose {
                disposed = true
                runCatching { boundProvider?.unbindAll() }
                if (boundProvider == null && future.isDone) {
                    runCatching { future.get().unbindAll() }
                }
            }
        }
    }

    DisposableEffect(analysisExecutor) {
        onDispose { analysisExecutor.shutdownNow() }
    }

    AndroidView(
        factory = { previewView },
        modifier = modifier,
    )
}

private fun analyzeImageProxy(
    imageProxy: ImageProxy,
    onDecoded: (String) -> Unit,
) {
    try {
        val plane = imageProxy.planes.firstOrNull() ?: return
        val buffer = plane.buffer
        val bytes = ByteArray(buffer.remaining())
        buffer.get(bytes)
        val decoded = QrLuminanceDecoder.decodeYPlane(
            yPlane = bytes,
            width = imageProxy.width,
            height = imageProxy.height,
            rowStride = plane.rowStride,
            pixelStride = plane.pixelStride,
        )
        if (decoded != null) {
            onDecoded(decoded)
        }
    } finally {
        imageProxy.close()
    }
}
