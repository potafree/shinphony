package net.potafree.shinphony

import android.Manifest
import android.content.BroadcastReceiver
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.ImageDecoder
import java.nio.ByteBuffer
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.provider.OpenableColumns
import android.system.Os
import android.system.OsConstants
import android.view.HapticFeedbackConstants
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.ViewGroup
import android.widget.FrameLayout
import androidx.activity.OnBackPressedCallback
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.biometric.BiometricManager
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.displayCutout
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.systemBars
import androidx.compose.foundation.layout.union
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.movableContentOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInWindow
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.ComposeView
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import androidx.core.view.ViewCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsAnimationCompat
import androidx.core.view.WindowInsetsCompat
import androidx.fragment.app.FragmentActivity
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import androidx.window.layout.WindowInfoTracker
import androidx.window.layout.WindowLayoutInfo
import androidx.window.layout.WindowMetricsCalculator
import java.util.concurrent.ConcurrentHashMap
import kotlin.math.roundToInt
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import net.potafree.shinphony.app.AppDestination
import net.potafree.shinphony.app.CapturedTerminalSnapshot
import net.potafree.shinphony.app.NotificationPermissionPromptOverlay
import net.potafree.shinphony.app.PendingImageAttachment
import net.potafree.shinphony.app.PushUiMessageFormatter
import net.potafree.shinphony.app.QuestionPanelOverlay
import net.potafree.shinphony.app.ShinphonyAppCoordinator
import net.potafree.shinphony.app.TerminalRuntimeAdapter
import net.potafree.shinphony.app.TerminalSessionHandle
import net.potafree.shinphony.app.TofuHostKeyOverlay
import net.potafree.shinphony.core.auth.CredentialGate
import net.potafree.shinphony.core.connect.HostKeyDecision
import net.potafree.shinphony.core.files.AttachmentUploadItem
import net.potafree.shinphony.core.files.UploadCancelReason
import net.potafree.shinphony.core.models.NewSessionDraft
import net.potafree.shinphony.core.models.session.SessionProvider
import net.potafree.shinphony.core.models.terminal.TerminalAppearance
import net.potafree.shinphony.core.models.terminal.KeyBarItem
import net.potafree.shinphony.core.models.terminal.LockableModifier
import net.potafree.shinphony.core.models.terminal.TerminalAccessoryAction
import net.potafree.shinphony.core.models.terminal.TerminalCellPos
import net.potafree.shinphony.core.models.terminal.TerminalSelectionRange
import net.potafree.shinphony.core.pairing.HttpPairingRelayTransport
import net.potafree.shinphony.core.pairing.PairingStage
import net.potafree.shinphony.core.routing.SwitcherInteractionMode
import net.potafree.shinphony.design.ShinSpacing
import net.potafree.shinphony.design.compose.ShinActionPill
import net.potafree.shinphony.design.compose.ShinCard
import net.potafree.shinphony.design.compose.ShinAdaptiveModalCard
import net.potafree.shinphony.design.compose.ShinBookPane
import net.potafree.shinphony.design.compose.ShinIcons
import net.potafree.shinphony.design.compose.ShinSecondaryButton
import net.potafree.shinphony.design.compose.ShinTextField
import net.potafree.shinphony.design.compose.ShinPrimaryButton
import net.potafree.shinphony.design.compose.ShinSwitch
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.feature.filesgit.FilesBrowserSheet
import net.potafree.shinphony.feature.filesgit.GitWorkspaceSheet
import net.potafree.shinphony.feature.filesgit.HcHistorySheet
import net.potafree.shinphony.feature.filesgit.HelperTreePeekBar
import net.potafree.shinphony.feature.filesgit.HerdrHelpersSheet
import net.potafree.shinphony.feature.filesgit.HostMonitorSheet
import net.potafree.shinphony.feature.filesgit.MarkdownViewerSheet
import net.potafree.shinphony.feature.filesgit.UploadCapsuleView
import net.potafree.shinphony.feature.home.HomeScreen
import net.potafree.shinphony.feature.home.NewSessionSheet
import net.potafree.shinphony.feature.home.QuickSwitcherOverlay
import net.potafree.shinphony.feature.home.SessionRenameOverlay
import net.potafree.shinphony.feature.onboarding.ConnectedSummarySheet
import net.potafree.shinphony.feature.onboarding.ConnectionFailureOverlay
import net.potafree.shinphony.feature.onboarding.DeleteComputerOverlay
import net.potafree.shinphony.feature.onboarding.OnboardingScreen
import net.potafree.shinphony.feature.onboarding.QrBitmapDecoder
import net.potafree.shinphony.feature.onboarding.OpenSshImportSheet
import net.potafree.shinphony.core.models.server.OpenSshConfigParser
import net.potafree.shinphony.feature.screen.ui.ScreenViewerOverlay
import net.potafree.shinphony.feature.screen.ScreenActiveSheet
import net.potafree.shinphony.feature.settings.AppSettingsStore
import net.potafree.shinphony.feature.settings.SettingsScreen
import net.potafree.shinphony.feature.settings.isOnDeviceSpeechAvailable
import net.potafree.shinphony.feature.settings.SettingsSubSheet
import net.potafree.shinphony.feature.settings.SshKeyImportValidation
import net.potafree.shinphony.feature.settings.SshKeyImportValidator
import net.potafree.shinphony.feature.settings.VoiceCloudClient
import net.potafree.shinphony.feature.terminal.input.TerminalGestureController
import net.potafree.shinphony.feature.terminal.input.TerminalImeInsetsController
import net.potafree.shinphony.feature.terminal.input.TerminalInputView
import net.potafree.shinphony.feature.terminal.input.ShortcutContext
import net.potafree.shinphony.feature.terminal.input.ShortcutKeyStroke
import net.potafree.shinphony.feature.terminal.input.TerminalShortcutAction
import net.potafree.shinphony.feature.terminal.input.TerminalShortcutRouter
import net.potafree.shinphony.feature.terminal.ui.ImageAnnotatorAndQualitySheet
import net.potafree.shinphony.feature.terminal.ui.TerminalKeyBar
import net.potafree.shinphony.feature.terminal.ui.TerminalKeyBarHostView
import net.potafree.shinphony.feature.terminal.ui.TerminalOverlaySheet
import net.potafree.shinphony.feature.terminal.ui.TerminalTabletopDeck
import net.potafree.shinphony.feature.terminal.ui.TerminalWorkspaceController
import net.potafree.shinphony.feature.terminal.ui.TerminalWorkspaceOverlay
import net.potafree.shinphony.feature.terminal.ui.VoicePreviewSheet
import net.potafree.shinphony.l10n.ShinStrings
import net.potafree.shinphony.m4a.ActiveM4aSheet
import net.potafree.shinphony.m4a.AndroidLocalTransferFileIo
import net.potafree.shinphony.m4a.AppFilesGitBridge
import net.potafree.shinphony.m4a.AppPushBridge
import net.potafree.shinphony.m4a.SftpTransferJobRunner
import net.potafree.shinphony.m4b.AndroidMediaAudioRecorder
import net.potafree.shinphony.m4b.AndroidSpeechRecognizerClient
import net.potafree.shinphony.m4b.AppLocaleManager
import net.potafree.shinphony.m4b.FoldablePostureCalculator
import net.potafree.shinphony.m4b.FoldablePostureState
import net.potafree.shinphony.m4b.FoldableTabletopTerminalFrame
import net.potafree.shinphony.m4b.VoiceDictationBridge
import net.potafree.shinphony.m4b.VoiceDictationStatus
import net.potafree.shinphony.m4b.VoiceDictationStatusPill
import net.potafree.shinphony.native.ghostty.GhosttyTerminalSession
import net.potafree.shinphony.native.screencodec.ScreenSurfaceHost
import net.potafree.shinphony.native.ssh.Libssh2SshClient
import net.potafree.shinphony.native.terminalgl.TerminalSurfaceHost
import net.potafree.shinphony.platform.network.AndroidConnectivityMonitor
import net.potafree.shinphony.platform.network.UserInitiatedTransferScheduler
import net.potafree.shinphony.platform.push.NotificationPermissionPrimerDecision
import net.potafree.shinphony.platform.push.NotificationPermissionPrimerModel
import net.potafree.shinphony.platform.push.PushProcessResult
import net.potafree.shinphony.platform.storage.ActivityForegroundAwaiter
import net.potafree.shinphony.platform.storage.AndroidKeystoreDeviceKeyProvider
import net.potafree.shinphony.platform.storage.BiometricPromptHelper
import net.potafree.shinphony.platform.storage.DataStoreKeyValueStore
import net.potafree.shinphony.platform.storage.TinkSecretVault
import net.potafree.shinphony.screen.NativeScreenRenderBridge
import net.potafree.shinphony.screen.ScreenSoftInputBridgeView
import net.potafree.shinphony.terminal.LocalTerminalSandbox
import net.potafree.shinphony.terminal.NativeTerminalHostBridge

class MainActivity : FragmentActivity() {
    internal lateinit var appCoordinator: ShinphonyAppCoordinator
        private set
    internal lateinit var appPushBridge: AppPushBridge
        private set
    internal lateinit var uidtScheduler: UserInitiatedTransferScheduler
        private set
    internal lateinit var terminalHost: TerminalSurfaceHost
        private set
    internal lateinit var terminalSession: GhosttyTerminalSession
        private set
    internal lateinit var terminalBridge: NativeTerminalHostBridge
        private set
    internal lateinit var terminalSandbox: LocalTerminalSandbox
        private set
    internal lateinit var terminalInputView: TerminalInputView
        private set
    internal lateinit var keyBarHostView: TerminalKeyBarHostView
        private set
    internal lateinit var workspaceController: TerminalWorkspaceController
        private set
    internal lateinit var imeInsetsController: TerminalImeInsetsController
        private set
    internal lateinit var voiceDictationBridge: VoiceDictationBridge
        private set
    internal var screenHost: ScreenSurfaceHost? = null
        private set
    internal var screenRenderBridge: NativeScreenRenderBridge? = null
        private set
    internal var screenSoftInputView: ScreenSoftInputBridgeView? = null
        private set

    private val _foldablePosture = MutableStateFlow(FoldablePostureState())
    internal val foldablePosture: StateFlow<FoldablePostureState> = _foldablePosture.asStateFlow()

    @Volatile
    private var latestWindowLayoutInfo: WindowLayoutInfo? = null

    @Volatile
    private var contentOriginX: Int = 0

    @Volatile
    private var contentOriginY: Int = 0

    @Volatile
    private var contentWidthPx: Int = 0

    @Volatile
    private var contentHeightPx: Int = 0

    @Volatile
    private var lastRawImeBottomPx: Int = 0

    private lateinit var terminalContainer: FrameLayout
    private var screenContainer: FrameLayout? = null
    private lateinit var connectivityMonitor: AndroidConnectivityMonitor
    private lateinit var foregroundAwaiter: ActivityForegroundAwaiter
    private val snapshotBitmaps = ConcurrentHashMap<String, Bitmap>()
    private val imeTranslationYPx = mutableFloatStateOf(0f)
    private var terminalFindRows by mutableStateOf<List<String>?>(null)
    private val handledShortcutKeys = mutableSetOf<Int>()
    private val showNotificationPrimer = mutableStateOf(false)
    private var notificationPrimerModel: NotificationPermissionPrimerModel? = null
    private var pendingPostNotificationAction: (() -> Unit)? = null
    private var networkCollectJob: Job? = null
    private var powerSaveReceiverRegistered: Boolean = false
    private var resourcesReleased: Boolean = false

    private val recordAudioPermissionLauncher = registerForActivityResult(
        ActivityResultContracts.RequestPermission(),
    ) { granted ->
        if (::voiceDictationBridge.isInitialized) {
            voiceDictationBridge.onPermissionResult(granted)
        }
    }

