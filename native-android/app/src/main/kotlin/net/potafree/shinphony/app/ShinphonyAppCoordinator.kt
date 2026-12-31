package net.potafree.shinphony.app

import android.graphics.Bitmap
import java.security.SecureRandom
import java.time.Instant
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.channels.BufferOverflow
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.getAndUpdate
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import net.potafree.shinphony.core.auth.AuthMode
import net.potafree.shinphony.core.auth.CredentialGate
import net.potafree.shinphony.core.auth.DeviceKeyProvider
import net.potafree.shinphony.core.connect.BackgroundGraceCoordinator
import net.potafree.shinphony.core.connect.BackgroundGracePhase
import net.potafree.shinphony.core.connect.HostKeyDecision
import net.potafree.shinphony.core.connect.NetworkPathKind
import net.potafree.shinphony.core.connect.NetworkPathState
import net.potafree.shinphony.core.connect.ServiceLease
import net.potafree.shinphony.core.connect.ServiceLeasePool
import net.potafree.shinphony.core.connect.SshAuthSpec
import net.potafree.shinphony.core.connect.SshClient
import net.potafree.shinphony.core.connect.SshConnectConfig
import net.potafree.shinphony.core.connect.SshException
import net.potafree.shinphony.core.connect.SshHostKey
import net.potafree.shinphony.core.connect.SshSession
import net.potafree.shinphony.core.connect.SshSftpClient
import net.potafree.shinphony.core.connect.TofuHostKeyVerifier
import net.potafree.shinphony.core.files.AttachmentUploadBatch
import net.potafree.shinphony.core.files.AttachmentUploadItem
import net.potafree.shinphony.core.files.AttachmentUploadPipeline
import net.potafree.shinphony.core.files.RemotePath
import net.potafree.shinphony.core.files.RemoteFileEntry
import net.potafree.shinphony.core.files.SftpAttachmentUploadBackend
import net.potafree.shinphony.core.files.SftpFileBrowser
import net.potafree.shinphony.core.files.TransferDirection
import net.potafree.shinphony.core.files.UploadCancelReason
import net.potafree.shinphony.core.files.UploadCapsuleState
import net.potafree.shinphony.core.files.UserInitiatedTransferSpec
import net.potafree.shinphony.core.git.GitClient
import net.potafree.shinphony.core.git.HostMonitorLifecyclePhase
import net.potafree.shinphony.core.git.HostMonitorPollerState
import net.potafree.shinphony.core.inventory.HomeInventoryBuilder
import net.potafree.shinphony.core.inventory.HomeInventorySnapshot
import net.potafree.shinphony.core.inventory.HomeSessionCard
import net.potafree.shinphony.core.inventory.TreeConversation
import net.potafree.shinphony.core.models.AttachmentQualityPreset
import net.potafree.shinphony.core.models.HcHistoryEntry
import net.potafree.shinphony.core.models.HerdrHelperNode
import net.potafree.shinphony.core.models.ImageAnnotationStroke
import net.potafree.shinphony.core.models.ImageCropRect
import net.potafree.shinphony.core.models.NewSessionDraft
import net.potafree.shinphony.core.models.SessionState
import net.potafree.shinphony.core.models.VoicePreviewState
import net.potafree.shinphony.core.models.notification.NotificationPreviewMode
import net.potafree.shinphony.core.models.notification.PushRelayBinding
import net.potafree.shinphony.core.models.notification.RelayOfflineInventorySnapshot
import net.potafree.shinphony.core.models.server.KnownHostEntry
import net.potafree.shinphony.core.models.server.OpenSshParsedHost
import net.potafree.shinphony.core.models.server.ServerPlatform
import net.potafree.shinphony.core.models.server.ServerProfile
import net.potafree.shinphony.core.models.server.SshAuthMethod
import net.potafree.shinphony.core.models.server.SshJumpHost
import net.potafree.shinphony.core.models.session.HomePinSource
import net.potafree.shinphony.core.models.session.SessionProvider
import net.potafree.shinphony.core.models.session.SessionTarget
import net.potafree.shinphony.core.models.session.SessionTitleSanitizer
import net.potafree.shinphony.core.models.terminal.TerminalAppearance
import net.potafree.shinphony.core.models.voice.VoiceCloudConfig
import net.potafree.shinphony.core.models.voice.VoiceProviderMode
import net.potafree.shinphony.core.mosh.MoshEndpoint
import net.potafree.shinphony.core.mosh.MoshHostOp
import net.potafree.shinphony.core.mosh.MoshSession
import net.potafree.shinphony.core.mosh.MoshSessionState
import net.potafree.shinphony.core.notify.DeliveredNotificationLedger
import net.potafree.shinphony.core.notify.DeliveredPush
import net.potafree.shinphony.core.notify.PushLane
import net.potafree.shinphony.core.notify.QuestionAvailability
import net.potafree.shinphony.core.notify.QuestionParser
import net.potafree.shinphony.core.pairing.PairingRelayTransport
import net.potafree.shinphony.core.pairing.PairingStage
import net.potafree.shinphony.core.pairing.SshPairingCoordinator
import net.potafree.shinphony.core.routing.DiscoveredTarget
import net.potafree.shinphony.core.routing.HomeRouteAction
import net.potafree.shinphony.core.routing.OpenSessionRegistry
import net.potafree.shinphony.core.routing.OpenSessionRegistryState
import net.potafree.shinphony.core.routing.QuickSwitcherPeer
import net.potafree.shinphony.core.routing.RenameTarget
import net.potafree.shinphony.core.sessions.RemoteDiscoveryResult
import net.potafree.shinphony.core.sessions.RemoteSessionDiscovery
import net.potafree.shinphony.core.sessions.RemoteShellPlatform
import net.potafree.shinphony.core.sessions.SshTerminalTransport
import net.potafree.shinphony.core.sessions.TerminalTransportState
import net.potafree.shinphony.core.store.HomePinStore
import net.potafree.shinphony.core.store.KeyValueStore
import net.potafree.shinphony.core.store.KnownHostStore
import net.potafree.shinphony.core.store.PushRelayBindingRepository
import net.potafree.shinphony.core.store.RelayOfflineInventoryRepository
import net.potafree.shinphony.core.store.SecretVault
import net.potafree.shinphony.core.store.ServerInvalidationEvent
import net.potafree.shinphony.core.store.ServerPlatformStore
import net.potafree.shinphony.core.store.ServerRepository
import net.potafree.shinphony.core.store.SessionCustomTitleStore
import net.potafree.shinphony.core.store.TerminalAppearanceStore
import net.potafree.shinphony.feature.home.HomeController
import net.potafree.shinphony.feature.home.HomeSnapshotThumbnail
import net.potafree.shinphony.feature.home.buildNewSessionCommand
import net.potafree.shinphony.feature.onboarding.ConnectionFailureClassifier
import net.potafree.shinphony.feature.onboarding.ConnectionFailureDiagnosis
import net.potafree.shinphony.feature.onboarding.OnboardingController
import net.potafree.shinphony.feature.onboarding.OnboardingRoute
import net.potafree.shinphony.feature.onboarding.SavedServerDraft
import net.potafree.shinphony.feature.onboarding.ServerFormState
import net.potafree.shinphony.feature.onboarding.toServerProfileDrafts
import net.potafree.shinphony.core.screenproto.ScreenHostPlatform
import net.potafree.shinphony.feature.filesgit.FilesBrowserController
import net.potafree.shinphony.feature.filesgit.GitWorkspaceController
import net.potafree.shinphony.feature.filesgit.HelperTreePeekState
import net.potafree.shinphony.feature.filesgit.HostMonitorController
import net.potafree.shinphony.feature.filesgit.parseHcHistoryChunk
import net.potafree.shinphony.feature.screen.ScreenActiveSheet
import net.potafree.shinphony.feature.screen.ScreenSessionController
import net.potafree.shinphony.feature.screen.bridge.ScreenRenderBridge
import net.potafree.shinphony.feature.settings.AppSettingsSnapshot
import net.potafree.shinphony.feature.settings.AppSettingsStore
import net.potafree.shinphony.feature.settings.BiometricUnlockPolicy
import net.potafree.shinphony.feature.settings.DeviceSshKeyUi
import net.potafree.shinphony.feature.settings.PushServerStatusUi
import net.potafree.shinphony.feature.settings.PushSetupUiState
import net.potafree.shinphony.feature.settings.SettingsController
import net.potafree.shinphony.feature.settings.SettingsSubSheet
import net.potafree.shinphony.feature.settings.SshKeyImportValidation
import net.potafree.shinphony.feature.settings.SshKeyImportValidator
import net.potafree.shinphony.feature.settings.SupportDiagnosticsBuilder
import net.potafree.shinphony.feature.settings.SupportDiagnosticsInput
import net.potafree.shinphony.feature.terminal.bridge.TerminalHostBridge
import net.potafree.shinphony.feature.terminal.links.TerminalLink
import net.potafree.shinphony.feature.terminal.ui.ImageAnnotationRenderer
import net.potafree.shinphony.feature.terminal.ui.NeedsYouAlert
import net.potafree.shinphony.feature.terminal.ui.TerminalOverlaySheet
import net.potafree.shinphony.feature.terminal.ui.TerminalWorkspaceController
import net.potafree.shinphony.kit.AppClock
import net.potafree.shinphony.m4a.ActiveM4aSheet
import net.potafree.shinphony.m4a.AppFilesGitBridge
import net.potafree.shinphony.m4a.AppPushBridge
import net.potafree.shinphony.m4a.FcmConfigStoreKeys
import net.potafree.shinphony.m4a.HostPushKeyPairInfo
import net.potafree.shinphony.m4b.MoshTerminalBridge
import net.potafree.shinphony.core.notify.PushPayloadCrypto
import net.potafree.shinphony.core.notify.PushRelayProtocol
import net.potafree.shinphony.core.notify.X25519
import net.potafree.shinphony.platform.network.ScheduleResult
import net.potafree.shinphony.platform.network.UserInitiatedTransferRequest
import net.potafree.shinphony.platform.push.QuestionPanelController
import net.potafree.shinphony.screen.SshScreenHostRemoteBridge
import java.security.MessageDigest
import org.json.JSONArray
import org.json.JSONObject

enum class AppDestination {
    HOME,
    TERMINAL,
    ONBOARDING,
    SCREEN,
    SETTINGS,
}

sealed interface PendingTofuPrompt {
    val hostKey: SshHostKey

    data class UnknownHost(
        override val hostKey: SshHostKey,
    ) : PendingTofuPrompt

    data class HostKeyMismatch(
        override val hostKey: SshHostKey,
        val expected: KnownHostEntry,
    ) : PendingTofuPrompt
}

data class CapturedTerminalSnapshot(
    val sessionId: String,
    val capturedAtMs: Long,
    val previewLines: List<String> = emptyList(),
    val widthPx: Int = 0,
    val heightPx: Int = 0,
    val bitmap: Bitmap? = null,
)

data class ActiveQuestionPanel(
    val controller: QuestionPanelController,
    val serverId: String,
    val targetIdentity: String,
    val provider: String,
    val openSessionId: String? = null,
)

internal const val HC_HISTORY_MAX_LINES = 1_200

internal data class MergedHcHistoryPage(val entries: List<HcHistoryEntry>, val hasMore: Boolean)

/** hc read returns an expanding tail. Keep occurrences already displayed and deduplicate the overlap. */
internal fun mergeHcHistoryPage(
    existing: List<HcHistoryEntry>,
    fetched: String,
    requestedLines: Int,
): MergedHcHistoryPage {
    val previousCount = existing.size
    val newestFirst = parseHcHistoryChunk(fetched)
    val knownIds = newestFirst.mapTo(hashSetOf()) { it.id }
    val merged = newestFirst + existing.filter { knownIds.add(it.id) }
    val filledWindow = fetched.lineSequence().count() >= requestedLines
    return MergedHcHistoryPage(
        entries = merged,
        hasMore = requestedLines < HC_HISTORY_MAX_LINES && (merged.size > previousCount || filledWindow),
    )
}

data class PendingImageAttachment(
    val fileName: String,
    val sourceBytes: ByteArray,
    val mimeType: String? = null,
    val bitmap: Bitmap? = null,
    val targetServerId: String,
    val targetTabId: String,
) {
    override fun equals(other: Any?): Boolean =
        other is PendingImageAttachment &&
            fileName == other.fileName &&
            mimeType == other.mimeType &&
            bitmap === other.bitmap &&
            targetServerId == other.targetServerId &&
            targetTabId == other.targetTabId &&
            sourceBytes.contentEquals(other.sourceBytes)

    override fun hashCode(): Int {
        var result = fileName.hashCode()
        result = 31 * result + sourceBytes.contentHashCode()
        result = 31 * result + (mimeType?.hashCode() ?: 0)
        result = 31 * result + (bitmap?.hashCode() ?: 0)
        result = 31 * result + targetServerId.hashCode()
        result = 31 * result + targetTabId.hashCode()
        return result
    }
}

data class PendingFileUploadTarget(val serverId: String, val directory: String)

data class PendingFileDownloadTarget(val serverId: String, val entry: RemoteFileEntry)

data class PendingFileTransferFailure(val spec: UserInitiatedTransferSpec, val result: ScheduleResult)

data class AppUiState(
    val destination: AppDestination = AppDestination.HOME,
    val openRegistry: OpenSessionRegistryState = OpenSessionRegistryState(),
    val pendingTofu: PendingTofuPrompt? = null,
    val pendingDeleteServerId: String? = null,
    val pendingDeleteServerName: String = "",
    val connectionFailureServerId: String? = null,
    val connectionFailure: ConnectionFailureDiagnosis? = null,
    val activeQuestionPanel: ActiveQuestionPanel? = null,
    val gracePhase: BackgroundGracePhase = BackgroundGracePhase.FOREGROUND,
    val networkState: NetworkPathState = NetworkPathState(),
    val activeTabId: String? = null,
    val activeTabTitle: String = "",
    val activeScreenServerId: String? = null,
    val activeScreenHostName: String = "",
    val activeM4aSheet: ActiveM4aSheet = ActiveM4aSheet.NONE,
    val activeM4aServerId: String? = null,
    val pendingUploadTarget: PendingFileUploadTarget? = null,
    val pendingDownloadEntry: PendingFileDownloadTarget? = null,
    val pendingTransferFailure: PendingFileTransferFailure? = null,
    val standaloneMarkdownTitle: String = "",
    val standaloneMarkdownContent: String = "",
    val activeUploadCapsule: UploadCapsuleState? = null,
    val helperTreePeek: HelperTreePeekState? = null,
    val isNewSessionSheetOpen: Boolean = false,
    val newSessionInitialServerId: String? = null,
    val connectedSummaryServer: ServerProfile? = null,
    val isOpenSshImportOpen: Boolean = false,
    val openSshImportInitialText: String = "",
    val voicePreviewState: VoicePreviewState? = null,
    val pendingImageAttachment: PendingImageAttachment? = null,
    val isHerdrHelpersSheetOpen: Boolean = false,
    val herdrHelperNodes: List<HerdrHelperNode> = emptyList(),
    val isHcHistorySheetOpen: Boolean = false,
    val hcHistoryEntries: List<HcHistoryEntry> = emptyList(),
    val hcHistoryHasMore: Boolean = false,
    val hcHistoryIsLoadingOlder: Boolean = false,
    val isSurfacePaused: Boolean = false,
    val lastError: String? = null,
    val snapshots: Map<String, CapturedTerminalSnapshot> = emptyMap(),
) {
    val activeRemoteServerId: String?
        get() {
            val id = activeTabId ?: return null
            val record = openRegistry.sessions.firstOrNull { it.id == id } ?: return null
            return record.serverId.takeIf {
                it.isNotBlank() && it != ShinphonyAppCoordinator.LOCAL_SANDBOX_SERVER_ID
            }
        }
}

data class PushUiMessageFormatter(
    val syncedStatus: () -> String = { "E2E push key synced" },
    val testSent: () -> String = { "Test notification delivered locally." },
    val testFailed: () -> String = { "Unable to deliver local test notification." },
    val registerOk: (serverName: String) -> String = { "Registered push key on $it." },
    val registerHookMissing: (serverName: String) -> String = { "shinphony-hook was not found on $it." },
    val registerFailed: (serverName: String, exitCode: Int) -> String = { name, code ->
        "Push registration failed on $name (exit $code)."
    },
    val registerError: (serverName: String) -> String = { "Could not connect to $it to register push." },
) {
    companion object {
        val Default = PushUiMessageFormatter()
    }
}

interface TerminalSessionHandle : AutoCloseable {
    val sessionId: String
    fun writeOutput(bytes: ByteArray)
    fun drainPtyResponses(): ByteArray? = null
    fun resize(cols: Int, rows: Int)
    fun readPreviewLines(maxLines: Int = 4): List<String>
    override fun close()
}

interface TerminalRuntimeAdapter {
    fun createSession(sessionId: String, isSandbox: Boolean): TerminalSessionHandle
    fun attachSession(handle: TerminalSessionHandle?)
    fun setPaused(paused: Boolean)
    fun captureSnapshot(
        sessionId: String,
        handle: TerminalSessionHandle,
        onCaptured: (CapturedTerminalSnapshot?) -> Unit,
    )

    fun onSandboxInput(handle: TerminalSessionHandle, bytes: ByteArray) {}
    fun emitSandboxWelcome(handle: TerminalSessionHandle) {}
    fun evictSnapshot(sessionId: String) {}
    fun currentGridSize(): Pair<Int, Int> = 80 to 24
}

/**
 * Daily-driver MVP coordinator wiring `:feature:home`, `:feature:onboarding`, `:feature:terminal`,
 * `:core:store`, `:core:auth`, `:core:connect`, `:core:sessions`, `:core:inventory`, and `:core:routing`.
 *
 * 100% JVM unit-testable with in-memory stores, fake SSH clients, and a virtual clock.
 */
