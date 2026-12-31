package net.potafree.shinphony.feature.screen

import java.security.SecureRandom
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withTimeoutOrNull
import net.potafree.shinphony.core.screenproto.HookAppInstallOutcome
import net.potafree.shinphony.core.screenproto.HookAppInstallResultKind
import net.potafree.shinphony.core.screenproto.HookAppState
import net.potafree.shinphony.core.screenproto.HookAppStatus
import net.potafree.shinphony.core.screenproto.HookScreenAnswer
import net.potafree.shinphony.core.screenproto.HookScreenStatus
import net.potafree.shinphony.core.screenproto.ScreenCommandBuilder
import net.potafree.shinphony.core.screenproto.ScreenCursorShape
import net.potafree.shinphony.core.screenproto.ScreenCursorState
import net.potafree.shinphony.core.screenproto.ScreenErrorCode
import net.potafree.shinphony.core.screenproto.ScreenForwardErrorClassifier
import net.potafree.shinphony.core.screenproto.ScreenForwardErrorKind
import net.potafree.shinphony.core.screenproto.ScreenFrameDecoder
import net.potafree.shinphony.core.screenproto.ScreenHostByeReason
import net.potafree.shinphony.core.screenproto.ScreenHostCodec
import net.potafree.shinphony.core.screenproto.ScreenHostDesktopState
import net.potafree.shinphony.core.screenproto.ScreenHostHandoffTicket
import net.potafree.shinphony.core.screenproto.ScreenHostMessage
import net.potafree.shinphony.core.screenproto.ScreenHostPlatform
import net.potafree.shinphony.core.screenproto.ScreenInputMode
import net.potafree.shinphony.core.screenproto.ScreenJsonValue
import net.potafree.shinphony.core.screenproto.ScreenQualityPreset
import net.potafree.shinphony.core.screenproto.ScreenSetupRequirement
import net.potafree.shinphony.core.screenproto.ScreenSize
import net.potafree.shinphony.core.screenproto.ScreenTrackpadState
import net.potafree.shinphony.core.screenproto.ScreenUDPCompletedFrame
import net.potafree.shinphony.core.screenproto.ScreenUDPDeactivateReason
import net.potafree.shinphony.core.screenproto.ScreenUDPDecoderReferenceTracker
import net.potafree.shinphony.core.screenproto.ScreenUDPEnvelope
import net.potafree.shinphony.core.screenproto.ScreenUDPEpochTracker
import net.potafree.shinphony.core.screenproto.ScreenUDPHeartbeat
import net.potafree.shinphony.core.screenproto.ScreenUDPMediaFeedback
import net.potafree.shinphony.core.screenproto.ScreenUDPOffer
import net.potafree.shinphony.core.screenproto.ScreenUDPPacketType
import net.potafree.shinphony.core.screenproto.ScreenUDPProbeAck
import net.potafree.shinphony.core.screenproto.ScreenUDPProbeReq
import net.potafree.shinphony.core.screenproto.ScreenUDPReassembler
import net.potafree.shinphony.core.screenproto.ScreenUDPSecureChannel
import net.potafree.shinphony.core.screenproto.ScreenUDPSessionKeys
import net.potafree.shinphony.core.screenproto.ScreenUDPWire
import net.potafree.shinphony.core.screenproto.ScreenViewport
import net.potafree.shinphony.feature.screen.bridge.ScreenHostRemoteBridge
import net.potafree.shinphony.feature.screen.bridge.ScreenRenderBridge
import net.potafree.shinphony.feature.screen.bridge.ScreenTcpChannel
import net.potafree.shinphony.feature.screen.ui.ScreenGestureEvent
import net.potafree.shinphony.feature.screen.ui.ScreenKeyChordBuilder
import net.potafree.shinphony.feature.screen.ui.ScreenModifierState
import net.potafree.shinphony.feature.screen.ui.ScreenSpecialKey
import net.potafree.shinphony.feature.screen.ui.ScreenStickyModifiers

enum class ScreenConnectionPhase {
    IDLE,
    CHECKING,
    CONNECTING,
    CONNECTED,
    PAUSED,
    DISCONNECTED,
    ERROR,
}

enum class ScreenTransportKind {
    SSH_ONLY,
    UDP_ACTIVE,
}

enum class ScreenActiveSheet {
    NONE,
    SETUP_STATUS,
    QUALITY,
}

enum class ScreenSetupErrorKind {
    NONE,
    TCP_FORWARDING_BLOCKED,
    STATE_DIR_ERROR,
    HOOK_TOO_OLD,
    NO_HOOK,
    PERMISSION_MISSING,
    HOST_OFF,
    NO_DESKTOP,
    TIMEOUT,
    OTHER,
}

enum class ScreenSetupAction {
    INSTALL_HOOK,
    INSTALL_APP,
    UPDATE_APP,
    ENABLE_SHARING,
    SHOW_PERMISSION_PROMPT,
}

data class ScreenUiState(
    val hostName: String = "",
    val platform: ScreenHostPlatform = ScreenHostPlatform.UNKNOWN,
    val phase: ScreenConnectionPhase = ScreenConnectionPhase.IDLE,
    val hookStatus: HookAppStatus = HookAppStatus(state = HookAppState.UNKNOWN),
    val setupErrorKind: ScreenSetupErrorKind = ScreenSetupErrorKind.NONE,
    val lastOutcome: HookAppInstallOutcome? = null,
    val errorCode: String? = null,
    val isBusy: Boolean = false,
    val desktopState: ScreenHostDesktopState = ScreenHostDesktopState.ACTIVE,
    val inputBlocked: Boolean = false,
    val inputMode: ScreenInputMode = ScreenInputMode.TRACKPAD,
    val qualityPreset: ScreenQualityPreset = ScreenQualityPreset.AUTO,
    val udpEnabled: Boolean = true,
    val transportKind: ScreenTransportKind = ScreenTransportKind.SSH_ONLY,
    val frameWidth: Int = 0,
    val frameHeight: Int = 0,
    val codec: ScreenHostCodec? = null,
    val cursor: ScreenCursorState = ScreenCursorState(),
    val zoom: Float = ScreenViewport.MIN_ZOOM,
    val isToolbarCollapsed: Boolean = false,
    val isKeyboardVisible: Boolean = false,
    val stickyModifiers: Map<ScreenSpecialKey, ScreenModifierState> = emptyMap(),
    val activeSheet: ScreenActiveSheet = ScreenActiveSheet.NONE,
    val clipboardSentNotice: Boolean = false,
    val activePort: Int? = null,
    val lastDecodedFrameSeq: Long = 0L,
    val sessionGeneration: Int = 0,
)

/**
 * Coordinates Hook App status/setup (with PR #1055/#1068 Windows self-healing),
 * Engine C TCP session framing, lifecycle pause/resume, optional UDP Media v1
 * with guaranteed secret wiping, and UI toolbar state.
 *
 * Uses event-driven suspending reads with zero polling loops or timers.
 */