    private val postNotificationsPermissionLauncher = registerForActivityResult(
        ActivityResultContracts.RequestPermission(),
    ) { granted ->
        val showRationale = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            shouldShowRequestPermissionRationale(Manifest.permission.POST_NOTIFICATIONS)
        } else {
            false
        }
        notificationPrimerModel?.onPermissionResult(granted = granted, shouldShowRationale = showRationale)
        showNotificationPrimer.value = false
        val action = pendingPostNotificationAction
        pendingPostNotificationAction = null
        action?.invoke()
    }

    private val sshKeyImportPicker = registerForActivityResult(
        ActivityResultContracts.OpenDocument(),
    ) { uri ->
        if (uri == null || !::appCoordinator.isInitialized) return@registerForActivityResult
        lifecycleScope.launch(Dispatchers.IO) {
            val (rawName, reportedSize) = queryDisplayNameAndSize(uri)
            if (reportedSize > MAX_SSH_KEY_IMPORT_BYTES) return@launch
            val bytes = runCatching {
                contentResolver.openInputStream(uri)?.use { input ->
                    val out = java.io.ByteArrayOutputStream()
                    val buf = ByteArray(4 * 1024)
                    var total = 0
                    while (true) {
                        val read = input.read(buf)
                        if (read <= 0) break
                        total += read
                        if (total > MAX_SSH_KEY_IMPORT_BYTES) return@use null
                        out.write(buf, 0, read)
                    }
                    out.toByteArray()
                }
            }.getOrNull() ?: return@launch
            val pemText = String(bytes, Charsets.UTF_8)
            bytes.fill(0)
            val label = rawName.substringBeforeLast('.').ifBlank { "imported-key" }
            when (val validation = SshKeyImportValidator.validate(pemText, passphrase = null)) {
                is SshKeyImportValidation.Valid -> {
                    val imported = appCoordinator.importSshPrivateKey(
                        label = label,
                        pemText = pemText,
                        passphrase = null,
                    )
                    if (imported) {
                        runOnUiThread { appCoordinator.settingsController.closeSubSheet() }
                    } else {
                        runOnUiThread {
                            appCoordinator.settingsController.populateKeyImportDraft(
                                label = label,
                                pemText = pemText,
                                error = net.potafree.shinphony.feature.settings.SshKeyImportError.MALFORMED_BODY,
                            )
                        }
                    }
                }
                is SshKeyImportValidation.Invalid -> {
                    runOnUiThread {
                        appCoordinator.settingsController.populateKeyImportDraft(
                            label = label,
                            pemText = pemText,
                            error = validation.reason,
                        )
                    }
                }
            }
        }
    }

    override fun attachBaseContext(newBase: Context) {
        val wrapped = if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            AppLocaleManager.wrapContext(newBase)
        } else {
            newBase
        }
        super.attachBaseContext(wrapped)
    }

    private val qrPhotoPicker = registerForActivityResult(ActivityResultContracts.GetContent()) { uri ->
        if (uri == null || !::appCoordinator.isInitialized) return@registerForActivityResult
        lifecycleScope.launch {
            val decoded = withContext(Dispatchers.IO) {
                runCatching { QrBitmapDecoder.decodePhoto(contentResolver, uri) }.getOrNull()
            }
            if (appCoordinator.state.value.destination == AppDestination.ONBOARDING) {
                if (decoded != null) {
                    appCoordinator.onboardingController.onQrCodeScanned(decoded)
                } else {
                    android.widget.Toast.makeText(
                        this@MainActivity,
                        getString(ShinStrings.OnboardingPairingFailed.resourceId),
                        android.widget.Toast.LENGTH_SHORT,
                    ).show()
                }
            }
        }
    }

    private val openSshConfigPicker = registerForActivityResult(
        ActivityResultContracts.OpenDocument(),
    ) { uri ->
        if (uri == null || !::appCoordinator.isInitialized) return@registerForActivityResult
        lifecycleScope.launch(Dispatchers.IO) {
            val (_, reportedSize) = queryDisplayNameAndSize(uri)
            if (reportedSize > OpenSshConfigParser.MAX_INPUT_BYTES) {
                withContext(Dispatchers.Main) { showOpenSshConfigTooLarge() }
                return@launch
            }
            val bytes = runCatching {
                contentResolver.openInputStream(uri)?.use { input ->
                    val out = java.io.ByteArrayOutputStream()
                    val buf = ByteArray(4 * 1024)
                    var total = 0
                    while (true) {
                        val read = input.read(buf)
                        if (read <= 0) break
                        total += read
                        if (total > OpenSshConfigParser.MAX_INPUT_BYTES) {
                            runOnUiThread { showOpenSshConfigTooLarge() }
                            return@use null
                        }
                        out.write(buf, 0, read)
                    }
                    out.toByteArray()
                }
            }.getOrNull() ?: return@launch
            val text = String(bytes, Charsets.UTF_8)
            runOnUiThread {
                appCoordinator.updateOpenSshImportText(text)
            }
        }
    }

    private var attachmentPickerTarget: Pair<String, String>? = null

    private val terminalAttachmentPicker = registerForActivityResult(
        ActivityResultContracts.OpenMultipleDocuments(),
    ) { uris ->
        val (serverId, tabId) = attachmentPickerTarget ?: return@registerForActivityResult
        attachmentPickerTarget = null
        if (uris.isNullOrEmpty() || !::appCoordinator.isInitialized) return@registerForActivityResult
        lifecycleScope.launch {
            val items = withContext(Dispatchers.IO) { uris.mapNotNull { uri -> readAttachmentItem(uri) } }
            if (appCoordinator.state.value.activeRemoteServerId != serverId ||
                appCoordinator.state.value.activeTabId != tabId
            ) {
                showAttachmentCancelled()
                return@launch
            }
            if (items.size == 1 && isImageAttachment(items.first())) {
                val item = items.first()
                val decoded = withContext(Dispatchers.Default) { decodeBoundedAttachmentBitmap(item.bytes) }
                if (appCoordinator.state.value.activeRemoteServerId != serverId ||
                    appCoordinator.state.value.activeTabId != tabId
                ) {
                    decoded?.recycle()
                    showAttachmentCancelled()
                    return@launch
                }
                appCoordinator.openImageAnnotator(
                    PendingImageAttachment(
                        fileName = item.name,
                        sourceBytes = item.bytes,
                        mimeType = item.mimeType,
                        bitmap = decoded,
                        targetServerId = serverId,
                        targetTabId = tabId,
                    ),
                )
            } else if (items.isNotEmpty()) {
                if (appCoordinator.startAttachmentUpload(items, targetServerId = serverId, targetTabId = tabId) == null) {
                    showAttachmentCancelled()
                }
            }
        }
    }

    private val filesUploadPicker = registerForActivityResult(
        ActivityResultContracts.OpenDocument(),
    ) { uri ->
        if (!::appCoordinator.isInitialized) return@registerForActivityResult
        if (uri == null) {
            appCoordinator.completeFileUploadPicker(null)
            return@registerForActivityResult
        }
        runCatching { contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION) }
        val (rawName, size) = queryDisplayNameAndSize(uri)
        appCoordinator.completeFileUploadPicker(uri.toString(), rawName, size)
    }

    private val filesDownloadPicker = registerForActivityResult(
        ActivityResultContracts.CreateDocument("*/*"),
    ) { uri ->
        if (!::appCoordinator.isInitialized) return@registerForActivityResult
        if (uri != null) {
            runCatching { contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_WRITE_URI_PERMISSION) }
        }
        appCoordinator.completeFileDownloadPicker(uri?.toString())
    }

    private val powerSaveReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent?.action == PowerManager.ACTION_POWER_SAVE_MODE_CHANGED) {
                terminalBridge.refreshPowerSaveMode()
            }
        }
    }

    private val backCallback = object : OnBackPressedCallback(false) {
        override fun handleOnBackPressed() {
            if (showNotificationPrimer.value) {
                notificationPrimerModel?.onLaterTapped()
                showNotificationPrimer.value = false
                pendingPostNotificationAction = null
                return
            }
            if (terminalFindRows != null) {
                terminalFindRows = null
                return
            }
            if (!appCoordinator.handleBackPress()) {
                isEnabled = false
                onBackPressedDispatcher.onBackPressed()
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()

        val initialDark = (resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) ==
            Configuration.UI_MODE_NIGHT_YES
        val powerManager = getSystemService(Context.POWER_SERVICE) as? PowerManager

        terminalSession = GhosttyTerminalSession.create(
            cols = DEFAULT_COLS,
            rows = DEFAULT_ROWS,
            maxScrollback = DEFAULT_MAX_SCROLLBACK,
        )
        terminalSandbox = LocalTerminalSandbox(terminalSession)
        terminalHost = TerminalSurfaceHost(this).apply {
            layoutParams = FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            )
        }

        terminalBridge = NativeTerminalHostBridge(
            surfaceHost = terminalHost,
            sessionProvider = { terminalSession },
            powerManager = powerManager,
            onSendInput = { bytes ->
                if (::terminalInputView.isInitialized) {
                    terminalInputView.noteKeystroke()
                }
                if (::appCoordinator.isInitialized && appCoordinator.state.value.activeTabId != null) {
                    appCoordinator.sendActiveTerminalInput(bytes)
                } else {
                    terminalSandbox.handleInput(bytes)
                }
            },
            onResizeGrid = { cols, rows ->
                if (::appCoordinator.isInitialized) {
                    appCoordinator.resizeActiveTerminal(cols, rows)
                }
            },
        )

        val shinphonyApp = application as? ShinphonyApplication
        val kvStore = shinphonyApp?.keyValueStore
            ?: DataStoreKeyValueStore.create(applicationContext, scope = lifecycleScope)
        val secretVault = shinphonyApp?.secretVault
            ?: TinkSecretVault.create(applicationContext, scope = lifecycleScope)
        val deviceKeyProvider = shinphonyApp?.deviceKeyProvider
            ?: AndroidKeystoreDeviceKeyProvider(metadataStore = kvStore)
        foregroundAwaiter = ActivityForegroundAwaiter(initialForeground = true)
        val hasStrongBiometrics = BiometricManager.from(this)
            .canAuthenticate(BiometricManager.Authenticators.BIOMETRIC_STRONG) ==
            BiometricManager.BIOMETRIC_SUCCESS
        val biometricHelper = BiometricPromptHelper(
            activityProvider = { if (isFinishing || isDestroyed) null else this },
            titleProvider = { getString(ShinStrings.BiometricUnlockTitle.resourceId) },
            negativeButtonTextProvider = { getString(ShinStrings.TerminalCancel.resourceId) },
        )
        val credentialGate = CredentialGate(
            authenticator = biometricHelper,
            foregroundAwaiter = foregroundAwaiter,
        )
        val sshClient = Libssh2SshClient(
            deviceKeyProvider = deviceKeyProvider,
            credentialGate = credentialGate,
        )
        val pairingRelayTransport = HttpPairingRelayTransport(baseUrl = DEFAULT_PAIRING_RELAY_URL)
        val terminalRuntime = AndroidTerminalRuntimeAdapter()

        appPushBridge = shinphonyApp?.appPushBridge ?: AppPushBridge(
            context = applicationContext,
            keyValueStore = kvStore,
            secretVault = secretVault,
            scope = lifecycleScope,
        )
        uidtScheduler = shinphonyApp?.uidtScheduler ?: UserInitiatedTransferScheduler(applicationContext)

        appCoordinator = ShinphonyAppCoordinator(
            scope = lifecycleScope,
            ioDispatcher = Dispatchers.IO,
            keyValueStore = kvStore,
            secretVault = secretVault,
            sshClient = sshClient,
            deviceKeyProvider = deviceKeyProvider,
            credentialGate = credentialGate,
            pairingRelayTransport = pairingRelayTransport,
            terminalBridge = terminalBridge,
            terminalRuntime = terminalRuntime,
            initialTerminalTitle = getString(ShinStrings.TerminalDefaultTitle.resourceId),
            initialDarkChrome = initialDark,
            biometricPromptReason = getString(ShinStrings.BiometricUnlockSubtitle.resourceId),
            requireBiometricForPairing = hasStrongBiometrics,
            onVoiceCloudRewrite = { transcript, config, apiKey ->
                net.potafree.shinphony.feature.settings.VoiceCloudClient().rewrite(transcript, config, apiKey)
            },
            onCopyToClipboard = ::copyToClipboard,
            startGraceService = { false },
            screenRenderBridgeFactory = ::createNativeScreenRenderBridge,
            onScreenKeyboardToggle = ::toggleScreenKeyboard,
            onScreenClosed = ::clearScreenViews,
            onServerInvalidatedExternal = { serverId ->
                shinphonyApp?.backgroundLeasePool?.evict(serverId)
            },
            onPresenceChanged = { isForeground, serverId, targetId, sessionName, windowName, nowMs ->
                appPushBridge.syncPresence(
                    isForeground = isForeground,
                    serverId = serverId,
                    targetIdentity = targetId,
                    sessionName = sessionName,
                    windowName = windowName,
                    nowMs = nowMs,
                )
            },
            onInventoryChanged = { snapshot, nowMs ->
                appPushBridge.onInventoryUpdated(snapshot, nowMs = nowMs)
            },
            transferScheduler = { request -> uidtScheduler.schedule(request) },
            transferCanceller = { transferId -> uidtScheduler.cancel(transferId) },
            appVersion = resolveAppVersionString(),
            onLanguageTagChanged = { tag ->
                val changed = AppLocaleManager.applyLanguageTag(this, tag)
                if (changed && Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
                    runOnUiThread { recreate() }
                }
            },
            onPushPrivateModeChanged = { enabled ->
                appPushBridge.setPrivateMode(enabled)
            },
            onNotificationPreviewModeChanged = { mode ->
                appPushBridge.setPreviewMode(mode)
            },
            pushStatusProvider = {
                appPushBridge.isFcmConfigured to appPushBridge.readRedactedTokenPreview()
            },
            onSendLocalTestNotification = { serverId, serverName ->
                appPushBridge.sendLocalTestNotification(
                    serverId = serverId,
                    serverName = serverName,
                ) is PushProcessResult.Delivered
            },
            softwareBackingLabel = getString(ShinStrings.SettingsSshKeysBackingSoftware.resourceId),
            pushMessageFormatter = PushUiMessageFormatter(
                syncedStatus = { getString(ShinStrings.SettingsPushStatusSynced.resourceId) },
                testSent = { getString(ShinStrings.SettingsPushActionTestSent.resourceId) },
                testFailed = { getString(ShinStrings.SettingsPushActionTestFailed.resourceId) },
                registerOk = { name -> getString(ShinStrings.SettingsPushActionRegisterOk.resourceId, name) },
                registerHookMissing = { name ->
                    getString(ShinStrings.SettingsPushActionRegisterHookMissing.resourceId, name)
                },
                registerFailed = { name, code ->
                    getString(ShinStrings.SettingsPushActionRegisterFailed.resourceId, name, code)
                },
                registerError = { name ->
                    getString(ShinStrings.SettingsPushActionRegisterError.resourceId, name)
                },
            ),
            pushRelayBindingRepository = appPushBridge.relayBindingRepo,
            relayOfflineInventoryRepository = appPushBridge.offlineInventoryRepo,
            deliveredLedgerProvider = { appPushBridge.ledger },
            onRegisterPushRelay = { relayUrl, invite, serverIds ->
                appPushBridge.registerWithRelay(
                    relayUrl = relayUrl,
                    invite = invite,
                    defaultLanePrefix = AppPushBridge.defaultRelayLanePrefix(applicationContext),
                    serverIds = serverIds,
                )
            },
            onSyncPushRelayInventory = {
                appPushBridge.syncOfflineInventory()
            },
            onEnsureHostPushX25519Key = { serverId, profile ->
                appPushBridge.ensureHostPushX25519Key(serverId = serverId, profile = profile)
            },
            onRequestPairingCode = { serverId ->
                appPushBridge.requestPairingCodeForHost(serverId)
            },
            onRemoveHostPushBinding = { serverId ->
                appPushBridge.removeHostPushBinding(serverId)
            },
            fileNotFoundMessageProvider = { getString(ShinStrings.FilesNotFound.resourceId) },
        )
        appPushBridge.onDeliveredPush = { push ->
            appCoordinator.onPushDelivered(push)
        }
        appPushBridge.onOfflineInventorySynced = {
            lifecycleScope.launch { appCoordinator.refreshHomeInventory() }
        }
        voiceDictationBridge = VoiceDictationBridge(
            client = AndroidSpeechRecognizerClient(applicationContext),
            isEnabledProvider = {
                appCoordinator.settingsController.state.value.settings.voiceDictationEnabled
            },
            hasRecordAudioPermission = {
                ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO) ==
                    PackageManager.PERMISSION_GRANTED
            },
            requestRecordAudioPermission = {
                recordAudioPermissionLauncher.launch(Manifest.permission.RECORD_AUDIO)
            },
            languageTagProvider = {
                appCoordinator.settingsController.state.value.settings.languageTag
            },
            onTranscriptCommitted = { bytes ->
                val transcript = bytes.toString(Charsets.UTF_8).trim()
                if (transcript.isNotEmpty() && ::appCoordinator.isInitialized) {
                    appCoordinator.presentVoicePreview(transcript)
                }
            },
            providerModeProvider = {
                appCoordinator.settingsController.state.value.settings.voiceProviderMode
            },
            cloudConfigProvider = {
                appCoordinator.settingsController.state.value.settings.voiceCloudConfig
            },
            cloudApiKeyProvider = {
                secretVault.getSecretString(AppSettingsStore.VOICE_CLOUD_API_KEY_SECRET_ID)
            },
            cloudRecorder = AndroidMediaAudioRecorder(applicationContext),
            cloudClient = VoiceCloudClient(),
            scope = lifecycleScope,
            activeTabIdProvider = {
                if (::appCoordinator.isInitialized) appCoordinator.state.value.activeTabId else null
            },
        )
        if (shinphonyApp != null) {
            shinphonyApp.installProcessHooks()
        } else {
            AppFilesGitBridge.installUidtHooks(
                context = applicationContext,
                runner = SftpTransferJobRunner(
                    leaseAcquirer = { serverId -> appCoordinator.acquireServiceLeaseForTransfer(serverId) },
                    localFileIo = AndroidLocalTransferFileIo(applicationContext),
                    ioDispatcher = Dispatchers.IO,
                ),
            )
        }
        workspaceController = appCoordinator.terminalWorkspaceController
        connectivityMonitor = AndroidConnectivityMonitor(applicationContext)

        val gestureController = TerminalGestureController(
            bridge = terminalBridge,
            onSelectionChanged = { range -> workspaceController.updateSelection(range) },
            onClearSelectionWithoutIme = {},
            onLinkTapped = { link -> workspaceController.showLinkActions(link) },
        )
        terminalInputView = TerminalInputView(this).apply {
            layoutParams = FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            )
            setBackgroundColor(android.graphics.Color.TRANSPARENT)
            bindBridge(
                hostBridge = terminalBridge,
                gestures = gestureController,
                sharedModifierLock = workspaceController.modifierLock,
            )
            onComposingChanged = { text -> workspaceController.syncComposingText(text) }
            onModifierStateChanged = { workspaceController.syncModifierHolds() }
            onPasteRequested = { pending -> workspaceController.requestPaste(pending.text) }
            onSecondaryClick = { x, y ->
                // Application mouse reporting is handled by TerminalInputView before this callback.
                if (workspaceController.state.value.selectionRange == null) {
                    terminalBridge.cellAtPoint(x, y)?.let { cell ->
                        workspaceController.updateSelection(TerminalSelectionRange(cell, cell))
                    }
                }
                workspaceController.openMoreMenuSheet()
            }
            setOnTouchListener { _, event ->
                when (event.actionMasked) {
                    MotionEvent.ACTION_MOVE -> terminalBridge.setScrollAnimationActive(true)
                    MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> terminalBridge.setScrollAnimationActive(false)
                }
                false
            }
        }

        terminalContainer = FrameLayout(this).apply {
            layoutParams = FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            )
            addView(terminalHost)
            addView(terminalInputView)
            addOnLayoutChangeListener { _, left, top, right, bottom, oldLeft, oldTop, oldRight, oldBottom ->
                val width = right - left
                val height = bottom - top
                val oldWidth = oldRight - oldLeft
                val oldHeight = oldBottom - oldTop
                if (width > 0 && height > 0 && (width != oldWidth || height != oldHeight)) {
                    terminalBridge.resizeGridForPixels(width, height)
                }
            }
        }

        val keyBarComposeView = ComposeView(this).apply {
            layoutParams = FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            )
            setContent {
                val darkChrome = isSystemInDarkTheme()
                val state by workspaceController.state.collectAsStateWithLifecycle()
                val appState by appCoordinator.state.collectAsStateWithLifecycle()
                val homeState by appCoordinator.homeController.state.collectAsStateWithLifecycle()
                val voiceState by voiceDictationBridge.state.collectAsStateWithLifecycle()
                val settingsUi by appCoordinator.settingsController.state.collectAsStateWithLifecycle()
                val posture by foldablePosture.collectAsStateWithLifecycle()
                val configuration = LocalConfiguration.current
                val onItemTap: (KeyBarItem) -> Unit = { item ->
                    if (settingsUi.settings.keyBarHapticsEnabled) {
                        keyBarHostView.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
                    }
                    workspaceController.triggerKeyBarItem(
                        item = item,
                        clipboardText = readClipboardText(),
                        onAttach = ::launchTerminalAttachmentPicker,
                    )
                }
                val onModifierLongPress: (LockableModifier) -> Unit = { mod ->
                    if (settingsUi.settings.keyBarHapticsEnabled) {
                        keyBarHostView.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
                    }
                    workspaceController.lockModifier(mod)
                }
                val onPinnedActionTap: (TerminalAccessoryAction) -> Unit = { action ->
                    if (settingsUi.settings.keyBarHapticsEnabled) {
                        keyBarHostView.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
                    }
                    workspaceController.triggerPinnedAction(
                        action = action,
                        onSwitcher = { appCoordinator.homeController.openQuickSwitcher() },
                        onVoice = { voiceDictationBridge.onVoiceButtonTapped() },
                    )
                }
                ShinTheme(dark = darkChrome) {
                    Column(
                        modifier = if (posture.isTabletop) Modifier.fillMaxSize() else Modifier.fillMaxWidth(),
                        verticalArrangement = Arrangement.spacedBy(ShinSpacing.xs.dp),
                    ) {
                        if (voiceState.status != VoiceDictationStatus.IDLE) {
                            Box(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(horizontal = ShinSpacing.md.dp),
                                contentAlignment = Alignment.Center,
                            ) {
                                VoiceDictationStatusPill(
                                    state = voiceState,
                                    onStopOrDismiss = {
                                        if (voiceState.status == VoiceDictationStatus.LISTENING) {
                                            voiceDictationBridge.stop()
                                        } else {
                                            voiceDictationBridge.dismissFeedback()
                                        }
                                    },
                                )
                            }
                        }
                        appState.activeUploadCapsule?.let { capsuleState ->
                            val keyBarDensity = LocalDensity.current
                            val (uploadHingeLeftDp, uploadHingeWidthDp, _, _) =
                                adaptiveHingeDp(posture, keyBarDensity)
                            Box(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(horizontal = if (posture.isBook) 0.dp else ShinSpacing.md.dp),
                            ) {
                                UploadCapsuleView(
                                    state = capsuleState,
                                    onCancel = { appCoordinator.cancelActiveUpload(UploadCancelReason.USER) },
                                    onDismiss = { appCoordinator.dismissUploadCapsule() },
                                    bookHingeLeftDp = uploadHingeLeftDp,
                                    bookHingeWidthDp = uploadHingeWidthDp,
                                )
                            }
                        }
                        val cursorMetrics = workspaceController.cursorCellMetrics()
                        if (posture.isTabletop) {
                            val serverId = appState.activeRemoteServerId
                            TerminalTabletopDeck(
                                sessionTitle = state.sessionTitle,
                                hostSubtitle = state.sessionSubtitle.ifBlank {
                                    appState.openRegistry.sessions.firstOrNull { it.id == appState.activeTabId }
                                        ?.let { record -> homeState.snapshot.machines
                                            .firstOrNull { it.serverId == record.serverId }?.serverName }.orEmpty()
                                },
                                inputMode = state.inputMode,
                                config = state.keyBarConfig,
                                modifierHolds = state.modifierHolds,
                                onItemTap = onItemTap,
                                onModifierLongPress = onModifierLongPress,
                                onPinnedActionTap = onPinnedActionTap,
                                modifier = Modifier.weight(1f),
                                onOpenFiles = serverId?.let { id ->
                                    { lifecycleScope.launch { appCoordinator.openFilesBrowser(id) } }
                                },
                                onOpenGit = serverId?.let { id ->
                                    { lifecycleScope.launch { appCoordinator.openGitWorkspace(id) } }
                                },
                                onOpenHostMonitor = serverId?.let { id ->
                                    { lifecycleScope.launch { appCoordinator.openHostMonitor(id) } }
                                },
                                onOpenRemoteScreen = serverId?.let { id ->
                                    { lifecycleScope.launch { appCoordinator.openRemoteScreen(id) } }
                                },
                                onSwitcher = { appCoordinator.homeController.openQuickSwitcher() },
                                onVoice = { voiceDictationBridge.onVoiceButtonTapped() },
                                onTrackpadCursorSteps = workspaceController::dispatchTrackpadSteps,
                                onTrackpadScroll = { delta ->
                                    gestureController.onVerticalScroll(delta, cursorMetrics.xPx, cursorMetrics.yPx)
                                },
                                onTrackpadTap = { terminalInputView.requestFocus() },
                                onTrackpadActiveChanged = workspaceController::setTrackpadActive,
                                trackpadCellWidthPx = cursorMetrics.cellWidthPx,
                                trackpadCellHeightPx = cursorMetrics.cellHeightPx,
                                hasNeedsYouBadge = state.needsYouAlert != null,
                                voiceEnabled = settingsUi.settings.voiceDictationEnabled && voiceDictationBridge.isCurrentProviderAvailable(),
                            )
                        } else {
                            TerminalKeyBar(
                                config = state.keyBarConfig,
                                modifierHolds = state.modifierHolds,
                                voiceEnabled = settingsUi.settings.voiceDictationEnabled && voiceDictationBridge.isCurrentProviderAvailable(),
                                onItemTap = onItemTap,
                                onModifierLongPress = onModifierLongPress,
                                onPinnedActionTap = onPinnedActionTap,
                                centresKeys = configuration.screenWidthDp >= 600,
                                hasHardwareKeyboard = hasAttachedHardwareKeyboard(configuration),
                                hasNeedsYouBadge = state.needsYouAlert != null,
                                onTrackpadCursorSteps = { steps -> workspaceController.dispatchTrackpadSteps(steps) },
                                onTrackpadActiveChanged = { active -> workspaceController.setTrackpadActive(active) },
                                trackpadCellWidthPx = cursorMetrics.cellWidthPx,
                                trackpadCellHeightPx = cursorMetrics.cellHeightPx,
                                isPrimaryScreen = workspaceController.isPrimaryScreen(),
                                onSwitcherPointerDown = { nowMs ->
                                    appCoordinator.homeController.onSwitcherPointerDown(nowMs)
                                },
                                onSwitcherHoldThreshold = { nowMs ->
                                    appCoordinator.homeController.onSwitcherEvaluateHold(nowMs)
                                },
                                onSwitcherPointerMove = { nowMs, deltaY ->
                                    val touchSlopPx = ViewConfiguration.get(this@MainActivity).scaledTouchSlop.toFloat()
                                    if (kotlin.math.abs(deltaY) >= touchSlopPx) {
                                        val peers = appCoordinator.homeController.state.value.quickSwitcher.peers
                                        val stepPx = (48f * resources.displayMetrics.density).coerceAtLeast(1f)
                                        val peerId = resolveSwitcherScrubPeerId(
                                            deltaY = deltaY,
                                            touchSlopPx = touchSlopPx,
                                            stepPx = stepPx,
                                            peerIds = peers.map { it.id },
                                        )
                                        appCoordinator.homeController.onSwitcherPointerMove(nowMs, peerId)
                                    }
                                },
                                onSwitcherPointerUp = { nowMs ->
                                    appCoordinator.homeController.onSwitcherPointerUp(nowMs)
                                },
                                onSwitcherPointerCancel = {
                                    appCoordinator.homeController.onSwitcherPointerCancel()
                                },
                            )
                        }
                    }
                }
            }
        }
        keyBarHostView = TerminalKeyBarHostView(this).apply {
            layoutParams = ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            )
            addView(keyBarComposeView)
        }

        imeInsetsController = TerminalImeInsetsController(
            viewportSizeProvider = { terminalContainer.width to terminalContainer.height },
            keyBarView = keyBarHostView,
            onImeTranslationChanged = { translationY -> imeTranslationYPx.floatValue = translationY },
            onGridResizeReady = { availableWidthPx, availableHeightPx ->
                terminalBridge.resizeGridForPixels(availableWidthPx, availableHeightPx)
            },
            terminalImeOverlapProvider = { effectiveImeBottomPx ->
                val posture = foldablePosture.value
                if (posture.isTabletop) {
                    val loc = IntArray(2)
                    terminalContainer.getLocationInWindow(loc)
                    val terminalBottomWindowPx = loc[1] + terminalContainer.height
                    val windowHeightPx = WindowMetricsCalculator.getOrCreate()
                        .computeCurrentWindowMetrics(this@MainActivity)
                        .bounds
                        .height()
                    FoldablePostureCalculator.computeTerminalImeOverlapPx(
                        terminalBottomWindowPx = terminalBottomWindowPx,
                        windowHeightPx = windowHeightPx,
                        rawImeBottomPx = lastRawImeBottomPx,
                    )
                } else {
                    effectiveImeBottomPx
                }
            },
            maxKeyBarLiftPxProvider = {
                val posture = foldablePosture.value
                if (posture.isTabletop) {
                    (posture.lowerDeckHeightPx - keyBarHostView.height).coerceAtLeast(0)
                } else {
                    Int.MAX_VALUE
                }
            },
        )
        attachImeInsetsCallback(window.decorView)

        onBackPressedDispatcher.addCallback(this, backCallback)

        terminalBridge.applyAppearance(TerminalAppearance.DEFAULT, initialDark)
        terminalHost.attachSession(terminalSession)

        val initialDeepLinkIntent = if (savedInstanceState == null) intent else null
        lifecycleScope.launch {
            appCoordinator.initialize()
            if (shinphonyApp == null) {
                appPushBridge.start()
            }
            handleIncomingDeepLink(initialDeepLinkIntent)
        }

        // Event-driven foldable hinge posture collection via WindowInfoTracker (ZERO polling!).
        lifecycleScope.launch {
            repeatOnLifecycle(Lifecycle.State.STARTED) {
                WindowInfoTracker.getOrCreate(this@MainActivity)
                    .windowLayoutInfo(this@MainActivity)
                    .collect { layoutInfo ->
                        latestWindowLayoutInfo = layoutInfo
                        recomputeFoldablePosture()
                    }
            }
        }

        if (intent?.getBooleanExtra(EXTRA_START_SANDBOX, false) == true) {
            appCoordinator.openLocalSandboxSession(
                title = getString(ShinStrings.TerminalDefaultTitle.resourceId),
            )
        } else {
            terminalHost.setPaused(true)
        }

        setContent {
            val darkChrome = isSystemInDarkTheme()
            val appState by appCoordinator.state.collectAsStateWithLifecycle()
            val homeState by appCoordinator.homeController.state.collectAsStateWithLifecycle()
            val termState by workspaceController.state.collectAsStateWithLifecycle()
            val settingsState by appCoordinator.settingsController.state.collectAsStateWithLifecycle()
            val posture by foldablePosture.collectAsStateWithLifecycle()
            val activeScreenCtrl by appCoordinator.activeScreenController.collectAsStateWithLifecycle()
            val activeFilesCtrl by appCoordinator.activeFilesController.collectAsStateWithLifecycle()
            val activeGitCtrl by appCoordinator.activeGitController.collectAsStateWithLifecycle()
            val activeHostMonitorCtrl by appCoordinator.activeHostMonitorController.collectAsStateWithLifecycle()
            val activeScreenSheet = activeScreenCtrl?.let { ctrl ->
                ctrl.state.collectAsStateWithLifecycle().value.activeSheet
            }
            val filesPreviewPath = activeFilesCtrl?.let { ctrl ->
                ctrl.state.collectAsStateWithLifecycle().value.previewPath
            }
            val gitUiState = activeGitCtrl?.let { ctrl ->
                ctrl.state.collectAsStateWithLifecycle().value
            }
            val primerVisible = showNotificationPrimer.value
            val density = LocalDensity.current
            val (bookHingeLeftDp, bookHingeWidthDp, tabletopHingeTopDp, tabletopHingeHeightDp) =
                adaptiveHingeDp(posture, density)
            val hasHardwareKeyboard = hasAttachedHardwareKeyboard(LocalConfiguration.current)

            SideEffect {
                val insetsController = WindowCompat.getInsetsController(window, window.decorView)
                insetsController.isAppearanceLightStatusBars = !darkChrome
                insetsController.isAppearanceLightNavigationBars = !darkChrome
                workspaceController.setDarkChrome(darkChrome)
            }

            LaunchedEffect(termState.inputMode) {
                terminalInputView.inputMode = termState.inputMode
            }

            LaunchedEffect(termState.selectionRange) {
                terminalInputView.syncSelection(termState.selectionRange)
            }

            // Stop active voice dictation immediately on navigation, sheet open, tab switch/close, or settings disable.
            LaunchedEffect(
                appState.destination,
                appState.activeM4aSheet,
                appState.activeTabId,
                settingsState.settings.voiceDictationEnabled,
            ) {
                if (!settingsState.settings.voiceDictationEnabled) {
                    voiceDictationBridge.onSettingsEnabledChanged(false)
                } else if (appState.destination != AppDestination.TERMINAL ||
                    appState.activeM4aSheet != ActiveM4aSheet.NONE ||
                    appState.activeTabId == null
                ) {
                    voiceDictationBridge.stop()
                }
            }

            LaunchedEffect(appState.activeTabId, appState.destination) {
                terminalFindRows = null
            }

            LaunchedEffect(appState.activeTabId) {
                voiceDictationBridge.stop()
            }

            LaunchedEffect(
                appState.destination,
                appState.pendingTofu,
                appState.pendingDeleteServerId,
                appState.connectionFailure,
                appState.activeQuestionPanel,
                appState.isNewSessionSheetOpen,
                appState.connectedSummaryServer,
                appState.isOpenSshImportOpen,
                appState.voicePreviewState,
                appState.pendingImageAttachment,
                appState.pendingTransferFailure,
                appState.isHerdrHelpersSheetOpen,
                appState.isHcHistorySheetOpen,
                primerVisible,
                appState.activeM4aSheet,
                filesPreviewPath,
                gitUiState?.selectedCommit,
                gitUiState?.isPickingDirectory,
                termState.activeSheet,
                termState.selectionRange,
                homeState.quickSwitcher.isSheetOpen,
                homeState.activeRename,
                activeScreenSheet,
                settingsState.activeSubSheet,
                terminalFindRows,
            ) {
                backCallback.isEnabled = primerVisible || terminalFindRows != null || appCoordinator.hasBackIntercept()
            }

            ShinTheme(dark = darkChrome) {
                Box(
                    modifier = Modifier
                        .fillMaxSize()
                        .background(Color(ShinTheme.palette.background))
                        .windowInsetsPadding(WindowInsets.systemBars.union(WindowInsets.displayCutout))
                        .onPreviewKeyEvent { event -> handleShortcutKeyEvent(event.nativeKeyEvent) }
                        .onGloballyPositioned { coords ->
                            val pos = coords.positionInWindow()
                            val x = pos.x.roundToInt()
                            val y = pos.y.roundToInt()
                            val w = coords.size.width
                            val h = coords.size.height
                            if (x != contentOriginX || y != contentOriginY || w != contentWidthPx || h != contentHeightPx) {
                                contentOriginX = x
                                contentOriginY = y
                                contentWidthPx = w
                                contentHeightPx = h
                                recomputeFoldablePosture()
                            }
                        },
                ) {
                    when (appState.destination) {
                        AppDestination.HOME -> {
                            HomeScreen(
                                controller = appCoordinator.homeController,
                                darkChrome = darkChrome,
                                modifier = Modifier.fillMaxSize(),
                                onOpenRemoteScreen = { serverId ->
                                    lifecycleScope.launch {
                                        appCoordinator.openRemoteScreen(serverId)
                                    }
                                },
                                onOpenFiles = { serverId ->
                                    lifecycleScope.launch {
                                        appCoordinator.openFilesBrowser(serverId)
                                    }
                                },
                                onOpenGit = { serverId ->
                                    lifecycleScope.launch {
                                        appCoordinator.openGitWorkspace(serverId)
                                    }
                                },
                                onOpenHostMonitor = { serverId ->
                                    lifecycleScope.launch {
                                        appCoordinator.openHostMonitor(serverId)
                                    }
                                },
                                onOpenSettings = { appCoordinator.openSettings() },
                                bookHingeLeftDp = bookHingeLeftDp,
                                bookHingeWidthDp = bookHingeWidthDp,
                            )
                        }

                        AppDestination.TERMINAL -> {
                            val activeRemoteServerId = appState.activeRemoteServerId
                            val onOpenFilesFromTerminal: (() -> Unit)? = activeRemoteServerId?.let { serverId ->
                                { lifecycleScope.launch { appCoordinator.openFilesBrowser(serverId) } }
                            }
                            val onOpenGitFromTerminal: (() -> Unit)? = activeRemoteServerId?.let { serverId ->
                                { lifecycleScope.launch { appCoordinator.openGitWorkspace(serverId) } }
                            }
                            val onOpenHostMonitorFromTerminal: (() -> Unit)? = activeRemoteServerId?.let { serverId ->
                                { lifecycleScope.launch { appCoordinator.openHostMonitor(serverId) } }
                            }
                            val onOpenRemoteScreenFromTerminal: (() -> Unit)? = activeRemoteServerId?.let { serverId ->
                                { lifecycleScope.launch { appCoordinator.openRemoteScreen(serverId) } }
                            }
                            AdaptiveTerminalLayout(
                                posture = posture,
                                darkChrome = darkChrome,
                                terminalContent = {
                                    TerminalWorkspaceOverlay(
                                        controller = workspaceController,
                                        darkChrome = darkChrome,
                                        modifier = Modifier.fillMaxSize(),
                                        keyBarTranslationYPx = if (posture.isTabletop) 0f else imeTranslationYPx.floatValue,
                                        bookHingeLeftDp = bookHingeLeftDp,
                                        bookHingeWidthDp = bookHingeWidthDp,
                                        hasHardwareKeyboard = hasHardwareKeyboard,
                                        forceExpandedKeyBarInTabletop = posture.isTabletop,
                                        hasNeedsYouBadge = termState.needsYouAlert != null,
                                        clipboardProvider = ::readClipboardText,
                                        onSwitcher = { appCoordinator.homeController.openQuickSwitcher() },
                                        onVoice = { voiceDictationBridge.onVoiceButtonTapped() },
                                        onAttach = ::launchTerminalAttachmentPicker,
                                        onJumpToSession = { sessionId ->
                                            lifecycleScope.launch {
                                                appCoordinator.jumpToNeedsYouSession(sessionId)
                                            }
                                        },
                                        onDismissNeedsYou = { appCoordinator.dismissNeedsYouAlert() },
                                        onOpenUrl = { link -> openSafeExternalLink(link.url ?: link.copyText) },
                                        onOpenFile = { link ->
                                            lifecycleScope.launch {
                                                appCoordinator.openTerminalFileLink(link)
                                            }
                                        },
                                        onNavigateHome = { appCoordinator.navigateToHome() },
                                        onRenameSession = { appCoordinator.beginRenameActiveSession() },
                                        onOpenFiles = onOpenFilesFromTerminal,
                                        onOpenGit = onOpenGitFromTerminal,
                                        onOpenHostMonitor = onOpenHostMonitorFromTerminal,
                                        onOpenRemoteScreen = onOpenRemoteScreenFromTerminal,
                                        topContentSlot = run {
                                            val peekState = appState.helperTreePeek
                                            val isHcSession = appState.openRegistry.sessions
                                                .firstOrNull { it.id == appState.activeTabId }
                                                ?.target
                                                ?.provider == SessionProvider.HC
                                            if (peekState != null || isHcSession) {
                                                {
                                                    Column(
                                                        modifier = Modifier
                                                            .fillMaxWidth()
                                                            .padding(horizontal = ShinSpacing.md.dp, vertical = ShinSpacing.xs.dp),
                                                        verticalArrangement = Arrangement.spacedBy(ShinSpacing.xs.dp),
                                                    ) {
                                                        if (peekState != null) {
                                                            HelperTreePeekBar(
                                                                state = peekState,
                                                                onBackToParent = {
                                                                    lifecycleScope.launch { appCoordinator.navigateToHelperParent() }
                                                                },
                                                                onToggleExpanded = { appCoordinator.toggleHelperTreeExpanded() },
                                                                onSelectParent = {
                                                                    lifecycleScope.launch { appCoordinator.navigateToHelperParent() }
                                                                },
                                                                onSelectHelper = { nodeId ->
                                                                    lifecycleScope.launch { appCoordinator.navigateToHelperNode(nodeId) }
                                                                },
                                                            )
                                                        }
                                                        Row(
                                                            modifier = Modifier.fillMaxWidth(),
                                                            horizontalArrangement = Arrangement.spacedBy(ShinSpacing.xs.dp),
                                                            verticalAlignment = Alignment.CenterVertically,
                                                        ) {
                                                            if (peekState != null) {
                                                                ShinActionPill(
                                                                    label = stringResource(ShinStrings.HelpersSheetTitle.resourceId),
                                                                    icon = ShinIcons.Layers,
                                                                    onClick = { appCoordinator.openHerdrHelpersSheet() },
                                                                )
                                                            }
                                                            ShinActionPill(
                                                                label = stringResource(ShinStrings.HcHistoryTitle.resourceId),
                                                                icon = ShinIcons.MessageSquare,
                                                                onClick = {
                                                                    lifecycleScope.launch {
                                                                        appCoordinator.openHcHistorySheetForActiveSession()
                                                                    }
                                                                },
                                                            )
                                                        }
                                                    }
                                                }
                                            } else {
                                                null
                                            }
                                        },
                                        keyBarHostSlot = { mod ->
                                            if (!posture.isTabletop) {
                                                AndroidView(
                                                    factory = {
                                                        (keyBarHostView.parent as? ViewGroup)?.removeView(keyBarHostView)
                                                        keyBarHostView
                                                    },
                                                    modifier = mod,
                                                )
                                            }
                                        },
                                    ) {
                                        AndroidView(
                                            factory = {
                                                (terminalContainer.parent as? ViewGroup)?.removeView(terminalContainer)
                                                terminalContainer
                                            },
                                            modifier = Modifier.fillMaxSize(),
                                        )
                                    }
                                },
                                tabletopControls = {
                                    // The native non-focusable host switches to TerminalTabletopDeck
                                    // from the same posture flow, retaining input focus and callbacks.
                                    AndroidView(
                                        factory = {
                                            (keyBarHostView.parent as? ViewGroup)?.removeView(keyBarHostView)
                                            keyBarHostView
                                        },
                                        modifier = Modifier.fillMaxSize(),
                                    )
                                },
                            )

                            terminalFindRows?.let { rows ->
                                TerminalViewportFind(
                                    rows = rows,
                                    bookHingeLeftDp = bookHingeLeftDp,
                                    bookHingeWidthDp = bookHingeWidthDp,
                                    onDismiss = { terminalFindRows = null },
                                )
                            }

                            if (homeState.quickSwitcher.isSheetOpen ||
                                homeState.quickSwitcher.mode == SwitcherInteractionMode.SCRUBBING
                            ) {
                                QuickSwitcherOverlay(
                                    bookHingeLeftDp = bookHingeLeftDp,
                                    bookHingeWidthDp = bookHingeWidthDp,
                                    state = homeState.quickSwitcher,
                                    thumbnails = homeState.thumbnails,
                                    nowMs = homeState.nowMs,
                                    onSelectPeer = { peerId ->
                                        appCoordinator.homeController.selectSwitcherPeer(peerId, homeState.nowMs)
                                    },
                                    onDismiss = { appCoordinator.homeController.closeQuickSwitcher() },
                                )
                            }

                            homeState.activeRename?.let { rename ->
                                SessionRenameOverlay(
                                    bookHingeLeftDp = bookHingeLeftDp,
                                    bookHingeWidthDp = bookHingeWidthDp,
                                    activeRename = rename,
                                    onDraftChange = { appCoordinator.homeController.updateRenameDraft(it) },
                                    onConfirm = { appCoordinator.homeController.commitRename() },
                                    onDismiss = { appCoordinator.homeController.cancelRename() },
                                )
                            }

                            // #1041 200 ms peer cross-fade snapshot transition (1-shot, detaches cleanly at 0 idle draws).
                            homeState.quickSwitcher.crossFade?.let { fade ->
                                val outgoingBmp = appState.snapshots[fade.outgoingSnapshotId]?.bitmap
                                    ?.takeIf { !it.isRecycled }
                                val fadeAlpha = remember(fade) { Animatable(1f) }
                                LaunchedEffect(fade) {
                                    fadeAlpha.snapTo(1f)
                                    fadeAlpha.animateTo(
                                        targetValue = 0f,
                                        animationSpec = tween(durationMillis = fade.durationMs.toInt().coerceAtLeast(1)),
                                    )
                                    appCoordinator.homeController.advanceClock(fade.startedAtMs + fade.durationMs)
                                }
                                if (outgoingBmp != null) {
                                    Image(
                                        bitmap = outgoingBmp.asImageBitmap(),
                                        contentDescription = null,
                                        contentScale = ContentScale.Crop,
                                        modifier = Modifier
                                            .fillMaxSize()
                                            .graphicsLayer { alpha = fadeAlpha.value },
                                    )
                                }
                            }
                        }

                        AppDestination.ONBOARDING -> {
                            OnboardingScreen(
                                bookHingeLeftDp = bookHingeLeftDp,
                                bookHingeWidthDp = bookHingeWidthDp,
                                controller = appCoordinator.onboardingController,
                                onPaired = { completed ->
                                    lifecycleScope.launch {
                                        appCoordinator.onPairingCompleted(completed)
                                    }
                                },
                                onServerSaved = { draft ->
                                    lifecycleScope.launch {
                                        appCoordinator.saveServerDraft(draft)
                                    }
                                },
                                onServerDeleted = { serverId ->
                                    lifecycleScope.launch {
                                        appCoordinator.requestDeleteServer(serverId)
                                    }
                                },
                                onClose = { appCoordinator.closeOnboarding() },
                                onSelectDeviceKey = {
                                    lifecycleScope.launch {
                                        appCoordinator.provisionManualDeviceKey()
                                    }
                                },
                                onCopyDevicePublicKey = ::copyToClipboard,
                                onImportOpenSsh = { appCoordinator.openOpenSshImportSheet() },
                                onScanQrPhoto = { qrPhotoPicker.launch("image/*") },
                                modifier = Modifier.fillMaxSize(),
                            )
                        }

                        AppDestination.SCREEN -> {
                            val ctrl = activeScreenCtrl
                            if (ctrl != null) {
                                key(ctrl) {
                                    ScreenViewerOverlay(
                                        bookHingeLeftDp = bookHingeLeftDp,
                                        bookHingeWidthDp = bookHingeWidthDp,
                                        tabletopHingeTopDp = tabletopHingeTopDp,
                                        tabletopHingeHeightDp = tabletopHingeHeightDp,
                                        controller = ctrl,
                                        darkChrome = darkChrome,
                                        modifier = Modifier.fillMaxSize(),
                                        clipboardProvider = ::readClipboardText,
                                    ) {
                                        AndroidView(
                                            factory = { context ->
                                                val container = screenContainer ?: FrameLayout(context)
                                                (container.parent as? ViewGroup)?.removeView(container)
                                                container
                                            },
                                            modifier = Modifier.fillMaxSize(),
                                        )
                                    }
                                }
                            }
                        }

                        AppDestination.SETTINGS -> {
                            SettingsScreen(
                                onDeviceSpeechAvailable = remember { isOnDeviceSpeechAvailable(applicationContext) },
                                bookHingeLeftDp = bookHingeLeftDp,
                                bookHingeWidthDp = bookHingeWidthDp,
                                controller = appCoordinator.settingsController,
                                onBack = { appCoordinator.closeSettings() },
                                onCopyPublicKey = ::copyToClipboard,
                                onRegisterPushServer = { serverId ->
                                    maybePromptNotificationPermissionThen {
                                        lifecycleScope.launch {
                                            appPushBridge.enablePushMessagingForRegistration()
                                            appCoordinator.registerServerPushViaSsh(serverId)
                                        }
                                    }
                                },
                                onSendTestNotification = {
                                    maybePromptNotificationPermissionThen {
                                        lifecycleScope.launch {
                                            appCoordinator.sendLocalTestPushNotification()
                                        }
                                    }
                                },
                                onRefreshSshKeys = {
                                    lifecycleScope.launch {
                                        appCoordinator.refreshDeviceSshKeys()
                                    }
                                },
                                onRefreshPushSetup = {
                                    lifecycleScope.launch {
                                        appCoordinator.refreshPushSetupState()
                                    }
                                },
                                onCopyText = ::copyToClipboard,
                                onGenerateSshKey = {
                                    lifecycleScope.launch {
                                        appCoordinator.generateDeviceSshKey()
                                    }
                                },
                                onPickKeyDocument = {
                                    runCatching { sshKeyImportPicker.launch(arrayOf("*/*")) }
                                },
                                onImportKey = { label, pemText, passphrase ->
                                    lifecycleScope.launch {
                                        val ok = appCoordinator.importSshPrivateKey(label, pemText, passphrase)
                                        if (ok) {
                                            appCoordinator.settingsController.closeSubSheet()
                                        }
                                    }
                                },
                                onRenameSshKey = { alias, newLabel ->
                                    lifecycleScope.launch {
                                        appCoordinator.renameSshKey(alias, newLabel)
                                    }
                                },
                                onDeleteSshKey = { alias ->
                                    lifecycleScope.launch {
                                        appCoordinator.deleteSshKey(alias)
                                    }
                                },
                                onRefreshKnownHosts = {
                                    lifecycleScope.launch {
                                        appCoordinator.settingsController.refreshKnownHosts()
                                    }
                                },
                                onRegisterRelay = { relayUrl ->
                                    maybePromptNotificationPermissionThen {
                                        lifecycleScope.launch {
                                            appCoordinator.registerPushRelay(relayUrl)
                                        }
                                    }
                                },
                                onRegisterRelayWithInvite = { relayUrl, invite ->
                                    maybePromptNotificationPermissionThen {
                                        lifecycleScope.launch {
                                            appCoordinator.registerPushRelay(relayUrl, invite)
                                        }
                                    }
                                },
                                onSyncRelayInventory = {
                                    lifecycleScope.launch {
                                        appCoordinator.syncPushRelayInventory()
                                    }
                                },
                                onBuildDiagnostics = {
                                    lifecycleScope.launch {
                                        buildAndPublishSupportDiagnostics()
                                    }
                                },
                                modifier = Modifier.fillMaxSize(),
                            )
                        }
                    }

                    if (appState.activeM4aSheet != ActiveM4aSheet.NONE) {
                        Box(
                            modifier = Modifier
                                .fillMaxSize()
                                .background(Color.Black.copy(alpha = if (darkChrome) 0.55f else 0.30f))
                                .padding(if (posture.isBook) 0.dp else ShinSpacing.md.dp),
                        ) {
                            when (appState.activeM4aSheet) {
                                ActiveM4aSheet.FILES -> activeFilesCtrl?.let { filesCtrl ->
                                    val activeServerId = appState.activeM4aServerId
                                    FilesBrowserSheet(
                                        bookHingeLeftDp = bookHingeLeftDp,
                                        bookHingeWidthDp = bookHingeWidthDp,
                                        controller = filesCtrl,
                                        onUploadClick = {
                                            if (activeServerId != null) {
                                                appCoordinator.beginFileUploadPicker(activeServerId, filesCtrl.state.value.currentPath)
                                                filesUploadPicker.launch(arrayOf("*/*"))
                                            }
                                        },
                                        onDownloadEntry = { entry ->
                                            if (activeServerId != null) {
                                                appCoordinator.beginFileDownloadPicker(activeServerId, entry)
                                                filesDownloadPicker.launch(entry.name)
                                            }
                                        },
                                        onSafeExternalLink = ::openSafeExternalLink,
                                        onDismiss = { appCoordinator.closeM4aSheet() },
                                        modifier = Modifier.fillMaxSize(),
                                    )
                                }

                                ActiveM4aSheet.GIT -> activeGitCtrl?.let { gitCtrl ->
                                    GitWorkspaceSheet(
                                        bookHingeLeftDp = bookHingeLeftDp,
                                        bookHingeWidthDp = bookHingeWidthDp,
                                        controller = gitCtrl,
                                        onDismiss = { appCoordinator.closeM4aSheet() },
                                        modifier = Modifier.fillMaxSize(),
                                    )
                                }

                                ActiveM4aSheet.HOST_MONITOR -> activeHostMonitorCtrl?.let { monCtrl ->
                                    HostMonitorSheet(
                                        bookHingeLeftDp = bookHingeLeftDp,
                                        bookHingeWidthDp = bookHingeWidthDp,
                                        controller = monCtrl,
                                        onDismiss = { appCoordinator.closeM4aSheet() },
                                        modifier = Modifier.fillMaxSize(),
                                    )
                                }

                                ActiveM4aSheet.MARKDOWN -> ShinBookPane(
                                    bookHingeLeftDp = bookHingeLeftDp,
                                    bookHingeWidthDp = bookHingeWidthDp,
                                ) {
                                    MarkdownViewerSheet(
                                        title = appState.standaloneMarkdownTitle,
                                        markdown = appState.standaloneMarkdownContent,
                                        onSafeExternalLink = ::openSafeExternalLink,
                                        onDismiss = { appCoordinator.closeM4aSheet() },
                                        modifier = Modifier.fillMaxSize(),
                                    )
                                }

                                ActiveM4aSheet.NONE -> Unit
                            }
                        }
                    }

                    if (appState.isNewSessionSheetOpen) {
                        val servers = homeState.snapshot.computers.map { it.server }
                        val initialServerId = appState.newSessionInitialServerId ?: servers.firstOrNull()?.id.orEmpty()
                        val initialServer = servers.firstOrNull { it.id == initialServerId }
                        NewSessionSheet(
                            servers = servers,
                            initialDraft = if (initialServerId.isNotBlank()) {
                                NewSessionDraft(
                                    serverId = initialServerId,
                                    directory = initialServer?.workspacePath.orEmpty(),
                                )
                            } else {
                                null
                            },
                            recentDirectories = appCoordinator.recentNewSessionDirectories(),
                            onStart = { draft ->
                                lifecycleScope.launch {
                                    appCoordinator.startNewSession(draft)
                                }
                            },
                            onDismiss = { appCoordinator.dismissNewSessionSheet() },
                            bookHingeLeftDp = bookHingeLeftDp,
                            bookHingeWidthDp = bookHingeWidthDp,
                        )
                    }

                    appState.connectedSummaryServer?.let { server ->
                        val pushEnabled = settingsState.pushSetup.servers
                            .firstOrNull { it.serverId == server.id }
                            ?.isRegistered == true
                        ConnectedSummarySheet(
                            server = server,
                            pushEnabled = pushEnabled,
                            onEnablePush = {
                                maybePromptNotificationPermissionThen {
                                    lifecycleScope.launch {
                                        appPushBridge.enablePushMessagingForRegistration()
                                        appCoordinator.enablePushFromConnectedSummary()
                                    }
                                }
                            },
                            onOpenTerminal = {
                                lifecycleScope.launch {
                                    appCoordinator.openTerminalFromConnectedSummary()
                                }
                            },
                            onDone = { appCoordinator.dismissConnectedSummary() },
                            bookHingeLeftDp = bookHingeLeftDp,
                            bookHingeWidthDp = bookHingeWidthDp,
                        )
                    }

                    if (appState.isOpenSshImportOpen) {
                        OpenSshImportSheet(
                            onImport = { hosts ->
                                lifecycleScope.launch {
                                    appCoordinator.importOpenSshHosts(hosts)
                                }
                            },
                            onDismiss = { appCoordinator.dismissOpenSshImportSheet() },
                            initialText = appState.openSshImportInitialText,
                            existingServers = homeState.snapshot.computers.map { it.server },
                            onPickFile = {
                                runCatching { openSshConfigPicker.launch(arrayOf("*/*")) }
                            },
                            bookHingeLeftDp = bookHingeLeftDp,
                            bookHingeWidthDp = bookHingeWidthDp,
                        )
                    }

                    appState.voicePreviewState?.let { previewState ->
                        VoicePreviewSheet(
                            state = previewState,
                            targetLabel = appState.activeTabTitle.takeIf { it.isNotBlank() },
                            onToggleRewritten = { useRewritten ->
                                appCoordinator.setVoicePreviewUseRewritten(useRewritten)
                            },
                            onSend = { text ->
                                if (!appCoordinator.confirmVoicePreview(text) && text.isNotBlank()) {
                                    terminalSandbox.handleInput(text.toByteArray(Charsets.UTF_8))
                                }
                            },
                            onRerecord = {
                                appCoordinator.dismissVoicePreview()
                                voiceDictationBridge.onVoiceButtonTapped()
                            },
                            onDismiss = { appCoordinator.dismissVoicePreview() },
                            bookHingeLeftDp = bookHingeLeftDp,
                            bookHingeWidthDp = bookHingeWidthDp,
                        )
                    }

                    appState.pendingTransferFailure?.let { failure ->
                        ShinAdaptiveModalCard(
                            bookHingeLeftDp = bookHingeLeftDp,
                            bookHingeWidthDp = bookHingeWidthDp,
                            onDismiss = appCoordinator::dismissPendingFileTransfer,
                        ) {
                            Column(
                                modifier = Modifier.padding(ShinSpacing.lg.dp),
                                verticalArrangement = Arrangement.spacedBy(ShinSpacing.md.dp),
                            ) {
                                Text(
                                    text = stringResource(ShinStrings.TransferFailedTitle.resourceId),
                                    color = Color(ShinTheme.palette.text),
                                    style = ShinTheme.typography.headline,
                                )
                                Text(
                                    text = failure.spec.displayName,
                                    color = Color(ShinTheme.palette.secondary),
                                    style = ShinTheme.typography.body,
                                )
                                ShinPrimaryButton(
                                    text = stringResource(ShinStrings.CommonRetry.resourceId),
                                    onClick = { appCoordinator.retryPendingFileTransfer() },
                                    modifier = Modifier.fillMaxWidth(),
                                )
                                ShinSecondaryButton(
                                    text = stringResource(ShinStrings.TerminalCancel.resourceId),
                                    onClick = appCoordinator::dismissPendingFileTransfer,
                                    modifier = Modifier.fillMaxWidth(),
                                )
                            }
                        }
                    }

                    appState.pendingImageAttachment?.let { pendingImage ->
                        ImageAnnotatorAndQualitySheet(
                            bitmap = pendingImage.bitmap,
                            sourceByteSize = pendingImage.sourceBytes.size,
                            onSend = { strokes, crop, quality ->
                                lifecycleScope.launch {
                                    val batch = withContext(Dispatchers.Default) {
                                        appCoordinator.submitAnnotatedImage(
                                            strokes = strokes,
                                            crop = crop,
                                            quality = quality,
                                        )
                                    }
                                    if (batch == null) showAttachmentCancelled()
                                }
                            },
                            onDismiss = { appCoordinator.dismissImageAnnotator() },
                            bookHingeLeftDp = bookHingeLeftDp,
                            bookHingeWidthDp = bookHingeWidthDp,
                        )
                    }

                    if (appState.isHerdrHelpersSheetOpen) {
                        Box(
                            modifier = Modifier
                                .fillMaxSize()
                                .background(Color.Black.copy(alpha = if (darkChrome) 0.55f else 0.30f))
                                .padding(if (posture.isBook) 0.dp else ShinSpacing.md.dp),
                        ) {
                            HerdrHelpersSheet(
                                helpers = appState.herdrHelperNodes,
                                onJumpToSession = { node ->
                                    lifecycleScope.launch {
                                        appCoordinator.jumpToHerdrHelper(node)
                                    }
                                },
                                onSendMessage = { node, message ->
                                    appCoordinator.sendMessageToHerdrHelper(node, message)
                                },
                                onDismiss = { appCoordinator.closeHerdrHelpersSheet() },
                                bookHingeLeftDp = bookHingeLeftDp,
                                bookHingeWidthDp = bookHingeWidthDp,
                                modifier = Modifier.fillMaxSize(),
                            )
                        }
                    }

                    if (appState.isHcHistorySheetOpen) {
                        Box(
                            modifier = Modifier
                                .fillMaxSize()
                                .background(Color.Black.copy(alpha = if (darkChrome) 0.55f else 0.30f))
                                .padding(if (posture.isBook) 0.dp else ShinSpacing.md.dp),
                        ) {
                            HcHistorySheet(
                                entries = appState.hcHistoryEntries,
                                hasMore = appState.hcHistoryHasMore,
                                isLoadingOlder = appState.hcHistoryIsLoadingOlder,
                                onLoadOlder = {
                                    lifecycleScope.launch {
                                        appCoordinator.loadOlderHcHistoryPage()
                                    }
                                },
                                onCopyClean = ::copyToClipboard,
                                onDismiss = { appCoordinator.closeHcHistorySheet() },
                                bookHingeLeftDp = bookHingeLeftDp,
                                bookHingeWidthDp = bookHingeWidthDp,
                                modifier = Modifier.fillMaxSize(),
                            )
                        }
                    }

                    appState.pendingTofu?.let { prompt ->
                        TofuHostKeyOverlay(
                            prompt = prompt,
                            onTrust = { appCoordinator.respondToTofu(HostKeyDecision.ACCEPT) },
                            onReject = { appCoordinator.respondToTofu(HostKeyDecision.REJECT) },
                            bookHingeLeftDp = bookHingeLeftDp,
                            bookHingeWidthDp = bookHingeWidthDp,
                        )
                    }

                    appState.pendingDeleteServerId?.let {
                        DeleteComputerOverlay(
                            bookHingeLeftDp = bookHingeLeftDp,
                            bookHingeWidthDp = bookHingeWidthDp,
                            serverName = appState.pendingDeleteServerName,
                            onConfirmDelete = {
                                lifecycleScope.launch {
                                    appCoordinator.confirmDeleteServer()
                                }
                            },
                            onCancel = { appCoordinator.cancelDeleteServer() },
                        )
                    }

                    appState.connectionFailure?.let { diagnosis ->
                        ConnectionFailureOverlay(
                            bookHingeLeftDp = bookHingeLeftDp,
                            bookHingeWidthDp = bookHingeWidthDp,
                            diagnosis = diagnosis,
                            onRetry = {
                                lifecycleScope.launch {
                                    appCoordinator.retryFailedConnection()
                                }
                            },
                            onEditServer = {
                                lifecycleScope.launch {
                                    appCoordinator.editFailedConnectionServer()
                                }
                            },
                            onDismiss = { appCoordinator.dismissConnectionFailure() },
                        )
                    }

                    appState.activeQuestionPanel?.let { activePanel ->
                        QuestionPanelOverlay(
                            controller = activePanel.controller,
                            onOpenTerminal = {
                                lifecycleScope.launch {
                                    appCoordinator.openTerminalFromQuestionPanel()
                                }
                            },
                            onDismiss = { appCoordinator.dismissQuestionPanel() },
                            bookHingeLeftDp = bookHingeLeftDp,
                            bookHingeWidthDp = bookHingeWidthDp,
                        )
                    }

                    if (primerVisible) {
                        notificationPrimerModel?.let { model ->
                            NotificationPermissionPromptOverlay(
                                model = model,
                                onDismiss = {
                                    showNotificationPrimer.value = false
                                    if (model.decision == NotificationPermissionPrimerDecision.DEFERRED) {
                                        val action = pendingPostNotificationAction
                                        pendingPostNotificationAction = null
                                        action?.invoke()
                                    }
                                },
                                bookHingeLeftDp = bookHingeLeftDp,
                                bookHingeWidthDp = bookHingeWidthDp,
                            )
                        }
                    }
                }
            }
        }
    }

    // AndroidView's native input can consume a key before Compose sees the preview event.
    // The same dispatcher handles the native-focus path and the Compose-root path.
    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (event.action == KeyEvent.ACTION_UP && handledShortcutKeys.remove(event.keyCode)) return true
        if (::terminalInputView.isInitialized && terminalInputView.hasFocus() && handleShortcutKeyEvent(event)) {
            return true
        }
        if (super.dispatchKeyEvent(event)) return true
        return handleShortcutKeyEvent(event)
    }

    private fun handleShortcutKeyEvent(event: KeyEvent): Boolean {
        if (!::appCoordinator.isInitialized || !::workspaceController.isInitialized) return false
        if (event.action == KeyEvent.ACTION_UP) return handledShortcutKeys.remove(event.keyCode)
        if (event.action != KeyEvent.ACTION_DOWN) return false
        if (event.repeatCount > 0 && event.keyCode in handledShortcutKeys) return true

        val app = appCoordinator.state.value
        val terminal = workspaceController.state.value
        val home = appCoordinator.homeController.state.value
        val settings = appCoordinator.settingsController.state.value
        val screen = appCoordinator.activeScreenController.value?.state?.value
        val isTerminal = app.destination == AppDestination.TERMINAL
        val isHomeOrTerminal = isTerminal || app.destination == AppDestination.HOME
        val switcherOpen = isHomeOrTerminal && (home.quickSwitcher.isSheetOpen ||
            home.quickSwitcher.mode == SwitcherInteractionMode.SCRUBBING)
        val hasModal = showNotificationPrimer.value ||
            app.pendingTofu != null || app.pendingDeleteServerId != null ||
            app.connectionFailure != null || app.activeQuestionPanel != null ||
            app.isNewSessionSheetOpen || app.connectedSummaryServer != null ||
            app.isOpenSshImportOpen || app.voicePreviewState != null ||
            app.pendingTransferFailure != null || app.pendingImageAttachment != null || app.isHerdrHelpersSheetOpen ||
            app.isHcHistorySheetOpen ||
            app.activeM4aSheet != ActiveM4aSheet.NONE ||
            switcherOpen || (isHomeOrTerminal && home.activeRename != null) ||
            (app.destination == AppDestination.ONBOARDING &&
                appCoordinator.onboardingController.uiState.value.pairingStage is PairingStage.VerifySas) ||
            (isTerminal && (terminal.activeSheet != TerminalOverlaySheet.NONE ||
                terminal.pendingPaste != null || terminal.activeLink != null || terminalFindRows != null)) ||
            (app.destination == AppDestination.SETTINGS && settings.activeSubSheet != SettingsSubSheet.NONE) ||
            (app.destination == AppDestination.SCREEN && screen?.activeSheet?.let { it != ScreenActiveSheet.NONE } == true)
        val hasOverlay = hasModal || (isTerminal &&
            (terminal.selectionRange != null || terminal.needsYouAlert != null))
        val action = routeAppShortcut(
            ShortcutKeyStroke.fromKeyEvent(event), app.destination,
            hasSelection = !hasModal && terminal.selectionRange != null && terminal.selectedText.isNotEmpty(),
            hasActiveOverlay = hasOverlay,
        ) ?: return false
        // Let focused form/search fields own text shortcuts and preserve a modal's dismissal order.
        if (hasModal && action != TerminalShortcutAction.DismissOverlay) return false

        val handled = when (action) {
            TerminalShortcutAction.QuickSwitcher -> {
                appCoordinator.homeController.openQuickSwitcher()
                true
            }
            TerminalShortcutAction.PreviousSession ->
                app.openRegistry.previousId?.let(appCoordinator::switchToTab) ?: false
            TerminalShortcutAction.NewShell -> {
                val serverId = if (isTerminal) app.activeRemoteServerId else
                    home.selectedComputerId ?: app.activeRemoteServerId ?: home.snapshot.machines.singleOrNull()?.serverId
                when {
                    !isTerminal && home.snapshot.computers.isNotEmpty() -> {
                        appCoordinator.openNewSessionSheet(serverId)
                        true
                    }
                    serverId != null -> {
                        lifecycleScope.launch { appCoordinator.openNewShell(serverId) }
                        true
                    }
                    isTerminal && app.activeTabId != null -> {
                        appCoordinator.openLocalSandboxSession()
                        true
                    }
                    else -> false
                }
            }
            is TerminalShortcutAction.SwitchSession ->
                app.openRegistry.sessions.getOrNull(action.index - 1)?.id?.let(appCoordinator::switchToTab) ?: false
            TerminalShortcutAction.CloseTab -> app.activeTabId?.let {
                appCoordinator.closeTab(it)
                true
            } ?: false
            TerminalShortcutAction.OpenSettings -> {
                appCoordinator.openSettings()
                true
            }
            TerminalShortcutAction.Find -> {
                if (isTerminal) {
                    terminalFindRows = List(terminalBridge.visibleRowCount()) { row ->
                        terminalBridge.visibleRowText(row).orEmpty()
                    }
                } else {
                    // Home's existing switcher has a session search field.
                    appCoordinator.homeController.openQuickSwitcher()
                }
                true
            }
            TerminalShortcutAction.SelectAll -> {
                val modes = terminalBridge.currentModes()
                if (modes.rows <= 0 || modes.cols <= 0) false else {
                    workspaceController.updateSelection(
                        TerminalSelectionRange(TerminalCellPos(0, 0), TerminalCellPos(modes.rows - 1, modes.cols - 1)),
                    )
                    true
                }
            }
            TerminalShortcutAction.HostMonitor -> (if (isTerminal) app.activeRemoteServerId else
                home.selectedComputerId ?: app.activeRemoteServerId)?.let { serverId ->
                lifecycleScope.launch { appCoordinator.openHostMonitor(serverId) }
                true
            } ?: false
            TerminalShortcutAction.Helpers -> if (app.helperTreePeek != null) {
                appCoordinator.openHerdrHelpersSheet()
                true
            } else false
            TerminalShortcutAction.ParentSession -> if (app.helperTreePeek != null) {
                lifecycleScope.launch { appCoordinator.navigateToHelperParent() }
                true
            } else false
            TerminalShortcutAction.DismissOverlay -> when {
                showNotificationPrimer.value -> {
                    backCallback.handleOnBackPressed()
                    true
                }
                terminalFindRows != null && isTerminal -> {
                    terminalFindRows = null
                    true
                }
                // Global and destination-specific overlays take priority over terminal selection.
                hasModal && (app.activeM4aSheet != ActiveM4aSheet.NONE ||
                    app.pendingTofu != null || app.pendingDeleteServerId != null ||
                    app.connectionFailure != null || app.activeQuestionPanel != null ||
                    app.isNewSessionSheetOpen || app.connectedSummaryServer != null ||
                    app.isOpenSshImportOpen || app.voicePreviewState != null ||
                    app.pendingTransferFailure != null || app.pendingImageAttachment != null || app.isHerdrHelpersSheetOpen ||
                    app.isHcHistorySheetOpen ||
                    (!isTerminal && !switcherOpen && home.activeRename == null)) ->
                    appCoordinator.handleBackPress()
                switcherOpen -> {
                    appCoordinator.homeController.closeQuickSwitcher()
                    true
                }
                isHomeOrTerminal && home.activeRename != null -> {
                    appCoordinator.homeController.cancelRename()
                    true
                }
                isTerminal -> TerminalShortcutRouter.dispatchTerminalAction(action, workspaceController)
                else -> appCoordinator.handleBackPress()
            }
            else -> TerminalShortcutRouter.dispatchTerminalAction(
                action, workspaceController,
                clipboardText = if (action == TerminalShortcutAction.Paste) readClipboardText() else null,
            )
        }
        if (handled) handledShortcutKeys.add(event.keyCode)
        return handled
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (intent.getBooleanExtra(EXTRA_START_SANDBOX, false)) {
            appCoordinator.openLocalSandboxSession(
                title = getString(ShinStrings.TerminalDefaultTitle.resourceId),
            )
            return
        }
        lifecycleScope.launch {
            handleIncomingDeepLink(intent)
        }
    }

    override fun onStart() {
        super.onStart()
        foregroundAwaiter.setForeground(true)
        if (!powerSaveReceiverRegistered) {
            ContextCompat.registerReceiver(
                this,
                powerSaveReceiver,
                IntentFilter(PowerManager.ACTION_POWER_SAVE_MODE_CHANGED),
                ContextCompat.RECEIVER_NOT_EXPORTED,
            )
            powerSaveReceiverRegistered = true
        }
        runCatching { connectivityMonitor.start() }
        networkCollectJob?.cancel()
        networkCollectJob = lifecycleScope.launch {
            connectivityMonitor.state.collect { netState ->
                appCoordinator.onNetworkStateChanged(netState)
            }
        }
        appCoordinator.onActivityStart()
    }

    override fun onResume() {
        super.onResume()
        foregroundAwaiter.setForeground(true)
        appCoordinator.onActivityResume()
        when (appCoordinator.state.value.destination) {
            AppDestination.TERMINAL -> terminalHost.setPaused(false)
            AppDestination.SCREEN -> appCoordinator.onScreenForegroundResumed()
            else -> Unit
        }
        terminalBridge.refreshPowerSaveMode()
    }

    override fun onPause() {
        handledShortcutKeys.clear()
        foregroundAwaiter.setForeground(false)
        appCoordinator.onActivityPause(isChangingConfigurations = isChangingConfigurations)
        terminalBridge.setScrollAnimationActive(false)
        terminalHost.setPaused(true)
        if (!isChangingConfigurations && appCoordinator.state.value.destination == AppDestination.SCREEN) {
            screenSoftInputView?.hideKeyboard()
            appCoordinator.onScreenBackgroundPaused()
        }
        super.onPause()
    }

    override fun onStop() {
        if (::voiceDictationBridge.isInitialized) {
            voiceDictationBridge.onStop()
        }
        appCoordinator.onActivityStop(isChangingConfigurations = isChangingConfigurations)
        networkCollectJob?.cancel()
        networkCollectJob = null
        connectivityMonitor.stop()
        if (powerSaveReceiverRegistered) {
            runCatching { unregisterReceiver(powerSaveReceiver) }
            powerSaveReceiverRegistered = false
        }
        super.onStop()
    }

    override fun onDestroy() {
        if (!resourcesReleased) {
            resourcesReleased = true
            if (::voiceDictationBridge.isInitialized) {
                voiceDictationBridge.release()
            }
            if (!isChangingConfigurations) {
                if (::appPushBridge.isInitialized) {
                    // Keep process-wide PushServiceHooks and UIDT hooks alive in ShinphonyApplication;
                    // only clear foreground presence on non-config-change Activity teardown.
                    appPushBridge.syncPresence(isForeground = false, serverId = null, targetIdentity = null)
                }
                appCoordinator.release()
            }
            screenRenderBridge?.release()
            screenHost?.release()
            clearScreenViews()
            terminalBridge.release()
            terminalHost.release()
            if (!terminalSession.isClosed) {
                terminalSession.close()
            }
            snapshotBitmaps.values.forEach { bmp ->
                if (!bmp.isRecycled) bmp.recycle()
            }
            snapshotBitmaps.clear()
        }
        super.onDestroy()
    }

    private inner class AndroidTerminalSessionHandle(
        override val sessionId: String,
        val ghosttySession: GhosttyTerminalSession,
        val sandbox: LocalTerminalSandbox?,
    ) : TerminalSessionHandle {
        override fun writeOutput(bytes: ByteArray) {
            if (!ghosttySession.isClosed && bytes.isNotEmpty()) {
                ghosttySession.write(bytes)
                if (ghosttySession === terminalSession &&
                    ::terminalInputView.isInitialized &&
                    terminalInputView.rowAccessibilityDelegate.isActive()
                ) {
                    terminalInputView.announceOutput(bytes.toString(Charsets.UTF_8))
                }
            }
        }

        override fun drainPtyResponses(): ByteArray? =
            if (ghosttySession.isClosed) null else ghosttySession.drainPtyResponses()

        override fun resize(cols: Int, rows: Int) {
            if (ghosttySession.isClosed || cols <= 0 || rows <= 0) return
            val metrics = terminalHost.cellMetrics()
            ghosttySession.resize(cols, rows, metrics.cellWidthPx, metrics.cellHeightPx)
        }

        override fun readPreviewLines(maxLines: Int): List<String> {
            if (ghosttySession.isClosed) return emptyList()
            return ghosttySession.formatViewportText()
                .lines()
                .map { it.trimEnd() }
                .filter { it.isNotBlank() }
                .takeLast(maxLines)
        }

        override fun close() {
            if (!ghosttySession.isClosed) {
                ghosttySession.close()
            }
        }
    }

    private inner class AndroidTerminalRuntimeAdapter : TerminalRuntimeAdapter {
        private var initialSessionConsumed: Boolean = false

        override fun createSession(sessionId: String, isSandbox: Boolean): TerminalSessionHandle {
            val session = if (!initialSessionConsumed && !terminalSession.isClosed) {
                initialSessionConsumed = true
                terminalSession
            } else {
                GhosttyTerminalSession.create(
                    cols = DEFAULT_COLS,
                    rows = DEFAULT_ROWS,
                    maxScrollback = DEFAULT_MAX_SCROLLBACK,
                )
            }
            val sandbox = if (isSandbox) {
                if (session === terminalSession) terminalSandbox else LocalTerminalSandbox(session)
            } else {
                null
            }
            return AndroidTerminalSessionHandle(sessionId, session, sandbox)
        }

        override fun attachSession(handle: TerminalSessionHandle?) {
            val androidHandle = handle as? AndroidTerminalSessionHandle
            if (androidHandle != null) {
                terminalSession = androidHandle.ghosttySession
                androidHandle.sandbox?.let { terminalSandbox = it }
                terminalHost.attachSession(androidHandle.ghosttySession)
                if (::terminalBridge.isInitialized) {
                    terminalBridge.syncDefaultColorsToActiveSession()
                }
            } else {
                terminalHost.attachSession(null)
            }
        }

        override fun setPaused(paused: Boolean) {
            terminalHost.setPaused(paused)
        }

        override fun captureSnapshot(
            sessionId: String,
            handle: TerminalSessionHandle,
            onCaptured: (CapturedTerminalSnapshot?) -> Unit,
        ) {
            val previewLines = handle.readPreviewLines(4)
            terminalHost.captureSnapshotAsync(maxWidthPx = SNAPSHOT_MAX_WIDTH_PX) { bitmap ->
                val now = System.currentTimeMillis()
                if (bitmap != null) {
                    val prev = snapshotBitmaps.put(sessionId, bitmap)
                    if (prev != null && prev !== bitmap && !prev.isRecycled) {
                        prev.recycle()
                    }
                    onCaptured(
                        CapturedTerminalSnapshot(
                            sessionId = sessionId,
                            capturedAtMs = now,
                            previewLines = previewLines,
                            widthPx = bitmap.width,
                            heightPx = bitmap.height,
                            bitmap = bitmap,
                        ),
                    )
                } else {
                    onCaptured(
                        CapturedTerminalSnapshot(
                            sessionId = sessionId,
                            capturedAtMs = now,
                            previewLines = previewLines,
                            widthPx = 0,
                            heightPx = 0,
                        ),
                    )
                }
            }
        }

        override fun onSandboxInput(handle: TerminalSessionHandle, bytes: ByteArray) {
            (handle as? AndroidTerminalSessionHandle)?.sandbox?.handleInput(bytes)
        }

        override fun emitSandboxWelcome(handle: TerminalSessionHandle) {
            (handle as? AndroidTerminalSessionHandle)?.sandbox?.emitWelcome()
        }

        override fun evictSnapshot(sessionId: String) {
            val prev = snapshotBitmaps.remove(sessionId)
            if (prev != null && !prev.isRecycled) {
                prev.recycle()
            }
        }

        override fun currentGridSize(): Pair<Int, Int> {
            val metrics = terminalHost.cellMetrics()
            val cols = if (metrics.cols > 0) metrics.cols else DEFAULT_COLS
            val rows = if (metrics.rows > 0) metrics.rows else DEFAULT_ROWS
            return cols to rows
        }
    }

    private fun attachImeInsetsCallback(rootView: View) {
        var lastImeBottomPx = 0
        var lastNavBottomPx = 0
        ViewCompat.setWindowInsetsAnimationCallback(
            rootView,
            object : WindowInsetsAnimationCompat.Callback(DISPATCH_MODE_CONTINUE_ON_SUBTREE) {
                override fun onPrepare(animation: WindowInsetsAnimationCompat) {
                    imeInsetsController.dispatchPrepare(
                        (animation.typeMask and WindowInsetsCompat.Type.ime()) != 0,
                    )
                }

                override fun onProgress(
                    insets: WindowInsetsCompat,
                    runningAnimations: MutableList<WindowInsetsAnimationCompat>,
                ): WindowInsetsCompat {
                    val hasIme = runningAnimations.any {
                        (it.typeMask and WindowInsetsCompat.Type.ime()) != 0
                    }
                    if (hasIme) {
                        val imeBottom = insets.getInsets(WindowInsetsCompat.Type.ime()).bottom
                        val navBottom = insets.getInsets(WindowInsetsCompat.Type.navigationBars()).bottom
                        lastRawImeBottomPx = imeBottom
                        lastImeBottomPx = imeBottom
                        lastNavBottomPx = navBottom
                        imeInsetsController.dispatchProgress(imeBottom, navBottom)
                    }
                    return insets
                }

                override fun onEnd(animation: WindowInsetsAnimationCompat) {
                    if ((animation.typeMask and WindowInsetsCompat.Type.ime()) != 0) {
                        imeInsetsController.dispatchEnd(lastImeBottomPx, lastNavBottomPx)
                    }
                }
            },
        )
        ViewCompat.setOnApplyWindowInsetsListener(rootView) { view, insets ->
            val imeBottom = insets.getInsets(WindowInsetsCompat.Type.ime()).bottom
            val navBottom = insets.getInsets(WindowInsetsCompat.Type.navigationBars()).bottom
            lastRawImeBottomPx = imeBottom
            imeInsetsController.applyRestingInsets(imeBottom, navBottom)
            if (::appCoordinator.isInitialized && appCoordinator.state.value.destination == AppDestination.SCREEN) {
                val imeVisible = insets.isVisible(WindowInsetsCompat.Type.ime())
                appCoordinator.activeScreenController.value?.syncKeyboardVisible(imeVisible)
            }
            ViewCompat.onApplyWindowInsets(view, insets)
        }
    }

    private fun createNativeScreenRenderBridge(): NativeScreenRenderBridge {
        val host = ScreenSurfaceHost(this).apply {
            layoutParams = FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            )
        }
        val inputBridge = ScreenSoftInputBridgeView(this).apply {
            layoutParams = FrameLayout.LayoutParams(1, 1)
            onCommitText = { text ->
                val ctrl = appCoordinator.activeScreenController.value
                if (ctrl != null) {
                    lifecycleScope.launch { ctrl.sendText(text) }
                }
            }
            onKeyEvent = { keysym, down ->
                val ctrl = appCoordinator.activeScreenController.value
                if (ctrl != null) {
                    lifecycleScope.launch { ctrl.sendKey(keysym, down) }
                }
            }
        }
        val container = FrameLayout(this).apply {
            layoutParams = FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            )
            addView(host)
            addView(inputBridge)
        }
        val bridge = NativeScreenRenderBridge(
            surfaceHost = host,
            udpScope = lifecycleScope,
            ioDispatcher = Dispatchers.IO,
        )
        screenHost = host
        screenSoftInputView = inputBridge
        screenContainer = container
        screenRenderBridge = bridge
        return bridge
    }

    private fun toggleScreenKeyboard(visible: Boolean) {
        runOnUiThread {
            if (visible) {
                screenSoftInputView?.showKeyboard()
            } else {
                screenSoftInputView?.hideKeyboard()
            }
        }
    }

    private fun clearScreenViews() {
        val input = screenSoftInputView
        val container = screenContainer
        screenSoftInputView = null
        screenContainer = null
        screenRenderBridge = null
        screenHost = null
        if (input != null || container != null) {
            runOnUiThread {
                input?.hideKeyboard()
                container?.removeAllViews()
            }
        }
    }

    private fun handleIncomingDeepLink(intent: Intent?) {
        if (!::appCoordinator.isInitialized || intent == null) return
        val rawUri = intent.getStringExtra(AppPushBridge.EXTRA_DEEP_LINK_URI)
            ?.takeIf { it.isNotBlank() }
            ?: intent.dataString
        if (AppPushBridge.parseDeepLinkUri(rawUri) != null) {
            // Single-consumption guard: clear consumed deep-link fields so Activity recreation never replays it.
            intent.removeExtra(AppPushBridge.EXTRA_DEEP_LINK_URI)
            intent.data = null
            lifecycleScope.launch {
                appCoordinator.handleDeepLinkUri(rawUri)
            }
        }
    }

    private fun launchTerminalAttachmentPicker() {
        val state = appCoordinator.state.value
        val serverId = state.activeRemoteServerId ?: return
        val tabId = state.activeTabId ?: return
        attachmentPickerTarget = serverId to tabId
        runCatching { terminalAttachmentPicker.launch(arrayOf("*/*")) }
            .onFailure { attachmentPickerTarget = null }
    }

    private fun openSafeExternalLink(url: String) {
        val parsed = runCatching { Uri.parse(url.trim()) }.getOrNull() ?: return
        val scheme = parsed.scheme?.lowercase()
        if (scheme != "http" && scheme != "https") return
        runCatching {
            val viewIntent = Intent(Intent.ACTION_VIEW, parsed).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(viewIntent)
        }
    }

    private fun maybePromptNotificationPermissionThen(action: () -> Unit) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            action()
            return
        }
        val granted = ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
        val shouldShowRationale = shouldShowRequestPermissionRationale(Manifest.permission.POST_NOTIFICATIONS)
        val model = notificationPrimerModel ?: NotificationPermissionPrimerModel(
            sdkInt = Build.VERSION.SDK_INT,
            initialGranted = granted,
            initialHasRequestedBefore = false,
            initialShouldShowRationale = shouldShowRationale,
            onRequestSystemPermission = {
                postNotificationsPermissionLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
            },
            onDismiss = {
                showNotificationPrimer.value = false
            },
        ).also { notificationPrimerModel = it }
        if (granted) {
            model.onPermissionResult(granted = true, shouldShowRationale = false)
            action()
            return
        }
        if (model.decision == NotificationPermissionPrimerDecision.SHOW_PRIMER) {
            pendingPostNotificationAction = action
            showNotificationPrimer.value = true
        } else {
            action()
        }
    }

    private suspend fun buildAndPublishSupportDiagnostics() {
        val pageSizeKb = runCatching {
            (Os.sysconf(OsConstants._SC_PAGESIZE) / 1024L).toInt().coerceAtLeast(4)
        }.getOrDefault(16)
        val hasStrongBox = runCatching {
            packageManager.hasSystemFeature(PackageManager.FEATURE_STRONGBOX_KEYSTORE)
        }.getOrDefault(false)
        appCoordinator.buildSupportDiagnostics(
            androidSdkInt = Build.VERSION.SDK_INT,
            abi = Build.SUPPORTED_ABIS.firstOrNull().orEmpty().ifBlank { "unknown" },
            pageSizeKb = pageSizeKb,
            hasStrongBoxHardware = hasStrongBox,
            moduleCount = MODULE_COUNT,
        )
    }

    private fun queryDisplayNameAndSize(uri: Uri): Pair<String, Long> {
        var name = uri.lastPathSegment?.substringAfterLast('/')?.takeIf { it.isNotBlank() } ?: "attachment"
        var size = 0L
        runCatching {
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)
                ?.use { cursor ->
                    if (cursor.moveToFirst()) {
                        val nameIdx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                        val sizeIdx = cursor.getColumnIndex(OpenableColumns.SIZE)
                        if (nameIdx >= 0) {
                            cursor.getString(nameIdx)?.takeIf { it.isNotBlank() }?.let { name = it }
                        }
                        if (sizeIdx >= 0 && !cursor.isNull(sizeIdx)) {
                            size = cursor.getLong(sizeIdx).coerceAtLeast(0L)
                        }
                    }
                }
        }
        return name to size
    }

    private fun readAttachmentItem(uri: Uri): AttachmentUploadItem? {
        val (rawName, reportedSize) = queryDisplayNameAndSize(uri)
        if (reportedSize > MAX_TERMINAL_ATTACHMENT_BYTES) {
            return null
        }
        val safeName = AppFilesGitBridge.sanitizeUploadFileName(rawName)
        val bytes = runCatching {
            contentResolver.openInputStream(uri)?.use { input ->
                val out = java.io.ByteArrayOutputStream()
                val buf = ByteArray(64 * 1024)
                var total = 0L
                while (true) {
                    val read = input.read(buf)
                    if (read <= 0) break
                    total += read
                    if (total > MAX_TERMINAL_ATTACHMENT_BYTES) {
                        return@use null
                    }
                    out.write(buf, 0, read)
                }
                out.toByteArray()
            }
        }.getOrNull() ?: return null
        val mime = runCatching { contentResolver.getType(uri) }.getOrNull()
        return AttachmentUploadItem(name = safeName, bytes = bytes, mimeType = mime)
    }

    private fun isImageAttachment(item: AttachmentUploadItem): Boolean {
        if (item.mimeType?.startsWith("image/", ignoreCase = true) == true) return true
        val ext = item.name.substringAfterLast('.', "").lowercase()
        return ext in setOf("png", "jpg", "jpeg", "webp", "bmp", "heic", "heif")
    }

    private fun showOpenSshConfigTooLarge() {
        android.widget.Toast.makeText(this, getString(ShinStrings.OpensshImportTooLarge.resourceId), android.widget.Toast.LENGTH_LONG).show()
    }

    private fun showAttachmentCancelled() {
        android.widget.Toast.makeText(
            this,
            getString(ShinStrings.FilesUploadCancelled.resourceId),
            android.widget.Toast.LENGTH_SHORT,
        ).show()
    }

    private fun decodeBoundedAttachmentBitmap(bytes: ByteArray): Bitmap? = runCatching {
        ImageDecoder.decodeBitmap(ImageDecoder.createSource(ByteBuffer.wrap(bytes))) { decoder, info, _ ->
            // ImageDecoder applies EXIF orientation before the annotation stage.
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            val size = info.size
            val longest = maxOf(size.width, size.height)
            if (longest > MAX_ANNOTATOR_BITMAP_DIMENSION_PX) {
                val scale = MAX_ANNOTATOR_BITMAP_DIMENSION_PX.toDouble() / longest
                decoder.setTargetSize(
                    (size.width * scale).toInt().coerceAtLeast(1),
                    (size.height * scale).toInt().coerceAtLeast(1),
                )
            }
        }
    }.getOrNull()

    private fun recomputeFoldablePosture() {
        val layoutInfo = latestWindowLayoutInfo ?: return
        val windowBounds = WindowMetricsCalculator.getOrCreate()
            .computeCurrentWindowMetrics(this)
            .bounds
        val effW = if (contentWidthPx > 0) contentWidthPx else windowBounds.width()
        val effH = if (contentHeightPx > 0) contentHeightPx else windowBounds.height()
        _foldablePosture.value = FoldablePostureCalculator.calculate(
            windowLayoutInfo = layoutInfo,
            windowWidthPx = effW,
            windowHeightPx = effH,
            contentOriginX = contentOriginX,
            contentOriginY = contentOriginY,
        )
    }

    private fun resolveAppVersionString(): String = runCatching {
        val pkgInfo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            packageManager.getPackageInfo(packageName, PackageManager.PackageInfoFlags.of(0L))
        } else {
            @Suppress("DEPRECATION")
            packageManager.getPackageInfo(packageName, 0)
        }
        val versionName = pkgInfo.versionName ?: "1.0.0"
        val versionCode = pkgInfo.longVersionCode
        "$versionName ($versionCode)"
    }.getOrDefault("1.0.0")

    private fun copyToClipboard(text: String) {
        val clipboard = getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager ?: return
        clipboard.setPrimaryClip(ClipData.newPlainText(getString(ShinStrings.AppName.resourceId), text))
    }

    private fun readClipboardText(): String? {
        val clipboard = getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager ?: return null
        val clip = clipboard.primaryClip ?: return null
        if (clip.itemCount == 0) return null
        return clip.getItemAt(0).coerceToText(this)?.toString()
    }

    companion object {
        const val EXTRA_START_SANDBOX: String = "shinphony.start_sandbox"
        private const val DEFAULT_COLS = 80
        private const val DEFAULT_ROWS = 24
        private const val DEFAULT_MAX_SCROLLBACK = 10_000
        private const val SNAPSHOT_MAX_WIDTH_PX = 640
        private const val DEFAULT_PAIRING_RELAY_URL = "https://pair.potafree.net"
        private const val MAX_TERMINAL_ATTACHMENT_BYTES = 25L * 1024L * 1024L
        private const val MAX_SSH_KEY_IMPORT_BYTES = 64 * 1024
        private const val MAX_ANNOTATOR_BITMAP_DIMENSION_PX = 4096
        private const val MODULE_COUNT = 35
    }
}