class ShinphonyAppCoordinator(
    private val scope: CoroutineScope,
    private val ioDispatcher: CoroutineDispatcher = Dispatchers.IO,
    private val clock: AppClock = AppClock.System,
    private val keyValueStore: KeyValueStore,
    val secretVault: SecretVault,
    private val sshClient: SshClient,
    val deviceKeyProvider: DeviceKeyProvider,
    val credentialGate: CredentialGate,
    pairingRelayTransport: PairingRelayTransport,
    terminalBridge: TerminalHostBridge,
    private val terminalRuntime: TerminalRuntimeAdapter,
    private val initialTerminalTitle: String = "",
    private val initialDarkChrome: Boolean = false,
    private val biometricPromptReason: String = "",
    private val requireBiometricForPairing: Boolean = true,
    private val onCopyToClipboard: (String) -> Unit = {},
    private val startGraceService: (Long) -> Boolean = { false },
    private val stopGraceService: () -> Unit = {},
    private val sessionIdGenerator: () -> String = { "tab-${UUID.randomUUID()}" },
    private val screenRenderBridgeFactory: (() -> ScreenRenderBridge)? = null,
    private val onScreenKeyboardToggle: (Boolean) -> Unit = {},
    private val onScreenClosed: () -> Unit = {},
    private val onServerInvalidatedExternal: (suspend (String) -> Unit)? = null,
    private val onPresenceChanged: ((isForeground: Boolean, serverId: String?, targetIdentity: String?, sessionName: String?, windowName: String?, nowMs: Long) -> Unit)? = null,
    private val onInventoryChanged: ((snapshot: HomeInventorySnapshot, nowMs: Long) -> Unit)? = null,
    private val transferScheduler: ((UserInitiatedTransferRequest) -> ScheduleResult)? = null,
    private val transferCanceller: ((String) -> Unit)? = null,
    private val appVersion: String = "",
    private val moshBootstrapEnabled: Boolean = true,
    private val moshHandshakeTimeoutMs: Long = MoshTerminalBridge.DEFAULT_HANDSHAKE_TIMEOUT_MS,
    private val moshSessionFactory: ((MoshEndpoint, (MoshHostOp) -> Unit) -> MoshSession)? = null,
    private val onLanguageTagChanged: ((String?) -> Unit)? = null,
    private val onPushPrivateModeChanged: ((Boolean) -> Unit)? = null,
    private val onNotificationPreviewModeChanged: ((NotificationPreviewMode) -> Unit)? = null,
    private val pushStatusProvider: (suspend () -> Pair<Boolean, String?>)? = null,
    private val onSendLocalTestNotification: (suspend (serverId: String, serverName: String) -> Boolean)? = null,
    private val softwareBackingLabel: String = "Software",
    private val pushMessageFormatter: PushUiMessageFormatter = PushUiMessageFormatter.Default,
    val pushRelayBindingRepository: PushRelayBindingRepository = PushRelayBindingRepository(keyValueStore),
    val relayOfflineInventoryRepository: RelayOfflineInventoryRepository = RelayOfflineInventoryRepository(keyValueStore),
    private val deliveredLedgerProvider: () -> DeliveredNotificationLedger? = { null },
    private val onRegisterPushRelay: (suspend (relayUrl: String, invite: String, serverIds: List<String>) -> PushRelayBinding)? = null,
    private val onSyncPushRelayInventory: (suspend () -> List<RelayOfflineInventorySnapshot>)? = null,
    private val onEnsureHostPushX25519Key: (suspend (serverId: String, profile: String) -> HostPushKeyPairInfo)? = null,
    private val onRequestPairingCode: (suspend (serverId: String) -> String?)? = null,
    private val onRemoveHostPushBinding: (suspend (serverId: String) -> Unit)? = null,
    private val fileNotFoundMessageProvider: () -> String = { "File not found" },
    private val onVoiceCloudRewrite: (suspend (rawTranscript: String, config: VoiceCloudConfig, apiKey: String?) -> String?)? = null,
) {
    private class DedicatedServiceLease(
        override val serverId: String,
        override val session: SshSession,
    ) : ServiceLease {
        private val released = AtomicBoolean(false)

        override val isReleased: Boolean
            get() = released.get()

        override fun close() {
            if (released.compareAndSet(false, true)) {
                runCatching { session.close() }
            }
        }
    }

    private suspend fun acquireDedicatedSessionLease(config: SshConnectConfig): ServiceLease {
        val session = sshClient.connect(config)
        return DedicatedServiceLease(serverId = config.serverId, session = session)
    }

    private data class TabRuntime(
        val sessionId: String,
        val serverId: String,
        val isSandbox: Boolean,
        val handle: TerminalSessionHandle,
        var lease: ServiceLease? = null,
        var transport: SshTerminalTransport? = null,
        var moshBridge: MoshTerminalBridge? = null,
        var outputJob: Job? = null,
        var lastFocusedMs: Long = 0L,
        @Volatile var lastOsc7Cwd: String? = null,
    )

    val serverPlatformStore: ServerPlatformStore = ServerPlatformStore(keyValueStore)
    val knownHostStore: KnownHostStore = KnownHostStore(keyValueStore)
    val sessionCustomTitleStore: SessionCustomTitleStore = SessionCustomTitleStore(keyValueStore)
    val homePinStore: HomePinStore = HomePinStore(keyValueStore)
    val terminalAppearanceStore: TerminalAppearanceStore = TerminalAppearanceStore(keyValueStore)
    val appSettingsStore: AppSettingsStore = AppSettingsStore(keyValueStore)
    val settingsController: SettingsController = SettingsController(
        store = appSettingsStore,
        appVersion = appVersion,
        secretVault = secretVault,
        knownHostStore = knownHostStore,
        relayBindingRepo = pushRelayBindingRepository,
    )
    val serviceLeasePool: ServiceLeasePool = ServiceLeasePool(sshClient)

    val serverRepository: ServerRepository = ServerRepository(
        store = keyValueStore,
        platformStore = serverPlatformStore,
        knownHostStore = knownHostStore,
        customTitleStore = sessionCustomTitleStore,
        homePinStore = homePinStore,
        onServerInvalidated = { event -> handleServerInvalidated(event) },
    )

    private val _state = MutableStateFlow(AppUiState())
    val state: StateFlow<AppUiState> = _state.asStateFlow()

    private val _activeScreenController = MutableStateFlow<ScreenSessionController?>(null)
    val activeScreenController: StateFlow<ScreenSessionController?> = _activeScreenController.asStateFlow()

    private val _activeFilesController = MutableStateFlow<FilesBrowserController?>(null)
    val activeFilesController: StateFlow<FilesBrowserController?> = _activeFilesController.asStateFlow()

    private val _activeGitController = MutableStateFlow<GitWorkspaceController?>(null)
    val activeGitController: StateFlow<GitWorkspaceController?> = _activeGitController.asStateFlow()

    private val _activeHostMonitorController = MutableStateFlow<HostMonitorController?>(null)
    val activeHostMonitorController: StateFlow<HostMonitorController?> = _activeHostMonitorController.asStateFlow()

    @Volatile
    private var activeM4aSftp: SshSftpClient? = null

    @Volatile
    private var activeM4aLease: ServiceLease? = null

    @Volatile
    private var activeM4aLoadJob: Job? = null

    private val m4aOpenGeneration = AtomicLong(0L)

    @Volatile
    private var activeUploadBatch: AttachmentUploadBatch? = null

    @Volatile
    private var activeUploadJob: Job? = null

    @Volatile
    private var activeUploadStateJob: Job? = null

    @Volatile
    private var activeUploadTabId: String? = null

    @Volatile
    private var activeUploadServerId: String? = null

    @Volatile
    private var helperTreeExpanded: Boolean = false

    private val recentDirectoriesLock = Any()
    private val recentDirectories = ArrayDeque<String>()

    @Volatile
    private var voiceRewriteJob: Job? = null

    @Volatile
    private var voicePreviewTargetTabId: String? = null

    @Volatile
    private var hcHistoryNextPageOffset: Int = 0

    @Volatile
    private var isForeground: Boolean = true

    @Volatile
    private var isReleased: Boolean = false

    @Volatile
    private var activeScreenRemoteBridge: SshScreenHostRemoteBridge? = null

    @Volatile
    private var screenConnectJob: Job? = null

    @Volatile
    private var screenReturnDestination: AppDestination = AppDestination.HOME

    val pairingCoordinator: SshPairingCoordinator = SshPairingCoordinator(
        transport = pairingRelayTransport,
        deviceKeyProvider = deviceKeyProvider,
        clock = clock,
        requireBiometricAuth = requireBiometricForPairing,
        credentialGate = credentialGate,
        biometricReason = biometricPromptReason,
        hardwareKeyPolicyProvider = { activeHardwareKeyPolicyForSettings() },
        burstWindowSecondsProvider = { activeKeystoreBurstSecondsForSettings() },
    )

    val onboardingController: OnboardingController = OnboardingController(
        pairingCoordinator = pairingCoordinator,
        scope = scope,
    )

    @Volatile
    private var lastAppliedSettings: AppSettingsSnapshot? = null

    val terminalWorkspaceController: TerminalWorkspaceController = TerminalWorkspaceController(
        bridge = terminalBridge,
        initialTitle = initialTerminalTitle,
        initialDarkChrome = initialDarkChrome,
        initialAppearance = TerminalAppearance.DEFAULT,
        onCopyToClipboard = onCopyToClipboard,
        onAppearanceChanged = { appearance ->
            scope.launch(ioDispatcher) {
                terminalAppearanceStore.saveAppearance(appearance)
                if (settingsController.state.value.isLoaded &&
                    settingsController.state.value.settings.terminalFrameRateMode != appearance.frameRateMode
                ) {
                    settingsController.setFrameRateMode(appearance.frameRateMode)
                }
            }
        },
        onKeyBarConfigChanged = { config ->
            scope.launch(ioDispatcher) {
                terminalAppearanceStore.saveKeyBarConfig(config)
            }
        },
    )

    val homeController: HomeController = HomeController(
        onRenameCommitted = { target, sanitized ->
            scope.launch {
                commitRename(target, sanitized)
            }
        },
        onPinToggled = { card, shouldPin ->
            scope.launch {
                togglePin(card, shouldPin)
            }
        },
        onCloseTab = { sessionId ->
            closeTab(sessionId)
        },
        onRoute = { action ->
            scope.launch {
                handleHomeRouteAction(action)
            }
        },
        onAddComputer = {
            openAddComputer()
        },
        onConnectSshManually = {
            openAddComputerManual()
        },
        onEditComputer = { serverId ->
            scope.launch {
                openEditComputer(serverId)
            }
        },
        onRefreshComputer = { serverId ->
            scope.launch {
                refreshServerDiscovery(serverId)
            }
        },
        onNewShell = { serverId ->
            openNewSessionSheet(serverId)
        },
    )

    val graceCoordinator: BackgroundGraceCoordinator = BackgroundGraceCoordinator(
        clock = clock,
        onShedImmediate = { shedForegroundWorkImmediately() },
        onStartGraceService = { capMs -> startGraceService(capMs) },
        onStopGraceService = { stopGraceService() },
        onCaptureSnapshots = { captureActiveSessionSnapshot() },
        onDisconnectAll = { disconnectAllSshLeasesImmediate() },
        onSilentReattach = { triggerSilentForegroundReattach() },
    )

    init {
        scope.launch(start = CoroutineStart.UNDISPATCHED) {
            graceCoordinator.phase.collect { phase ->
                _state.update { it.copy(gracePhase = phase) }
            }
        }
        scope.launch(start = CoroutineStart.UNDISPATCHED) {
            settingsController.state.collect { settingsUi ->
                if (settingsUi.isLoaded) {
                    applySettingsSnapshotLive(settingsUi.settings)
                }
            }
        }
    }

    private val tabs = ConcurrentHashMap<String, TabRuntime>()
    private val serverLeases = ConcurrentHashMap<String, ServiceLease>()
    private val discoveries = ConcurrentHashMap<String, RemoteDiscoveryResult>()
    private val connectedServerIds = ConcurrentHashMap.newKeySet<String>()
    private val connectingServerIds = ConcurrentHashMap.newKeySet<String>()
    private val serverErrors = ConcurrentHashMap<String, String>()
    private val discoveryJobs = ConcurrentHashMap<String, Job>()
    private val dismissedNeedsYouKeys = ConcurrentHashMap.newKeySet<String>()
    private val needsYouRoutes = ConcurrentHashMap<String, String>()

    private val tofuLock = Any()
    @Volatile
    private var pendingTofuDeferred: CompletableDeferred<HostKeyDecision>? = null

    @Volatile
    private var silentReattachJob: Job? = null

    private val hostKeyVerifier: TofuHostKeyVerifier = TofuHostKeyVerifier(
        lookup = { host, port, keyType, fingerprint ->
            knownHostStore.verify(host, port, keyType, fingerprint)
        },
        onTrust = { entry ->
            knownHostStore.trust(entry)
        },
        onUnknown = { hostKey ->
            awaitUnknownHostDecision(hostKey)
        },
        onMismatch = { hostKey, expected ->
            _state.update {
                it.copy(pendingTofu = PendingTofuPrompt.HostKeyMismatch(hostKey, expected))
            }
        },
        trustedAtIsoProvider = { Instant.ofEpochMilli(clock.nowMillis()).toString() },
    )

    suspend fun initialize() {
        val appearance = terminalAppearanceStore.loadAppearance()
        val keyBar = terminalAppearanceStore.loadKeyBarConfig()
        terminalWorkspaceController.loadPersistedConfig(appearance, keyBar)
        settingsController.load()
        applySettingsSnapshotLive(settingsController.state.value.settings)
        refreshDeviceSshKeys()
        refreshPushSetupState()
        refreshHomeInventory()
    }

    private fun applySettingsSnapshotLive(next: AppSettingsSnapshot) {
        val prev = lastAppliedSettings
        if (prev == next) return
        lastAppliedSettings = next

        // 1. Biometric policy window -> CredentialGate
        credentialGate.updateBurstWindowMs(next.biometricPolicy.windowMs)

        // 2. Push private mode & preview mode -> AppPushBridge (re-projects Live Update + Pulse Widget)
        if (prev == null || prev.notificationPreviewMode != next.notificationPreviewMode) {
            onNotificationPreviewModeChanged?.invoke(next.notificationPreviewMode)
        }
        if (prev == null || prev.pushPrivateMode != next.pushPrivateMode) {
            onPushPrivateModeChanged?.invoke(next.pushPrivateMode)
        }

        // 3. App language -> LocaleManager / attachBaseContext + PushChannels
        if (prev == null) {
            if (next.languageTag != null) {
                onLanguageTagChanged?.invoke(next.languageTag)
            }
        } else if (prev.languageTag != next.languageTag) {
            onLanguageTagChanged?.invoke(next.languageTag)
        }

        // 4. Terminal frame rate mode -> TerminalWorkspaceController -> TerminalAppearanceStore & NativeTerminalHostBridge
        val currentAppearance = terminalWorkspaceController.state.value.appearance
        if (currentAppearance.frameRateMode != next.terminalFrameRateMode) {
            terminalWorkspaceController.updateAppearance {
                it.copy(frameRateMode = next.terminalFrameRateMode)
            }
        }
    }

    fun openAddComputer() {
        onboardingController.retryPairing()
        onboardingController.openQrScanner()
        onboardingController.updateForm { ServerFormState() }
        _state.update { it.copy(destination = AppDestination.ONBOARDING, lastError = null) }
    }

    fun openAddComputerManual() {
        onboardingController.retryPairing()
        onboardingController.openManualForm(ServerFormState())
        _state.update { it.copy(destination = AppDestination.ONBOARDING, lastError = null) }
    }

    suspend fun provisionManualDeviceKey(): String? {
        val current = onboardingController.uiState.value.formState
        val alias = current.identityKeyId ?: "se-p256:manual-${UUID.randomUUID()}"
        val activePolicy = activeHardwareKeyPolicyForSettings()
        val res = deviceKeyProvider.ensureKey(
            alias = alias,
            policy = activePolicy,
            requireBiometricAuth = requireBiometricForPairing,
            burstWindowSeconds = activeKeystoreBurstSecondsForSettings(),
        )
        val info = (res as? net.potafree.shinphony.core.auth.DeviceKeyResult.Success)?.value ?: return null
        onboardingController.updateForm {
            it.copy(
                identityKeyId = alias,
                hardwareKeyPolicy = activePolicy,
                devicePublicKeyOpenSsh = info.openSshPublicKey,
            )
        }
        return info.openSshPublicKey
    }

    internal fun activeHardwareKeyPolicyForSettings(): net.potafree.shinphony.core.models.server.HardwareKeyPolicy =
        when (settingsController.state.value.settings.biometricPolicy) {
            BiometricUnlockPolicy.KEEP_UNLOCKED_1H ->
                net.potafree.shinphony.core.models.server.HardwareKeyPolicy.SESSION_CACHED_TINK
            BiometricUnlockPolicy.PER_SIGN,
            BiometricUnlockPolicy.BURST_WINDOW_15S,
            -> net.potafree.shinphony.core.models.server.HardwareKeyPolicy.BIOMETRIC_BURST
        }

    internal fun activeKeystoreBurstSecondsForSettings(): Int =
        when (settingsController.state.value.settings.biometricPolicy) {
            BiometricUnlockPolicy.PER_SIGN -> 1
            BiometricUnlockPolicy.BURST_WINDOW_15S -> 15
            BiometricUnlockPolicy.KEEP_UNLOCKED_1H -> 15
        }

    suspend fun openEditComputer(serverId: String): Boolean {
        val profile = serverRepository.get(serverId) ?: return false
        val others = serverRepository.list()
            .filter { it.id != serverId }
            .map { other ->
                SshJumpHost(
                    id = other.id,
                    name = other.name,
                    host = other.host,
                    port = other.port,
                    username = other.username,
                    authMethod = other.authMethod,
                    identityKeyId = other.identityKeyId,
                    linkedServerId = other.id,
                    inheritIdentity = false,
                )
            }
        val pubKey = profile.identityKeyId?.let { alias ->
            (deviceKeyProvider.publicKeyInfo(alias) as? net.potafree.shinphony.core.auth.DeviceKeyResult.Success)
                ?.value
                ?.openSshPublicKey
        }
        onboardingController.openManualForm(
            ServerFormState.fromServerProfile(
                profile = profile,
                availableJumpHosts = others,
                devicePublicKeyOpenSsh = pubKey,
            ),
        )
        _state.update { it.copy(destination = AppDestination.ONBOARDING, lastError = null) }
        return true
    }

    suspend fun refreshServerDiscovery(serverId: String): Boolean =
        connectServer(serverId, authMode = AuthMode.INTERACTIVE)

    fun closeOnboarding() {
        onboardingController.cancelPairing()
        _state.update { it.copy(destination = AppDestination.HOME) }
    }

    fun openSettings() {
        if (_state.value.destination == AppDestination.TERMINAL) {
            captureActiveSessionSnapshot()
        }
        terminalRuntime.setPaused(true)
        _state.update {
            it.copy(
                destination = AppDestination.SETTINGS,
                isSurfacePaused = true,
            )
        }
        notifyPresenceChanged()
        scope.launch {
            refreshDeviceSshKeys()
            refreshPushSetupState()
        }
    }

    suspend fun refreshDeviceSshKeys(): List<DeviceSshKeyUi> {
        val servers = serverRepository.list()
        val serverNamesByAlias = LinkedHashMap<String, MutableList<String>>()
        val orderedAliases = LinkedHashSet<String>()
        for (server in servers) {
            if (server.authMethod == SshAuthMethod.DEVICE_KEY) {
                val alias = server.identityKeyId?.takeIf { it.isNotBlank() } ?: "se-p256:${server.id}"
                orderedAliases.add(alias)
                serverNamesByAlias.getOrPut(alias) { mutableListOf() }.add(server.name)
            }
        }
        deviceKeyProvider.listKeyAliases().forEach { alias ->
            if (alias.isNotBlank()) orderedAliases.add(alias)
        }

        val resolved = buildList {
            for (alias in orderedAliases) {
                val info = (deviceKeyProvider.publicKeyInfo(alias)
                    as? net.potafree.shinphony.core.auth.DeviceKeyResult.Success)?.value ?: continue
                val backing = when {
                    info.isStrongBoxBacked -> "StrongBox"
                    info.isHardwareBacked -> "TEE"
                    else -> softwareBackingLabel
                }
                val displayAlias = keyValueStore.getString(sshKeyLabelKey(info.alias))
                    ?.takeIf { it.isNotBlank() }
                    ?: info.alias
                val boundServers = serverNamesByAlias[info.alias].orEmpty()
                add(
                    DeviceSshKeyUi(
                        alias = displayAlias,
                        algorithm = info.keyType,
                        openSshPublicKey = info.openSshPublicKey,
                        fingerprintSha256 = info.fingerprintSha256,
                        hardwareBackingLabel = backing,
                        serverNames = boundServers,
                        canDelete = boundServers.isEmpty(),
                        keyId = info.alias,
                    ),
                )
            }
            for (imported in loadImportedKeyRecords()) {
                val displayAlias = keyValueStore.getString(sshKeyLabelKey(imported.id))
                    ?.takeIf { it.isNotBlank() }
                    ?: keyValueStore.getString(sshKeyLabelKey(imported.alias))
                        ?.takeIf { it.isNotBlank() }
                    ?: imported.alias
                add(
                    DeviceSshKeyUi(
                        alias = displayAlias,
                        algorithm = imported.algorithm,
                        openSshPublicKey = imported.publicSummary,
                        fingerprintSha256 = imported.fingerprintSha256,
                        hardwareBackingLabel = softwareBackingLabel,
                        serverNames = emptyList(),
                        canDelete = true,
                        keyId = imported.id,
                    ),
                )
            }
        }
        settingsController.updateDeviceSshKeys(resolved)
        return resolved
    }

    suspend fun generateDeviceSshKey(): DeviceSshKeyUi? {
        val alias = "se-p256:key-${UUID.randomUUID().toString().replace("-", "").take(8)}"
        val res = deviceKeyProvider.ensureKey(
            alias = alias,
            policy = activeHardwareKeyPolicyForSettings(),
            requireBiometricAuth = requireBiometricForPairing,
            burstWindowSeconds = activeKeystoreBurstSecondsForSettings(),
        )
        if (res !is net.potafree.shinphony.core.auth.DeviceKeyResult.Success) return null
        val list = refreshDeviceSshKeys()
        return list.firstOrNull { it.keyId == alias || it.alias == alias || it.fingerprintSha256 == res.value.fingerprintSha256 }
    }

    suspend fun importSshPrivateKey(
        label: String,
        pemText: String,
        passphrase: String? = null,
    ): Boolean {
        val validation = SshKeyImportValidator.validate(pemText, passphrase)
        if (validation !is SshKeyImportValidation.Valid) return false
        val cleanLabel = label.trim().ifBlank { "imported-${UUID.randomUUID().toString().replace("-", "").take(6)}" }
        val id = "imported:${UUID.randomUUID().toString().replace("-", "").take(10)}"
        secretVault.putSecretString(importedKeyPemSecretKey(id), pemText.trim())
        if (!passphrase.isNullOrBlank()) {
            secretVault.putSecretString(importedKeyPassSecretKey(id), passphrase)
        }
        val digest = MessageDigest.getInstance("SHA-256").digest(pemText.trim().toByteArray(Charsets.UTF_8))
        val fp = "SHA256:${PushPayloadCrypto.encodeBase64Url(digest)}"
        val existing = loadImportedKeyRecords().toMutableList()
        existing.add(
            ImportedKeyRecord(
                id = id,
                alias = cleanLabel,
                algorithm = validation.format.label,
                fingerprintSha256 = fp,
                publicSummary = "${validation.format.label} ($cleanLabel)",
            ),
        )
        saveImportedKeyRecords(existing)
        refreshDeviceSshKeys()
        return true
    }

    suspend fun renameSshKey(alias: String, newLabel: String): Boolean {
        val clean = newLabel.trim()
        if (clean.isEmpty()) return false
        val imported = loadImportedKeyRecords().toMutableList()
        val importedIdx = imported.indexOfFirst {
            it.id == alias ||
                it.alias == alias ||
                keyValueStore.getString(sshKeyLabelKey(it.id)) == alias ||
                keyValueStore.getString(sshKeyLabelKey(it.alias)) == alias
        }
        if (importedIdx >= 0) {
            val rec = imported[importedIdx]
            keyValueStore.setString(sshKeyLabelKey(rec.id), clean)
            keyValueStore.setString(sshKeyLabelKey(rec.alias), clean)
            refreshDeviceSshKeys()
            return true
        }
        val matchingHardware = deviceKeyProvider.listKeyAliases().firstOrNull { rawAlias ->
            rawAlias == alias || keyValueStore.getString(sshKeyLabelKey(rawAlias)) == alias
        } ?: alias
        keyValueStore.setString(sshKeyLabelKey(matchingHardware), clean)
        refreshDeviceSshKeys()
        return true
    }

    suspend fun deleteSshKey(alias: String): Boolean {
        val imported = loadImportedKeyRecords().toMutableList()
        val importedIdx = imported.indexOfFirst {
            it.id == alias ||
                it.alias == alias ||
                keyValueStore.getString(sshKeyLabelKey(it.id)) == alias ||
                keyValueStore.getString(sshKeyLabelKey(it.alias)) == alias
        }
        if (importedIdx >= 0) {
            val rec = imported.removeAt(importedIdx)
            secretVault.removeSecret(importedKeyPemSecretKey(rec.id))
            secretVault.removeSecret(importedKeyPassSecretKey(rec.id))
            keyValueStore.remove(sshKeyLabelKey(rec.id))
            keyValueStore.remove(sshKeyLabelKey(rec.alias))
            saveImportedKeyRecords(imported)
            refreshDeviceSshKeys()
            return true
        }
        val rawAlias = deviceKeyProvider.listKeyAliases().firstOrNull { candidate ->
            candidate == alias || keyValueStore.getString(sshKeyLabelKey(candidate)) == alias
        } ?: alias
        val inUse = serverRepository.list().any {
            it.authMethod == SshAuthMethod.DEVICE_KEY &&
                (it.identityKeyId == rawAlias || "se-p256:${it.id}" == rawAlias)
        }
        if (inUse) return false
        val deleted = deviceKeyProvider.deleteKey(rawAlias)
        keyValueStore.remove(sshKeyLabelKey(rawAlias))
        refreshDeviceSshKeys()
        return deleted
    }

    suspend fun buildSupportDiagnostics(
        androidSdkInt: Int,
        abi: String,
        pageSizeKb: Int,
        hasStrongBoxHardware: Boolean,
        moduleCount: Int = 35,
    ): String {
        val settings = settingsController.state.value.settings
        val (fcmAvailable, _) = pushStatusProvider?.invoke() ?: (false to null)
        val keys = settingsController.state.value.deviceSshKeys
        val backing = when {
            hasStrongBoxHardware || keys.any { it.hardwareBackingLabel == "StrongBox" } -> "StrongBox"
            keys.any { it.hardwareBackingLabel == "TEE" } -> "TEE"
            else -> softwareBackingLabel
        }
        val report = SupportDiagnosticsBuilder.build(
            SupportDiagnosticsInput(
                appVersion = appVersion,
                androidSdkInt = androidSdkInt,
                abi = abi,
                pageSizeKb = pageSizeKb,
                hardwareBacking = backing,
                fcmAvailable = fcmAvailable,
                networkTransport = _state.value.networkState.kind.name.lowercase(),
                moduleCount = moduleCount,
                previewMode = settings.notificationPreviewMode,
                preferMosh = settings.preferMosh,
                voiceProviderMode = settings.voiceProviderMode,
                biometricPolicy = settings.biometricPolicy,
            ),
        )
        settingsController.updateDiagnosticsReport(report)
        return report
    }

    private data class ImportedKeyRecord(
        val id: String,
        val alias: String,
        val algorithm: String,
        val fingerprintSha256: String,
        val publicSummary: String,
    )

    private suspend fun loadImportedKeyRecords(): List<ImportedKeyRecord> {
        val raw = keyValueStore.getString(IMPORTED_KEYS_METADATA_KEY) ?: return emptyList()
        val arr = runCatching { JSONArray(raw) }.getOrNull() ?: return emptyList()
        return buildList {
            for (i in 0 until arr.length()) {
                val obj = arr.optJSONObject(i) ?: continue
                val id = obj.optString("id").takeIf { it.isNotBlank() } ?: continue
                val alias = obj.optString("alias").takeIf { it.isNotBlank() } ?: continue
                add(
                    ImportedKeyRecord(
                        id = id,
                        alias = alias,
                        algorithm = obj.optString("algorithm", "PEM"),
                        fingerprintSha256 = obj.optString("fingerprintSha256", ""),
                        publicSummary = obj.optString("publicSummary", alias),
                    ),
                )
            }
        }
    }

    private suspend fun saveImportedKeyRecords(records: List<ImportedKeyRecord>) {
        val arr = JSONArray()
        for (rec in records) {
            arr.put(
                JSONObject().apply {
                    put("id", rec.id)
                    put("alias", rec.alias)
                    put("algorithm", rec.algorithm)
                    put("fingerprintSha256", rec.fingerprintSha256)
                    put("publicSummary", rec.publicSummary)
                },
            )
        }
        keyValueStore.setString(IMPORTED_KEYS_METADATA_KEY, arr.toString())
    }

    suspend fun refreshPushSetupState(
        lastActionMessage: String? = settingsController.state.value.pushSetup.lastActionMessage,
    ): PushSetupUiState {
        val (fcmConfigured, tokenPreview) = pushStatusProvider?.invoke() ?: (false to null)
        val servers = serverRepository.list()
        val binding = pushRelayBindingRepository.load()
        val offlineCacheCount = relayOfflineInventoryRepository.loadAll().values.sumOf { it.items.size }
        val serverStatuses = servers.map { server ->
            val registeredAt = keyValueStore.getString(FcmConfigStoreKeys.pushRegisteredKey(server.id))
            val isRegistered = !registeredAt.isNullOrBlank()
            PushServerStatusUi(
                serverId = server.id,
                serverName = server.name,
                isRegistered = isRegistered,
                statusDetail = if (isRegistered) pushMessageFormatter.syncedStatus() else null,
            )
        }
        val next = PushSetupUiState(
            fcmConfigured = fcmConfigured,
            fcmTokenPreview = tokenPreview,
            servers = serverStatuses,
            lastActionMessage = lastActionMessage,
            isBusy = false,
            relayUrl = binding?.relayUrl.orEmpty(),
            relayRegistered = binding != null,
            offlineCacheCount = offlineCacheCount,
        )
        settingsController.updatePushSetup { next }
        return next
    }

    suspend fun registerPushRelay(relayUrl: String, invite: String = ""): Boolean {
        val registrar = onRegisterPushRelay ?: return false
        settingsController.updatePushSetup { it.copy(isBusy = true) }
        return try {
            val serverIds = serverRepository.list().map { it.id }
            registrar(relayUrl.trim(), invite.trim(), serverIds)
            refreshPushSetupState(lastActionMessage = pushMessageFormatter.syncedStatus())
            true
        } catch (ce: CancellationException) {
            settingsController.updatePushSetup { it.copy(isBusy = false) }
            throw ce
        } catch (_: Throwable) {
            refreshPushSetupState(lastActionMessage = pushMessageFormatter.testFailed())
            false
        }
    }

    suspend fun syncPushRelayInventory(): List<RelayOfflineInventorySnapshot> {
        val syncer = onSyncPushRelayInventory ?: return emptyList()
        settingsController.updatePushSetup { it.copy(isBusy = true) }
        return try {
            val snapshots = syncer()
            refreshHomeInventory()
            refreshPushSetupState()
            snapshots
        } catch (ce: CancellationException) {
            settingsController.updatePushSetup { it.copy(isBusy = false) }
            throw ce
        } catch (_: Throwable) {
            refreshPushSetupState()
            emptyList()
        }
    }

    suspend fun registerServerPushViaSsh(serverId: String): Boolean {
        val server = serverRepository.get(serverId) ?: return false
        settingsController.updatePushSetup { it.copy(isBusy = true) }
        var lease: ServiceLease? = null
        var stdinBytes: ByteArray? = null
        return try {
            val profile = server.id
            val keyInfo = ensureHostPushKeyPair(serverId = server.id, profile = profile)
            val hasRelayBinding = pushRelayBindingRepository.load() != null
            val pairingCode = if (hasRelayBinding) {
                val requester = onRequestPairingCode
                if (requester != null) {
                    val code = requester(server.id)?.trim().orEmpty()
                    if (code.isEmpty()) {
                        refreshPushSetupState(lastActionMessage = pushMessageFormatter.registerError(server.name))
                        return false
                    }
                    code
                } else {
                    null
                }
            } else {
                null
            }
            val lane = resolveHookRelayLane()

            // Exact shinphony-hook `pair` JSON contract (jobs.go):
            // sends ONLY the 43-char X25519 PUBLIC key (`e2e: {"v":1,"pub":...}`), NEVER private/symmetric keys!
            val payloadJson = JSONObject().apply {
                put("profile", keyInfo.profile)
                put("lane", lane)
                put("hostId", server.id)
                if (!pairingCode.isNullOrBlank()) {
                    put("code", pairingCode)
                }
                put(
                    "e2e",
                    JSONObject().apply {
                        put("v", 1)
                        put("pub", keyInfo.publicKeyB64Url)
                    },
                )
                put("liveActivityLines", false)
            }.toString()
            stdinBytes = payloadJson.toByteArray(Charsets.UTF_8)

            val config = buildConnectConfig(server, AuthMode.INTERACTIVE)
            lease = serviceLeasePool.acquire(config)
            val platform = discoveries[server.id]?.platform ?: serverPlatformStore.read(server.id)
            val command = buildPushRegisterHookCommand(platform)
            val result = lease.session.exec(command = command, stdin = stdinBytes)
            if (result.exitCode == 0) {
                keyValueStore.setString(
                    FcmConfigStoreKeys.pushRegisteredKey(server.id),
                    Instant.ofEpochMilli(clock.nowMillis()).toString(),
                )
                refreshPushSetupState(lastActionMessage = pushMessageFormatter.registerOk(server.name))
                true
            } else if (result.exitCode == 127) {
                refreshPushSetupState(lastActionMessage = pushMessageFormatter.registerHookMissing(server.name))
                false
            } else {
                refreshPushSetupState(
                    lastActionMessage = pushMessageFormatter.registerFailed(server.name, result.exitCode),
                )
                false
            }
        } catch (ce: CancellationException) {
            settingsController.updatePushSetup { it.copy(isBusy = false) }
            throw ce
        } catch (_: Throwable) {
            refreshPushSetupState(lastActionMessage = pushMessageFormatter.registerError(server.name))
            false
        } finally {
            stdinBytes?.fill(0)
            runCatching { lease?.close() }
        }
    }

    private suspend fun ensureHostPushKeyPair(
        serverId: String,
        profile: String,
    ): HostPushKeyPairInfo {
        onEnsureHostPushX25519Key?.let { return it(serverId, profile) }
        val keyAlias = FcmConfigStoreKeys.pushSecretKey(serverId)
        var rawPriv = secretVault.getSecret(keyAlias)
        if (rawPriv == null || rawPriv.size != X25519.KEY_SIZE_BYTES) {
            rawPriv?.fill(0)
            rawPriv = ByteArray(X25519.KEY_SIZE_BYTES).also { pushSecureRandom.nextBytes(it) }
            secretVault.putSecret(keyAlias, rawPriv)
        }
        val pubB64Url = try {
            PushPayloadCrypto.encodeBase64Url(X25519.publicKeyFromPrivate(rawPriv))
        } finally {
            rawPriv.fill(0)
        }
        val hostRef = PushPayloadCrypto.hostRefForProfile(profile)
        val existingRaw = keyValueStore.getString(FcmConfigStoreKeys.HOST_REF_MAP)
        val root = runCatching { if (existingRaw != null) JSONObject(existingRaw) else JSONObject() }.getOrElse { JSONObject() }
        root.put(
            hostRef,
            JSONObject().apply {
                put("serverId", serverId)
                put("keyAlias", keyAlias)
                put("profile", profile)
            },
        )
        keyValueStore.setString(FcmConfigStoreKeys.HOST_REF_MAP, root.toString())
        return HostPushKeyPairInfo(
            serverId = serverId,
            profile = profile,
            hostRef = hostRef,
            publicKeyB64Url = pubB64Url,
            keyAlias = keyAlias,
        )
    }

    private suspend fun resolveHookRelayLane(): String =
        PushRelayProtocol.hookLaneNameForPrefix(keyValueStore.getString(FcmConfigStoreKeys.RELAY_LANE_PREFIX))

    suspend fun sendLocalTestPushNotification(): Boolean {
        val sender = onSendLocalTestNotification ?: run {
            refreshPushSetupState(lastActionMessage = pushMessageFormatter.testFailed())
            return false
        }
        settingsController.updatePushSetup { it.copy(isBusy = true) }
        return try {
            val servers = serverRepository.list()
            val targetServer = servers.firstOrNull()
            val ok = sender(targetServer?.id.orEmpty(), targetServer?.name.orEmpty())
            refreshPushSetupState(
                lastActionMessage = if (ok) {
                    pushMessageFormatter.testSent()
                } else {
                    pushMessageFormatter.testFailed()
                },
            )
            ok
        } catch (ce: CancellationException) {
            settingsController.updatePushSetup { it.copy(isBusy = false) }
            throw ce
        } catch (_: Throwable) {
            refreshPushSetupState(lastActionMessage = pushMessageFormatter.testFailed())
            false
        }
    }

    fun closeSettings() {
        settingsController.closeSubSheet()
        _state.update { current ->
            val nextDest = if (current.destination == AppDestination.SETTINGS) {
                AppDestination.HOME
            } else {
                current.destination
            }
            current.copy(
                destination = nextDest,
                isSurfacePaused = nextDest != AppDestination.TERMINAL,
            )
        }
        notifyPresenceChanged()
    }

    fun isTabUsingMosh(sessionId: String): Boolean =
        tabs[sessionId]?.moshBridge?.isActive == true

    suspend fun saveServerDraft(draft: SavedServerDraft): ServerProfile {
        val profile = draft.profile.normalized()
        val existing = serverRepository.get(profile.id)

        draft.password?.let { password ->
            secretVault.putSecretString(passwordSecretKey(profile.id), password)
        }
        draft.privateKeyPem?.let { pem ->
            secretVault.putSecretString(privateKeySecretKey(profile.id), pem)
        }
        draft.passphrase?.let { passphrase ->
            secretVault.putSecretString(passphraseSecretKey(profile.id), passphrase)
        }

        // Purge superseded credentials when switching auth methods or replacing device key alias.
        if (existing != null) {
            if (existing.authMethod == SshAuthMethod.PASSWORD && profile.authMethod != SshAuthMethod.PASSWORD) {
                secretVault.removeSecret(passwordSecretKey(profile.id))
            }
            if (existing.authMethod == SshAuthMethod.PRIVATE_KEY && profile.authMethod != SshAuthMethod.PRIVATE_KEY) {
                secretVault.removeSecret(privateKeySecretKey(profile.id))
                secretVault.removeSecret(passphraseSecretKey(profile.id))
            }
            val oldKeyAlias = existing.identityKeyId
            if (oldKeyAlias != null &&
                (profile.authMethod != SshAuthMethod.DEVICE_KEY || profile.identityKeyId != oldKeyAlias)
            ) {
                val stillUsed = serverRepository.list().any { it.id != profile.id && it.identityKeyId == oldKeyAlias }
                if (!stillUsed) {
                    runCatching { deviceKeyProvider.deleteKey(oldKeyAlias) }
                }
            }
        }

        val saved = if (existing != null) {
            serverRepository.update(profile, purgeOldHostKey = true)
        } else {
            serverRepository.add(profile)
        }
        onboardingController.retryPairing()
        _state.update {
            it.copy(
                destination = AppDestination.HOME,
                connectedSummaryServer = if (existing == null) saved else it.connectedSummaryServer,
                lastError = null,
            )
        }
        refreshDeviceSshKeys()
        refreshPushSetupState()
        refreshHomeInventory()
        return saved
    }

    suspend fun onPairingCompleted(completed: PairingStage.Completed): ServerProfile {
        knownHostStore.trust(completed.hostKey)
        val saved = serverRepository.add(completed.profile)
        onboardingController.retryPairing()
        _state.update {
            it.copy(
                destination = AppDestination.HOME,
                connectedSummaryServer = saved,
                lastError = null,
            )
        }
        refreshDeviceSshKeys()
        refreshPushSetupState()
        refreshHomeInventory()
        return saved
    }

    suspend fun requestDeleteServer(serverId: String): Boolean {
        val existing = serverRepository.get(serverId) ?: return false
        _state.update {
            it.copy(
                pendingDeleteServerId = existing.id,
                pendingDeleteServerName = existing.name,
            )
        }
        return true
    }

    fun cancelDeleteServer() {
        _state.update {
            it.copy(
                pendingDeleteServerId = null,
                pendingDeleteServerName = "",
            )
        }
    }

    suspend fun confirmDeleteServer(): Boolean {
        val serverId = _state.value.pendingDeleteServerId ?: return false
        cancelDeleteServer()
        return deleteServer(serverId)
    }

    suspend fun deleteServer(serverId: String): Boolean {
        val existing = serverRepository.get(serverId)
        detachAndCloseServerResources(serverId, removeOpenTabs = true)
        secretVault.removeSecret(passwordSecretKey(serverId))
        secretVault.removeSecret(privateKeySecretKey(serverId))
        secretVault.removeSecret(passphraseSecretKey(serverId))
        secretVault.removeSecret(FcmConfigStoreKeys.pushSecretKey(serverId))
        onRemoveHostPushBinding?.invoke(serverId)
        keyValueStore.remove(FcmConfigStoreKeys.pushRegisteredKey(serverId))
        val deleted = serverRepository.delete(serverId, purgeHostKey = true)
        val oldKeyAlias = existing?.identityKeyId
        if (deleted && oldKeyAlias != null) {
            val stillUsed = serverRepository.list().any { it.identityKeyId == oldKeyAlias }
            if (!stillUsed) {
                runCatching { deviceKeyProvider.deleteKey(oldKeyAlias) }
            }
        }
        _state.update { it.copy(destination = AppDestination.HOME) }
        refreshDeviceSshKeys()
        refreshPushSetupState()
        refreshHomeInventory()
        return deleted
    }

    fun respondToTofu(decision: HostKeyDecision) {
        val deferred = synchronized(tofuLock) {
            val current = pendingTofuDeferred
            pendingTofuDeferred = null
            current
        }
        _state.update { it.copy(pendingTofu = null) }
        deferred?.complete(decision)
    }

    fun dismissTofuPrompt() {
        respondToTofu(HostKeyDecision.REJECT)
    }

    suspend fun connectServer(
        serverId: String,
        authMode: AuthMode = AuthMode.INTERACTIVE,
    ): Boolean {
        val server = serverRepository.get(serverId) ?: return false
        connectingServerIds.add(serverId)
        serverErrors.remove(serverId)
        refreshHomeInventory()
        return try {
            val config = buildConnectConfig(server, authMode)
            val lease = serviceLeasePool.acquire(config)
            val previousLease = serverLeases.put(serverId, lease)
            if (previousLease != null && previousLease !== lease) {
                runCatching { previousLease.close() }
            }
            connectedServerIds.add(serverId)
            connectingServerIds.remove(serverId)

            val knownPlatform = serverPlatformStore.read(serverId)
            val discovery = RemoteSessionDiscovery.discoverServer(
                session = lease.session,
                serverId = serverId,
                knownPlatform = knownPlatform,
            )
            discovery.platform?.let { detected ->
                serverPlatformStore.record(serverId, detected)
            }
            discoveries[serverId] = discovery

            val discoveredTargets = toDiscoveredTargets(serverId, discovery)
            _state.update { current ->
                current.copy(
                    openRegistry = OpenSessionRegistry.reconcileRemoteTargets(
                        state = current.openRegistry,
                        serverId = serverId,
                        liveTargets = discoveredTargets,
                        serverName = server.name,
                    ),
                    lastError = null,
                )
            }
            refreshHomeInventory()
            true
        } catch (ce: CancellationException) {
            connectingServerIds.remove(serverId)
            throw ce
        } catch (ex: SshException) {
            connectingServerIds.remove(serverId)
            connectedServerIds.remove(serverId)
            val errMsg = ex.message ?: ex::class.simpleName.orEmpty()
            serverErrors[serverId] = errMsg
            val diagnosis = if (authMode == AuthMode.INTERACTIVE) {
                ConnectionFailureClassifier.classify(errMsg, ex, server.name)
            } else {
                null
            }
            _state.update {
                it.copy(
                    lastError = errMsg,
                    connectionFailureServerId = if (diagnosis != null) serverId else it.connectionFailureServerId,
                    connectionFailure = diagnosis ?: it.connectionFailure,
                )
            }
            refreshHomeInventory()
            false
        } catch (t: Throwable) {
            connectingServerIds.remove(serverId)
            connectedServerIds.remove(serverId)
            val errMsg = t.message ?: t::class.simpleName.orEmpty()
            serverErrors[serverId] = errMsg
            val diagnosis = if (authMode == AuthMode.INTERACTIVE) {
                ConnectionFailureClassifier.classify(errMsg, t, server.name)
            } else {
                null
            }
            _state.update {
                it.copy(
                    lastError = errMsg,
                    connectionFailureServerId = if (diagnosis != null) serverId else it.connectionFailureServerId,
                    connectionFailure = diagnosis ?: it.connectionFailure,
                )
            }
            refreshHomeInventory()
            false
        }
    }

    fun dismissConnectionFailure() {
        _state.update { it.copy(connectionFailureServerId = null, connectionFailure = null) }
    }

    suspend fun retryFailedConnection(): Boolean {
        val serverId = _state.value.connectionFailureServerId ?: return false
        dismissConnectionFailure()
        return connectServer(serverId, authMode = AuthMode.INTERACTIVE)
    }

    suspend fun editFailedConnectionServer(): Boolean {
        val serverId = _state.value.connectionFailureServerId ?: return false
        dismissConnectionFailure()
        return openEditComputer(serverId)
    }

    suspend fun openNewShell(
        serverId: String,
        authMode: AuthMode = AuthMode.INTERACTIVE,
    ): String? {
        val server = serverRepository.get(serverId) ?: return null
        if (serverId !in connectedServerIds) {
            val ok = connectServer(serverId, authMode)
            if (!ok) return null
        }
        return openRemoteTabInternal(
            server = server,
            target = null,
            authMode = authMode,
        )
    }

    suspend fun attachRemoteTarget(
        serverId: String,
        target: SessionTarget,
        authMode: AuthMode = AuthMode.INTERACTIVE,
    ): String? {
        val server = serverRepository.get(serverId) ?: return null
        val existing = _state.value.openRegistry.sessions.firstOrNull {
            it.serverId == serverId && it.target?.canonicalIdentity == target.canonicalIdentity
        }
        if (existing != null && tabs.containsKey(existing.id)) {
            switchToTab(existing.id)
            return existing.id
        }
        if (serverId !in connectedServerIds) {
            val ok = connectServer(serverId, authMode)
            if (!ok) return null
        }
        return openRemoteTabInternal(
            server = server,
            target = target,
            authMode = authMode,
        )
    }

    fun openLocalSandboxSession(
        sessionId: String = sessionIdGenerator(),
        title: String = initialTerminalTitle.ifBlank { DEFAULT_SANDBOX_TITLE },
    ): String {
        val previousId = _state.value.activeTabId
        if (previousId != null && previousId != sessionId) {
            captureSessionSnapshot(previousId)
        }

        val handle = terminalRuntime.createSession(sessionId, isSandbox = true)
        val tabRuntime = TabRuntime(
            sessionId = sessionId,
            serverId = LOCAL_SANDBOX_SERVER_ID,
            isSandbox = true,
            handle = handle,
            lastFocusedMs = clock.nowMillis(),
        )
        tabs[sessionId] = tabRuntime
        terminalRuntime.emitSandboxWelcome(handle)

        val nowIso = Instant.ofEpochMilli(clock.nowMillis()).toString()
        val nextRegistry = OpenSessionRegistry.openOrFocus(
            state = _state.value.openRegistry,
            sessionId = sessionId,
            serverId = LOCAL_SANDBOX_SERVER_ID,
            target = null,
            customTitle = title,
            serverName = LOCAL_SANDBOX_SERVER_ID,
            focus = true,
            nowIso = nowIso,
        )
        val activeRecord = nextRegistry.sessions.first { it.id == sessionId }

        terminalRuntime.attachSession(handle)
        terminalRuntime.setPaused(false)
        terminalWorkspaceController.setSessionTitle(activeRecord.title)

        _state.update {
            it.copy(
                destination = AppDestination.TERMINAL,
                openRegistry = nextRegistry,
                activeTabId = sessionId,
                activeTabTitle = activeRecord.title,
                connectedSummaryServer = null,
                isSurfacePaused = false,
                lastError = null,
            )
        }
        notifyPresenceChanged()
        scope.launch { refreshHomeInventory() }
        return sessionId
    }

    fun switchToTab(sessionId: String): Boolean {
        val targetRuntime = tabs[sessionId] ?: return false
        val previousId = _state.value.activeTabId
        if (previousId != null && previousId != sessionId) {
            if (activeUploadTabId == previousId) {
                cancelActiveUpload(UploadCancelReason.TARGET_CHANGED)
            }
            dismissVoicePreview()
            captureSessionSnapshot(previousId)
        }

        targetRuntime.lastFocusedMs = clock.nowMillis()
        val nowIso = Instant.ofEpochMilli(clock.nowMillis()).toString()
        val nextRegistry = OpenSessionRegistry.switchTo(
            state = _state.value.openRegistry,
            sessionId = sessionId,
            nowIso = nowIso,
        )
        val activeRecord = nextRegistry.sessions.firstOrNull { it.id == sessionId } ?: return false

        terminalRuntime.attachSession(targetRuntime.handle)
        terminalRuntime.setPaused(false)
        terminalWorkspaceController.setSessionTitle(activeRecord.title)

        _state.update {
            it.copy(
                destination = AppDestination.TERMINAL,
                openRegistry = nextRegistry,
                activeTabId = sessionId,
                activeTabTitle = activeRecord.title,
                connectedSummaryServer = null,
                helperTreePeek = AppFilesGitBridge.buildHelperTreePeekState(
                    activeSession = activeRecord,
                    machines = homeController.state.value.snapshot.machines,
                    expanded = helperTreeExpanded,
                ),
                isSurfacePaused = false,
            )
        }
        notifyPresenceChanged()
        scope.launch { refreshHomeInventory() }
        return true
    }

    fun navigateToHome() {
        if (_state.value.destination == AppDestination.SCREEN) {
            screenReturnDestination = AppDestination.HOME
            closeRemoteScreen()
            return
        }
        dismissVoicePreview()
        dismissImageAnnotator()
        closeHerdrHelpersSheet()
        closeHcHistorySheet()
        captureActiveSessionSnapshot()
        terminalRuntime.setPaused(true)
        _state.update {
            it.copy(
                destination = AppDestination.HOME,
                isSurfacePaused = true,
            )
        }
        notifyPresenceChanged()
        scope.launch { refreshHomeInventory() }
    }

    suspend fun openRemoteScreen(
        serverId: String,
        autoConnect: Boolean = true,
    ): ScreenSessionController? {
        val server = serverRepository.get(serverId) ?: return null
        val bridgeFactory = screenRenderBridgeFactory ?: return null

        val callerDestination = _state.value.destination
        val returnDestination = when {
            callerDestination == AppDestination.SCREEN -> screenReturnDestination
            callerDestination == AppDestination.TERMINAL && _state.value.activeTabId != null -> AppDestination.TERMINAL
            else -> AppDestination.HOME
        }

        closeRemoteScreen()
        screenReturnDestination = returnDestination
        captureActiveSessionSnapshot()
        terminalRuntime.setPaused(true)

        val initialPlatform = ScreenHostPlatform.fromServerPlatform(serverPlatformStore.read(server.id))
        val remoteBridge = SshScreenHostRemoteBridge(
            serverId = server.id,
            remoteHost = server.host,
            platformStore = serverPlatformStore,
            scope = scope,
            ioDispatcher = ioDispatcher,
            initialPlatform = initialPlatform,
            hasJumpChain = server.jumpChain.isNotEmpty(),
            leaseAcquirer = {
                val latestServer = serverRepository.get(server.id) ?: server
                val config = buildConnectConfig(latestServer, AuthMode.INTERACTIVE)
                acquireDedicatedSessionLease(config)
            },
        )
        val renderBridge = bridgeFactory()
        val controller = ScreenSessionController(
            hostName = server.name,
            remoteBridge = remoteBridge,
            renderBridge = renderBridge,
            scope = scope,
            initialPlatform = initialPlatform,
            onHostClipboard = onCopyToClipboard,
            onKeyboardToggle = onScreenKeyboardToggle,
            onDisconnect = { closeRemoteScreen() },
        )

        activeScreenRemoteBridge = remoteBridge
        _activeScreenController.value = controller
        _state.update {
            it.copy(
                destination = AppDestination.SCREEN,
                activeScreenServerId = server.id,
                activeScreenHostName = server.name,
                isSurfacePaused = true,
                lastError = null,
            )
        }
        if (autoConnect) {
            screenConnectJob = scope.launch {
                controller.connect()
            }
        }
        return controller
    }

    fun closeRemoteScreen() {
        screenConnectJob?.cancel()
        screenConnectJob = null
        val controller = _activeScreenController.getAndUpdate { null }
        val remote = activeScreenRemoteBridge
        activeScreenRemoteBridge = null

        if (controller != null) {
            onScreenKeyboardToggle(false)
            controller.release()
            runCatching { remote?.close() }
            onScreenClosed()
        } else if (remote != null) {
            runCatching { remote.close() }
        }

        val wasScreen = _state.value.destination == AppDestination.SCREEN
        val requestedReturn = screenReturnDestination
        screenReturnDestination = AppDestination.HOME
        var returnedToTerminal = false

        _state.update { current ->
            val canReturnTerminal = requestedReturn == AppDestination.TERMINAL &&
                current.activeTabId != null &&
                tabs.containsKey(current.activeTabId)
            val nextDest = if (current.destination == AppDestination.SCREEN) {
                if (canReturnTerminal) AppDestination.TERMINAL else AppDestination.HOME
            } else {
                current.destination
            }
            returnedToTerminal = nextDest == AppDestination.TERMINAL
            current.copy(
                destination = nextDest,
                activeScreenServerId = null,
                activeScreenHostName = "",
                isSurfacePaused = if (returnedToTerminal) !isForeground else true,
            )
        }
        if (wasScreen || controller != null) {
            terminalRuntime.setPaused(if (returnedToTerminal) !isForeground else true)
            notifyPresenceChanged()
        }
        if (controller != null) {
            scope.launch { refreshHomeInventory() }
        }
    }

    fun onScreenBackgroundPaused() {
        val controller = _activeScreenController.value ?: return
        scope.launch(start = CoroutineStart.UNDISPATCHED) {
            controller.onBackgroundPaused()
        }
    }

    fun onScreenForegroundResumed() {
        val controller = _activeScreenController.value ?: return
        scope.launch(start = CoroutineStart.UNDISPATCHED) {
            controller.onForegroundResumed()
        }
    }

    fun closeTab(sessionId: String) {
        if (activeUploadTabId == sessionId) {
            cancelActiveUpload(UploadCancelReason.TARGET_CHANGED)
        }
        if (voicePreviewTargetTabId == sessionId) {
            dismissVoicePreview()
        }
        val removed = tabs.remove(sessionId)
        removed?.outputJob?.cancel()
        removed?.moshBridge?.close()
        removed?.transport?.close()
        removed?.lease?.close()
        removed?.handle?.close()
        terminalRuntime.evictSnapshot(sessionId)

        val nextRegistry = OpenSessionRegistry.close(_state.value.openRegistry, sessionId)
        val nextActiveId = nextRegistry.activeId
        val nextActiveRuntime = nextActiveId?.let { tabs[it] }
        val nextActiveRecord = nextActiveId?.let { id -> nextRegistry.sessions.firstOrNull { it.id == id } }

        if (nextActiveRuntime != null && nextActiveRecord != null) {
            terminalRuntime.attachSession(nextActiveRuntime.handle)
            terminalWorkspaceController.setSessionTitle(nextActiveRecord.title)
        } else {
            terminalRuntime.attachSession(null)
            terminalRuntime.setPaused(true)
        }

        val nextDestination = if (_state.value.destination == AppDestination.TERMINAL && nextActiveRuntime == null) {
            AppDestination.HOME
        } else {
            _state.value.destination
        }

        _state.update {
            it.copy(
                destination = nextDestination,
                openRegistry = nextRegistry,
                activeTabId = nextActiveId,
                activeTabTitle = nextActiveRecord?.title.orEmpty(),
                isSurfacePaused = nextDestination != AppDestination.TERMINAL,
                snapshots = it.snapshots - sessionId,
            )
        }
        notifyPresenceChanged()
        scope.launch { refreshHomeInventory() }
    }

    fun sendActiveTerminalInput(bytes: ByteArray) {
        if (bytes.isEmpty()) return
        val activeId = _state.value.activeTabId ?: return
        sendBytesToSession(activeId, bytes)
    }

    fun sendBytesToSession(sessionId: String, bytes: ByteArray): Boolean {
        if (bytes.isEmpty()) return false
        val tab = tabs[sessionId] ?: return false
        if (tab.isSandbox) {
            terminalRuntime.onSandboxInput(tab.handle, bytes)
            return true
        }
        val mosh = tab.moshBridge
        if (mosh != null) {
            scope.launch(ioDispatcher) {
                runCatching { mosh.sendKeystroke(bytes) }
            }
            return true
        }
        val transport = tab.transport ?: return false
        scope.launch(ioDispatcher) {
            runCatching { transport.send(bytes) }
        }
        return true
    }

    fun resizeActiveTerminal(cols: Int, rows: Int) {
        if (cols <= 0 || rows <= 0) return
        val activeId = _state.value.activeTabId ?: return
        val tab = tabs[activeId] ?: return
        tab.handle.resize(cols, rows)
        val mosh = tab.moshBridge
        if (mosh != null) {
            scope.launch(ioDispatcher) {
                runCatching { mosh.sendResize(cols, rows) }
            }
            return
        }
        val transport = tab.transport ?: return
        scope.launch(ioDispatcher) {
            runCatching { transport.resize(cols, rows) }
        }
    }

    fun beginRenameActiveSession(): Boolean {
        val activeId = _state.value.activeTabId ?: return false
        val record = _state.value.openRegistry.sessions.firstOrNull { it.id == activeId } ?: return false
        return homeController.beginRenameOpenSession(
            sessionId = record.id,
            serverId = record.serverId,
            target = record.target,
            fallbackTitle = record.title,
        )
    }

    suspend fun renameActiveSession(newTitle: String): Boolean {
        val activeId = _state.value.activeTabId ?: return false
        val sanitized = SessionTitleSanitizer.sanitize(newTitle) ?: return false
        commitRename(RenameTarget.OpenSession(activeId), sanitized)
        return true
    }

    suspend fun commitRename(target: RenameTarget, sanitizedTitle: String) {
        val clean = SessionTitleSanitizer.sanitize(sanitizedTitle) ?: return
        when (target) {
            is RenameTarget.OpenSession -> {
                val existing = _state.value.openRegistry.sessions.firstOrNull { it.id == target.sessionId }
                val updatedRegistry = OpenSessionRegistry.rename(
                    state = _state.value.openRegistry,
                    sessionId = target.sessionId,
                    newTitle = clean,
                )
                if (existing != null) {
                    val durableTarget = existing.target
                    if (durableTarget != null) {
                        sessionCustomTitleStore.set(existing.serverId, durableTarget, clean)
                    } else {
                        sessionCustomTitleStore.setByKey(existing.serverId, existing.id, clean)
                    }
                }
                val activeChanged = _state.value.activeTabId == target.sessionId
                if (activeChanged) {
                    terminalWorkspaceController.setSessionTitle(clean)
                }
                _state.update {
                    it.copy(
                        openRegistry = updatedRegistry,
                        activeTabTitle = if (activeChanged) clean else it.activeTabTitle,
                    )
                }
            }

            is RenameTarget.DurableTarget -> {
                sessionCustomTitleStore.set(target.serverId, target.target, clean)
                val updatedRegistry = OpenSessionRegistry.applyCustomTitle(
                    state = _state.value.openRegistry,
                    serverId = target.serverId,
                    target = target.target,
                    customTitle = clean,
                )
                val activeRecord = _state.value.activeTabId?.let { id ->
                    updatedRegistry.sessions.firstOrNull { it.id == id }
                }
                if (activeRecord != null) {
                    terminalWorkspaceController.setSessionTitle(activeRecord.title)
                }
                _state.update {
                    it.copy(
                        openRegistry = updatedRegistry,
                        activeTabTitle = activeRecord?.title ?: it.activeTabTitle,
                    )
                }
            }
        }
        refreshHomeInventory()
    }

    suspend fun togglePin(card: HomeSessionCard, shouldPin: Boolean) {
        val identity = card.target?.canonicalIdentity ?: card.openSessionId ?: card.id
        if (shouldPin) {
            homePinStore.pin(
                serverId = card.serverId,
                targetIdentity = identity,
                source = HomePinSource.LOCAL,
                shortTitle = card.title,
                confirmedAtIso = Instant.ofEpochMilli(clock.nowMillis()).toString(),
            )
        } else {
            homePinStore.unpin(card.serverId, identity)
        }
        refreshHomeInventory()
    }

    fun onActivityStop(isChangingConfigurations: Boolean) {
        if (!isChangingConfigurations) {
            isForeground = false
            // Pause all active Mosh sessions immediately (ZERO background UDP wakeups!).
            tabs.values.forEach { tab -> tab.moshBridge?.pause() }
            _activeHostMonitorController.value?.onLifecycleChanged(HostMonitorLifecyclePhase.BACKGROUND)
            notifyPresenceChanged()
        }
        if (!isChangingConfigurations && _state.value.destination == AppDestination.SCREEN) {
            onScreenBackgroundPaused()
        }
        val hasLiveRemoteSessions = serverLeases.isNotEmpty() ||
            tabs.values.any { !it.isSandbox && it.lease != null } ||
            _activeScreenController.value != null ||
            activeM4aLease != null
        graceCoordinator.onActivityStop(
            hasLiveSessions = hasLiveRemoteSessions,
            isChangingConfigurations = isChangingConfigurations,
        )
        _state.update {
            it.copy(
                gracePhase = graceCoordinator.phase.value,
                isSurfacePaused = if (isChangingConfigurations) it.isSurfacePaused else true,
            )
        }
    }

    fun onActivityStart() {
        isForeground = true
        tabs.values.forEach { tab -> tab.moshBridge?.resume() }
        graceCoordinator.onActivityStart()
        val shouldRender = _state.value.destination == AppDestination.TERMINAL && _state.value.activeTabId != null
        terminalRuntime.setPaused(!shouldRender)
        _state.update {
            it.copy(
                gracePhase = graceCoordinator.phase.value,
                isSurfacePaused = !shouldRender,
            )
        }
        notifyPresenceChanged()
    }

    fun onActivityPause(isChangingConfigurations: Boolean) {
        if (!isChangingConfigurations) {
            isForeground = false
            _activeHostMonitorController.value?.onLifecycleChanged(HostMonitorLifecyclePhase.PAUSED)
            notifyPresenceChanged()
        }
    }

    fun onActivityResume() {
        isForeground = true
        _activeHostMonitorController.value?.onLifecycleChanged(HostMonitorLifecyclePhase.ACTIVE)
        notifyPresenceChanged()
    }

    fun onNetworkStateChanged(networkState: NetworkPathState) {
        val previous = _state.value.networkState
        _state.update { it.copy(networkState = networkState) }
        val becameOnline = previous.kind == NetworkPathKind.OFFLINE && networkState.isOnline
        val networkSwitchedOnline = networkState.isOnline &&
            (networkState.generation != previous.generation && previous.generation > 0L ||
                previous.kind != networkState.kind)
        if (becameOnline || networkSwitchedOnline) {
            tabs.values.forEach { tab ->
                tab.moshBridge?.onNetworkChanged()
            }
        }
        if ((becameOnline || networkSwitchedOnline) &&
            graceCoordinator.phase.value == BackgroundGracePhase.FOREGROUND &&
            tabs.values.any { !it.isSandbox && it.transport == null && it.moshBridge == null }
        ) {
            triggerSilentForegroundReattach()
        }
    }

    fun hasBackIntercept(): Boolean {
        val appState = _state.value
        val homeState = homeController.state.value
        val termState = terminalWorkspaceController.state.value
        val settingsState = settingsController.state.value
        val screenSheet = _activeScreenController.value?.state?.value?.activeSheet ?: ScreenActiveSheet.NONE
        return appState.pendingTofu != null ||
            appState.pendingDeleteServerId != null ||
            appState.connectionFailure != null ||
            appState.activeQuestionPanel != null ||
            appState.pendingTransferFailure != null ||
            appState.pendingImageAttachment != null ||
            appState.voicePreviewState != null ||
            appState.isHcHistorySheetOpen ||
            appState.isHerdrHelpersSheetOpen ||
            appState.isOpenSshImportOpen ||
            appState.connectedSummaryServer != null ||
            appState.isNewSessionSheetOpen ||
            settingsState.activeSubSheet != SettingsSubSheet.NONE ||
            appState.destination == AppDestination.SETTINGS ||
            appState.destination == AppDestination.ONBOARDING ||
            appState.destination == AppDestination.SCREEN ||
            screenSheet != ScreenActiveSheet.NONE ||
            appState.activeM4aSheet != ActiveM4aSheet.NONE ||
            termState.activeSheet != TerminalOverlaySheet.NONE ||
            homeState.quickSwitcher.isSheetOpen ||
            homeState.activeRename != null ||
            (appState.destination == AppDestination.TERMINAL && termState.selectionRange != null) ||
            appState.destination == AppDestination.TERMINAL
    }

    fun handleBackPress(): Boolean {
        val appState = _state.value
        val homeState = homeController.state.value
        val termState = terminalWorkspaceController.state.value
        val settingsState = settingsController.state.value
        val filesCtrl = _activeFilesController.value
        val gitCtrl = _activeGitController.value
        return when {
            appState.pendingTofu != null -> {
                dismissTofuPrompt()
                true
            }
            appState.pendingDeleteServerId != null -> {
                cancelDeleteServer()
                true
            }
            appState.connectionFailure != null -> {
                dismissConnectionFailure()
                true
            }
            appState.activeQuestionPanel != null -> {
                dismissQuestionPanel()
                true
            }
            appState.pendingTransferFailure != null -> {
                dismissPendingFileTransfer()
                true
            }
            appState.pendingImageAttachment != null -> {
                dismissImageAnnotator()
                true
            }
            appState.voicePreviewState != null -> {
                dismissVoicePreview()
                true
            }
            appState.isHcHistorySheetOpen -> {
                closeHcHistorySheet()
                true
            }
            appState.isHerdrHelpersSheetOpen -> {
                closeHerdrHelpersSheet()
                true
            }
            appState.isOpenSshImportOpen -> {
                dismissOpenSshImportSheet()
                true
            }
            appState.connectedSummaryServer != null -> {
                dismissConnectedSummary()
                true
            }
            appState.isNewSessionSheetOpen -> {
                dismissNewSessionSheet()
                true
            }
            appState.destination == AppDestination.SETTINGS && settingsState.activeSubSheet != SettingsSubSheet.NONE -> {
                settingsController.closeSubSheet()
                true
            }
            appState.destination == AppDestination.SETTINGS -> {
                closeSettings()
                true
            }
            appState.destination == AppDestination.ONBOARDING -> {
                if (onboardingController.uiState.value.pairingStage is PairingStage.VerifySas) {
                    onboardingController.cancelPairing()
                } else {
                    closeOnboarding()
                }
                true
            }
            appState.destination == AppDestination.SCREEN -> {
                val screenCtrl = _activeScreenController.value
                if (screenCtrl != null && screenCtrl.state.value.activeSheet != ScreenActiveSheet.NONE) {
                    screenCtrl.dismissSheet()
                } else {
                    closeRemoteScreen()
                }
                true
            }
            appState.activeM4aSheet == ActiveM4aSheet.MARKDOWN -> {
                closeM4aSheet()
                true
            }
            appState.activeM4aSheet == ActiveM4aSheet.FILES && filesCtrl?.state?.value?.previewPath != null -> {
                filesCtrl.requestClosePreview()
                true
            }
            appState.activeM4aSheet == ActiveM4aSheet.GIT && gitCtrl?.state?.value?.isPickingDirectory == true -> {
                gitCtrl.closeDirectoryPicker()
                true
            }
            appState.activeM4aSheet == ActiveM4aSheet.GIT && gitCtrl?.state?.value?.selectedCommit != null -> {
                gitCtrl.closeCommitDetail()
                true
            }
            appState.activeM4aSheet != ActiveM4aSheet.NONE -> {
                closeM4aSheet()
                true
            }
            termState.activeSheet != TerminalOverlaySheet.NONE -> {
                terminalWorkspaceController.dismissSheet()
                true
            }
            homeState.quickSwitcher.isSheetOpen -> {
                homeController.closeQuickSwitcher()
                true
            }
            homeState.activeRename != null -> {
                homeController.cancelRename()
                true
            }
            appState.destination == AppDestination.TERMINAL && termState.selectionRange != null -> {
                terminalWorkspaceController.updateSelection(null)
                true
            }
            appState.destination == AppDestination.TERMINAL -> {
                navigateToHome()
                true
            }
            else -> false
        }
    }

    // --- M4a: Files, Git, Host Monitor, Offline Markdown, Upload Capsule, UIDT, Helper Tree & Deep Links ---

    suspend fun openFilesBrowser(
        serverId: String,
        initialPath: String? = null,
    ): FilesBrowserController? {
        val server = serverRepository.get(serverId) ?: return null
        val gen = m4aOpenGeneration.incrementAndGet()
        closeM4aSheetInternal(incrementGeneration = false)
        var lease: ServiceLease? = null
        var sftp: SshSftpClient? = null
        return try {
            val config = buildConnectConfig(server, AuthMode.INTERACTIVE)
            lease = serviceLeasePool.acquire(config)
            if (m4aOpenGeneration.get() != gen || isReleased) {
                runCatching { lease.close() }
                return null
            }
            val resolvedInitialPath = initialPath ?: resolveRemoteHomeDirectory(serverId, lease)
            if (m4aOpenGeneration.get() != gen || isReleased) {
                runCatching { lease.close() }
                return null
            }
            sftp = lease.session.openSftp()
            if (m4aOpenGeneration.get() != gen || isReleased) {
                runCatching { sftp.close() }
                runCatching { lease.close() }
                return null
            }
            val browser = SftpFileBrowser(sftp)
            val controller = FilesBrowserController(
                browser = browser,
                initialPath = resolvedInitialPath,
                saveScope = scope,
            )
            activeM4aLease = lease
            activeM4aSftp = sftp
            _activeFilesController.value = controller
            _state.update {
                it.copy(
                    activeM4aSheet = ActiveM4aSheet.FILES,
                    activeM4aServerId = serverId,
                    lastError = null,
                )
            }
            notifyPresenceChanged()
            activeM4aLoadJob = scope.launch(ioDispatcher) {
                controller.refresh()
            }
            controller
        } catch (ce: CancellationException) {
            runCatching { sftp?.close() }
            runCatching { lease?.close() }
            throw ce
        } catch (t: Throwable) {
            runCatching { sftp?.close() }
            runCatching { lease?.close() }
            _state.update { it.copy(lastError = t.message ?: t::class.simpleName.orEmpty()) }
            null
        }
    }

    private suspend fun resolveRemoteHomeDirectory(
        serverId: String,
        lease: ServiceLease,
    ): String {
        val platform = discoveries[serverId]?.platform ?: serverPlatformStore.read(serverId)
        val commands = if (platform == ServerPlatform.WINDOWS) {
            listOf(
                "cmd /c cd",
                "powershell -NoProfile -NonInteractive -Command \"[Environment]::GetFolderPath('UserProfile')\"",
            )
        } else {
            listOf("pwd")
        }
        for (command in commands) {
            val result = try {
                lease.session.exec(command = command, timeoutMs = REMOTE_HOME_EXEC_TIMEOUT_MS)
            } catch (ce: CancellationException) {
                throw ce
            } catch (_: Throwable) {
                continue
            }
            if (result.exitCode != 0) continue
            val raw = result.stdout.toString(Charsets.UTF_8).trim()
            if (raw.isEmpty()) continue
            val normalized = try {
                if (!RemotePath.isAbsolute(raw)) continue
                RemotePath.normalize(raw)
            } catch (_: Throwable) {
                continue
            }
            if (RemotePath.isAbsolute(normalized)) {
                return normalized
            }
        }
        return "/"
    }

    suspend fun openTerminalFileLink(link: TerminalLink): FilesBrowserController? {
        val serverId = _state.value.activeRemoteServerId ?: return null
        val rawPath = (link.filePath ?: link.copyText).trim()
        if (rawPath.isEmpty()) return null
        val isAbsolute = RemotePath.isAbsolute(rawPath)
        val isHomeRelative = rawPath.startsWith("~/") || rawPath == "~"

        val resolvedTargetPath: String?
        val initialDir: String?
        when {
            isAbsolute -> {
                val normalized = runCatching { RemotePath.normalize(rawPath) }.getOrNull() ?: return null
                resolvedTargetPath = normalized
                initialDir = if (link.isDirectoryHint) {
                    normalized
                } else {
                    runCatching { RemotePath.parent(normalized) }.getOrDefault("/")
                }
            }
            isHomeRelative -> {
                val controller = openFilesBrowser(serverId = serverId, initialPath = null) ?: return null
                val home = controller.state.value.currentPath
                val suffix = rawPath.removePrefix("~").removePrefix("/")
                val joined = if (suffix.isEmpty()) home else runCatching { RemotePath.join(home, suffix) }.getOrNull()
                return openResolvedTerminalTargetInController(controller, joined, link)
            }
            else -> {
                // Relative path: resolve active terminal's actual working directory (NEVER blindly join to $HOME!).
                val activeCwd = resolveActiveTerminalWorkingDirectory(serverId)
                if (activeCwd == null) {
                    val controller = openFilesBrowser(serverId = serverId, initialPath = null) ?: return null
                    controller.showNoticeError(fileNotFoundMessageProvider())
                    return controller
                }
                val cleanRel = rawPath.removePrefix("./")
                val joined = runCatching { RemotePath.join(activeCwd, cleanRel) }.getOrNull()
                resolvedTargetPath = joined
                initialDir = if (joined != null && !link.isDirectoryHint) {
                    runCatching { RemotePath.parent(joined) }.getOrDefault(activeCwd)
                } else {
                    activeCwd
                }
            }
        }

        val controller = openFilesBrowser(serverId = serverId, initialPath = initialDir) ?: return null
        return openResolvedTerminalTargetInController(controller, resolvedTargetPath, link)
    }

    private suspend fun openResolvedTerminalTargetInController(
        controller: FilesBrowserController,
        targetPath: String?,
        link: TerminalLink,
    ): FilesBrowserController {
        if (targetPath.isNullOrBlank()) {
            controller.showNoticeError(fileNotFoundMessageProvider())
            return controller
        }
        val sftp = activeM4aSftp
        val statted = if (sftp != null) {
            runCatching { sftp.stat(targetPath) }.getOrNull()
        } else {
            null
        }
        if (statted == null) {
            controller.showNoticeError(fileNotFoundMessageProvider())
            return controller
        }
        if (statted.isDirectory || link.isDirectoryHint) {
            controller.openDirectory(targetPath)
            return controller
        }
        val fileName = RemotePath.basename(targetPath).ifEmpty { targetPath }
        val entry = net.potafree.shinphony.core.files.RemoteFileEntry(
            name = fileName,
            path = targetPath,
            kind = net.potafree.shinphony.core.files.RemoteEntryKind.FILE,
            sizeBytes = statted.size,
            permissions = statted.permissions,
            modifiedEpochSeconds = statted.modifiedEpochSeconds,
        )
        runCatching {
            controller.openPreview(entry, targetLine = link.lineRange?.startLine)
        }
        return controller
    }

    private suspend fun resolveActiveTerminalWorkingDirectory(serverId: String): String? {
        val activeId = _state.value.activeTabId ?: return null
        val tab = tabs[activeId]
        val osc7 = tab?.lastOsc7Cwd?.takeIf { RemotePath.isAbsolute(it) }
        if (osc7 != null) {
            return runCatching { RemotePath.normalize(osc7) }.getOrNull()
        }
        val record = activeOpenSessionRecord()
        val targetDir = record?.target?.directory?.trim()?.takeIf { it.isNotEmpty() && RemotePath.isAbsolute(it) }
        if (targetDir != null) {
            return runCatching { RemotePath.normalize(targetDir) }.getOrNull()
        }
        val target = record?.target
        if (target?.provider == SessionProvider.TMUX) {
            val lease = tab?.lease ?: serverLeases[serverId]
            if (lease != null) {
                val cmd = "tmux display-message -p -t ${RemoteShellPlatform.shQuote(target.name)} '#{pane_current_path}'"
                val res = runCatching { lease.session.exec(cmd, timeoutMs = REMOTE_HOME_EXEC_TIMEOUT_MS) }.getOrNull()
                if (res != null && res.exitCode == 0) {
                    val out = res.stdout.toString(Charsets.UTF_8).trim()
                    if (out.isNotEmpty() && RemotePath.isAbsolute(out)) {
                        return runCatching { RemotePath.normalize(out) }.getOrNull()
                    }
                }
            }
        }
        return null
    }

    suspend fun openGitWorkspace(
        serverId: String,
        repoRoot: String = ".",
    ): GitWorkspaceController? {
        val server = serverRepository.get(serverId) ?: return null
        val gen = m4aOpenGeneration.incrementAndGet()
        closeM4aSheetInternal(incrementGeneration = false)
        var lease: ServiceLease? = null
        var sftp: SshSftpClient? = null
        return try {
            val config = buildConnectConfig(server, AuthMode.INTERACTIVE)
            lease = serviceLeasePool.acquire(config)
            if (m4aOpenGeneration.get() != gen || isReleased) {
                runCatching { lease.close() }
                return null
            }
            val resolvedRoot = if (repoRoot == ".") {
                resolveRemoteHomeDirectory(serverId, lease)
            } else {
                repoRoot
            }
            sftp = runCatching { lease.session.openSftp() }.getOrNull()
            if (m4aOpenGeneration.get() != gen || isReleased) {
                runCatching { sftp?.close() }
                runCatching { lease.close() }
                return null
            }
            val browser = sftp?.let { SftpFileBrowser(it) }
            val channel = AppFilesGitBridge.createPlatformGitChannel(
                serverId = serverId,
                session = lease.session,
                platformStore = serverPlatformStore,
            )
            val gitClient = GitClient(channel = channel)
            val controller = GitWorkspaceController(
                gitClient = gitClient,
                repoRoot = resolvedRoot,
                fileBrowser = browser,
            )
            activeM4aLease = lease
            activeM4aSftp = sftp
            _activeGitController.value = controller
            _state.update {
                it.copy(
                    activeM4aSheet = ActiveM4aSheet.GIT,
                    activeM4aServerId = serverId,
                    lastError = null,
                )
            }
            notifyPresenceChanged()
            activeM4aLoadJob = scope.launch(ioDispatcher) {
                controller.refresh()
                if (channel.isPersistentShellUnavailable && serverPlatformStore.read(serverId) != ServerPlatform.WINDOWS) {
                    serverPlatformStore.record(serverId, ServerPlatform.WINDOWS)
                }
            }
            controller
        } catch (ce: CancellationException) {
            runCatching { sftp?.close() }
            runCatching { lease?.close() }
            throw ce
        } catch (t: Throwable) {
            runCatching { sftp?.close() }
            runCatching { lease?.close() }
            _state.update { it.copy(lastError = t.message ?: t::class.simpleName.orEmpty()) }
            null
        }
    }

    suspend fun openHostMonitor(serverId: String): HostMonitorController? {
        val server = serverRepository.get(serverId) ?: return null
        val gen = m4aOpenGeneration.incrementAndGet()
        closeM4aSheetInternal(incrementGeneration = false)
        var lease: ServiceLease? = null
        return try {
            val config = buildConnectConfig(server, AuthMode.INTERACTIVE)
            lease = serviceLeasePool.acquire(config)
            if (m4aOpenGeneration.get() != gen || isReleased) {
                runCatching { lease.close() }
                return null
            }
            val session = lease.session
            val collector = AppFilesGitBridge.createHostMonitorCollector(
                serverId = serverId,
                session = session,
                platformStore = serverPlatformStore,
                clock = clock,
            )
            val controller = HostMonitorController(
                collector = collector,
                onKillProcess = { pid ->
                    require(pid > 0) { "PID must be positive" }
                    val cmd = if (serverPlatformStore.read(serverId) == ServerPlatform.WINDOWS) {
                        "powershell -NoProfile -NonInteractive -Command \"Stop-Process -Id $pid -Force\""
                    } else {
                        "kill -TERM $pid"
                    }
                    session.exec(cmd)
                },
            )
            activeM4aLease = lease
            _activeHostMonitorController.value = controller
            _state.update {
                it.copy(
                    activeM4aSheet = ActiveM4aSheet.HOST_MONITOR,
                    activeM4aServerId = serverId,
                    lastError = null,
                )
            }
            notifyPresenceChanged()
            controller
        } catch (ce: CancellationException) {
            runCatching { lease?.close() }
            throw ce
        } catch (t: Throwable) {
            runCatching { lease?.close() }
            _state.update { it.copy(lastError = t.message ?: t::class.simpleName.orEmpty()) }
            null
        }
    }

    fun openMarkdownPreview(title: String, markdown: String) {
        closeM4aSheet()
        _state.update {
            it.copy(
                activeM4aSheet = ActiveM4aSheet.MARKDOWN,
                standaloneMarkdownTitle = title,
                standaloneMarkdownContent = markdown,
            )
        }
        notifyPresenceChanged()
    }

    fun closeM4aSheet() {
        closeM4aSheetInternal(incrementGeneration = true)
        notifyPresenceChanged()
    }

    private fun closeM4aSheetInternal(incrementGeneration: Boolean) {
        if (incrementGeneration) {
            m4aOpenGeneration.incrementAndGet()
        }
        activeM4aLoadJob?.cancel()
        activeM4aLoadJob = null
        _activeHostMonitorController.value?.let { mon ->
            mon.onVisibilityChanged(false)
            mon.stopLive()
            mon.updateStateForPreview { it.copy(pollerState = HostMonitorPollerState.Stopped) }
        }
        val sftp = activeM4aSftp
        activeM4aSftp = null
        val lease = activeM4aLease
        activeM4aLease = null
        runCatching { sftp?.close() }
        runCatching { lease?.close() }
        _activeFilesController.value = null
        _activeGitController.value = null
        _activeHostMonitorController.value = null
        _state.update {
            it.copy(
                activeM4aSheet = ActiveM4aSheet.NONE,
                activeM4aServerId = null,
                standaloneMarkdownTitle = "",
                standaloneMarkdownContent = "",
            )
        }
    }

    suspend fun resolveAttachmentUploadRoot(serverId: String): String {
        val platform = discoveries[serverId]?.platform ?: serverPlatformStore.read(serverId)
        return AppFilesGitBridge.defaultUploadRootForPlatform(platform)
    }

    fun startAttachmentUpload(
        items: List<AttachmentUploadItem>,
        targetRoot: String? = null,
        stamp: String = clock.nowMillis().toString(),
        targetServerId: String? = null,
        targetTabId: String? = null,
    ): AttachmentUploadBatch? {
        if (items.isEmpty()) return null
        val originTabId = _state.value.activeTabId ?: return null
        val tab = tabs[originTabId] ?: return null
        if (tab.isSandbox) return null
        val serverId = tab.serverId
        if (targetServerId != null && targetServerId != serverId) return null
        if (targetTabId != null && targetTabId != originTabId) return null

        cancelActiveUpload(UploadCancelReason.TARGET_CHANGED)

        val batch = AttachmentUploadBatch(fileNames = items.map { it.name })
        activeUploadBatch = batch
        activeUploadTabId = originTabId
        activeUploadServerId = serverId

        activeUploadStateJob?.cancel()
        activeUploadStateJob = scope.launch(start = CoroutineStart.UNDISPATCHED) {
            batch.state.collect { capsuleState ->
                if (activeUploadBatch === batch) {
                    _state.update { it.copy(activeUploadCapsule = capsuleState) }
                }
            }
        }

        activeUploadJob = scope.launch(ioDispatcher) {
            var lease: ServiceLease? = null
            var sftp: SshSftpClient? = null
            try {
                val server = serverRepository.get(serverId)
                if (server == null) {
                    batch.markFailed("Server not found")
                    return@launch
                }
                val resolvedRoot = targetRoot ?: resolveAttachmentUploadRoot(serverId)
                val config = buildConnectConfig(server, AuthMode.INTERACTIVE)
                lease = serviceLeasePool.acquire(config)
                sftp = lease.session.openSftp()
                val pipeline = AttachmentUploadPipeline(
                    root = resolvedRoot,
                    backend = SftpAttachmentUploadBackend(sftp),
                    batch = batch,
                    stamp = stamp,
                    items = items,
                    isTargetValid = { !isReleased && _state.value.activeTabId == originTabId && tabs.containsKey(originTabId) },
                    onInsert = { refs, _ ->
                        if (!batch.isCancelled && _state.value.activeTabId == originTabId) {
                            sendActiveTerminalInput(refs.toByteArray(Charsets.UTF_8))
                        }
                    },
                )
                pipeline.run()
            } catch (_: CancellationException) {
                if (!batch.isCancelled) {
                    batch.cancel(UploadCancelReason.DISPOSED)
                }
                if (batch.state.value.phase != net.potafree.shinphony.core.files.UploadPhase.CANCELLED) {
                    batch.markCancelled()
                }
            } catch (t: Throwable) {
                batch.markFailed(t.message ?: t::class.simpleName.orEmpty())
            } finally {
                runCatching { sftp?.close() }
                runCatching { lease?.close() }
            }
        }
        return batch
    }

    fun cancelActiveUpload(reason: UploadCancelReason = UploadCancelReason.USER): Boolean {
        val batch = activeUploadBatch ?: return false
        return batch.cancel(reason)
    }

    fun dismissUploadCapsule() {
        val batch = activeUploadBatch
        if (batch != null && batch.state.value.isActive) {
            batch.cancel(UploadCancelReason.USER)
        }
        activeUploadStateJob?.cancel()
        activeUploadStateJob = null
        activeUploadBatch = null
        activeUploadTabId = null
        activeUploadServerId = null
        _state.update { it.copy(activeUploadCapsule = null) }
    }

    /** Capture the destination before SAF can stop the Activity and close its Files sheet. */
    fun beginFileUploadPicker(serverId: String, directory: String) {
        _state.update { it.copy(pendingUploadTarget = PendingFileUploadTarget(serverId, directory)) }
    }

    fun beginFileDownloadPicker(serverId: String, entry: RemoteFileEntry) {
        _state.update { it.copy(pendingDownloadEntry = PendingFileDownloadTarget(serverId, entry)) }
    }

    fun completeFileUploadPicker(localUri: String?, rawName: String = "", size: Long = 0): ScheduleResult? {
        val target = _state.getAndUpdate { it.copy(pendingUploadTarget = null) }.pendingUploadTarget ?: return null
        if (localUri == null) return null
        val safeName = AppFilesGitBridge.sanitizeUploadFileName(rawName)
        val remotePath = RemotePath.joinChild(target.directory, safeName)
        return scheduleFileTransfer(UserInitiatedTransferSpec(
            transferId = "up-${UUID.randomUUID()}",
            serverId = target.serverId,
            localUri = localUri,
            remotePath = remotePath,
            totalBytes = size.coerceAtLeast(0L),
            direction = TransferDirection.UPLOAD,
            displayName = safeName,
        ))
    }

    fun completeFileDownloadPicker(localUri: String?): ScheduleResult? {
        val target = _state.getAndUpdate { it.copy(pendingDownloadEntry = null) }.pendingDownloadEntry ?: return null
        if (localUri == null) return null
        return scheduleFileTransfer(UserInitiatedTransferSpec(
            transferId = "dl-${UUID.randomUUID()}",
            serverId = target.serverId,
            localUri = localUri,
            remotePath = target.entry.path,
            totalBytes = target.entry.sizeBytes.coerceAtLeast(0L),
            direction = TransferDirection.DOWNLOAD,
            displayName = target.entry.name,
        ))
    }

    fun scheduleFileTransfer(spec: UserInitiatedTransferSpec): ScheduleResult {
        val result = try {
            transferScheduler?.invoke(AppFilesGitBridge.toTransferRequest(spec)) ?: ScheduleResult.UNAVAILABLE
        } catch (_: RuntimeException) {
            ScheduleResult.FAILED
        }
        _state.update {
            it.copy(pendingTransferFailure = if (result == ScheduleResult.SCHEDULED) null
                else PendingFileTransferFailure(spec, result))
        }
        return result
    }

    fun retryPendingFileTransfer(): ScheduleResult? =
        _state.value.pendingTransferFailure?.spec?.let(::scheduleFileTransfer)

    fun dismissPendingFileTransfer() {
        _state.update { it.copy(pendingTransferFailure = null) }
    }

    fun cancelFileTransfer(transferId: String) {
        transferCanceller?.invoke(transferId)
    }

    suspend fun acquireServiceLeaseForTransfer(serverId: String): ServiceLease {
        val server = serverRepository.get(serverId)
            ?: throw IllegalStateException("Server not found: $serverId")
        val config = buildConnectConfig(server, AuthMode.SILENT)
        return serviceLeasePool.acquire(config)
    }

    fun toggleHelperTreeExpanded() {
        helperTreeExpanded = !helperTreeExpanded
        _state.update { current ->
            val peek = current.helperTreePeek ?: return@update current
            current.copy(helperTreePeek = peek.copy(isExpanded = helperTreeExpanded))
        }
    }

    suspend fun navigateToHelperParent(): Boolean {
        val activeRecord = activeOpenSessionRecord() ?: return false
        val machines = homeController.state.value.snapshot.machines
        val loc = AppFilesGitBridge.findHelperTreeLocation(activeRecord, machines) ?: return false
        val parent = loc.parent ?: return false
        return navigateToTreeConversation(parent)
    }

    suspend fun navigateToHelperNode(nodeId: String): Boolean {
        val activeRecord = activeOpenSessionRecord() ?: return false
        val machines = homeController.state.value.snapshot.machines
        val loc = AppFilesGitBridge.findHelperTreeLocation(activeRecord, machines) ?: return false
        val root = loc.parent ?: loc.conversation
        if (AppFilesGitBridge.nodeIdentifier(root) == nodeId || root.id == nodeId || root.openSessionId == nodeId) {
            return navigateToTreeConversation(root)
        }
        val helper = root.helpers.firstOrNull {
            AppFilesGitBridge.nodeIdentifier(it) == nodeId || it.id == nodeId || it.openSessionId == nodeId
        } ?: return false
        return navigateToTreeConversation(helper)
    }

    fun openQuestionPanelForPush(push: DeliveredPush): QuestionPanelController? {
        val question = QuestionParser.fromDeliveredPush(push) ?: return null

        fun findExactOpenSessionId(): String? =
            _state.value.openRegistry.sessions.firstOrNull { rec ->
                val recTarget = rec.target
                rec.serverId == push.serverId && (
                    recTarget?.canonicalIdentity == push.targetIdentity ||
                        (recTarget != null && SessionTitleSanitizer.matchesPartialKey(push.targetIdentity, recTarget)) ||
                        rec.id == push.targetIdentity
                    )
            }?.id

        val matchingOpenId = findExactOpenSessionId()
        lateinit var controller: QuestionPanelController
        controller = QuestionPanelController(
            question = question,
            contextText = push.session ?: push.windowName,
            target = push.targetIdentity,
            eventId = push.eventId ?: push.id,
            availabilityProvider = {
                val openId = findExactOpenSessionId()
                val tab = openId?.let { tabs[it] }
                val connected = tab != null && (tab.isSandbox || tab.transport != null || tab.moshBridge != null)
                val connecting = push.serverId in connectingServerIds
                QuestionParser.decideQuestionAvailability(
                    onPane = true,
                    connected = connected || push.serverId in connectedServerIds,
                    connecting = connecting,
                    needsUnlock = false,
                )
            },
            onSend = { _, _, payloadBytes ->
                val directTabId = findExactOpenSessionId()
                if (directTabId != null && sendBytesToSession(directTabId, payloadBytes)) {
                    return@QuestionPanelController
                }
                // Re-resolve exact target session strictly; NEVER fall back to openNewShell() or activeTabId!
                scope.launch(ioDispatcher) {
                    val server = serverRepository.get(push.serverId)
                    if (server == null) {
                        controller.markSessionEnded()
                        return@launch
                    }
                    if (push.serverId !in connectedServerIds || discoveries[push.serverId] == null) {
                        connectServer(server.id, AuthMode.INTERACTIVE)
                    }
                    val exactDiscovered = discoveries[push.serverId]?.sessions?.firstOrNull { disc ->
                        disc.target.canonicalIdentity == push.targetIdentity ||
                            SessionTitleSanitizer.matchesPartialKey(push.targetIdentity, disc.target)
                    }?.target
                    if (exactDiscovered == null) {
                        controller.markSessionEnded()
                        return@launch
                    }
                    val attachedId = attachRemoteTarget(server.id, exactDiscovered)
                    val verifiedId = attachedId?.takeIf { id ->
                        val rec = _state.value.openRegistry.sessions.firstOrNull { it.id == id }
                        val recTarget = rec?.target
                        rec != null && rec.serverId == push.serverId && (
                            recTarget?.canonicalIdentity == push.targetIdentity ||
                                (recTarget != null && SessionTitleSanitizer.matchesPartialKey(push.targetIdentity, recTarget)) ||
                                rec.id == push.targetIdentity
                            )
                    }
                    if (verifiedId == null || !sendBytesToSession(verifiedId, payloadBytes)) {
                        controller.markSessionEnded()
                    }
                }
            },
            onConnect = {
                scope.launch(ioDispatcher) {
                    connectServer(push.serverId, AuthMode.INTERACTIVE)
                    _state.value.activeQuestionPanel?.controller?.refreshAvailability()
                }
            },
            onCancel = { dismissQuestionPanel() },
        )
        _state.update {
            it.copy(
                activeQuestionPanel = ActiveQuestionPanel(
                    controller = controller,
                    serverId = push.serverId,
                    targetIdentity = push.targetIdentity,
                    provider = push.provider,
                    openSessionId = matchingOpenId,
                ),
            )
        }
        return controller
    }

    fun dismissQuestionPanel() {
        _state.update { it.copy(activeQuestionPanel = null) }
    }

    suspend fun openTerminalFromQuestionPanel(): Boolean {
        val active = _state.value.activeQuestionPanel ?: return false
        dismissQuestionPanel()
        val openId = active.openSessionId
        if (openId != null && tabs.containsKey(openId)) {
            return switchToTab(openId)
        }
        val routeUri = DeliveredPush.buildRouteUri(active.serverId, active.targetIdentity, active.provider)
        return handleDeepLinkUri(routeUri, openQuestionOverlayIfAvailable = false)
    }

    fun onPushDelivered(push: DeliveredPush) {
        if (push.lane == PushLane.NEEDS_YOU) {
            dismissedNeedsYouKeys.remove(push.id)
            dismissedNeedsYouKeys.remove("${push.serverId}:${push.targetIdentity}")
        }
        refreshNeedsYouCapsule(homeController.state.value.snapshot)
    }

    fun dismissNeedsYouAlert(sessionId: String? = terminalWorkspaceController.state.value.needsYouAlert?.sessionId) {
        if (!sessionId.isNullOrBlank()) {
            dismissedNeedsYouKeys.add(sessionId)
        }
        terminalWorkspaceController.dismissNeedsYouAlert()
    }

    suspend fun jumpToNeedsYouSession(sessionId: String): Boolean {
        if (sessionId.isBlank()) return false
        // Check if there is an active structured AgentQuestion in the notification ledger first.
        val matchingQuestionPush = deliveredLedgerProvider()?.active()?.firstOrNull { push ->
            (push.id == sessionId ||
                "${push.serverId}:${push.targetIdentity}" == sessionId ||
                push.targetIdentity == sessionId) &&
                QuestionParser.fromDeliveredPush(push) != null
        }
        if (matchingQuestionPush != null) {
            openQuestionPanelForPush(matchingQuestionPush)
            return true
        }
        if (tabs.containsKey(sessionId)) {
            return switchToTab(sessionId)
        }
        val routeUri = needsYouRoutes[sessionId]
        if (!routeUri.isNullOrBlank()) {
            return handleDeepLinkUri(routeUri, openQuestionOverlayIfAvailable = false)
        }
        val card = homeController.state.value.snapshot.needsYou.firstOrNull {
            it.openSessionId == sessionId || it.id == sessionId || "${it.serverId}:${it.id}" == sessionId
        }
        if (card != null) {
            val openId = card.openSessionId
            if (openId != null && tabs.containsKey(openId)) {
                return switchToTab(openId)
            }
            val target = card.target
            if (target != null) {
                return attachRemoteTarget(card.serverId, target) != null
            }
            return openNewShell(card.serverId) != null
        }
        return false
    }

    private fun refreshNeedsYouCapsule(homeSnapshot: HomeInventorySnapshot) {
        val activeTabId = _state.value.activeTabId
        val activeRecord = activeOpenSessionRecord()
        val activeCanonical = activeRecord?.target?.canonicalIdentity

        fun isCurrentSession(serverId: String, openId: String?, identity: String?): Boolean {
            if (openId != null && openId == activeTabId) return true
            if (activeRecord != null && activeRecord.serverId == serverId && identity != null) {
                if (identity == activeCanonical || identity == activeRecord.id) return true
                val recTarget = activeRecord.target
                if (recTarget != null && SessionTitleSanitizer.matchesPartialKey(identity, recTarget)) return true
            }
            return false
        }

        // 1. Check active ledger NEEDS_YOU pushes first (including structured AgentQuestions).
        val activePushes = deliveredLedgerProvider()?.active().orEmpty()
        for (push in activePushes.sortedByDescending { it.createdAtMs }) {
            if (push.lane != PushLane.NEEDS_YOU) continue
            if (isCurrentSession(push.serverId, null, push.targetIdentity)) continue
            val key = "${push.serverId}:${push.targetIdentity}"
            if (push.id in dismissedNeedsYouKeys || key in dismissedNeedsYouKeys) continue
            needsYouRoutes[key] = push.routeUri
            terminalWorkspaceController.showNeedsYouAlert(
                NeedsYouAlert(
                    sessionId = key,
                    title = push.title.ifBlank { push.session ?: push.serverId },
                    summary = push.body,
                ),
            )
            return
        }

        // 2. Check live/offline inventory needsYou cards for another session.
        for (card in homeSnapshot.needsYou) {
            val identity = card.target?.canonicalIdentity ?: card.id
            if (isCurrentSession(card.serverId, card.openSessionId, identity)) continue
            val alertKey = card.openSessionId ?: "${card.serverId}:$identity"
            if (alertKey in dismissedNeedsYouKeys || card.id in dismissedNeedsYouKeys) continue
            if (card.target != null) {
                needsYouRoutes[alertKey] = DeliveredPush.buildRouteUri(
                    serverId = card.serverId,
                    targetIdentity = card.target!!.canonicalIdentity,
                    provider = card.target!!.provider.rawValue,
                )
            }
            terminalWorkspaceController.showNeedsYouAlert(
                NeedsYouAlert(
                    sessionId = alertKey,
                    title = card.title,
                    summary = card.message.orEmpty(),
                ),
            )
            return
        }

        terminalWorkspaceController.showNeedsYouAlert(null)
    }

    suspend fun handleDeepLinkUri(
        uriString: String?,
        openQuestionOverlayIfAvailable: Boolean = true,
    ): Boolean {
        val parsed = AppPushBridge.parseDeepLinkUri(uriString)
        if (parsed == null) {
            navigateToHome()
            return false
        }
        val questionPush = if (openQuestionOverlayIfAvailable) {
            deliveredLedgerProvider()?.active()?.firstOrNull { push ->
                push.serverId == parsed.serverId &&
                    push.targetIdentity == parsed.targetIdentity &&
                    QuestionParser.fromDeliveredPush(push) != null
            }
        } else {
            null
        }
        val existing = _state.value.openRegistry.sessions.firstOrNull { rec ->
            val recTarget = rec.target
            rec.serverId == parsed.serverId && (
                recTarget?.canonicalIdentity == parsed.targetIdentity ||
                    (recTarget != null && SessionTitleSanitizer.matchesPartialKey(parsed.targetIdentity, recTarget)) ||
                    rec.id == parsed.targetIdentity
                )
        }
        if (existing != null && tabs.containsKey(existing.id)) {
            val ok = switchToTab(existing.id)
            if (questionPush != null) openQuestionPanelForPush(questionPush)
            return ok
        }
        val server = serverRepository.get(parsed.serverId) ?: run {
            navigateToHome()
            return false
        }
        fun findDiscoveredTarget(): SessionTarget? =
            discoveries[parsed.serverId]?.sessions?.firstOrNull { disc ->
                disc.target.canonicalIdentity == parsed.targetIdentity ||
                    SessionTitleSanitizer.matchesPartialKey(parsed.targetIdentity, disc.target)
            }?.target

        var discovered = findDiscoveredTarget()
        if (discovered == null && (parsed.serverId !in connectedServerIds || discoveries[parsed.serverId] == null)) {
            connectServer(server.id, AuthMode.INTERACTIVE)
            discovered = findDiscoveredTarget()
        }
        val routed = if (discovered != null) {
            attachRemoteTarget(server.id, discovered) != null
        } else {
            val provider = SessionProvider.entries.firstOrNull {
                it.rawValue.equals(parsed.provider, ignoreCase = true)
            }
            if (provider != null && provider != SessionProvider.SSH) {
                val cleanName = AppPushBridge.extractAttachNameFromIdentity(parsed.provider, parsed.targetIdentity)
                val target = SessionTarget(
                    provider = provider,
                    identity = parsed.targetIdentity,
                    name = cleanName,
                )
                attachRemoteTarget(server.id, target) != null
            } else {
                openNewShell(server.id) != null
            }
        }
        if (questionPush != null) {
            openQuestionPanelForPush(questionPush)
        }
        return routed
    }

    // --- Wave 11: New Session, Connected Summary, OpenSSH Import, Voice Preview, Image Annotator, Herdr Helpers & hc History ---

    fun openNewSessionSheet(initialServerId: String? = null) {
        _state.update {
            it.copy(
                isNewSessionSheetOpen = true,
                newSessionInitialServerId = initialServerId,
            )
        }
    }

    fun dismissNewSessionSheet() {
        _state.update {
            it.copy(
                isNewSessionSheetOpen = false,
                newSessionInitialServerId = null,
            )
        }
    }

    fun recentNewSessionDirectories(): List<String> = synchronized(recentDirectoriesLock) {
        recentDirectories.toList()
    }

    suspend fun startNewSession(
        draft: NewSessionDraft,
        authMode: AuthMode = AuthMode.INTERACTIVE,
    ): String? {
        dismissNewSessionSheet()
        val trimmedDir = draft.directory.trim()
        if (trimmedDir.isNotEmpty()) {
            synchronized(recentDirectoriesLock) {
                recentDirectories.remove(trimmedDir)
                recentDirectories.addFirst(trimmedDir)
                while (recentDirectories.size > MAX_RECENT_DIRECTORIES) {
                    recentDirectories.removeLast()
                }
            }
        }
        val tabId = openNewShell(draft.serverId, authMode = authMode) ?: return null
        val customTitle = SessionTitleSanitizer.sanitize(draft.title)
        if (customTitle != null) {
            commitRename(RenameTarget.OpenSession(tabId), customTitle)
        }
        val discovery = discoveries[draft.serverId]
        val platform = if (discovery?.capabilities?.supportsPosix == true) null
            else discovery?.platform ?: serverPlatformStore.read(draft.serverId)
        val launchCommand = buildNewSessionCommand(draft, platform, discovery?.capabilities?.windowsCmdShell == true)
        if (launchCommand.isNotBlank()) {
            sendBytesToSession(tabId, "$launchCommand\r".toByteArray(Charsets.UTF_8))
        }
        return tabId
    }

    fun dismissConnectedSummary() {
        _state.update { it.copy(connectedSummaryServer = null) }
    }

    suspend fun openTerminalFromConnectedSummary(): String? {
        val server = _state.value.connectedSummaryServer ?: return null
        dismissConnectedSummary()
        return openNewShell(server.id, authMode = AuthMode.INTERACTIVE)
    }

    suspend fun enablePushFromConnectedSummary(): Boolean {
        val server = _state.value.connectedSummaryServer ?: return false
        return registerServerPushViaSsh(server.id)
    }

    fun openOpenSshImportSheet(initialText: String = "") {
        _state.update {
            it.copy(
                isOpenSshImportOpen = true,
                openSshImportInitialText = initialText,
            )
        }
    }

    fun updateOpenSshImportText(text: String) {
        _state.update {
            if (!it.isOpenSshImportOpen) it else it.copy(openSshImportInitialText = text)
        }
    }

    fun dismissOpenSshImportSheet() {
        _state.update {
            it.copy(
                isOpenSshImportOpen = false,
                openSshImportInitialText = "",
            )
        }
    }

    suspend fun importOpenSshHosts(hosts: List<OpenSshParsedHost>): List<ServerProfile> {
        if (hosts.isEmpty()) {
            dismissOpenSshImportSheet()
            return emptyList()
        }
        val drafts = hosts.toServerProfileDrafts()
        val imported = serverRepository.addNewAliases(drafts)
        onboardingController.retryPairing()
        _state.update {
            it.copy(
                isOpenSshImportOpen = false,
                openSshImportInitialText = "",
                destination = AppDestination.HOME,
                lastError = null,
            )
        }
        refreshDeviceSshKeys()
        refreshPushSetupState()
        refreshHomeInventory()
        return imported
    }

    fun presentVoicePreview(
        rawTranscript: String,
        rewrittenTranscript: String? = null,
    ) {
        val trimmed = rawTranscript.trim()
        if (trimmed.isEmpty()) return
        voiceRewriteJob?.cancel()
        voiceRewriteJob = null
        val targetTabId = _state.value.activeTabId
        voicePreviewTargetTabId = targetTabId

        val cleanRewritten = rewrittenTranscript?.trim()?.takeIf { it.isNotEmpty() }
        if (cleanRewritten != null) {
            _state.update {
                it.copy(
                    voicePreviewState = VoicePreviewState(
                        rawTranscript = trimmed,
                        rewrittenTranscript = cleanRewritten,
                        useRewritten = true,
                        isRewriting = false,
                    ),
                )
            }
            return
        }

        val settings = settingsController.state.value.settings
        val rewriter = onVoiceCloudRewrite
        if (settings.voiceProviderMode == VoiceProviderMode.CLOUD_WHISPER && settings.voiceCloudConfig.rewriteEnabled && rewriter != null) {
            _state.update {
                it.copy(
                    voicePreviewState = VoicePreviewState(
                        rawTranscript = trimmed,
                        isRewriting = true,
                    ),
                )
            }
            voiceRewriteJob = scope.launch(ioDispatcher) {
                val apiKey = runCatching {
                    secretVault.getSecretString(AppSettingsStore.VOICE_CLOUD_API_KEY_SECRET_ID)
                }.getOrNull()
                val rewritten = try {
                    rewriter(trimmed, settings.voiceCloudConfig, apiKey)?.trim()?.takeIf { it.isNotEmpty() }
                } catch (ce: CancellationException) {
                    throw ce
                } catch (_: Throwable) {
                    null
                }
                _state.update { current ->
                    val active = current.voicePreviewState ?: return@update current
                    if (active.rawTranscript != trimmed) return@update current
                    current.copy(
                        voicePreviewState = active.copy(
                            rewrittenTranscript = rewritten,
                            useRewritten = rewritten != null,
                            isRewriting = false,
                        ),
                    )
                }
            }
        } else {
            _state.update {
                it.copy(
                    voicePreviewState = VoicePreviewState(rawTranscript = trimmed),
                )
            }
        }
    }

    fun setVoicePreviewUseRewritten(useRewritten: Boolean) {
        _state.update { current ->
            val active = current.voicePreviewState ?: return@update current
            current.copy(
                voicePreviewState = active.copy(
                    useRewritten = useRewritten && active.rewrittenTranscript != null,
                ),
            )
        }
    }

    fun confirmVoicePreview(text: String): Boolean {
        voiceRewriteJob?.cancel()
        voiceRewriteJob = null
        val targetTab = voicePreviewTargetTabId
        voicePreviewTargetTabId = null
        _state.update { it.copy(voicePreviewState = null) }
        val payload = text.trim()
        if (payload.isEmpty()) return false
        val bytes = payload.toByteArray(Charsets.UTF_8)
        if (targetTab != null && _state.value.activeTabId == targetTab) {
            return sendBytesToSession(targetTab, bytes)
        }
        val activeId = _state.value.activeTabId ?: return false
        return sendBytesToSession(activeId, bytes)
    }

    fun dismissVoicePreview() {
        voiceRewriteJob?.cancel()
        voiceRewriteJob = null
        voicePreviewTargetTabId = null
        _state.update { it.copy(voicePreviewState = null) }
    }

    fun openImageAnnotator(attachment: PendingImageAttachment) {
        _state.update { it.copy(pendingImageAttachment = attachment) }
    }

    fun dismissImageAnnotator() {
        _state.update { it.copy(pendingImageAttachment = null) }
    }

    fun submitAnnotatedImage(
        strokes: List<ImageAnnotationStroke>,
        crop: ImageCropRect?,
        quality: AttachmentQualityPreset,
        stamp: String = clock.nowMillis().toString(),
    ): AttachmentUploadBatch? {
        val pending = _state.value.pendingImageAttachment ?: return null
        _state.update { it.copy(pendingImageAttachment = null) }

        val source = pending.bitmap ?: return null
        if (_state.value.activeRemoteServerId != pending.targetServerId ||
            _state.value.activeTabId != pending.targetTabId
        ) return null
        val outBytes = try {
            ImageAnnotationRenderer.renderAndCompress(
                source = source,
                strokes = strokes,
                crop = crop,
                quality = quality,
            )
        } catch (_: RuntimeException) {
            return null
        }
        val baseName = pending.fileName.substringBeforeLast('.').ifBlank { "attachment" }
        val (outName, outMime) = if (quality == AttachmentQualityPreset.ORIGINAL) {
            "$baseName.png" to "image/png"
        } else {
            "$baseName.jpg" to "image/jpeg"
        }
        return startAttachmentUpload(
            items = listOf(
                AttachmentUploadItem(
                    name = AppFilesGitBridge.sanitizeUploadFileName(outName),
                    bytes = outBytes,
                    mimeType = outMime,
                ),
            ),
            stamp = stamp,
            targetServerId = pending.targetServerId,
            targetTabId = pending.targetTabId,
        )
    }

    fun openHerdrHelpersSheet() {
        val nodes = buildHerdrHelperNodes()
        _state.update {
            it.copy(
                isHerdrHelpersSheetOpen = true,
                herdrHelperNodes = nodes,
            )
        }
    }

    fun closeHerdrHelpersSheet() {
        _state.update { it.copy(isHerdrHelpersSheetOpen = false) }
    }

    suspend fun jumpToHerdrHelper(node: HerdrHelperNode): Boolean {
        closeHerdrHelpersSheet()
        return navigateToHelperNode(node.id)
    }

    suspend fun sendMessageToHerdrHelper(node: HerdrHelperNode, message: String): Boolean {
        val clean = message.trim()
        if (clean.isEmpty()) return false
        val serverId = _state.value.activeRemoteServerId ?: return false
        val server = serverRepository.get(serverId) ?: return false
        val targetArg = node.address.trim().ifEmpty { node.id }
        val platform = discoveries[serverId]?.platform ?: serverPlatformStore.read(serverId)
        val cmd = if (platform == ServerPlatform.WINDOWS) {
            "hc send ${RemoteShellPlatform.psQuote(targetArg)} ${RemoteShellPlatform.psQuote(clean)}"
        } else {
            "hc send ${RemoteShellPlatform.shQuote(targetArg)} ${RemoteShellPlatform.shQuote(clean)}"
        }
        var lease: ServiceLease? = null
        return try {
            val config = buildConnectConfig(server, AuthMode.INTERACTIVE)
            lease = serviceLeasePool.acquire(config)
            lease.session.exec(cmd, timeoutMs = REMOTE_HOME_EXEC_TIMEOUT_MS).exitCode == 0
        } catch (ce: CancellationException) {
            throw ce
        } catch (_: Throwable) {
            false
        } finally {
            runCatching { lease?.close() }
        }
    }

    fun openHcHistorySheet(
        initialChunk: String? = null,
        hasMore: Boolean = false,
    ) {
        val raw = initialChunk
            ?: activeSessionHandle()?.readPreviewLines(maxLines = 200)?.joinToString("\n").orEmpty()
        val parsed = parseHcHistoryChunk(raw)
        hcHistoryNextPageOffset = raw.lineSequence().count().coerceIn(HC_HISTORY_PAGE_LINES, HC_HISTORY_MAX_LINES)
        _state.update {
            it.copy(
                isHcHistorySheetOpen = true,
                hcHistoryEntries = parsed,
                hcHistoryHasMore = hasMore,
                hcHistoryIsLoadingOlder = false,
            )
        }
    }

    suspend fun openHcHistorySheetForActiveSession() {
        val activeRecord = activeOpenSessionRecord()
        val serverId = _state.value.activeRemoteServerId
        val target = activeRecord?.target
        if (serverId != null && target?.provider == SessionProvider.HC) {
            val fetched = fetchRemoteHcHistoryChunk(serverId = serverId, address = target.name, tailLines = HC_HISTORY_PAGE_LINES)
            if (!fetched.isNullOrBlank()) {
                val parsed = parseHcHistoryChunk(fetched)
                if (parsed.isNotEmpty() || fetched.lineSequence().count() >= HC_HISTORY_PAGE_LINES) {
                    hcHistoryNextPageOffset = HC_HISTORY_PAGE_LINES
                    _state.update {
                        it.copy(
                            isHcHistorySheetOpen = true,
                            hcHistoryEntries = parsed,
                            hcHistoryHasMore = fetched.lineSequence().count() >= HC_HISTORY_PAGE_LINES,
                            hcHistoryIsLoadingOlder = false,
                        )
                    }
                    return
                }
            }
        }
        openHcHistorySheet(initialChunk = null, hasMore = false)
    }

    fun appendOlderHcHistoryChunk(
        rawChunk: String,
        hasMore: Boolean = false,
    ) {
        val older = parseHcHistoryChunk(rawChunk)
        _state.update { current ->
            val existingIds = current.hcHistoryEntries.map { it.id }.toHashSet()
            val merged = current.hcHistoryEntries + older.filter { it.id !in existingIds }
            current.copy(
                hcHistoryEntries = merged,
                hcHistoryHasMore = hasMore,
                hcHistoryIsLoadingOlder = false,
            )
        }
    }

    suspend fun loadOlderHcHistoryPage() {
        if (_state.value.hcHistoryIsLoadingOlder || !_state.value.hcHistoryHasMore) return
        val serverId = _state.value.activeRemoteServerId
        val target = activeOpenSessionRecord()?.target
        if (serverId == null || target?.provider != SessionProvider.HC) {
            _state.update { it.copy(hcHistoryHasMore = false, hcHistoryIsLoadingOlder = false) }
            return
        }
        _state.update { it.copy(hcHistoryIsLoadingOlder = true) }
        val nextTail = (hcHistoryNextPageOffset + HC_HISTORY_PAGE_LINES).coerceAtMost(HC_HISTORY_MAX_LINES)
        val fetched = fetchRemoteHcHistoryChunk(serverId = serverId, address = target.name, tailLines = nextTail)
        if (fetched.isNullOrBlank()) {
            _state.update { it.copy(hcHistoryHasMore = false, hcHistoryIsLoadingOlder = false) }
            return
        }
        hcHistoryNextPageOffset = nextTail
        _state.update { current ->
            val page = mergeHcHistoryPage(current.hcHistoryEntries, fetched, nextTail)
            current.copy(
                hcHistoryEntries = page.entries,
                hcHistoryHasMore = page.hasMore,
                hcHistoryIsLoadingOlder = false,
            )
        }
    }

    fun closeHcHistorySheet() {
        _state.update {
            it.copy(
                isHcHistorySheetOpen = false,
                hcHistoryIsLoadingOlder = false,
            )
        }
    }

    private suspend fun fetchRemoteHcHistoryChunk(
        serverId: String,
        address: String,
        tailLines: Int,
    ): String? {
        val server = serverRepository.get(serverId) ?: return null
        val platform = discoveries[serverId]?.platform ?: serverPlatformStore.read(serverId)
        val cmd = if (platform == ServerPlatform.WINDOWS) {
            val script = "hc read ${RemoteShellPlatform.psQuote(address)} --lines $tailLines"
            if (discoveries[serverId]?.capabilities?.windowsCmdShell == true) RemoteShellPlatform.powerShellCommand(script)
            else script
        } else {
            "hc read ${RemoteShellPlatform.shQuote(address)} --lines $tailLines"
        }
        var lease: ServiceLease? = null
        return try {
            val config = buildConnectConfig(server, AuthMode.INTERACTIVE)
            lease = serviceLeasePool.acquire(config)
            val res = lease.session.exec(cmd, timeoutMs = REMOTE_HOME_EXEC_TIMEOUT_MS)
            if (res.exitCode == 0) res.stdout.toString(Charsets.UTF_8) else null
        } catch (ce: CancellationException) {
            throw ce
        } catch (_: Throwable) {
            null
        } finally {
            runCatching { lease?.close() }
        }
    }

    private fun buildHerdrHelperNodes(): List<HerdrHelperNode> {
        val activeRecord = activeOpenSessionRecord()
        val machines = homeController.state.value.snapshot.machines
        val snapshotsMap = _state.value.snapshots

        fun mapState(activity: String?, isFinished: Boolean): SessionState =
            when (activity?.trim()?.lowercase()) {
                "blocked", "question", "approval", "attention", "needs_you", "approval_required" -> SessionState.NEEDS_YOU
                "working", "running", "task_started" -> SessionState.WORKING
                "error", "failed" -> SessionState.ERROR
                "done", "completed", "task_complete" -> SessionState.DONE
                else -> if (isFinished) SessionState.DONE else SessionState.IDLE
            }

        fun toNode(conv: TreeConversation, parentNodeId: String?): HerdrHelperNode {
            val id = AppFilesGitBridge.nodeIdentifier(conv)
            val preview = conv.openSessionId
                ?.let { openId ->
                    snapshotsMap[openId]?.previewLines?.joinToString("\n")?.takeIf { it.isNotBlank() }
                        ?: tabs[openId]?.handle?.readPreviewLines(12)?.joinToString("\n")?.takeIf { it.isNotBlank() }
                }
            return HerdrHelperNode(
                id = id,
                name = conv.title,
                address = conv.target?.name ?: conv.id,
                parentId = parentNodeId,
                status = mapState(conv.activity, conv.isFinished),
                role = conv.agent,
                lastMessage = conv.message?.takeIf { it.isNotBlank() },
                transcriptPreview = preview,
                updatedAtMs = conv.updatedAtMs ?: 0L,
            )
        }

        val loc = AppFilesGitBridge.findHelperTreeLocation(activeRecord, machines)
        if (loc != null) {
            val root = loc.parent ?: loc.conversation
            val rootId = AppFilesGitBridge.nodeIdentifier(root)
            return buildList {
                add(toNode(root, parentNodeId = null))
                for (helper in root.helpers) {
                    add(toNode(helper, parentNodeId = rootId))
                }
            }
        }
        val activeServerId = _state.value.activeRemoteServerId ?: return emptyList()
        return buildList {
            for (machine in machines) {
                if (machine.serverId != activeServerId) continue
                for (group in machine.groups) {
                    for (conv in group.conversations) {
                        if (!conv.hasHelpers) continue
                        val rootId = AppFilesGitBridge.nodeIdentifier(conv)
                        add(toNode(conv, parentNodeId = null))
                        for (helper in conv.helpers) {
                            add(toNode(helper, parentNodeId = rootId))
                        }
                    }
                }
            }
        }
    }

    internal fun injectDiscoveryForTesting(serverId: String, discovery: RemoteDiscoveryResult) {
        discoveries[serverId] = discovery
        connectedServerIds.add(serverId)
    }

    private suspend fun navigateToTreeConversation(conv: TreeConversation): Boolean {
        val openId = conv.openSessionId
        if (openId != null && tabs.containsKey(openId)) {
            return switchToTab(openId)
        }
        val target = conv.target ?: return false
        return attachRemoteTarget(conv.serverId, target) != null
    }

    private fun activeOpenSessionRecord() =
        _state.value.activeTabId?.let { id ->
            _state.value.openRegistry.sessions.firstOrNull { it.id == id }
        }

    private fun notifyPresenceChanged() {
        val listener = onPresenceChanged ?: return
        val currentState = _state.value
        if (!isForeground) {
            listener(false, null, null, null, null, clock.nowMillis())
            return
        }
        if (currentState.destination != AppDestination.TERMINAL ||
            currentState.activeM4aSheet != ActiveM4aSheet.NONE
        ) {
            listener(true, null, null, null, null, clock.nowMillis())
            return
        }
        val activeRecord = activeOpenSessionRecord()
        if (activeRecord == null || activeRecord.serverId == LOCAL_SANDBOX_SERVER_ID) {
            listener(true, null, null, null, null, clock.nowMillis())
            return
        }
        val targetIdentity = activeRecord.target?.canonicalIdentity ?: activeRecord.id
        listener(
            true,
            activeRecord.serverId,
            targetIdentity,
            activeRecord.target?.name,
            null,
            clock.nowMillis(),
        )
    }

    fun activeSessionHandle(): TerminalSessionHandle? =
        _state.value.activeTabId?.let { tabs[it]?.handle }

    fun release() {
        isReleased = true
        dismissTofuPrompt()
        dismissVoicePreview()
        dismissImageAnnotator()
        closeHerdrHelpersSheet()
        closeHcHistorySheet()
        dismissNewSessionSheet()
        dismissConnectedSummary()
        dismissOpenSshImportSheet()
        closeM4aSheet()
        cancelActiveUpload(UploadCancelReason.DISPOSED)
        activeUploadJob?.cancel()
        activeUploadJob = null
        activeUploadStateJob?.cancel()
        activeUploadStateJob = null
        closeRemoteScreen()
        silentReattachJob?.cancel()
        silentReattachJob = null
        discoveryJobs.values.forEach { it.cancel() }
        discoveryJobs.clear()
        tabs.values.forEach { tab ->
            tab.outputJob?.cancel()
            tab.moshBridge?.close()
            tab.transport?.close()
            tab.lease?.close()
            tab.handle.close()
        }
        tabs.clear()
        serverLeases.values.forEach { runCatching { it.close() } }
        serverLeases.clear()
        connectedServerIds.clear()
        connectingServerIds.clear()
    }

    suspend fun refreshHomeInventory() {
        val servers = serverRepository.list()
        val platforms = serverPlatformStore.readAll()
        val customTitles = sessionCustomTitleStore.readAll()
        val pins = homePinStore.list()
        val registry = _state.value.openRegistry
        val snapshots = _state.value.snapshots

        val effectiveDiscoveries = LinkedHashMap<String, RemoteDiscoveryResult>()
        for (server in servers) {
            val cached = discoveries[server.id]
            if (cached != null) {
                effectiveDiscoveries[server.id] = cached
            } else {
                val savedPlatform = platforms[server.id]
                if (savedPlatform != null) {
                    effectiveDiscoveries[server.id] = RemoteDiscoveryResult(
                        serverId = server.id,
                        platform = savedPlatform,
                        capabilities = net.potafree.shinphony.core.sessions.RemoteShellCapabilities(
                            usesPowerShell = savedPlatform == ServerPlatform.WINDOWS,
                            supportsPosix = savedPlatform != ServerPlatform.WINDOWS,
                            platform = savedPlatform,
                        ),
                        targets = emptyList(),
                    )
                }
            }
        }

        val snapshotTimestamps = snapshots.mapValues { it.value.capturedAtMs }
        val builtSnapshot = HomeInventoryBuilder.build(
            servers = servers,
            discoveries = effectiveDiscoveries,
            openSessions = registry.sessions,
            customTitles = customTitles,
            pins = pins,
            connectedServerIds = connectedServerIds.toSet(),
            connectingServerIds = connectingServerIds.toSet(),
            snapshotTimestampsMs = snapshotTimestamps,
            serverErrors = serverErrors.toMap(),
        )
        val offlineSnapshots = relayOfflineInventoryRepository.loadAll()
        val homeSnapshot = mergeOfflineRelayInventory(
            base = builtSnapshot,
            servers = servers,
            connectedServerIds = connectedServerIds.toSet(),
            offlineSnapshots = offlineSnapshots,
        )

        val discoveredTargets = effectiveDiscoveries.flatMap { (serverId, result) ->
            toDiscoveredTargets(serverId, result)
        }
        val serverNameById = servers.associate { it.id to it.name }
        val peers = registry.sessions.map { rec ->
            val tabRuntime = tabs[rec.id]
            val card = homeSnapshot.continueWorking.firstOrNull { it.openSessionId == rec.id }
            QuickSwitcherPeer(
                id = rec.id,
                title = rec.title,
                hostName = serverNameById[rec.serverId] ?: rec.serverId,
                isCurrent = rec.id == registry.activeId,
                isConnected = rec.serverId == LOCAL_SANDBOX_SERVER_ID || rec.serverId in connectedServerIds,
                needsYou = card?.activity in setOf("blocked", "question", "approval"),
                harness = card?.agent,
                address = rec.target?.name,
                lastFocusedMs = tabRuntime?.lastFocusedMs ?: 0L,
            )
        }
        val thumbnails = snapshots.mapValues { (_, snap) ->
            HomeSnapshotThumbnail(
                capturedAtMs = snap.capturedAtMs,
                previewLines = snap.previewLines,
                bitmap = snap.bitmap,
            )
        }

        homeController.updateInventory(
            snapshot = homeSnapshot,
            openSessions = registry.sessions,
            discoveredTargets = discoveredTargets,
            customTitles = customTitles,
            peers = peers,
            activePeerId = registry.activeId,
            nowMs = clock.nowMillis(),
            thumbnails = thumbnails,
        )

        val activeRecord = activeOpenSessionRecord()
        val nextHelperPeek = AppFilesGitBridge.buildHelperTreePeekState(
            activeSession = activeRecord,
            machines = homeSnapshot.machines,
            expanded = helperTreeExpanded,
        )
        _state.update { it.copy(helperTreePeek = nextHelperPeek) }
        refreshNeedsYouCapsule(homeSnapshot)
        onInventoryChanged?.invoke(homeSnapshot, clock.nowMillis())
    }

    private fun mergeOfflineRelayInventory(
        base: HomeInventorySnapshot,
        servers: List<ServerProfile>,
        connectedServerIds: Set<String>,
        offlineSnapshots: Map<String, RelayOfflineInventorySnapshot>,
    ): HomeInventorySnapshot {
        if (offlineSnapshots.isEmpty()) return base
        val serverNameById = servers.associate { it.id to it.name }
        val needsYouExtra = mutableListOf<HomeSessionCard>()
        val workingExtra = mutableListOf<HomeSessionCard>()
        val continueExtra = mutableListOf<HomeSessionCard>()
        val existingIds = (base.needsYou + base.working + base.continueWorking)
            .map { "${it.serverId}:${it.id}" }
            .toHashSet()
        val needsYouStates = setOf("blocked", "question", "approval", "attention", "needs_you")
        val workingStates = setOf("working", "running")

        for ((serverId, snap) in offlineSnapshots) {
            if (serverId in connectedServerIds) continue
            val serverName = serverNameById[serverId] ?: serverId
            for (item in snap.items) {
                val cardId = "push:${item.sessionKey}"
                val dedupKey = "$serverId:$cardId"
                if (dedupKey in existingIds) continue
                existingIds.add(dedupKey)
                val normalizedState = item.state.trim().lowercase()
                val card = HomeSessionCard(
                    id = cardId,
                    serverId = serverId,
                    serverName = serverName,
                    title = item.title.ifBlank { item.sessionKey },
                    rawTitle = item.title.ifBlank { item.sessionKey },
                    activity = normalizedState,
                    message = item.summary.takeIf { it.isNotBlank() },
                    updatedAtMs = item.updatedAtEpochMs.takeIf { it > 0L } ?: snap.capturedAtEpochMs,
                    isOpen = false,
                    isConnected = false,
                    isFinished = normalizedState in setOf("done", "completed", "finished"),
                    isPushOnly = true,
                )
                if (normalizedState in needsYouStates) {
                    needsYouExtra += card
                } else if (normalizedState in workingStates) {
                    workingExtra += card
                }
                if (!card.isFinished) {
                    continueExtra += card
                }
            }
        }
        if (needsYouExtra.isEmpty() && workingExtra.isEmpty() && continueExtra.isEmpty()) {
            return base
        }
        return base.copy(
            needsYou = (base.needsYou + needsYouExtra).sortedByDescending { it.updatedAtMs ?: 0L },
            working = (base.working + workingExtra).sortedByDescending { it.updatedAtMs ?: 0L },
            continueWorking = (base.continueWorking + continueExtra).sortedByDescending { it.updatedAtMs ?: 0L },
        )
    }

    private suspend fun openRemoteTabInternal(
        server: ServerProfile,
        target: SessionTarget?,
        authMode: AuthMode,
    ): String? {
        var createdHandle: TerminalSessionHandle? = null
        return try {
            val config = buildConnectConfig(server, authMode)
            val (cols, rows) = terminalRuntime.currentGridSize()
            val sessionId = sessionIdGenerator()
            val handle = terminalRuntime.createSession(sessionId, isSandbox = false)
            createdHandle = handle
            val platform = discoveries[server.id]?.platform ?: serverPlatformStore.read(server.id)
            val attachCommand = target?.let { buildAttachCommandForPlatform(it, platform) }

            val preferMosh = settingsController.state.value.settings.preferMosh
            val shouldAttemptMosh = moshBootstrapEnabled &&
                preferMosh &&
                (platform == null || platform == ServerPlatform.UNKNOWN || MoshTerminalBridge.isPosixPlatform(platform)) &&
                server.jumpChain.isEmpty()

            val moshBridge = if (shouldAttemptMosh) {
                val bootstrapLease = serviceLeasePool.acquire(config)
                try {
                    val effectiveFactory: (MoshEndpoint, (MoshHostOp) -> Unit) -> MoshSession =
                        moshSessionFactory ?: { endpoint, onHostOutput ->
                            MoshSession(
                                endpoint = endpoint,
                                ioDispatcher = ioDispatcher,
                                onHostOutput = onHostOutput,
                            )
                        }
                    MoshTerminalBridge.bootstrap(
                        host = server.host,
                        sshSession = bootstrapLease.session,
                        terminalHandle = handle,
                        serverId = server.id,
                        sessionId = sessionId,
                        cols = cols,
                        rows = rows,
                        startupCommand = attachCommand,
                        handshakeTimeoutMs = moshHandshakeTimeoutMs,
                        sessionFactory = effectiveFactory,
                    )
                } finally {
                    // Release bootstrap control lease immediately; interactive PTY fallback opens
                    // its own dedicated SshSession so libssh2 never contends on a shared socket.
                    runCatching { bootstrapLease.close() }
                }
            } else {
                null
            }

            val tabRuntime = if (moshBridge != null) {
                val moshStateJob = scope.launch {
                    moshBridge.session.state.collect { moshState ->
                        if (moshState == MoshSessionState.FAILED) {
                            handleMoshSessionFailed(sessionId, moshBridge)
                        }
                    }
                }
                TabRuntime(
                    sessionId = sessionId,
                    serverId = server.id,
                    isSandbox = false,
                    handle = handle,
                    lease = null,
                    transport = null,
                    moshBridge = moshBridge,
                    outputJob = moshStateJob,
                    lastFocusedMs = clock.nowMillis(),
                )
            } else {
                val ptyLease = acquireDedicatedSessionLease(config)
                val channel = try {
                    ptyLease.session.openShell(cols = cols, rows = rows)
                } catch (t: Throwable) {
                    runCatching { ptyLease.close() }
                    throw t
                }
                val transport = SshTerminalTransport(channel = channel, readDispatcher = ioDispatcher)
                val outputJob = launchSshOutputLoop(
                    sessionId = sessionId,
                    handle = handle,
                    transport = transport,
                )
                transport.start(scope)

                attachCommand?.let { cmd ->
                    runCatching { transport.send("$cmd\r".toByteArray(Charsets.UTF_8)) }
                }

                TabRuntime(
                    sessionId = sessionId,
                    serverId = server.id,
                    isSandbox = false,
                    handle = handle,
                    lease = ptyLease,
                    transport = transport,
                    moshBridge = null,
                    outputJob = outputJob,
                    lastFocusedMs = clock.nowMillis(),
                )
            }

            val previousId = _state.value.activeTabId
            if (previousId != null && previousId != sessionId) {
                captureSessionSnapshot(previousId)
            }

            tabs[sessionId] = tabRuntime
            createdHandle = null

            val savedCustomTitle = target?.let { sessionCustomTitleStore.get(server.id, it) }
            val nowIso = Instant.ofEpochMilli(clock.nowMillis()).toString()
            val nextRegistry = OpenSessionRegistry.openOrFocus(
                state = _state.value.openRegistry,
                sessionId = sessionId,
                serverId = server.id,
                target = target,
                customTitle = savedCustomTitle,
                serverName = server.name,
                focus = true,
                nowIso = nowIso,
            )
            val activeRecord = nextRegistry.sessions.first { it.id == sessionId }

            terminalRuntime.attachSession(handle)
            terminalRuntime.setPaused(false)
            terminalWorkspaceController.setSessionTitle(activeRecord.title)

            _state.update {
                it.copy(
                    destination = AppDestination.TERMINAL,
                    openRegistry = nextRegistry,
                    activeTabId = sessionId,
                    activeTabTitle = activeRecord.title,
                    connectedSummaryServer = null,
                    isSurfacePaused = false,
                    lastError = null,
                )
            }
            notifyPresenceChanged()
            refreshHomeInventory()
            sessionId
        } catch (ce: CancellationException) {
            runCatching { createdHandle?.close() }
            throw ce
        } catch (t: Throwable) {
            runCatching { createdHandle?.close() }
            serverErrors[server.id] = t.message ?: t::class.simpleName.orEmpty()
            _state.update { it.copy(lastError = serverErrors[server.id]) }
            refreshHomeInventory()
            null
        }
    }

    private fun launchSshOutputLoop(
        sessionId: String,
        handle: TerminalSessionHandle,
        transport: SshTerminalTransport,
    ): Job = scope.launch(ioDispatcher, start = CoroutineStart.UNDISPATCHED) {
        val ptyReplies = Channel<ByteArray>(
            capacity = PTY_RESPONSE_CHANNEL_CAPACITY,
            onBufferOverflow = BufferOverflow.DROP_OLDEST,
        )
        val replyWriter = launch(ioDispatcher, start = CoroutineStart.UNDISPATCHED) {
            for (reply in ptyReplies) {
                if (transport.state.value == TerminalTransportState.CLOSED) continue
                try {
                    transport.send(reply)
                } catch (ce: CancellationException) {
                    throw ce
                } catch (_: Throwable) {
                    // Remote SSH channel/session closed or disconnected; swallow cleanly.
                }
            }
        }
        try {
            transport.output.collect { chunk ->
                extractOsc7Directory(chunk)?.let { cwd ->
                    tabs[sessionId]?.lastOsc7Cwd = cwd
                }
                handle.writeOutput(chunk)
                val reply = runCatching { handle.drainPtyResponses() }.getOrNull()
                if (reply != null && reply.isNotEmpty() &&
                    transport.state.value != TerminalTransportState.CLOSED
                ) {
                    ptyReplies.trySend(reply)
                }
            }
        } finally {
            ptyReplies.close()
            replyWriter.cancel()
        }
    }

    private fun handleMoshSessionFailed(sessionId: String, failedBridge: MoshTerminalBridge) {
        val tab = tabs[sessionId] ?: return
        if (tab.moshBridge !== failedBridge) return
        tab.moshBridge = null
        tab.outputJob?.cancel()
        tab.outputJob = null
        runCatching { failedBridge.close() }
        // Clear stale Mosh bridge so subsequent network transitions or foreground return
        // recover the tab cleanly instead of silently dropping keystrokes into a failed session.
        if (_state.value.networkState.isOnline && graceCoordinator.phase.value == BackgroundGracePhase.FOREGROUND) {
            triggerSilentForegroundReattach()
        }
    }

    private suspend fun handleHomeRouteAction(action: HomeRouteAction) {
        when (action) {
            is HomeRouteAction.FocusOpenSession -> switchToTab(action.sessionId)
            is HomeRouteAction.AttachTarget -> attachRemoteTarget(action.serverId, action.target)
            is HomeRouteAction.OpenServer -> openNewShell(action.serverId)
            HomeRouteAction.None -> Unit
        }
    }

    private suspend fun handleServerInvalidated(event: ServerInvalidationEvent) {
        val serverId = when (event) {
            is ServerInvalidationEvent.EndpointChanged -> event.serverId
            is ServerInvalidationEvent.Deleted -> event.serverId
        }
        detachAndCloseServerResources(serverId, removeOpenTabs = true)
        serviceLeasePool.evict(serverId)
        onServerInvalidatedExternal?.invoke(serverId)
        refreshHomeInventory()
    }

    private fun detachAndCloseServerResources(serverId: String, removeOpenTabs: Boolean = false) {
        if (_state.value.activeScreenServerId == serverId) {
            closeRemoteScreen()
        }
        if (_state.value.activeM4aServerId == serverId) {
            closeM4aSheet()
        }
        if (activeUploadServerId == serverId) {
            cancelActiveUpload(UploadCancelReason.TARGET_CHANGED)
        }
        discoveryJobs.remove(serverId)?.cancel()
        discoveries.remove(serverId)
        connectedServerIds.remove(serverId)
        connectingServerIds.remove(serverId)
        serverErrors.remove(serverId)
        serverLeases.remove(serverId)?.let { runCatching { it.close() } }
        val affectedTabIds = tabs.values.filter { it.serverId == serverId }.map { it.sessionId }
        affectedTabIds.forEach { tabId ->
            val tab = if (removeOpenTabs) tabs.remove(tabId) else tabs[tabId]
            if (tab != null) {
                tab.outputJob?.cancel()
                tab.outputJob = null
                tab.moshBridge?.close()
                tab.moshBridge = null
                tab.transport?.close()
                tab.transport = null
                tab.lease?.close()
                tab.lease = null
                if (removeOpenTabs) {
                    tab.handle.close()
                }
            }
            if (removeOpenTabs) {
                terminalRuntime.evictSnapshot(tabId)
            }
        }
        if (removeOpenTabs && affectedTabIds.isNotEmpty()) {
            var nextRegistry = _state.value.openRegistry
            for (tabId in affectedTabIds) {
                nextRegistry = OpenSessionRegistry.close(nextRegistry, tabId)
            }
            val nextActiveId = nextRegistry.activeId
            val nextActiveRuntime = nextActiveId?.let { tabs[it] }
            val nextActiveRecord = nextActiveId?.let { id -> nextRegistry.sessions.firstOrNull { it.id == id } }
            if (nextActiveRuntime != null && nextActiveRecord != null) {
                terminalRuntime.attachSession(nextActiveRuntime.handle)
                terminalWorkspaceController.setSessionTitle(nextActiveRecord.title)
            } else {
                terminalRuntime.attachSession(null)
                terminalRuntime.setPaused(true)
            }
            val nextDest = if (_state.value.destination == AppDestination.TERMINAL && nextActiveRuntime == null) {
                AppDestination.HOME
            } else {
                _state.value.destination
            }
            _state.update {
                it.copy(
                    destination = nextDest,
                    openRegistry = nextRegistry,
                    activeTabId = nextActiveId,
                    activeTabTitle = nextActiveRecord?.title.orEmpty(),
                    isSurfacePaused = nextDest != AppDestination.TERMINAL,
                    snapshots = it.snapshots - affectedTabIds.toSet(),
                )
            }
        }
    }

    private fun shedForegroundWorkImmediately() {
        terminalRuntime.setPaused(true)
        onScreenBackgroundPaused()
        discoveryJobs.values.forEach { it.cancel() }
        discoveryJobs.clear()
        silentReattachJob?.cancel()
        silentReattachJob = null
    }

    private fun disconnectAllSshLeasesImmediate() {
        if (_activeScreenController.value != null) {
            closeRemoteScreen()
        }
        closeM4aSheet()
        cancelActiveUpload(UploadCancelReason.DISPOSED)
        tabs.values.filter { !it.isSandbox }.forEach { tab ->
            tab.outputJob?.cancel()
            tab.outputJob = null
            tab.transport?.close()
            tab.transport = null
            tab.lease?.close()
            tab.lease = null
        }
        serverLeases.values.forEach { runCatching { it.close() } }
        serverLeases.clear()
        connectedServerIds.clear()
        connectingServerIds.clear()
        _state.update { it.copy(gracePhase = graceCoordinator.phase.value) }
        scope.launch(ioDispatcher) {
            serviceLeasePool.evictAll()
            refreshHomeInventory()
        }
    }

    private fun triggerSilentForegroundReattach() {
        val remoteServerIds = tabs.values
            .filter { !it.isSandbox }
            .map { it.serverId }
            .distinct()
        if (remoteServerIds.isEmpty()) return

        silentReattachJob?.cancel()
        silentReattachJob = scope.launch {
            for (serverId in remoteServerIds) {
                val ok = connectServer(serverId, authMode = AuthMode.SILENT)
                if (!ok) continue
                val server = serverRepository.get(serverId) ?: continue
                val serverTabs = tabs.values.filter {
                    it.serverId == serverId && !it.isSandbox && it.transport == null && it.moshBridge == null
                }
                for (tab in serverTabs) {
                    runCatching {
                        val config = buildConnectConfig(server, AuthMode.SILENT)
                        val lease = acquireDedicatedSessionLease(config)
                        val (cols, rows) = terminalRuntime.currentGridSize()
                        val channel = try {
                            lease.session.openShell(cols = cols, rows = rows)
                        } catch (t: Throwable) {
                            runCatching { lease.close() }
                            throw t
                        }
                        val transport = SshTerminalTransport(channel = channel, readDispatcher = ioDispatcher)
                        val outputJob = launchSshOutputLoop(
                            sessionId = tab.sessionId,
                            handle = tab.handle,
                            transport = transport,
                        )
                        transport.start(scope)
                        val openRecord = _state.value.openRegistry.sessions.firstOrNull { it.id == tab.sessionId }
                        val target = openRecord?.target
                        if (target != null) {
                            val platform = discoveries[serverId]?.platform ?: serverPlatformStore.read(serverId)
                            buildAttachCommandForPlatform(target, platform)?.let { cmd ->
                                runCatching { transport.send("$cmd\r".toByteArray(Charsets.UTF_8)) }
                            }
                        }
                        tab.lease = lease
                        tab.transport = transport
                        tab.outputJob = outputJob
                    }
                }
            }
            refreshHomeInventory()
        }
    }

    private fun captureActiveSessionSnapshot() {
        val activeId = _state.value.activeTabId ?: return
        captureSessionSnapshot(activeId)
    }

    private fun captureSessionSnapshot(sessionId: String) {
        val tab = tabs[sessionId] ?: return
        val fallbackLines = tab.handle.readPreviewLines(4)
        val now = clock.nowMillis()
        val optimisticThumb = HomeSnapshotThumbnail(
            capturedAtMs = now,
            previewLines = fallbackLines,
        )
        homeController.putThumbnail(sessionId, optimisticThumb)

        terminalRuntime.captureSnapshot(sessionId, tab.handle) { captured ->
            if (captured != null) {
                val effective = if (captured.previewLines.isEmpty() && fallbackLines.isNotEmpty()) {
                    captured.copy(previewLines = fallbackLines)
                } else {
                    captured
                }
                _state.update { current ->
                    val updated = LinkedHashMap(current.snapshots)
                    updated[sessionId] = effective
                    current.copy(snapshots = updated)
                }
                homeController.putThumbnail(
                    sessionId,
                    HomeSnapshotThumbnail(
                        capturedAtMs = effective.capturedAtMs,
                        previewLines = effective.previewLines,
                        bitmap = effective.bitmap,
                    ),
                )
            }
        }
    }

    private suspend fun awaitUnknownHostDecision(hostKey: SshHostKey): HostKeyDecision {
        val deferred = CompletableDeferred<HostKeyDecision>()
        val previous = synchronized(tofuLock) {
            val prev = pendingTofuDeferred
            pendingTofuDeferred = deferred
            prev
        }
        previous?.complete(HostKeyDecision.REJECT)
        _state.update { it.copy(pendingTofu = PendingTofuPrompt.UnknownHost(hostKey)) }
        return try {
            deferred.await()
        } finally {
            synchronized(tofuLock) {
                if (pendingTofuDeferred === deferred) {
                    pendingTofuDeferred = null
                }
            }
            _state.update { current ->
                if (current.pendingTofu is PendingTofuPrompt.UnknownHost &&
                    current.pendingTofu.hostKey == hostKey
                ) {
                    current.copy(pendingTofu = null)
                } else {
                    current
                }
            }
        }
    }

    private suspend fun buildConnectConfig(
        server: ServerProfile,
        authMode: AuthMode,
    ): SshConnectConfig {
        val auth = resolveAuthSpec(
            serverId = server.id,
            authMethod = server.authMethod,
            identityKeyId = server.identityKeyId,
            hardwareKeyPolicy = server.hardwareKeyPolicy,
            authMode = authMode,
        )
        val jumpConfigs = server.jumpChain.mapNotNull { jump ->
            val linked = jump.linkedServerId?.let { serverRepository.get(it) }
            val jumpServerId = linked?.id ?: jump.id
            val jumpHost = linked?.host ?: jump.host
            val jumpPort = linked?.port ?: jump.port
            val jumpUser = linked?.username ?: jump.username ?: server.username
            val jumpMethod = linked?.authMethod ?: jump.authMethod ?: server.authMethod
            val jumpKeyId = linked?.identityKeyId ?: jump.identityKeyId ?: server.identityKeyId
            val jumpPolicy = linked?.hardwareKeyPolicy ?: server.hardwareKeyPolicy
            val jumpAuth = resolveAuthSpec(
                serverId = if (jump.inheritIdentity && linked == null) server.id else jumpServerId,
                authMethod = jumpMethod,
                identityKeyId = jumpKeyId,
                hardwareKeyPolicy = jumpPolicy,
                authMode = authMode,
            )
            SshConnectConfig(
                serverId = jumpServerId,
                host = jumpHost,
                port = jumpPort,
                username = jumpUser,
                auth = jumpAuth,
                hostKeyVerifier = hostKeyVerifier,
            )
        }
        return SshConnectConfig(
            serverId = server.id,
            host = server.host,
            port = server.port,
            username = server.username,
            auth = auth,
            jumpHosts = jumpConfigs,
            hostKeyVerifier = hostKeyVerifier,
        )
    }

    private suspend fun resolveAuthSpec(
        serverId: String,
        authMethod: SshAuthMethod,
        identityKeyId: String?,
        hardwareKeyPolicy: net.potafree.shinphony.core.models.server.HardwareKeyPolicy,
        authMode: AuthMode,
    ): SshAuthSpec = when (authMethod) {
        SshAuthMethod.PASSWORD -> SshAuthSpec.Password(
            password = secretVault.getSecretString(passwordSecretKey(serverId)).orEmpty(),
        )
        SshAuthMethod.PRIVATE_KEY -> SshAuthSpec.PrivateKeyPem(
            pem = secretVault.getSecretString(privateKeySecretKey(serverId)).orEmpty(),
            passphrase = secretVault.getSecretString(passphraseSecretKey(serverId)),
        )
        SshAuthMethod.DEVICE_KEY -> SshAuthSpec.HardwareDeviceKey(
            keyAlias = identityKeyId ?: "se-p256:$serverId",
            policy = hardwareKeyPolicy,
            authMode = authMode,
            promptReason = biometricPromptReason,
        )
    }

    private fun toDiscoveredTargets(
        serverId: String,
        discovery: RemoteDiscoveryResult,
    ): List<DiscoveredTarget> = buildList {
        val windowsBySession = discovery.tmuxWindows.groupBy { it.sessionName }
        for (discovered in discovery.sessions) {
            val baseTarget = DiscoveredTarget(
                id = discovered.target.canonicalIdentity,
                serverId = serverId,
                target = discovered.target,
                isFinished = discovered.isFinished,
                isHelper = discovered.hcParent != null,
                parentId = discovered.hcParent,
                mux = discovered.manager.rawValue,
                sessionName = discovered.target.name,
                rawTitle = discovered.target.hcTitle,
                hcNameKnown = discovered.hcNameKnown,
                agent = discovered.agent,
            )
            add(baseTarget)
            if (discovered.target.provider == SessionProvider.TMUX) {
                for (win in windowsBySession[discovered.target.name].orEmpty()) {
                    add(
                        baseTarget.copy(
                            id = "${discovered.target.canonicalIdentity}:w${win.index}",
                            windowName = win.name,
                            rawTitle = win.name,
                        ),
                    )
                }
            }
        }
    }

    companion object {
        const val LOCAL_SANDBOX_SERVER_ID: String = "local-sandbox"
        private const val DEFAULT_SANDBOX_TITLE: String = "Terminal"
        private const val REMOTE_HOME_EXEC_TIMEOUT_MS: Long = 2_000L
        private const val PTY_RESPONSE_CHANNEL_CAPACITY: Int = 64
        private const val MAX_RECENT_DIRECTORIES: Int = 6
        private const val HC_HISTORY_PAGE_LINES: Int = 200
        private const val IMPORTED_KEYS_METADATA_KEY: String = "shinphony.importedKeys.v1"
        private val pushSecureRandom = SecureRandom()

        fun passwordSecretKey(serverId: String): String = "shinphony.cred.password.$serverId"
        fun privateKeySecretKey(serverId: String): String = "shinphony.cred.privkey.$serverId"
        fun passphraseSecretKey(serverId: String): String = "shinphony.cred.passphrase.$serverId"
        fun sshKeyLabelKey(alias: String): String = "shinphony.keyLabel.$alias"
        fun importedKeyPemSecretKey(id: String): String = "shinphony.importedKey.pem.$id"
        fun importedKeyPassSecretKey(id: String): String = "shinphony.importedKey.pass.$id"

        fun extractOsc7Directory(chunk: ByteArray): String? {
            if (chunk.size < 10) return null
            val text = chunk.toString(Charsets.UTF_8)
            val idx = text.lastIndexOf("\u001B]7;file://")
            if (idx < 0) return null
            val start = idx + "\u001B]7;file://".length
            val belEnd = text.indexOf('\u0007', start)
            val stEnd = text.indexOf("\u001B\\", start)
            val end = listOf(belEnd, stEnd).filter { it >= 0 }.minOrNull() ?: return null
            val uriBody = text.substring(start, end)
            val pathIdx = uriBody.indexOf('/')
            if (pathIdx < 0) return null
            val rawPath = uriBody.substring(pathIdx)
            val decoded = runCatching { java.net.URLDecoder.decode(rawPath, Charsets.UTF_8.name()) }.getOrDefault(rawPath)
            return decoded.takeIf { RemotePath.isAbsolute(it) }
        }

        fun buildPushRegisterHookCommand(platform: ServerPlatform?): String {
            if (platform == ServerPlatform.WINDOWS) {
                val script =
                    "\$hookBin = \$null; " +
                        "\$cmd = Get-Command shinphony-hook -ErrorAction SilentlyContinue; " +
                        "if (\$cmd) { \$hookBin = \$cmd.Source } " +
                        "if (-not \$hookBin) { " +
                        "  \$dir = Join-Path \$HOME '.shinphony-agent'; " +
                        "  if (Test-Path -LiteralPath \$dir) { " +
                        "    \$cand = Get-ChildItem -LiteralPath \$dir -File -ErrorAction SilentlyContinue | " +
                        "      Where-Object { \$_.Name -match '^(shinphony-hook-|agent-).*\\.exe\$' } | " +
                        "      Select-Object -First 1; " +
                        "    if (\$cand) { \$hookBin = \$cand.FullName } " +
                        "  } " +
                        "} " +
                        "if (-not \$hookBin) { exit 127 }; " +
                        "[Console]::In.ReadToEnd() | & \$hookBin pair; " +
                        "exit \$LASTEXITCODE"
                return RemoteShellPlatform.powerShellCommand(script)
            }
            return "shinphony_hook_bin=\"\"; " +
                "if command -v shinphony-hook >/dev/null 2>&1; then shinphony_hook_bin=\"shinphony-hook\"; " +
                "else for c in \"\$HOME/.shinphony-agent\"/shinphony-hook-* \"\$HOME/.shinphony-agent\"/agent-*; do " +
                "if [ -x \"\$c\" ] && [ ! -L \"\$c\" ]; then shinphony_hook_bin=\"\$c\"; break; fi; done; fi; " +
                "if [ -z \"\$shinphony_hook_bin\" ]; then exit 127; fi; " +
                "\"\$shinphony_hook_bin\" pair"
        }

        fun buildAttachCommandForPlatform(
            target: SessionTarget,
            platform: ServerPlatform? = null,
        ): String? = when (target.provider) {
            SessionProvider.TMUX -> "tmux attach-session -t ${RemoteShellPlatform.shQuote(target.name)}"
            SessionProvider.HC -> if (platform == ServerPlatform.WINDOWS) {
                "hc attach ${RemoteShellPlatform.psQuote(target.name)}"
            } else {
                "hc attach ${RemoteShellPlatform.shQuote(target.name)}"
            }
            SessionProvider.REX -> if (platform == ServerPlatform.WINDOWS) {
                "rex attach ${RemoteShellPlatform.psQuote(target.name)}"
            } else {
                "rex attach ${RemoteShellPlatform.shQuote(target.name)}"
            }
            SessionProvider.SSH -> null
        }
    }
}