class ScreenSessionController(
    val hostName: String,
    val remoteBridge: ScreenHostRemoteBridge,
    val renderBridge: ScreenRenderBridge,
    private val scope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.Default),
    private val candidatePorts: List<Int> = ScreenHostHandoffTicket.DEFAULT_LOOPBACK_PORTS,
    private val initialPlatform: ScreenHostPlatform = remoteBridge.currentPlatform(),
    private val initialInputMode: ScreenInputMode = ScreenInputMode.TRACKPAD,
    private val initialQualityPreset: ScreenQualityPreset = ScreenQualityPreset.AUTO,
    private val initialUdpEnabled: Boolean = true,
    private val maxWidth: Int = 1920,
    private val maxHeight: Int = 1080,
    private val onInstallHook: (suspend () -> HookAppInstallOutcome)? = null,
    private val onEnableSharing: (suspend () -> HookAppInstallOutcome)? = null,
    private val onShowPermissionPrompt: (suspend () -> HookAppInstallOutcome)? = null,
    private val onHostClipboard: ((String) -> Unit)? = null,
    private val onKeyboardToggle: ((Boolean) -> Unit)? = null,
    private val onDisconnect: (() -> Unit)? = null,
    private val udpProbeAttempts: Int = DEFAULT_UDP_PROBE_ATTEMPTS,
    private val udpProbeAttemptTimeoutMs: Long = DEFAULT_UDP_PROBE_ATTEMPT_TIMEOUT_MS,
    private val monotonicMicrosProvider: () -> Long = { System.nanoTime() / 1_000L },
    private val udpLossThresholdQ16: Int = DEFAULT_UDP_LOSS_THRESHOLD_Q16,
    private val udpStaleTimeoutUs: Long = DEFAULT_UDP_STALE_TIMEOUT_US,
) {
    private val _state = MutableStateFlow(
        ScreenUiState(
            hostName = hostName,
            platform = initialPlatform,
            inputMode = initialInputMode,
            qualityPreset = initialQualityPreset,
            udpEnabled = initialUdpEnabled,
        ),
    )
    val state: StateFlow<ScreenUiState> = _state.asStateFlow()

    val viewport: ScreenViewport = ScreenViewport(ScreenSize(1080f, 1920f), ScreenSize(1920f, 1080f))
    val trackpad: ScreenTrackpadState = ScreenTrackpadState(1920, 1080)

    private val sendMutex = Mutex()
    private val udpLock = Any()
    private val cursorLock = Any()
    private val modifierLock = Any()
    private val stickyModifierTracker = ScreenStickyModifiers()
    private val rng = SecureRandom()
    private val cursorShapes = object : LinkedHashMap<Long, ScreenCursorShape>(
        MAX_CURSOR_SHAPES_CACHE,
        0.75f,
        true,
    ) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<Long, ScreenCursorShape>?): Boolean =
            size > MAX_CURSOR_SHAPES_CACHE
    }

    @Volatile
    private var activeChannel: ScreenTcpChannel? = null
    private var readerJob: Job? = null

    private data class UdpPacketSample(
        val arrivalUs: Long,
        val seq: ULong,
    )

    private var activeUdpKeys: ScreenUDPSessionKeys? = null
    private var activeUdpChannel: ScreenUDPSecureChannel? = null
    private var activeUdpSessionId: ULong? = null
    private var activeUdpGeneration: Int = 0
    private var udpActivated: Boolean = false
    private var pendingProbeNonce: ULong? = null
    private var pendingProbeAck: CompletableDeferred<ScreenUDPProbeAck>? = null
    private var udpProbeJob: Job? = null
    private var udpReassembler: ScreenUDPReassembler? = null
    private var udpRefTracker: ScreenUDPDecoderReferenceTracker? = null
    private var udpEpochTracker: ScreenUDPEpochTracker? = null
    private val udpLossWindow = ArrayDeque<UdpPacketSample>()
    private var udpPacketsReceived: Long = 0L
    private var lastUdpRxUs: Long = 0L
    private var lastUdpMediaRxUs: Long = 0L
    private var udpBaselineHostFrames: Long? = null
    private var udpUnackedFrameAdvanceSinceUs: Long? = null
    private var udpMediaCaughtUp: Boolean = false
    private var udpLastFeedbackUs: Long = 0L
    private var udpHighLossStreak: Int = 0
    private var estimatedRttMs: Int = DEFAULT_RTT_MS

    internal fun cursorShapeCacheSize(): Int = synchronized(cursorLock) { cursorShapes.size }

    @Volatile
    private var lastUdpKeysWiped: Boolean = true

    val isUdpKeysWiped: Boolean
        get() = synchronized(udpLock) {
            val keys = activeUdpKeys
            if (keys != null) keys.isWiped else lastUdpKeysWiped
        }

    fun updateStateForPreview(transform: (ScreenUiState) -> ScreenUiState) {
        _state.update(transform)
    }

    /**
     * Refreshes Hook App + screen status from the remote host.
     * PR #1068 parity: ALWAYS re-syncs platform on both normal return (including errors) AND catch.
     */
    suspend fun refreshHostStatus(): HookAppStatus {
        _state.update {
            it.copy(
                isBusy = true,
                phase = if (it.phase == ScreenConnectionPhase.IDLE) ScreenConnectionPhase.CHECKING else it.phase,
                lastOutcome = null,
            )
        }
        return try {
            val platform = resolveEffectivePlatform()
            val appOut = remoteBridge.exec(ScreenCommandBuilder.appStatusCommand(platform))
            val normalizedApp = ScreenCommandBuilder.normalizeHookOutput(appOut.stdout, appOut.stderr)
            val appAnswer = HookScreenAnswer.parse(normalizedApp, appOut.stderr)

            var appCheckStdout: String? = null
            var screenStatusStdout: String? = null
            if (appAnswer is HookScreenAnswer.JsonData &&
                !appAnswer.fields.containsKey("error") &&
                (appAnswer.fields["installed"] as? ScreenJsonValue.Bool)?.value == true
            ) {
                val refreshedPlatform = resolveEffectivePlatform()
                appCheckStdout = runCatching {
                    val checkOut = remoteBridge.exec(ScreenCommandBuilder.appCheckCommand(refreshedPlatform))
                    ScreenCommandBuilder.normalizeHookOutput(checkOut.stdout, checkOut.stderr)
                }.getOrNull()
                screenStatusStdout = runCatching {
                    val screenOut = remoteBridge.exec(ScreenCommandBuilder.screenStatusCommand(refreshedPlatform))
                    ScreenCommandBuilder.normalizeHookOutput(screenOut.stdout, screenOut.stderr)
                }.getOrNull()
            }

            val latestPlatform = syncPlatform()
            val parsed = HookAppStatus.parse(
                appStatusStdout = normalizedApp,
                appStatusStderr = appOut.stderr,
                appCheckStdout = appCheckStdout,
                screenStatusStdout = screenStatusStdout,
                platform = latestPlatform,
            )
            val setupError = mapAppStateToErrorKind(parsed.state)
            _state.update {
                it.copy(
                    platform = latestPlatform,
                    hookStatus = parsed,
                    setupErrorKind = setupError,
                    errorCode = parsed.errorCode,
                    isBusy = false,
                    phase = if (it.phase == ScreenConnectionPhase.CHECKING) {
                        if (parsed.state == HookAppState.READY) ScreenConnectionPhase.IDLE else ScreenConnectionPhase.ERROR
                    } else {
                        it.phase
                    },
                )
            }
            parsed
        } catch (e: CancellationException) {
            syncPlatform()
            _state.update { it.copy(isBusy = false) }
            throw e
        } catch (e: Throwable) {
            val latestPlatform = syncPlatform()
            val errorKind = if (ScreenForwardErrorClassifier.classify(e.message) == ScreenForwardErrorKind.TCP_FORWARDING_BLOCKED) {
                ScreenSetupErrorKind.TCP_FORWARDING_BLOCKED
            } else {
                ScreenSetupErrorKind.OTHER
            }
            val fallback = HookAppStatus(state = HookAppState.UNKNOWN)
            _state.update {
                it.copy(
                    platform = latestPlatform,
                    hookStatus = fallback,
                    setupErrorKind = errorKind,
                    errorCode = ScreenErrorCode.sanitize(e.message?.lowercase()?.replace(' ', '_')?.take(64)),
                    isBusy = false,
                    phase = ScreenConnectionPhase.ERROR,
                    lastOutcome = HookAppInstallOutcome(
                        ok = false,
                        kind = HookAppInstallResultKind.FAILED,
                        errorCode = if (errorKind == ScreenSetupErrorKind.TCP_FORWARDING_BLOCKED) {
                            "allow_tcp_forwarding"
                        } else {
                            "ssh_unreachable"
                        },
                    ),
                )
            }
            fallback
        }
    }

    /**
     * Runs `hook app install --json` or `hook app update --json`.
     * PR #1068 parity: ALWAYS re-syncs platform on both normal return (including `ok == false`) AND catch.
     */
    suspend fun installOrUpdateHookApp(isUpdate: Boolean): HookAppInstallOutcome {
        _state.update { it.copy(isBusy = true, lastOutcome = null) }
        val outcome: HookAppInstallOutcome
        try {
            val platform = resolveEffectivePlatform()
            val execOut = remoteBridge.exec(
                command = ScreenCommandBuilder.appInstallCommand(platform, isUpdate = isUpdate),
                timeoutMs = 120_000L,
            )
            outcome = HookAppInstallOutcome.parse(execOut.stdout, execOut.stderr)
        } catch (e: CancellationException) {
            syncPlatform()
            _state.update { it.copy(isBusy = false) }
            throw e
        } catch (_: Throwable) {
            val latest = syncPlatform()
            val failed = HookAppInstallOutcome(
                ok = false,
                kind = HookAppInstallResultKind.FAILED,
                errorCode = "ssh_unreachable",
            )
            _state.update {
                it.copy(
                    platform = latest,
                    isBusy = false,
                    lastOutcome = failed,
                    setupErrorKind = ScreenSetupErrorKind.OTHER,
                    errorCode = failed.errorCode,
                )
            }
            return failed
        }

        val latest = syncPlatform()
        val errorKind = when {
            outcome.ok -> ScreenSetupErrorKind.NONE
            outcome.errorCode == "state-dir" -> ScreenSetupErrorKind.STATE_DIR_ERROR
            outcome.errorCode == "hook_too_old" -> ScreenSetupErrorKind.HOOK_TOO_OLD
            else -> ScreenSetupErrorKind.OTHER
        }
        _state.update {
            it.copy(
                platform = latest,
                isBusy = false,
                lastOutcome = outcome,
                setupErrorKind = errorKind,
                errorCode = outcome.errorCode,
            )
        }
        if (outcome.ok) {
            refreshHostStatus()
        }
        return outcome
    }

    /**
     * Executes the one-tap setup action offered for the current [HookAppState].
     * PR #1068 parity: ALWAYS re-syncs platform on both normal return (including `ok == false`) AND catch.
     */
    suspend fun performSetupAction(action: ScreenSetupAction): HookAppInstallOutcome {
        return when (action) {
            ScreenSetupAction.INSTALL_APP -> installOrUpdateHookApp(isUpdate = false)
            ScreenSetupAction.UPDATE_APP -> installOrUpdateHookApp(isUpdate = true)
            ScreenSetupAction.INSTALL_HOOK -> runCustomSetupAction(onInstallHook)
            ScreenSetupAction.ENABLE_SHARING -> runCustomSetupAction(onEnableSharing)
            ScreenSetupAction.SHOW_PERMISSION_PROMPT -> runCustomSetupAction(onShowPermissionPrompt)
        }
    }

    private suspend fun runCustomSetupAction(
        handler: (suspend () -> HookAppInstallOutcome)?,
    ): HookAppInstallOutcome {
        if (handler == null) {
            val latest = syncPlatform()
            val unsupported = HookAppInstallOutcome(
                ok = false,
                kind = HookAppInstallResultKind.FAILED,
                errorCode = "action_unavailable",
            )
            _state.update { it.copy(platform = latest, lastOutcome = unsupported) }
            return unsupported
        }
        _state.update { it.copy(isBusy = true, lastOutcome = null) }
        val outcome: HookAppInstallOutcome
        try {
            outcome = handler()
        } catch (e: CancellationException) {
            syncPlatform()
            _state.update { it.copy(isBusy = false) }
            throw e
        } catch (_: Throwable) {
            val latest = syncPlatform()
            val failed = HookAppInstallOutcome(
                ok = false,
                kind = HookAppInstallResultKind.FAILED,
                errorCode = "ssh_unreachable",
            )
            _state.update {
                it.copy(
                    platform = latest,
                    isBusy = false,
                    lastOutcome = failed,
                    setupErrorKind = ScreenSetupErrorKind.OTHER,
                    errorCode = failed.errorCode,
                )
            }
            return failed
        }
        val latest = syncPlatform()
        _state.update {
            it.copy(
                platform = latest,
                isBusy = false,
                lastOutcome = outcome,
                setupErrorKind = if (outcome.ok) ScreenSetupErrorKind.NONE else ScreenSetupErrorKind.OTHER,
                errorCode = outcome.errorCode,
            )
        }
        if (outcome.ok) {
            refreshHostStatus()
        }
        return outcome
    }

    fun offeredSetupAction(): ScreenSetupAction? = when (_state.value.hookStatus.state) {
        HookAppState.NO_HOOK -> if (onInstallHook != null) ScreenSetupAction.INSTALL_HOOK else null
        HookAppState.NOT_INSTALLED -> ScreenSetupAction.INSTALL_APP
        HookAppState.UPDATE_AVAILABLE -> ScreenSetupAction.UPDATE_APP
        HookAppState.SWITCHED_OFF -> if (onEnableSharing != null) ScreenSetupAction.ENABLE_SHARING else null
        HookAppState.NEEDS_GRANTS -> if (onShowPermissionPrompt != null) ScreenSetupAction.SHOW_PERMISSION_PROMPT else null
        HookAppState.HOOK_TOO_OLD,
        HookAppState.READY,
        HookAppState.STATE_DIR_ERROR,
        HookAppState.ERROR,
        HookAppState.UNKNOWN,
        -> null
    }

    /**
     * Arms Engine C on the remote host via `screen arm --json`, probes loopback ports,
     * exchanges `Hello`/`Welcome`, and starts the blocking frame-reader loop (zero polling).
     */
    suspend fun connect(ticket: ScreenHostHandoffTicket = ScreenHostHandoffTicket.generate()): Boolean {
        teardownConnection(notifyBye = false)
        _state.update {
            it.copy(
                phase = ScreenConnectionPhase.CONNECTING,
                setupErrorKind = ScreenSetupErrorKind.NONE,
                errorCode = null,
                lastOutcome = null,
                transportKind = ScreenTransportKind.SSH_ONLY,
                activePort = null,
                sessionGeneration = it.sessionGeneration + 1,
            )
        }
        return try {
            val platform = resolveEffectivePlatform()
            var orderedPorts = candidatePorts

            val statusOut = remoteBridge.exec(ScreenCommandBuilder.screenStatusCommand(platform))
            val statusAnswer = HookScreenAnswer.parse(statusOut.stdout, statusOut.stderr)
            when (statusAnswer) {
                HookScreenAnswer.NoHook -> {
                    failSetup(ScreenSetupErrorKind.NO_HOOK, "no_hook")
                    return false
                }
                HookScreenAnswer.OldHook -> {
                    failSetup(ScreenSetupErrorKind.HOOK_TOO_OLD, "hook_too_old")
                    return false
                }
                is HookScreenAnswer.JsonData -> {
                    val errorStr = (statusAnswer.fields["error"] as? ScreenJsonValue.Str)?.value
                    if (errorStr == "state-dir") {
                        failSetup(ScreenSetupErrorKind.STATE_DIR_ERROR, "state-dir")
                        return false
                    }
                    val parsed = HookScreenStatus.parseFields(statusAnswer.fields)
                    if (parsed != null) {
                        val reason = parsed.notReadyReasonCode(platform)
                        if (reason != null) {
                            failSetup(mapReasonToErrorKind(reason), reason, parsed.setupRequirement(platform))
                            return false
                        }
                        orderedPorts = parsed.orderedPorts(candidatePorts)
                    }
                }
            }

            val armPlatform = resolveEffectivePlatform()
            val armOut = remoteBridge.exec(
                command = ScreenCommandBuilder.screenArmCommand(armPlatform),
                stdin = ticket.armStdinJson().toByteArray(Charsets.UTF_8),
            )
            when (val armAnswer = HookScreenAnswer.parse(armOut.stdout, armOut.stderr)) {
                HookScreenAnswer.NoHook -> {
                    failSetup(ScreenSetupErrorKind.NO_HOOK, "no_hook")
                    return false
                }
                HookScreenAnswer.OldHook -> {
                    failSetup(ScreenSetupErrorKind.HOOK_TOO_OLD, "hook_too_old")
                    return false
                }
                is HookScreenAnswer.JsonData -> {
                    val errorStr = (armAnswer.fields["error"] as? ScreenJsonValue.Str)?.value
                    if (errorStr == "state-dir") {
                        failSetup(ScreenSetupErrorKind.STATE_DIR_ERROR, "state-dir")
                        return false
                    }
                    if ((armAnswer.fields["ok"] as? ScreenJsonValue.Bool)?.value != true) {
                        val reason = ScreenErrorCode.sanitize(
                            (armAnswer.fields["reason"] as? ScreenJsonValue.Str)?.value,
                        ) ?: "arm_failed"
                        failSetup(mapReasonToErrorKind(reason), reason)
                        return false
                    }
                }
            }

            val helloBytes = ScreenHostMessage.Hello(
                version = ScreenHostMessage.PROTOCOL_VERSION,
                token = ticket.token,
                maxWidth = maxWidth,
                maxHeight = maxHeight,
            ).encoded()

            for (port in orderedPorts) {
                val channel = try {
                    remoteBridge.openLoopbackTcp(port)
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Throwable) {
                    val kind = ScreenForwardErrorClassifier.classify(e.message)
                    if (kind == ScreenForwardErrorKind.TCP_FORWARDING_BLOCKED) {
                        failSetup(ScreenSetupErrorKind.TCP_FORWARDING_BLOCKED, "allow_tcp_forwarding")
                        return false
                    }
                    continue
                }

                val decoder = ScreenFrameDecoder(maxPayload = ScreenHostMessage.MAX_PRE_AUTH_PAYLOAD)
                val readBuffer = ByteArray(64 * 1024)
                var handshakeAccepted = false
                try {
                    channel.write(helloBytes)
                    val initialMessages = ArrayList<ScreenHostMessage>()
                    while (!handshakeAccepted) {
                        val n = channel.read(readBuffer)
                        if (n < 0) break
                        if (n == 0) continue
                        val messages = decoder.feed(readBuffer, 0, n)
                        for (msg in messages) {
                            when (msg) {
                                is ScreenHostMessage.Welcome, ScreenHostMessage.Accepted -> {
                                    handshakeAccepted = true
                                    decoder.maxPayload = ScreenHostMessage.MAX_PAYLOAD
                                    initialMessages.add(msg)
                                }
                                is ScreenHostMessage.Bye -> {
                                    initialMessages.add(msg)
                                    break
                                }
                                else -> initialMessages.add(msg)
                            }
                        }
                        if (initialMessages.any { it is ScreenHostMessage.Bye }) break
                    }

                    if (!handshakeAccepted) {
                        channel.close()
                        continue
                    }

                    activeChannel = channel
                    _state.update {
                        it.copy(
                            platform = syncPlatform(),
                            phase = ScreenConnectionPhase.CONNECTED,
                            activePort = port,
                            setupErrorKind = ScreenSetupErrorKind.NONE,
                            errorCode = null,
                        )
                    }

                    for (msg in initialMessages) {
                        dispatchHostMessage(msg, channel)
                    }

                    val settings = _state.value.qualityPreset
                        .resolveLimits(maxScreenSidePixels = maxOf(maxWidth, maxHeight))
                        .toSettingsMessage()
                    sendMessage(settings, channel)

                    readerJob = scope.launch {
                        readLoop(channel, decoder, readBuffer)
                    }
                    return true
                } catch (e: CancellationException) {
                    channel.close()
                    throw e
                } catch (_: Throwable) {
                    channel.close()
                    continue
                }
            }

            failSetup(ScreenSetupErrorKind.TIMEOUT, "timeout")
            false
        } catch (e: CancellationException) {
            syncPlatform()
            throw e
        } catch (e: Throwable) {
            val kind = ScreenForwardErrorClassifier.classify(e.message)
            if (kind == ScreenForwardErrorKind.TCP_FORWARDING_BLOCKED) {
                failSetup(ScreenSetupErrorKind.TCP_FORWARDING_BLOCKED, "allow_tcp_forwarding")
            } else {
                failSetup(
                    ScreenSetupErrorKind.OTHER,
                    ScreenErrorCode.sanitize(e.message?.lowercase()?.replace(' ', '_')?.take(64)),
                )
            }
            false
        }
    }

    private suspend fun readLoop(
        channel: ScreenTcpChannel,
        decoder: ScreenFrameDecoder,
        readBuffer: ByteArray,
    ) {
        try {
            while (currentCoroutineContext().isActive && activeChannel === channel) {
                val n = channel.read(readBuffer)
                if (n < 0) break
                if (n == 0) continue
                val messages = decoder.feed(readBuffer, 0, n)
                for (msg in messages) {
                    dispatchHostMessage(msg, channel)
                    if (msg is ScreenHostMessage.Bye) return
                }
            }
        } catch (_: CancellationException) {
            // Normal teardown cancellation.
        } catch (_: Throwable) {
            // Channel error ends the session cleanly.
        } finally {
            teardownUdpMedia(notifyHost = false, reason = ScreenUDPDeactivateReason.PATH_CHANGE, channel = null)
            if (activeChannel === channel) {
                activeChannel = null
                runCatching { channel.close() }
                syncPlatform()
                _state.update {
                    if (it.phase == ScreenConnectionPhase.CONNECTED || it.phase == ScreenConnectionPhase.PAUSED) {
                        it.copy(phase = ScreenConnectionPhase.DISCONNECTED, activePort = null)
                    } else {
                        it.copy(activePort = null)
                    }
                }
            }
        }
    }

    private suspend fun dispatchHostMessage(msg: ScreenHostMessage, channel: ScreenTcpChannel) {
        when (msg) {
            is ScreenHostMessage.Welcome -> {
                viewport.resize(frame = ScreenSize(msg.width.toFloat(), msg.height.toFloat()))
                trackpad.resize(msg.width, msg.height)
                _state.update {
                    it.copy(
                        phase = ScreenConnectionPhase.CONNECTED,
                        frameWidth = msg.width,
                        frameHeight = msg.height,
                        codec = msg.codec,
                    )
                }
                renderBridge.updateViewport(viewport)
            }
            ScreenHostMessage.Accepted -> {
                _state.update { it.copy(phase = ScreenConnectionPhase.CONNECTED) }
            }
            is ScreenHostMessage.VideoFormat -> {
                renderBridge.submitVideoFormat(msg.codec, msg.parameterSets)
            }
            is ScreenHostMessage.VideoFrame -> {
                val seq = msg.frameSeq
                if (seq != null) {
                    _state.update { it.copy(lastDecodedFrameSeq = seq) }
                    synchronized(udpLock) {
                        if (udpPacketsReceived == 0L) {
                            val ref = udpRefTracker
                            if (ref != null && (ref.lastDecoded == 0L || (seq - ref.lastDecoded).toInt() > 0)) {
                                ref.seed(seq)
                            }
                        }
                    }
                }
                renderBridge.submitVideoFrame(msg.captureMicros, msg.keyframe, msg.frameSeq, msg.data)
            }
            is ScreenHostMessage.Cursor -> {
                val next = _state.value.cursor.copy(x = msg.x, y = msg.y, isVisible = msg.visible)
                _state.update { it.copy(cursor = next) }
                renderBridge.updateCursor(next)
            }
            is ScreenHostMessage.CursorImage -> {
                val shape = ScreenCursorShape(msg.png, msg.hotX, msg.hotY, msg.width, msg.height)
                synchronized(cursorLock) {
                    cursorShapes[msg.id] = shape
                }
                val next = _state.value.cursor.copy(shape = shape)
                _state.update { it.copy(cursor = next) }
                renderBridge.updateCursor(next)
            }
            is ScreenHostMessage.CursorShape -> {
                val shape = synchronized(cursorLock) { cursorShapes[msg.id] } ?: return
                val next = _state.value.cursor.copy(shape = shape)
                _state.update { it.copy(cursor = next) }
                renderBridge.updateCursor(next)
            }
            is ScreenHostMessage.DesktopState -> {
                _state.update { it.copy(desktopState = msg.state) }
            }
            is ScreenHostMessage.InputBlocked -> {
                _state.update { it.copy(inputBlocked = msg.blocked) }
            }
            is ScreenHostMessage.HostClipboard -> {
                onHostClipboard?.invoke(msg.text)
            }
            is ScreenHostMessage.Ping -> {
                sendMessage(ScreenHostMessage.Pong(msg.value), channel)
                checkUdpStalenessAndFallback(hostFrames = null, channel = channel)
            }
            is ScreenHostMessage.Stats -> {
                checkUdpStalenessAndFallback(hostFrames = msg.stats.frames, channel = channel)
            }
            is ScreenHostMessage.UdpOffer -> {
                handleUdpOffer(msg.offer, channel)
            }
            is ScreenHostMessage.HostUdpDeactivate -> {
                teardownUdpMedia(
                    notifyHost = false,
                    reason = ScreenUDPDeactivateReason.fromRaw(msg.reason) ?: ScreenUDPDeactivateReason.LOSS_THRESHOLD,
                    channel = null,
                )
            }
            is ScreenHostMessage.Bye -> {
                teardownUdpMedia(notifyHost = false, reason = ScreenUDPDeactivateReason.PATH_CHANGE, channel = null)
                _state.update {
                    it.copy(
                        phase = if (msg.reason == ScreenHostByeReason.HOST_STOPPED) {
                            ScreenConnectionPhase.DISCONNECTED
                        } else {
                            ScreenConnectionPhase.ERROR
                        },
                        errorCode = msg.reason.name.lowercase(),
                    )
                }
            }
            else -> Unit
        }
    }

    private suspend fun handleUdpOffer(offer: ScreenUDPOffer, channel: ScreenTcpChannel) {
        if (!_state.value.udpEnabled || remoteBridge.shouldSkipUdpFastPath()) {
            offer.wipe()
            synchronized(udpLock) {
                lastUdpKeysWiped = true
            }
            _state.update { it.copy(transportKind = ScreenTransportKind.SSH_ONLY) }
            return
        }

        // Replace any previous UDP session material cleanly first.
        teardownUdpMedia(notifyHost = false, reason = ScreenUDPDeactivateReason.PATH_CHANGE, channel = null)

        val secret = offer.masterSecretCopy()
        val keys: ScreenUDPSessionKeys
        val udpChannel: ScreenUDPSecureChannel
        try {
            keys = ScreenUDPSessionKeys(secret, offer.sessionId)
            udpChannel = ScreenUDPSecureChannel(keys, offer.sessionId, ScreenUDPSecureChannel.Side.CLIENT)
        } finally {
            secret.fill(0)
        }

        val maxUdpPayload = minOf(offer.maxUdpPayload, ScreenUDPWire.MAX_DATAGRAM)
        val sessionId = offer.sessionId
        val opened = try {
            renderBridge.openUdpMedia(offer, remoteBridge.remoteHostAddress()) { datagram ->
                handleUdpDatagram(datagram)
            }
        } finally {
            // Strictly wipe raw master secret from the offer once handed off.
            offer.wipe()
        }

        if (!opened) {
            keys.wipe()
            udpChannel.wipe()
            synchronized(udpLock) {
                lastUdpKeysWiped = true
            }
            _state.update { it.copy(transportKind = ScreenTransportKind.SSH_ONLY) }
            return
        }

        val probeNonce = rng.nextLong().toULong()
        val ackDeferred = CompletableDeferred<ScreenUDPProbeAck>()
        val reassembler = ScreenUDPReassembler()
        val refTracker = ScreenUDPDecoderReferenceTracker().apply {
            val seeded = _state.value.lastDecodedFrameSeq
            if (seeded > 0L) seed(seeded)
        }
        val epochTracker = ScreenUDPEpochTracker()

        val generation = synchronized(udpLock) {
            activeUdpGeneration += 1
            udpChannel.generation = activeUdpGeneration and 0xFFFF
            activeUdpKeys = keys
            activeUdpChannel = udpChannel
            activeUdpSessionId = sessionId
            udpActivated = false
            pendingProbeNonce = probeNonce
            pendingProbeAck = ackDeferred
            udpReassembler = reassembler
            udpRefTracker = refTracker
            udpEpochTracker = epochTracker
            udpLossWindow.clear()
            udpPacketsReceived = 0L
            lastUdpRxUs = 0L
            lastUdpMediaRxUs = 0L
            udpBaselineHostFrames = null
            udpUnackedFrameAdvanceSinceUs = null
            udpMediaCaughtUp = false
            udpLastFeedbackUs = monotonicMicrosProvider()
            udpHighLossStreak = 0
            lastUdpKeysWiped = false
            activeUdpGeneration
        }

        // Stay SSH_ONLY until an authenticated PROBE_ACK matching probeNonce confirms the UDP path!
        _state.update { it.copy(transportKind = ScreenTransportKind.SSH_ONLY) }

        val probeJob = scope.launch {
            runUdpProbeHandshake(
                sessionId = sessionId,
                generation = generation,
                probeNonce = probeNonce,
                maxUdpPayload = maxUdpPayload,
                udpChannel = udpChannel,
                ackDeferred = ackDeferred,
                tcpChannel = channel,
            )
        }
        synchronized(udpLock) {
            if (activeUdpChannel === udpChannel) {
                udpProbeJob = probeJob
            } else {
                probeJob.cancel()
            }
        }
    }

    private suspend fun runUdpProbeHandshake(
        sessionId: ULong,
        generation: Int,
        probeNonce: ULong,
        maxUdpPayload: Int,
        udpChannel: ScreenUDPSecureChannel,
        ackDeferred: CompletableDeferred<ScreenUDPProbeAck>,
        tcpChannel: ScreenTcpChannel,
    ) {
        try {
            var verifiedAck: ScreenUDPProbeAck? = null
            val attempts = udpProbeAttempts.coerceAtLeast(1)
            for (attempt in 0 until attempts) {
                val stillActive = synchronized(udpLock) { activeUdpChannel === udpChannel && !udpChannel.isWiped }
                if (!stillActive) return
                val reqInner = ScreenUDPProbeReq(
                    probeNonce = probeNonce,
                    clientMonoUs = monotonicMicrosProvider().coerceAtLeast(0L).toULong(),
                    maxUdpPayload = maxUdpPayload,
                ).encoded()
                val sealed = synchronized(udpLock) {
                    if (activeUdpChannel === udpChannel && !udpChannel.isWiped) {
                        udpChannel.seal(ScreenUDPPacketType.PROBE_REQ, reqInner)
                    } else {
                        null
                    }
                } ?: return
                renderBridge.sendUdpMedia(sealed)

                val ack = withTimeoutOrNull(udpProbeAttemptTimeoutMs.coerceAtLeast(1L)) {
                    ackDeferred.await()
                }
                if (ack != null && ack.probeNonce == probeNonce) {
                    verifiedAck = ack
                    break
                }
            }

            val ack = verifiedAck
            val stillActive = synchronized(udpLock) {
                if (activeUdpChannel === udpChannel) {
                    pendingProbeNonce = null
                    pendingProbeAck = null
                    true
                } else {
                    false
                }
            }
            if (!stillActive) return

            if (ack == null) {
                teardownUdpMedia(
                    notifyHost = false,
                    reason = ScreenUDPDeactivateReason.TIMEOUT,
                    channel = null,
                )
                return
            }

            val nowUs = monotonicMicrosProvider().coerceAtLeast(0L)
            val nowU = nowUs.toULong()
            val canActivate = synchronized(udpLock) {
                if (activeUdpChannel !== udpChannel || udpChannel.isWiped) {
                    false
                } else {
                    if (nowU >= ack.clientMonoUs) {
                        estimatedRttMs = ((nowU - ack.clientMonoUs) / 1_000uL).toInt().coerceIn(1, 2_000)
                    }
                    // Forward-guarded re-seed of udpRefTracker inside udpLock so TCP frames decoded
                    // during the probe handshake never stall UDP deltas or rewind past newer frames.
                    val latestDecodedSeq = _state.value.lastDecodedFrameSeq
                    val ref = udpRefTracker
                    if (ref != null && latestDecodedSeq > 0L &&
                        (ref.lastDecoded == 0L || (latestDecodedSeq - ref.lastDecoded).toInt() > 0)
                    ) {
                        ref.seed(latestDecodedSeq)
                    }
                    lastUdpRxUs = nowUs
                    lastUdpMediaRxUs = nowUs
                    udpBaselineHostFrames = null
                    udpUnackedFrameAdvanceSinceUs = null
                    udpMediaCaughtUp = false
                    udpActivated = true
                    true
                }
            }
            if (!canActivate) return

            sendMessage(
                ScreenHostMessage.UdpActivate(
                    sessionId = sessionId,
                    generation = generation and 0xFFFF,
                    probeNonce = ack.probeNonce,
                    pathToken = ack.pathToken,
                ),
                tcpChannel,
            )
            _state.update { it.copy(transportKind = ScreenTransportKind.UDP_ACTIVE) }
        } catch (ce: CancellationException) {
            throw ce
        } catch (_: Throwable) {
            teardownUdpMedia(
                notifyHost = false,
                reason = ScreenUDPDeactivateReason.PATH_CHANGE,
                channel = null,
            )
        }
    }

    private fun handleUdpDatagram(datagram: ByteArray) {
        val nowUs = monotonicMicrosProvider()
        var ackToComplete: Pair<CompletableDeferred<ScreenUDPProbeAck>, ScreenUDPProbeAck>? = null
        var heartbeatReply: ByteArray? = null
        var feedbackDatagram: ByteArray? = null
        var requestTcpKeyframe = false
        var triggerLossFallback = false
        val framesToRender = ArrayList<Pair<ScreenUDPCompletedFrame, Pair<net.potafree.shinphony.core.screenproto.ScreenUDPInlineMeta?, ByteArray>>>()
        var formatToSubmit: Pair<ScreenHostCodec, List<ByteArray>>? = null

        synchronized(udpLock) {
            val channel = activeUdpChannel ?: return
            val opened = channel.openDetailed(datagram)
            if (opened !is ScreenUDPSecureChannel.Opened.Ok) {
                return
            }
            val header = opened.header
            val inner = opened.inner

            when (header.type) {
                ScreenUDPPacketType.PROBE_ACK -> {
                    val ack = ScreenUDPProbeAck.decode(inner) ?: return
                    val expectedNonce = pendingProbeNonce
                    val deferred = pendingProbeAck
                    if (expectedNonce != null && deferred != null && ack.probeNonce == expectedNonce) {
                        ackToComplete = deferred to ack
                    }
                }

                ScreenUDPPacketType.HEARTBEAT -> {
                    val hb = ScreenUDPHeartbeat.decode(inner) ?: return
                    lastUdpRxUs = nowUs
                    recordUdpLossWindowLocked(nowUs, header.seq)
                    val replyInner = ScreenUDPHeartbeat(
                        senderMonoUs = nowUs.coerceAtLeast(0L).toULong(),
                        echoedPeerMonoUs = hb.senderMonoUs,
                    ).encoded()
                    heartbeatReply = channel.seal(ScreenUDPPacketType.HEARTBEAT, replyInner)
                }

                ScreenUDPPacketType.VIDEO_SHARD,
                ScreenUDPPacketType.FEC_SHARD,
                -> {
                    val reassembler = udpReassembler ?: return
                    val refTracker = udpRefTracker ?: return
                    val epochTracker = udpEpochTracker ?: return

                    lastUdpRxUs = nowUs
                    lastUdpMediaRxUs = nowUs
                    udpUnackedFrameAdvanceSinceUs = null
                    udpMediaCaughtUp = true
                    udpPacketsReceived += 1L
                    recordUdpLossWindowLocked(nowUs, header.seq)

                    reassembler.onShard(inner, nowUs)
                    val expired = reassembler.expire(nowUs, UDP_REORDER_DEADLINE_US)
                    for (lostSeq in expired) {
                        refTracker.markLost(lostSeq)
                    }
                    for (completed in reassembler.takeCompleted()) {
                        refTracker.push(completed, nowUs)
                    }
                    val readyFrames = refTracker.drain(nowUs) { seq -> reassembler.inProgress(seq) }
                    for (frame in readyFrames) {
                        val split = ScreenUDPEnvelope.split(frame.flags, frame.envelope) ?: continue
                        val meta = split.first
                        if (meta != null && epochTracker.offerFormat(frame.formatEpoch)) {
                            ScreenHostCodec.fromRaw(meta.codec)?.let { codec ->
                                formatToSubmit = codec to meta.parameterSets
                            }
                        }
                        if (meta != null && meta.regionW > 0 && meta.regionH > 0) {
                            epochTracker.offerRegion(frame.regionEpoch)
                        }
                        framesToRender.add(frame to split)
                    }

                    val rttMs = estimatedRttMs
                    val needsKeyframe = refTracker.keyframeRequestDue(nowUs, rttMs)
                    val nacks = reassembler.collectNacks(nowUs, rttMs)
                    var minSeq = header.seq
                    var maxSeq = header.seq
                    for (sample in udpLossWindow) {
                        if (sample.seq < minSeq) minSeq = sample.seq
                        if (sample.seq > maxSeq) maxSeq = sample.seq
                    }
                    val windowReceived = udpLossWindow.size.toLong()
                    val expected = if (maxSeq >= minSeq) {
                        (maxSeq - minSeq + 1uL).toLong()
                    } else {
                        windowReceived
                    }
                    val lost = (expected - windowReceived).coerceAtLeast(0L)
                    val lossQ16 = when {
                        expected <= 0L || lost <= 0L -> 0
                        lost >= expected -> 65_535
                        else -> ((lost.toDouble() / expected.toDouble()) * 65_535.0).toInt().coerceIn(0, 65_535)
                    }

                    if (needsKeyframe || nacks.isNotEmpty() || (nowUs - udpLastFeedbackUs >= UDP_FEEDBACK_INTERVAL_US)) {
                        udpLastFeedbackUs = nowUs
                        val fb = ScreenUDPMediaFeedback(
                            lastDecodedFrameSeq = refTracker.lastDecoded,
                            lastCompleteFrameSeq = reassembler.newestFrame,
                            lossQ16 = lossQ16,
                            sshRttMs = rttMs,
                            ackSeq = header.seq.toLong(),
                            flags = if (needsKeyframe) ScreenUDPMediaFeedback.KEYFRAME_REQUEST else 0,
                            nacks = nacks,
                        )
                        feedbackDatagram = channel.seal(ScreenUDPPacketType.MEDIA_FEEDBACK, fb.encoded())
                        requestTcpKeyframe = needsKeyframe

                        if (expected >= UDP_LOSS_MIN_WINDOW && lossQ16 >= udpLossThresholdQ16) {
                            udpHighLossStreak += 1
                            if (udpHighLossStreak >= UDP_HIGH_LOSS_STREAK_LIMIT) {
                                triggerLossFallback = true
                            }
                        } else {
                            udpHighLossStreak = 0
                        }
                    }
                }

                else -> Unit
            }
        }

        ackToComplete?.let { (deferred, ack) -> deferred.complete(ack) }
        heartbeatReply?.let { renderBridge.sendUdpMedia(it) }

        formatToSubmit?.let { (codec, paramSets) ->
            _state.update { it.copy(codec = codec) }
            renderBridge.submitVideoFormat(codec, paramSets)
        }

        for ((frame, split) in framesToRender) {
            val sample = split.second
            _state.update { it.copy(lastDecodedFrameSeq = frame.frameSeq) }
            renderBridge.submitVideoFrame(
                captureMicros = frame.completedUs.coerceAtLeast(0L).toULong(),
                keyframe = frame.isKeyframe,
                frameSeq = frame.frameSeq,
                data = sample,
            )
        }

        feedbackDatagram?.let { renderBridge.sendUdpMedia(it) }
        if (requestTcpKeyframe) {
            scope.launch {
                activeChannel?.let { sendMessage(ScreenHostMessage.KeyframeRequest, it) }
            }
        }
        if (triggerLossFallback) {
            scope.launch {
                teardownUdpMedia(
                    notifyHost = true,
                    reason = ScreenUDPDeactivateReason.LOSS_THRESHOLD,
                    channel = activeChannel,
                )
            }
        }
    }

    private fun recordUdpLossWindowLocked(nowUs: Long, seq: ULong) {
        while (udpLossWindow.isNotEmpty() && nowUs - udpLossWindow.first().arrivalUs >= UDP_LOSS_WINDOW_US) {
            udpLossWindow.removeFirst()
        }
        udpLossWindow.addLast(UdpPacketSample(arrivalUs = nowUs, seq = seq))
        while (udpLossWindow.size > UDP_LOSS_WINDOW_MAX_PACKETS) {
            udpLossWindow.removeFirst()
        }
    }

    private suspend fun checkUdpStalenessAndFallback(
        hostFrames: Long?,
        channel: ScreenTcpChannel,
    ) {
        val nowUs = monotonicMicrosProvider().coerceAtLeast(0L)
        val ui = _state.value
        if (ui.desktopState != ScreenHostDesktopState.ACTIVE || ui.phase == ScreenConnectionPhase.PAUSED) {
            synchronized(udpLock) {
                udpUnackedFrameAdvanceSinceUs = null
                if (udpActivated) {
                    lastUdpRxUs = nowUs
                }
            }
            return
        }
        val stale = synchronized(udpLock) {
            if (!udpActivated || activeUdpChannel == null) {
                false
            } else {
                val noUdpAtAll = nowUs - lastUdpRxUs >= udpStaleTimeoutUs
                val mediaBlackholed = if (hostFrames != null) {
                    val baseline = udpBaselineHostFrames
                    when {
                        baseline == null || udpMediaCaughtUp || hostFrames < baseline -> {
                            udpBaselineHostFrames = hostFrames
                            udpMediaCaughtUp = false
                            udpUnackedFrameAdvanceSinceUs = null
                            false
                        }
                        hostFrames == baseline -> {
                            udpUnackedFrameAdvanceSinceUs = null
                            false
                        }
                        else -> {
                            val since = udpUnackedFrameAdvanceSinceUs
                            if (since == null) {
                                udpUnackedFrameAdvanceSinceUs = nowUs
                                false
                            } else {
                                nowUs - since >= udpStaleTimeoutUs
                            }
                        }
                    }
                } else {
                    false
                }
                noUdpAtAll || mediaBlackholed
            }
        }
        if (stale) {
            teardownUdpMedia(
                notifyHost = true,
                reason = ScreenUDPDeactivateReason.TIMEOUT,
                channel = channel,
            )
        }
    }

    private suspend fun teardownUdpMedia(
        notifyHost: Boolean,
        reason: ScreenUDPDeactivateReason,
        channel: ScreenTcpChannel?,
    ) {
        val sessionIdToNotify: ULong?
        val hadActive: Boolean
        val probeToCancel: Job?
        val deferredToCancel: CompletableDeferred<ScreenUDPProbeAck>?
        synchronized(udpLock) {
            sessionIdToNotify = activeUdpSessionId
            hadActive = activeUdpKeys != null || activeUdpChannel != null
            probeToCancel = udpProbeJob
            deferredToCancel = pendingProbeAck
            udpProbeJob = null
            pendingProbeNonce = null
            pendingProbeAck = null
            udpActivated = false
            activeUdpKeys?.wipe()
            activeUdpChannel?.wipe()
            activeUdpKeys = null
            activeUdpChannel = null
            activeUdpSessionId = null
            udpReassembler = null
            udpRefTracker = null
            udpEpochTracker = null
            udpLossWindow.clear()
            udpPacketsReceived = 0L
            lastUdpRxUs = 0L
            lastUdpMediaRxUs = 0L
            udpBaselineHostFrames = null
            udpUnackedFrameAdvanceSinceUs = null
            udpMediaCaughtUp = false
            udpHighLossStreak = 0
            lastUdpKeysWiped = true
        }
        deferredToCancel?.cancel()
        probeToCancel?.cancel()
        if (hadActive) {
            renderBridge.closeUdpMedia()
        }
        _state.update { it.copy(transportKind = ScreenTransportKind.SSH_ONLY) }
        if (notifyHost && sessionIdToNotify != null && channel != null) {
            runCatching {
                sendMessage(
                    ScreenHostMessage.UdpDeactivate(
                        sessionId = sessionIdToNotify,
                        lastDecodedFrameSeq = _state.value.lastDecodedFrameSeq,
                        reason = reason.rawValue,
                    ),
                    channel,
                )
            }
        }
    }

    private fun wipeUdpKeysImmediate() {
        val hadActive: Boolean
        val probeToCancel: Job?
        val deferredToCancel: CompletableDeferred<ScreenUDPProbeAck>?
        synchronized(udpLock) {
            hadActive = activeUdpKeys != null || activeUdpChannel != null
            probeToCancel = udpProbeJob
            deferredToCancel = pendingProbeAck
            udpProbeJob = null
            pendingProbeNonce = null
            pendingProbeAck = null
            udpActivated = false
            activeUdpKeys?.wipe()
            activeUdpChannel?.wipe()
            activeUdpKeys = null
            activeUdpChannel = null
            activeUdpSessionId = null
            udpReassembler = null
            udpRefTracker = null
            udpEpochTracker = null
            udpLossWindow.clear()
            udpPacketsReceived = 0L
            lastUdpRxUs = 0L
            lastUdpMediaRxUs = 0L
            udpBaselineHostFrames = null
            udpUnackedFrameAdvanceSinceUs = null
            udpMediaCaughtUp = false
            udpHighLossStreak = 0
            lastUdpKeysWiped = true
        }
        deferredToCancel?.cancel()
        probeToCancel?.cancel()
        if (hadActive) {
            renderBridge.closeUdpMedia()
        }
    }

    suspend fun onBackgroundPaused() {
        if (_state.value.phase == ScreenConnectionPhase.CONNECTED) {
            _state.update { it.copy(phase = ScreenConnectionPhase.PAUSED, clipboardSentNotice = false) }
        } else {
            _state.update { it.copy(clipboardSentNotice = false) }
        }
        renderBridge.setPaused(true)
        val channel = activeChannel
        teardownUdpMedia(
            notifyHost = true,
            reason = ScreenUDPDeactivateReason.PATH_CHANGE,
            channel = channel,
        )
        channel?.let { sendMessage(ScreenHostMessage.Pause, it) }
    }

    suspend fun onForegroundResumed() {
        renderBridge.setPaused(false)
        activeChannel?.let {
            sendMessage(ScreenHostMessage.Resume, it)
            sendMessage(ScreenHostMessage.KeyframeRequest, it)
        }
        if (_state.value.phase == ScreenConnectionPhase.PAUSED) {
            _state.update { it.copy(phase = ScreenConnectionPhase.CONNECTED) }
        }
    }

    suspend fun sendPointer(x: Int, y: Int, buttons: Int) {
        if (_state.value.inputBlocked) return
        clearClipboardNoticeIfShown()
        activeChannel?.let { sendMessage(ScreenHostMessage.Pointer(x, y, buttons), it) }
    }

    suspend fun sendScroll(x: Int, y: Int, dx: Int, dy: Int) {
        if (_state.value.inputBlocked) return
        clearClipboardNoticeIfShown()
        activeChannel?.let { sendMessage(ScreenHostMessage.Scroll(x, y, dx, dy), it) }
    }

    suspend fun sendKey(keysym: Long, down: Boolean) {
        if (_state.value.inputBlocked) return
        clearClipboardNoticeIfShown()
        activeChannel?.let { sendMessage(ScreenHostMessage.Key(keysym, down), it) }
    }

    suspend fun sendText(text: String) {
        if (_state.value.inputBlocked) return
        clearClipboardNoticeIfShown()
        val channel = activeChannel ?: return
        var i = 0
        while (i < text.length) {
            var end = minOf(text.length, i + MAX_TEXT_CHUNK_UTF16)
            if (end < text.length && Character.isHighSurrogate(text[end - 1])) {
                end -= 1
            }
            if (end <= i) end = minOf(text.length, i + 1)
            sendMessage(ScreenHostMessage.Text(text.substring(i, end)), channel)
            i = end
        }
    }

    suspend fun sendClipboard(text: String) {
        if (text.isEmpty()) return
        activeChannel?.let { sendMessage(ScreenHostMessage.Clipboard(text), it) }
        _state.update { it.copy(clipboardSentNotice = true) }
    }

    fun dismissClipboardNotice() {
        clearClipboardNoticeIfShown()
    }

    private fun clearClipboardNoticeIfShown() {
        if (_state.value.clipboardSentNotice) {
            _state.update { it.copy(clipboardSentNotice = false) }
        }
    }

    suspend fun selectQualityPreset(preset: ScreenQualityPreset) {
        _state.update { it.copy(qualityPreset = preset, clipboardSentNotice = false) }
        val channel = activeChannel ?: return
        val limits = preset.resolveLimits(maxScreenSidePixels = maxOf(maxWidth, maxHeight))
        sendMessage(limits.toSettingsMessage(), channel)
    }

    suspend fun cycleQualityPreset(): ScreenQualityPreset {
        val all = ScreenQualityPreset.entries
        val idx = all.indexOf(_state.value.qualityPreset).coerceAtLeast(0)
        val next = all[(idx + 1) % all.size]
        selectQualityPreset(next)
        return next
    }

    suspend fun tapSpecialKey(key: ScreenSpecialKey) {
        if (key.isModifier) {
            val nextSnapshot = synchronized(modifierLock) {
                stickyModifierTracker.tap(key)
                stickyModifierTracker.snapshot()
            }
            _state.update { it.copy(stickyModifiers = nextSnapshot, clipboardSentNotice = false) }
            return
        }
        val (heldModifiers, nextSnapshot) = synchronized(modifierLock) {
            val held = stickyModifierTracker.consume()
            held to stickyModifierTracker.snapshot()
        }
        _state.update { it.copy(stickyModifiers = nextSnapshot, clipboardSentNotice = false) }
        for (event in ScreenKeyChordBuilder.chord(heldModifiers, key.keysym)) {
            sendKey(event.keysym, event.down)
        }
    }

    fun longPressModifier(key: ScreenSpecialKey) {
        if (!key.isModifier) return
        val nextSnapshot = synchronized(modifierLock) {
            stickyModifierTracker.lock(key)
            stickyModifierTracker.snapshot()
        }
        _state.update { it.copy(stickyModifiers = nextSnapshot, clipboardSentNotice = false) }
    }

    fun clearStickyModifiers() {
        val nextSnapshot = synchronized(modifierLock) {
            stickyModifierTracker.clear()
            stickyModifierTracker.snapshot()
        }
        if (_state.value.stickyModifiers.isNotEmpty()) {
            _state.update { it.copy(stickyModifiers = nextSnapshot) }
        }
    }

    suspend fun toggleUdpEnabled() {
        val next = !_state.value.udpEnabled
        _state.update { it.copy(udpEnabled = next, clipboardSentNotice = false) }
        if (!next) {
            teardownUdpMedia(
                notifyHost = true,
                reason = ScreenUDPDeactivateReason.USER_SSH_ONLY,
                channel = activeChannel,
            )
        }
    }

    fun toggleInputMode() {
        _state.update {
            val next = if (it.inputMode == ScreenInputMode.TRACKPAD) {
                ScreenInputMode.DIRECT_TOUCH
            } else {
                ScreenInputMode.TRACKPAD
            }
            it.copy(inputMode = next, clipboardSentNotice = false)
        }
    }

    suspend fun resetZoom() {
        viewport.resetZoom()
        _state.update { it.copy(zoom = viewport.zoom, clipboardSentNotice = false) }
        renderBridge.updateViewport(viewport)
        activeChannel?.let { sendMessage(ScreenHostMessage.RegionRequest(0, 0, 0, 0), it) }
    }

    fun toggleToolbarCollapsed() {
        _state.update { it.copy(isToolbarCollapsed = !it.isToolbarCollapsed, clipboardSentNotice = false) }
    }

    fun toggleKeyboardVisible() {
        val next = !_state.value.isKeyboardVisible
        _state.update { it.copy(isKeyboardVisible = next, clipboardSentNotice = false) }
        onKeyboardToggle?.invoke(next)
    }

    fun syncKeyboardVisible(visible: Boolean) {
        if (_state.value.isKeyboardVisible != visible) {
            _state.update { it.copy(isKeyboardVisible = visible) }
        }
    }

    fun openSetupSheet() {
        _state.update { it.copy(activeSheet = ScreenActiveSheet.SETUP_STATUS, clipboardSentNotice = false) }
    }

    fun openQualitySheet() {
        _state.update { it.copy(activeSheet = ScreenActiveSheet.QUALITY, clipboardSentNotice = false) }
    }

    fun dismissSheet() {
        _state.update { it.copy(activeSheet = ScreenActiveSheet.NONE) }
    }

    suspend fun handleGestureEvents(events: List<ScreenGestureEvent>) {
        for (event in events) {
            when (event) {
                is ScreenGestureEvent.Pointer -> sendPointer(event.x, event.y, event.buttons)
                is ScreenGestureEvent.Scroll -> sendScroll(event.x, event.y, event.dx, event.dy)
                is ScreenGestureEvent.ViewportChanged -> {
                    _state.update { it.copy(zoom = event.zoom) }
                    renderBridge.updateViewport(viewport)
                }
                is ScreenGestureEvent.RegionRequest -> {
                    val r = event.rect
                    activeChannel?.let { ch ->
                        if (r == null) {
                            sendMessage(ScreenHostMessage.RegionRequest(0, 0, 0, 0), ch)
                        } else {
                            sendMessage(
                                ScreenHostMessage.RegionRequest(
                                    x = r.x.toInt().coerceAtLeast(0),
                                    y = r.y.toInt().coerceAtLeast(0),
                                    width = r.width.toInt().coerceAtLeast(0),
                                    height = r.height.toInt().coerceAtLeast(0),
                                ),
                                ch,
                            )
                        }
                    }
                }
                ScreenGestureEvent.ToggleControls -> toggleToolbarCollapsed()
            }
        }
    }

    suspend fun disconnect() {
        clearStickyModifiers()
        teardownConnection(notifyBye = true)
        _state.update {
            it.copy(
                phase = ScreenConnectionPhase.DISCONNECTED,
                activePort = null,
                transportKind = ScreenTransportKind.SSH_ONLY,
            )
        }
        onDisconnect?.invoke()
    }

    fun release() {
        clearStickyModifiers()
        readerJob?.cancel()
        readerJob = null
        wipeUdpKeysImmediate()
        synchronized(cursorLock) { cursorShapes.clear() }
        val channel = activeChannel
        activeChannel = null
        runCatching { channel?.close() }
        renderBridge.release()
        _state.update {
            it.copy(
                phase = ScreenConnectionPhase.DISCONNECTED,
                activePort = null,
                transportKind = ScreenTransportKind.SSH_ONLY,
                clipboardSentNotice = false,
            )
        }
    }

    private suspend fun teardownConnection(notifyBye: Boolean) {
        val channel = activeChannel
        teardownUdpMedia(
            notifyHost = notifyBye,
            reason = ScreenUDPDeactivateReason.PATH_CHANGE,
            channel = channel,
        )
        readerJob?.cancel()
        readerJob = null
        activeChannel = null
        synchronized(cursorLock) { cursorShapes.clear() }
        runCatching { channel?.close() }
        syncPlatform()
    }

    private suspend fun sendMessage(message: ScreenHostMessage, channel: ScreenTcpChannel) {
        sendMutex.withLock {
            runCatching { channel.write(message.encoded()) }
        }
    }

    private fun resolveEffectivePlatform(): ScreenHostPlatform {
        val live = remoteBridge.currentPlatform()
        return if (live != ScreenHostPlatform.UNKNOWN) live else _state.value.platform
    }

    private fun syncPlatform(): ScreenHostPlatform {
        val live = remoteBridge.currentPlatform()
        val effective = if (live != ScreenHostPlatform.UNKNOWN) {
            remoteBridge.recordPlatform(live)
            live
        } else {
            _state.value.platform
        }
        _state.update { it.copy(platform = effective) }
        return effective
    }

    private fun failSetup(
        kind: ScreenSetupErrorKind,
        code: String?,
        requirement: ScreenSetupRequirement? = null,
    ) {
        val latest = syncPlatform()
        val nextHookState = when {
            requirement == ScreenSetupRequirement.NEEDS_HOOK_INSTALL -> HookAppState.NO_HOOK
            requirement == ScreenSetupRequirement.NEEDS_HOOK_UPDATE -> HookAppState.HOOK_TOO_OLD
            requirement == ScreenSetupRequirement.NEEDS_APP_INSTALL -> HookAppState.NOT_INSTALLED
            requirement == ScreenSetupRequirement.SWITCHED_OFF -> HookAppState.SWITCHED_OFF
            requirement == ScreenSetupRequirement.NEEDS_PERMISSIONS -> HookAppState.NEEDS_GRANTS
            kind == ScreenSetupErrorKind.STATE_DIR_ERROR -> HookAppState.STATE_DIR_ERROR
            kind == ScreenSetupErrorKind.NO_HOOK -> HookAppState.NO_HOOK
            kind == ScreenSetupErrorKind.HOOK_TOO_OLD -> HookAppState.HOOK_TOO_OLD
            else -> _state.value.hookStatus.state
        }
        _state.update {
            it.copy(
                platform = latest,
                phase = ScreenConnectionPhase.ERROR,
                setupErrorKind = kind,
                errorCode = code,
                isBusy = false,
                hookStatus = it.hookStatus.copy(state = nextHookState, errorCode = code),
            )
        }
    }

    private fun mapAppStateToErrorKind(state: HookAppState): ScreenSetupErrorKind = when (state) {
        HookAppState.NO_HOOK -> ScreenSetupErrorKind.NO_HOOK
        HookAppState.HOOK_TOO_OLD -> ScreenSetupErrorKind.HOOK_TOO_OLD
        HookAppState.STATE_DIR_ERROR -> ScreenSetupErrorKind.STATE_DIR_ERROR
        HookAppState.SWITCHED_OFF -> ScreenSetupErrorKind.HOST_OFF
        HookAppState.NEEDS_GRANTS -> ScreenSetupErrorKind.PERMISSION_MISSING
        HookAppState.ERROR -> ScreenSetupErrorKind.OTHER
        HookAppState.NOT_INSTALLED,
        HookAppState.UPDATE_AVAILABLE,
        HookAppState.READY,
        HookAppState.UNKNOWN,
        -> ScreenSetupErrorKind.NONE
    }

    private fun mapReasonToErrorKind(reason: String): ScreenSetupErrorKind = when (reason) {
        "state-dir" -> ScreenSetupErrorKind.STATE_DIR_ERROR
        "permission-missing" -> ScreenSetupErrorKind.PERMISSION_MISSING
        "host-off" -> ScreenSetupErrorKind.HOST_OFF
        "no-desktop" -> ScreenSetupErrorKind.NO_DESKTOP
        "timeout" -> ScreenSetupErrorKind.TIMEOUT
        "no_hook" -> ScreenSetupErrorKind.NO_HOOK
        "hook_too_old" -> ScreenSetupErrorKind.HOOK_TOO_OLD
        else -> ScreenSetupErrorKind.OTHER
    }

    companion object {
        private const val MAX_TEXT_CHUNK_UTF16 = 200
        private const val MAX_CURSOR_SHAPES_CACHE = 64
        private const val DEFAULT_UDP_PROBE_ATTEMPTS = 3
        private const val DEFAULT_UDP_PROBE_ATTEMPT_TIMEOUT_MS = 300L
        private const val DEFAULT_RTT_MS = 20
        private const val UDP_REORDER_DEADLINE_US = 250_000L
        private const val UDP_FEEDBACK_INTERVAL_US = 200_000L
        // 250 ms sliding loss window (200 ms feedback cadence + 50 ms jitter margin), capped at 64 packets.
        private const val UDP_LOSS_WINDOW_US = 250_000L
        private const val UDP_LOSS_WINDOW_MAX_PACKETS = 64
        private const val DEFAULT_UDP_STALE_TIMEOUT_US = 2_000_000L
        private const val DEFAULT_UDP_LOSS_THRESHOLD_Q16 = 16_384 // 25%
        private const val UDP_LOSS_MIN_WINDOW = 16L
        private const val UDP_HIGH_LOSS_STREAK_LIMIT = 2
    }
}