@Composable
fun ShinShell(
    initialDark: Boolean? = null,
    onAppearanceChanged: (Boolean) -> Unit = {},
) {
    var darkOverride by rememberSaveable { mutableStateOf(initialDark) }
    val dark = darkOverride ?: isSystemInDarkTheme()
    SideEffect { onAppearanceChanged(dark) }
    ShinTheme(dark = dark) {
        val palette = ShinTheme.palette
        Box(
            Modifier.fillMaxSize().background(Color(palette.background)).safeDrawingPadding(),
            contentAlignment = Alignment.TopCenter,
        ) {
            Column(
                Modifier.widthIn(max = 600.dp).fillMaxWidth().verticalScroll(rememberScrollState())
                    .padding(horizontal = ShinSpacing.lg.dp, vertical = ShinSpacing.xl.dp),
                verticalArrangement = Arrangement.spacedBy(ShinSpacing.xl.dp),
            ) {
                Text(
                    stringResource(ShinStrings.AppName.resourceId),
                    style = MaterialTheme.typography.displayLarge,
                    color = Color(palette.text),
                )
                Column(verticalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp)) {
                    Text(
                        stringResource(ShinStrings.Workspace.resourceId),
                        style = MaterialTheme.typography.titleMedium,
                        color = Color(palette.text),
                    )
                    ShinCard(Modifier.fillMaxWidth()) {
                        Text(
                            stringResource(ShinStrings.EmptyTitle.resourceId),
                            style = MaterialTheme.typography.headlineMedium,
                            color = Color(palette.text),
                        )
                        Text(
                            stringResource(ShinStrings.EmptyMessage.resourceId),
                            style = MaterialTheme.typography.bodyMedium,
                            color = Color(palette.secondary),
                        )
                    }
                }
                Column(verticalArrangement = Arrangement.spacedBy(ShinSpacing.sm.dp)) {
                    Text(
                        stringResource(ShinStrings.Appearance.resourceId),
                        style = MaterialTheme.typography.titleMedium,
                        color = Color(palette.text),
                    )
                    ShinCard(Modifier.fillMaxWidth()) {
                        ShinSwitch(
                            stringResource(ShinStrings.DarkAppearance.resourceId),
                            checked = dark,
                            onCheckedChange = { darkOverride = it },
                            modifier = Modifier.fillMaxWidth(),
                        )
                        ShinPrimaryButton(
                            stringResource(ShinStrings.SystemAppearance.resourceId),
                            onClick = { darkOverride = null },
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                }
            }
        }
    }
}

internal fun resolveSwitcherScrubPeerId(
    deltaY: Float,
    touchSlopPx: Float,
    stepPx: Float,
    peerIds: List<String>,
): String? {
    if (peerIds.isEmpty()) return null
    val slop = touchSlopPx.coerceAtLeast(0f)
    if (kotlin.math.abs(deltaY) < slop) return null
    val safeStep = stepPx.coerceAtLeast(1f)
    val travelPx = (-deltaY - slop).coerceAtLeast(0f)
    val idx = (travelPx / safeStep).toInt().coerceIn(0, peerIds.lastIndex)
    return peerIds[idx]
}


internal data class AdaptiveHingeDp(
    val bookHingeLeftDp: Dp = 0.dp,
    val bookHingeWidthDp: Dp = 0.dp,
    val tabletopHingeTopDp: Dp = 0.dp,
    val tabletopHingeHeightDp: Dp = 0.dp,
)

internal fun adaptiveHingeDp(posture: FoldablePostureState, density: Density): AdaptiveHingeDp = with(density) {
    AdaptiveHingeDp(
        bookHingeLeftDp = if (posture.isBook) posture.hingeLeftPx.toDp() else 0.dp,
        bookHingeWidthDp = if (posture.isBook) posture.hingeWidthPx.toDp() else 0.dp,
        tabletopHingeTopDp = if (posture.isTabletop) posture.hingeTopPx.toDp() else 0.dp,
        tabletopHingeHeightDp = if (posture.isTabletop) posture.hingeHeightPx.toDp() else 0.dp,
    )
}

internal fun hasAttachedHardwareKeyboard(configuration: Configuration): Boolean =
    configuration.keyboard == Configuration.KEYBOARD_QWERTY &&
        configuration.hardKeyboardHidden == Configuration.HARDKEYBOARDHIDDEN_NO

internal fun routeAppShortcut(
    stroke: ShortcutKeyStroke,
    destination: AppDestination,
    hasSelection: Boolean,
    hasActiveOverlay: Boolean,
): TerminalShortcutAction? {
    val isTerminal = destination == AppDestination.TERMINAL
    val action = TerminalShortcutRouter.route(
        stroke,
        ShortcutContext(
            inTerminal = isTerminal || destination == AppDestination.SCREEN,
            hasSelection = isTerminal && hasSelection,
            hasActiveOverlay = hasActiveOverlay,
            hasHelpers = isTerminal,
            hasParentSession = isTerminal,
        ),
    )
    if (action == TerminalShortcutAction.DismissOverlay) return action
    return when (destination) {
        AppDestination.TERMINAL -> action
        AppDestination.HOME -> when (action) {
            TerminalShortcutAction.QuickSwitcher, TerminalShortcutAction.PreviousSession,
            TerminalShortcutAction.NewShell, is TerminalShortcutAction.SwitchSession,
            TerminalShortcutAction.OpenSettings, TerminalShortcutAction.Find,
            TerminalShortcutAction.HostMonitor -> action
            else -> null
        }
        // Remote screen owns its keyboard stream. Settings/onboarding own form editing.
        else -> null
    }
}

@Composable
internal fun AdaptiveTerminalLayout(
    posture: FoldablePostureState,
    darkChrome: Boolean,
    terminalContent: @Composable () -> Unit,
    tabletopControls: @Composable () -> Unit,
) {
    val currentTerminal by rememberUpdatedState(terminalContent)
    val movableTerminal = remember { movableContentOf { currentTerminal() } }
    if (posture.isTabletop) {
        FoldableTabletopTerminalFrame(
            posture = posture,
            darkChrome = darkChrome,
            modifier = Modifier.fillMaxSize(),
            upperTerminalContent = { movableTerminal() },
            lowerControlsContent = { tabletopControls() },
        )
    } else {
        movableTerminal()
    }
}

@Composable
internal fun TerminalViewportFind(
    rows: List<String>,
    bookHingeLeftDp: Dp,
    bookHingeWidthDp: Dp,
    onDismiss: () -> Unit,
) {
    var query by remember { mutableStateOf("") }
    val searchFocus = remember { FocusRequester() }
    val matches = remember(query, rows) {
        if (query.isBlank()) emptyList() else rows.filter { it.contains(query, ignoreCase = true) }
    }
    ShinAdaptiveModalCard(
        bookHingeLeftDp = bookHingeLeftDp,
        bookHingeWidthDp = bookHingeWidthDp,
        onDismiss = onDismiss,
    ) {
        Column(
            modifier = Modifier.padding(ShinSpacing.lg.dp),
            verticalArrangement = Arrangement.spacedBy(ShinSpacing.md.dp),
        ) {
            ShinTextField(
                value = query,
                onValueChange = { query = it },
                label = stringResource(android.R.string.search_go),
                modifier = Modifier.focusRequester(searchFocus),
                inputTestTag = "terminal-viewport-find-input",
            )
            LaunchedEffect(Unit) { searchFocus.requestFocus() }
            if (query.isNotBlank()) {
                Text(
                    text = matches.size.toString(),
                    color = Color(ShinTheme.palette.secondary),
                    style = ShinTheme.typography.footnote,
                )
            }
            Column(
                modifier = Modifier.heightIn(max = 240.dp).verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(ShinSpacing.xs.dp),
            ) {
                matches.forEach { line ->
                    Text(text = line, color = Color(ShinTheme.palette.text), style = ShinTheme.typography.monoMeta)
                }
            }
            ShinSecondaryButton(text = stringResource(android.R.string.cancel), onClick = onDismiss)
        }
    }
}
