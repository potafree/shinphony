package net.potafree.shinphony.app

import java.io.IOException
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import net.potafree.shinphony.core.auth.AuthMode
import net.potafree.shinphony.core.auth.BiometricAuthenticator
import net.potafree.shinphony.core.auth.CredentialGate
import net.potafree.shinphony.core.auth.DeviceKeyError
import net.potafree.shinphony.core.auth.DeviceKeyInfo
import net.potafree.shinphony.core.auth.DeviceKeyProvider
import net.potafree.shinphony.core.auth.DeviceKeyResult
import net.potafree.shinphony.core.auth.GateOutcome
import net.potafree.shinphony.core.auth.PromptResult
import net.potafree.shinphony.core.connect.BackgroundGracePhase
import net.potafree.shinphony.core.connect.HostKeyDecision
import net.potafree.shinphony.core.connect.NetworkPathKind
import net.potafree.shinphony.core.connect.NetworkPathState
import net.potafree.shinphony.core.connect.SshAuthSpec
import net.potafree.shinphony.core.connect.SshClient
import net.potafree.shinphony.core.connect.SshConnectConfig
import net.potafree.shinphony.core.connect.SshDirectTcpIpChannel
import net.potafree.shinphony.core.connect.SshException
import net.potafree.shinphony.core.connect.SshExecResult
import net.potafree.shinphony.core.connect.SshHostKey
import net.potafree.shinphony.core.connect.SshSession
import net.potafree.shinphony.core.connect.SshSftpClient
import net.potafree.shinphony.core.connect.SshShellChannel
import net.potafree.shinphony.core.models.server.HardwareKeyPolicy
import net.potafree.shinphony.core.models.server.HostKeyTrustResult
import net.potafree.shinphony.core.models.server.KnownHostEntry
import net.potafree.shinphony.core.models.server.ServerPlatform
import net.potafree.shinphony.core.models.server.ServerProfile
import net.potafree.shinphony.core.models.server.SshAuthMethod
import net.potafree.shinphony.core.models.session.SessionProvider
import net.potafree.shinphony.core.models.session.SessionTarget
import net.potafree.shinphony.core.models.terminal.TerminalAppearance
import net.potafree.shinphony.core.models.terminal.TerminalCellPos
import net.potafree.shinphony.core.models.terminal.TerminalSelectionRange
import net.potafree.shinphony.core.mosh.HostInstruction
import net.potafree.shinphony.core.mosh.HostMessage
import net.potafree.shinphony.core.mosh.InMemoryMoshUdpSocket
import net.potafree.shinphony.core.mosh.MoshClientConfig
import net.potafree.shinphony.core.mosh.MoshCompression
import net.potafree.shinphony.core.mosh.MoshDatagramCodec
import net.potafree.shinphony.core.mosh.MoshDirection
import net.potafree.shinphony.core.mosh.MoshEndpoint
import net.potafree.shinphony.core.mosh.MoshFragment
import net.potafree.shinphony.core.mosh.MoshHostOp
import net.potafree.shinphony.core.mosh.MoshKey
import net.potafree.shinphony.core.mosh.MoshSession
import net.potafree.shinphony.core.mosh.MoshSessionState
import net.potafree.shinphony.core.mosh.MoshTransport
import net.potafree.shinphony.core.mosh.MoshWire
import net.potafree.shinphony.core.mosh.TransportInstruction
import net.potafree.shinphony.core.mosh.UserInstruction
import net.potafree.shinphony.core.mosh.UserMessage
import net.potafree.shinphony.core.mosh.VirtualMoshClock
import net.potafree.shinphony.core.pairing.PairMessage
import net.potafree.shinphony.core.pairing.PairingRelayTransport
import net.potafree.shinphony.core.pairing.PairingStage
import net.potafree.shinphony.core.pairing.SshPairHost
import net.potafree.shinphony.core.sessions.RemoteSessionDiscovery
import net.potafree.shinphony.core.sessions.RemoteShellPlatform
import net.potafree.shinphony.core.store.InMemoryKeyValueStore
import net.potafree.shinphony.core.store.InMemorySecretVault
import net.potafree.shinphony.core.screenproto.ScreenCursorState
import net.potafree.shinphony.core.screenproto.ScreenHostCodec
import net.potafree.shinphony.core.screenproto.ScreenHostMessage
import net.potafree.shinphony.core.screenproto.ScreenUDPOffer
import net.potafree.shinphony.core.screenproto.ScreenViewport
import net.potafree.shinphony.feature.onboarding.M35EndpointChange
import net.potafree.shinphony.feature.onboarding.SavedServerDraft
import net.potafree.shinphony.feature.screen.ScreenConnectionPhase
import net.potafree.shinphony.feature.screen.bridge.ScreenRenderBridge
import net.potafree.shinphony.feature.terminal.bridge.TerminalCursorMetrics
import net.potafree.shinphony.feature.terminal.bridge.TerminalHostBridge
import net.potafree.shinphony.feature.terminal.bridge.TerminalHostModes
import net.potafree.shinphony.feature.terminal.ui.TerminalOverlaySheet
import net.potafree.shinphony.kit.AppClock
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class ShinphonyAppCoordinatorTest {

    private class FakeClock(var currentMs: Long = 1_000_000L) : AppClock {
        override fun nowMillis(): Long = currentMs
    }

    private class FakeTerminalHostBridge : TerminalHostBridge {
        val sentInputs = CopyOnWriteArrayList<ByteArray>()
        val resizes = CopyOnWriteArrayList<Pair<Int, Int>>()
        var lastAppearance: TerminalAppearance = TerminalAppearance.DEFAULT
        var lastSelection: TerminalSelectionRange? = null

        override fun sendInput(bytes: ByteArray) {
            sentInputs.add(bytes.copyOf())
        }

        override fun resizeGrid(cols: Int, rows: Int) {
            resizes.add(cols to rows)
        }

        override fun scrollViewportDelta(lines: Int) = Unit
        override fun setSelection(range: TerminalSelectionRange?) {
            lastSelection = range
        }

        override fun extractSelectedText(range: TerminalSelectionRange): String = "selected"
        override fun setComposingText(text: String) = Unit
        override fun applyAppearance(appearance: TerminalAppearance, isDarkChrome: Boolean) {
            lastAppearance = appearance
        }

        override fun currentModes(): TerminalHostModes = TerminalHostModes()
        override fun cellAtPoint(xPx: Float, yPx: Float): TerminalCellPos? = TerminalCellPos(0, 0)
        override fun cursorMetrics(): TerminalCursorMetrics = TerminalCursorMetrics()
        override fun showMagnifier(xPx: Float, yPx: Float) = Unit
        override fun dismissMagnifier() = Unit
    }

    private class FakeTerminalSessionHandle(
        override val sessionId: String,
    ) : TerminalSessionHandle {
        val writtenChunks = CopyOnWriteArrayList<String>()
        val resizes = CopyOnWriteArrayList<Pair<Int, Int>>()
        var closed: Boolean = false
        private val ptyResponseLock = Any()
        private val pendingPtyResponses = ArrayDeque<ByteArray>()
        @Volatile
        var responseGenerator: ((ByteArray) -> ByteArray?)? = null
        val outputLatch = AtomicReference<CountDownLatch?>(null)

        override fun writeOutput(bytes: ByteArray) {
            writtenChunks.add(bytes.toString(Charsets.UTF_8))
            val reply = responseGenerator?.invoke(bytes)
            if (reply != null && reply.isNotEmpty()) {
                synchronized(ptyResponseLock) {
                    pendingPtyResponses.addLast(reply.copyOf())
                }
            }
            outputLatch.get()?.countDown()
        }

        override fun drainPtyResponses(): ByteArray? = synchronized(ptyResponseLock) {
            if (pendingPtyResponses.isEmpty()) return@synchronized null
            if (pendingPtyResponses.size == 1) return@synchronized pendingPtyResponses.removeFirst()
            var total = 0
            for (chunk in pendingPtyResponses) total += chunk.size
            val combined = ByteArray(total)
            var offset = 0
            while (pendingPtyResponses.isNotEmpty()) {
                val chunk = pendingPtyResponses.removeFirst()
                chunk.copyInto(combined, offset)
                offset += chunk.size
            }
            combined
        }

        override fun resize(cols: Int, rows: Int) {
            resizes.add(cols to rows)
        }

        override fun readPreviewLines(maxLines: Int): List<String> =
            writtenChunks.joinToString("").lines().filter { it.isNotBlank() }.takeLast(maxLines)

        override fun close() {
            closed = true
        }
    }

    private class FakeTerminalRuntime(
        private val clock: FakeClock,
    ) : TerminalRuntimeAdapter {
        val handles = LinkedHashMap<String, FakeTerminalSessionHandle>()
        val attachedHistory = CopyOnWriteArrayList<String?>()
        val capturedSnapshotIds = CopyOnWriteArrayList<String>()
        val sandboxInputs = CopyOnWriteArrayList<Pair<String, String>>()
        var activeHandle: FakeTerminalSessionHandle? = null
        var isPaused: Boolean = false
            private set

        override fun createSession(sessionId: String, isSandbox: Boolean): TerminalSessionHandle =
            FakeTerminalSessionHandle(sessionId).also { handles[sessionId] = it }

        override fun attachSession(handle: TerminalSessionHandle?) {
            activeHandle = handle as? FakeTerminalSessionHandle
            attachedHistory.add(handle?.sessionId)
        }

        override fun setPaused(paused: Boolean) {
            isPaused = paused
        }

        override fun captureSnapshot(
            sessionId: String,
            handle: TerminalSessionHandle,
            onCaptured: (CapturedTerminalSnapshot?) -> Unit,
        ) {
            capturedSnapshotIds.add(sessionId)
            onCaptured(
                CapturedTerminalSnapshot(
                    sessionId = sessionId,
                    capturedAtMs = clock.nowMillis(),
                    previewLines = handle.readPreviewLines(4).ifEmpty { listOf("snapshot-$sessionId") },
                    widthPx = 640,
                    heightPx = 400,
                ),
            )
        }

        override fun onSandboxInput(handle: TerminalSessionHandle, bytes: ByteArray) {
            sandboxInputs.add(handle.sessionId to bytes.toString(Charsets.UTF_8))
            handle.writeOutput(bytes)
        }

        override fun emitSandboxWelcome(handle: TerminalSessionHandle) {
            handle.writeOutput("shinphony-local ~ % ".toByteArray(Charsets.UTF_8))
        }
    }

    private class FakeShellChannel : SshShellChannel {
        private val incoming = Channel<ByteArray>(Channel.UNLIMITED)
        val writtenBytes = CopyOnWriteArrayList<String>()
        val resizes = CopyOnWriteArrayList<Pair<Int, Int>>()
        private val eof = AtomicBoolean(false)
        var closed: Boolean = false
        @Volatile
        var throwOnWrite: Boolean = false

        fun pushIncoming(text: String) {
            incoming.trySend(text.toByteArray(Charsets.UTF_8))
        }

        fun signalEof() {
            eof.set(true)
            incoming.close()
        }

        override suspend fun read(maxBytes: Int, timeoutMs: Long): ByteArray =
            incoming.receiveCatching().getOrNull() ?: ByteArray(0)

        override suspend fun write(data: ByteArray): Int {
            if (throwOnWrite || closed) {
                throw IOException("SSH shell channel is closed")
            }
            writtenBytes.add(data.toString(Charsets.UTF_8))
            return data.size
        }

        override suspend fun resize(cols: Int, rows: Int) {
            resizes.add(cols to rows)
        }

        override suspend fun sendEof() {
            signalEof()
        }

        override val isEof: Boolean
            get() = eof.get()

        override fun close() {
            closed = true
            signalEof()
        }
    }

    private class FakeDirectTcpChannel : SshDirectTcpIpChannel {
        private val inbound = Channel<ByteArray>(Channel.UNLIMITED)
        private val closedFlag = AtomicBoolean(false)

        fun enqueueWelcome() {
            inbound.trySend(ScreenHostMessage.Welcome(1, 1280, 720, ScreenHostCodec.H264).encoded())
        }

        override suspend fun read(maxBytes: Int, timeoutMs: Long): ByteArray =
            if (closedFlag.get()) ByteArray(0) else inbound.receiveCatching().getOrNull() ?: ByteArray(0)

        override suspend fun write(data: ByteArray): Int = data.size

        override fun close() {
            if (closedFlag.compareAndSet(false, true)) {
                inbound.close()
            }
        }
    }

    private class FakeScreenRenderBridge : ScreenRenderBridge {
        override fun submitVideoFormat(codec: ScreenHostCodec, parameterSets: List<ByteArray>) = Unit
        override fun submitVideoFrame(captureMicros: ULong, keyframe: Boolean, frameSeq: Long?, data: ByteArray) = Unit
        override fun updateViewport(viewport: ScreenViewport) = Unit
        override fun updateCursor(cursor: ScreenCursorState) = Unit
        override fun setPaused(paused: Boolean) = Unit
        override fun openUdpMedia(offer: ScreenUDPOffer, remoteHost: String, onPacket: (ByteArray) -> Unit): Boolean = false
        override fun sendUdpMedia(datagram: ByteArray): Boolean = false
        override fun closeUdpMedia() = Unit
        override fun release() = Unit
    }

    private class FakeSshSession(
        override val serverId: String,
        private val execHandler: (String) -> SshExecResult,
        private val shellFactory: () -> FakeShellChannel = { FakeShellChannel() },
        private val directTcpFactory: () -> FakeDirectTcpChannel = { FakeDirectTcpChannel() },
    ) : SshSession {
        private val alive = AtomicBoolean(true)
        val openedShells = CopyOnWriteArrayList<FakeShellChannel>()
        val openedDirectTcpChannels = CopyOnWriteArrayList<FakeDirectTcpChannel>()
        val executedCommands = CopyOnWriteArrayList<String>()

        override val isAlive: Boolean
            get() = alive.get()

        override suspend fun exec(command: String, stdin: ByteArray?, timeoutMs: Long): SshExecResult {
            executedCommands.add(command)
            return execHandler(command)
        }

        override suspend fun openShell(cols: Int, rows: Int, term: String): SshShellChannel =
            shellFactory().also { openedShells.add(it) }

        override suspend fun openDirectTcpIp(host: String, port: Int): SshDirectTcpIpChannel =
            directTcpFactory().also { openedDirectTcpChannels.add(it) }

        override suspend fun openSftp(): SshSftpClient {
            throw UnsupportedOperationException("Not used")
        }

        override fun close() {
            alive.set(false)
            openedShells.forEach { it.close() }
            openedDirectTcpChannels.forEach { it.close() }
        }
    }

    private class FakeSshClient(
        private val hostKeyProvider: (SshConnectConfig) -> SshHostKey,
        private val sessionFactory: (SshConnectConfig) -> FakeSshSession,
        private val credentialGate: CredentialGate? = null,
        private val deviceKeyProvider: DeviceKeyProvider? = null,
    ) : SshClient {
        val connectConfigs = CopyOnWriteArrayList<SshConnectConfig>()
        val sessions = CopyOnWriteArrayList<FakeSshSession>()

        override suspend fun connect(config: SshConnectConfig): SshSession {
            connectConfigs.add(config)
            val hostKey = hostKeyProvider(config)
            val decision = config.hostKeyVerifier.verify(hostKey)
            if (decision != HostKeyDecision.ACCEPT) {
                throw SshException.HostKeyRejected(hostKey)
            }
            val auth = config.auth
            if (auth is SshAuthSpec.HardwareDeviceKey && credentialGate != null && deviceKeyProvider != null) {
                when (
                    val outcome = credentialGate.signWithDeviceKey(
                        deviceKeyProvider = deviceKeyProvider,
                        keyAlias = auth.keyAlias,
                        payload = "ssh-auth-challenge".toByteArray(Charsets.UTF_8),
                        mode = auth.authMode,
                        reason = auth.promptReason,
                    )
                ) {
                    is GateOutcome.Unlocked -> Unit
                    GateOutcome.AuthRequired -> throw SshException.AuthRequired(auth.keyAlias)
                    is GateOutcome.KeyInvalidated -> throw SshException.AuthFailed("invalidated:${outcome.keyAlias}")
                    is GateOutcome.Failed -> throw SshException.AuthFailed(outcome.reason)
                }
            }
            return sessionFactory(config).also { sessions.add(it) }
        }
    }

    private class FakeDeviceKeyProvider(
        private var unlocked: Boolean = false,
    ) : DeviceKeyProvider {
        override suspend fun ensureKey(
            alias: String,
            policy: HardwareKeyPolicy,
            requireBiometricAuth: Boolean,
            burstWindowSeconds: Int,
            comment: String,
        ): DeviceKeyResult<DeviceKeyInfo> = DeviceKeyResult.Success(
            DeviceKeyInfo(
                alias = alias,
                keyType = "ecdsa-sha2-nistp256",
                publicKeyBlob = byteArrayOf(1, 2, 3),
                openSshPublicKey = "ecdsa-sha2-nistp256 AAAA $comment",
                fingerprintSha256 = "SHA256:device-key-fp",
                isHardwareBacked = true,
                isStrongBoxBacked = false,
                policy = policy,
            ),
        )

        override suspend fun publicKeyInfo(alias: String): DeviceKeyResult<DeviceKeyInfo> =
            ensureKey(alias)

        override suspend fun sign(alias: String, payload: ByteArray): DeviceKeyResult<ByteArray> =
            if (unlocked) {
                DeviceKeyResult.Success(byteArrayOf(9, 8, 7))
            } else {
                DeviceKeyResult.Error(DeviceKeyError.AuthenticationRequired(alias))
            }

        fun setUnlocked(value: Boolean) {
            unlocked = value
        }

        override suspend fun deleteKey(alias: String): Boolean = true
        override suspend fun isHardwareBacked(alias: String): Boolean = true
    }

    private fun darwinDiscoveryExec(command: String): SshExecResult = when {
        command == "uname -s" -> SshExecResult(0, "Darwin\n".toByteArray(), ByteArray(0))
        command == RemoteShellPlatform.POSIX_PROBE_COMMAND ->
            SshExecResult(0, "${RemoteShellPlatform.POSIX_MARKER}\n".toByteArray(), ByteArray(0))
        command.contains(RemoteSessionDiscovery.TMUX_MARKER) -> {
            val out = buildString {
                append("${RemoteSessionDiscovery.TMUX_MARKER}\n")
                append("${RemoteSessionDiscovery.AVAILABLE_MARKER}\n")
                append("dev${RemoteSessionDiscovery.FIELD_MARKER}1${RemoteSessionDiscovery.FIELD_MARKER}2${RemoteSessionDiscovery.FIELD_MARKER}\$1${RemoteSessionDiscovery.FIELD_MARKER}4242${RemoteSessionDiscovery.FIELD_MARKER}1700000000${RemoteSessionDiscovery.FIELD_MARKER}/workspace/app\n")
                append("${RemoteSessionDiscovery.TMUX_WINDOWS_MARKER}\n")
                append("dev${RemoteSessionDiscovery.FIELD_MARKER}0${RemoteSessionDiscovery.FIELD_MARKER}editor${RemoteSessionDiscovery.FIELD_MARKER}1${RemoteSessionDiscovery.FIELD_MARKER}1\n")
            }
            SshExecResult(0, out.toByteArray(), ByteArray(0))
        }
        command.contains("screen status --json") -> SshExecResult(
            0,
            """{"v":1,"installed":true,"running":true,"enabled":true,"permissions":{"screen":true,"input":true},"desktop":"aqua","ports":[47310]}""".toByteArray(),
            ByteArray(0),
        )
        command.contains("screen arm --json") -> SshExecResult(0, """{"ok":true}""".toByteArray(), ByteArray(0))
        else -> SshExecResult(127, ByteArray(0), ByteArray(0))
    }

    private data class Harness(
        val coordinator: ShinphonyAppCoordinator,
        val clock: FakeClock,
        val kvStore: InMemoryKeyValueStore,
        val secretVault: InMemorySecretVault,
        val runtime: FakeTerminalRuntime,
        val bridge: FakeTerminalHostBridge,
        val sshClient: FakeSshClient,
        val deviceKeyProvider: FakeDeviceKeyProvider,
        val biometricPromptCount: AtomicInteger,
        val graceStarts: AtomicInteger,
        val graceStops: AtomicInteger,
    )

    private fun TestScope.buildHarness(
        hostKeyFingerprint: () -> String = { "SHA256:host-fp-v1" },
        execHandler: (String) -> SshExecResult = ::darwinDiscoveryExec,
        shellFactory: () -> FakeShellChannel = { FakeShellChannel() },
        directTcpFactory: () -> FakeDirectTcpChannel = { FakeDirectTcpChannel().apply { enqueueWelcome() } },
        screenRenderBridgeFactory: (() -> ScreenRenderBridge)? = null,
        moshSessionFactory: ((MoshEndpoint, (MoshHostOp) -> Unit) -> MoshSession)? = null,
        graceServiceAllowed: () -> Boolean = { true },
        biometricSucceeds: () -> Boolean = { true },
        deviceKeyUnlockedInitially: Boolean = false,
    ): Harness {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock()
        val kvStore = InMemoryKeyValueStore()
        val secretVault = InMemorySecretVault()
        val runtime = FakeTerminalRuntime(clock)
        val bridge = FakeTerminalHostBridge()
        val deviceKeyProvider = FakeDeviceKeyProvider(unlocked = deviceKeyUnlockedInitially)
        val promptCount = AtomicInteger(0)
        val authenticator = BiometricAuthenticator { _, _ ->
            promptCount.incrementAndGet()
            if (biometricSucceeds()) {
                deviceKeyProvider.setUnlocked(true)
                PromptResult.Authenticated
            } else {
                PromptResult.Cancelled
            }
        }
        val credentialGate = CredentialGate(authenticator = authenticator, clock = clock)
        val sshClient = FakeSshClient(
            hostKeyProvider = { cfg ->
                SshHostKey(
                    host = cfg.host,
                    port = cfg.port,
                    keyType = "ssh-ed25519",
                    fingerprintSha256 = hostKeyFingerprint(),
                    rawKeyBytes = hostKeyFingerprint().toByteArray(),
                )
            },
            sessionFactory = { cfg ->
                FakeSshSession(
                    serverId = cfg.serverId,
                    execHandler = execHandler,
                    shellFactory = shellFactory,
                    directTcpFactory = directTcpFactory,
                )
            },
            credentialGate = credentialGate,
            deviceKeyProvider = deviceKeyProvider,
        )
        val graceStarts = AtomicInteger(0)
        val graceStops = AtomicInteger(0)
        val coordinator = ShinphonyAppCoordinator(
            scope = backgroundScope,
            ioDispatcher = dispatcher,
            clock = clock,
            keyValueStore = kvStore,
            secretVault = secretVault,
            sshClient = sshClient,
            deviceKeyProvider = deviceKeyProvider,
            credentialGate = credentialGate,
            pairingRelayTransport = object : PairingRelayTransport {
                override suspend fun post(path: String, auth: String?, bodyJson: String): String = "{}"
            },
            terminalBridge = bridge,
            terminalRuntime = runtime,
            screenRenderBridgeFactory = screenRenderBridgeFactory,
            moshSessionFactory = moshSessionFactory,
            startGraceService = {
                graceStarts.incrementAndGet()
                graceServiceAllowed()
            },
            stopGraceService = {
                graceStops.incrementAndGet()
            },
        )
        return Harness(
            coordinator = coordinator,
            clock = clock,
            kvStore = kvStore,
            secretVault = secretVault,
            runtime = runtime,
            bridge = bridge,
            sshClient = sshClient,
            deviceKeyProvider = deviceKeyProvider,
            biometricPromptCount = promptCount,
            graceStarts = graceStarts,
            graceStops = graceStops,
        )
    }

    @Test
    fun initialDestinationIsHomeAndCrudWithM35EvictsPoolAndClearsCaches() = runTest {
        val h = buildHarness()
        h.coordinator.initialize()
        advanceUntilIdle()

        assertEquals(AppDestination.HOME, h.coordinator.state.value.destination)

        val profile = ServerProfile(
            id = "srv-work",
            name = "Workstation",
            host = "203.0.113.10",
            port = 22,
            username = "dev",
            authMethod = SshAuthMethod.PASSWORD,
        )
        h.coordinator.saveServerDraft(
            SavedServerDraft(
                profile = profile,
                password = "secret-password",
                privateKeyPem = null,
                passphrase = null,
                endpointChange = M35EndpointChange(hostChanged = false, portChanged = false),
            ),
        )
        advanceUntilIdle()

        assertEquals(1, h.coordinator.homeController.state.value.snapshot.computers.size)
        assertEquals("Workstation", h.coordinator.homeController.state.value.snapshot.computers.first().server.name)

        // Trust host key and connect so pool has active lease & platform store is populated.
        h.coordinator.knownHostStore.trust(
            KnownHostEntry("203.0.113.10", 22, "ssh-ed25519", "SHA256:host-fp-v1", "2026-12-28T00:00:00Z"),
        )
        val connected = h.coordinator.connectServer("srv-work", AuthMode.INTERACTIVE)
        assertTrue(connected)
        assertEquals(ServerPlatform.DARWIN, h.coordinator.serverPlatformStore.read("srv-work"))
        assertTrue(h.coordinator.serviceLeasePool.activeRefCount("srv-work") > 0)

        // M35: Edit host -> clears cached platform, old host key, custom titles, AND evicts ServiceLeasePool!
        h.coordinator.saveServerDraft(
            SavedServerDraft(
                profile = profile.copy(host = "203.0.113.11"),
                password = "secret-password",
                privateKeyPem = null,
                passphrase = null,
                endpointChange = M35EndpointChange(hostChanged = true, portChanged = false),
            ),
        )
        advanceUntilIdle()

        assertNull(h.coordinator.serverPlatformStore.read("srv-work"))
        assertEquals(
            HostKeyTrustResult.UNKNOWN,
            h.coordinator.knownHostStore.verify("203.0.113.10", 22, "ssh-ed25519", "SHA256:host-fp-v1"),
        )
        assertEquals(0, h.coordinator.serviceLeasePool.activeRefCount("srv-work"))

        // Delete server -> removes profile and clears Home computers.
        assertTrue(h.coordinator.deleteServer("srv-work"))
        advanceUntilIdle()
        assertTrue(h.coordinator.homeController.state.value.snapshot.computers.isEmpty())
    }

    @Test
    fun tofuUnknownTrustsHostAndRunsDiscoveryWhileMismatchRejectsCleanly() = runTest {
        var activeFingerprint = "SHA256:host-fp-v1"
        val h = buildHarness(hostKeyFingerprint = { activeFingerprint })
        h.coordinator.initialize()

        val profile = ServerProfile(
            id = "srv-tofu",
            name = "Build Box",
            host = "203.0.113.20",
            port = 22,
            username = "builder",
            authMethod = SshAuthMethod.PASSWORD,
        )
        h.coordinator.saveServerDraft(
            SavedServerDraft(profile, "pw", null, null, M35EndpointChange(false, false)),
        )

        // First connect to unknown host suspends awaiting user TOFU decision.
        val connectJob = async { h.coordinator.connectServer("srv-tofu", AuthMode.INTERACTIVE) }
        advanceUntilIdle()

        val prompt = h.coordinator.state.value.pendingTofu
        assertTrue("Expected UnknownHost TOFU prompt, got $prompt", prompt is PendingTofuPrompt.UnknownHost)
        assertEquals("SHA256:host-fp-v1", prompt!!.hostKey.fingerprintSha256)

        h.coordinator.respondToTofu(HostKeyDecision.ACCEPT)
        advanceUntilIdle()

        assertTrue(connectJob.await())
        assertNull(h.coordinator.state.value.pendingTofu)
        assertEquals(
            HostKeyTrustResult.MATCHED,
            h.coordinator.knownHostStore.verify("203.0.113.20", 22, "ssh-ed25519", "SHA256:host-fp-v1"),
        )
        assertEquals(ServerPlatform.DARWIN, h.coordinator.serverPlatformStore.read("srv-tofu"))
        assertTrue(
            "Expected discovered tmux session in HomeController",
            h.coordinator.homeController.state.value.discoveredTargets.any { it.target.name == "dev" },
        )

        // Evict lease and change server fingerprint -> Mismatch warning shown and connection rejected!
        h.coordinator.serviceLeasePool.evict("srv-tofu")
        activeFingerprint = "SHA256:attacker-fp-v2"
        val mismatchOk = h.coordinator.connectServer("srv-tofu", AuthMode.INTERACTIVE)
        assertFalse(mismatchOk)
        val mismatchPrompt = h.coordinator.state.value.pendingTofu
        assertTrue("Expected HostKeyMismatch prompt, got $mismatchPrompt", mismatchPrompt is PendingTofuPrompt.HostKeyMismatch)
        assertEquals(
            HostKeyTrustResult.MATCHED,
            h.coordinator.knownHostStore.verify("203.0.113.20", 22, "ssh-ed25519", "SHA256:host-fp-v1"),
        )
        h.coordinator.dismissTofuPrompt()
        assertNull(h.coordinator.state.value.pendingTofu)
    }

    @Test
    fun livePtyStreamsOutputForwardsInputResizeAndHotSwapsSingleSurfaceWithSnapshots() = runTest {
        val channels = CopyOnWriteArrayList<FakeShellChannel>()
        val h = buildHarness(shellFactory = { FakeShellChannel().also { channels.add(it) } })
        h.coordinator.initialize()

        val profile = ServerProfile(
            id = "srv-pty",
            name = "Dev Box",
            host = "203.0.113.30",
            port = 22,
            username = "dev",
            authMethod = SshAuthMethod.PASSWORD,
        )
        h.coordinator.saveServerDraft(
            SavedServerDraft(profile, "pw", null, null, M35EndpointChange(false, false)),
        )
        h.coordinator.knownHostStore.trust(
            KnownHostEntry("203.0.113.30", 22, "ssh-ed25519", "SHA256:host-fp-v1", "2026-12-28T00:00:00Z"),
        )

        val tab1 = h.coordinator.openNewShell("srv-pty")
        assertNotNull(tab1)
        assertEquals(AppDestination.TERMINAL, h.coordinator.state.value.destination)
        assertEquals(tab1, h.runtime.activeHandle?.sessionId)

        channels[0].pushIncoming("welcome-from-ssh\r\n")
        runCurrent()
        assertTrue(h.runtime.handles[tab1]!!.writtenChunks.any { it.contains("welcome-from-ssh") })

        h.coordinator.sendActiveTerminalInput("ls -la\r".toByteArray(Charsets.UTF_8))
        h.coordinator.resizeActiveTerminal(cols = 120, rows = 40)
        runCurrent()

        assertTrue(channels[0].writtenBytes.any { it == "ls -la\r" })
        assertTrue(channels[0].resizes.contains(120 to 40))

        // Open second tab -> captures snapshot of tab1 and hot-swaps surface without recreating host!
        val tab2 = h.coordinator.openLocalSandboxSession(title = "Local Sandbox")
        assertEquals(tab2, h.runtime.activeHandle?.sessionId)
        assertTrue("Expected snapshot capture for outgoing tab1", h.runtime.capturedSnapshotIds.contains(tab1))
        assertTrue(h.coordinator.homeController.state.value.thumbnails.containsKey(tab1))

        // Navigating Terminal -> Home captures snapshot of tab2 and pauses surface.
        h.coordinator.navigateToHome()
        assertEquals(AppDestination.HOME, h.coordinator.state.value.destination)
        assertTrue(h.runtime.isPaused)
        assertTrue(h.runtime.capturedSnapshotIds.contains(tab2))

        // Switching back to tab1 resumes surface and hot-swaps handle cleanly.
        h.coordinator.switchToTab(tab1!!)
        assertEquals(AppDestination.TERMINAL, h.coordinator.state.value.destination)
        assertFalse(h.runtime.isPaused)
        assertSame(h.runtime.handles[tab1], h.runtime.activeHandle)
    }

    @Test
    fun persistentRenameAndPinUpdateRegistryStoreHomeAndTerminalTitle() = runTest {
        val h = buildHarness()
        h.coordinator.initialize()

        val profile = ServerProfile(
            id = "srv-ren",
            name = "Mac Mini",
            host = "203.0.113.40",
            port = 22,
            username = "dev",
            authMethod = SshAuthMethod.PASSWORD,
        )
        h.coordinator.saveServerDraft(
            SavedServerDraft(profile, "pw", null, null, M35EndpointChange(false, false)),
        )
        h.coordinator.knownHostStore.trust(
            KnownHostEntry("203.0.113.40", 22, "ssh-ed25519", "SHA256:host-fp-v1", "2026-12-28T00:00:00Z"),
        )
        val target = SessionTarget(
            provider = SessionProvider.TMUX,
            identity = SessionTarget.tmuxIdentity(4242, "\$1", 1700000000L),
            name = "dev",
            tmuxServerPid = 4242,
            tmuxSessionId = "\$1",
            tmuxSessionCreated = 1700000000L,
        )

        val tabId = h.coordinator.attachRemoteTarget("srv-ren", target)
        assertNotNull(tabId)
        assertTrue(h.coordinator.renameActiveSession("Release Pipeline"))
        advanceUntilIdle()

        assertEquals("Release Pipeline", h.coordinator.terminalWorkspaceController.state.value.sessionTitle)
        assertEquals(
            "Release Pipeline",
            h.coordinator.state.value.openRegistry.sessions.first { it.id == tabId }.title,
        )
        assertEquals(
            "Release Pipeline",
            h.coordinator.sessionCustomTitleStore.get("srv-ren", target),
        )
        val card = h.coordinator.homeController.state.value.snapshot.continueWorking.first { it.openSessionId == tabId }
        assertEquals("Release Pipeline", card.title)

        // Pin & unpin persist through HomePinStore.
        h.coordinator.homeController.togglePin(card)
        runCurrent()
        assertEquals(1, h.coordinator.homePinStore.list().size)
        assertTrue(h.coordinator.homeController.state.value.snapshot.pinned.any { it.openSessionId == tabId })

        val pinnedCard = h.coordinator.homeController.state.value.snapshot.pinned.first { it.openSessionId == tabId }
        h.coordinator.homeController.togglePin(pinnedCard)
        runCurrent()
        assertTrue(h.coordinator.homePinStore.list().isEmpty())
    }

    @Test
    fun backgroundGracePausesImmediatelyDisconnectsOnTimeoutAndSilentReattachHasZeroBiometricPrompts() = runTest {
        val h = buildHarness(deviceKeyUnlockedInitially = false)
        h.coordinator.initialize()

        val profile = ServerProfile(
            id = "srv-bio",
            name = "Secure Host",
            host = "203.0.113.50",
            port = 22,
            username = "ops",
            authMethod = SshAuthMethod.DEVICE_KEY,
            identityKeyId = "se-p256:test-key",
        )
        h.coordinator.saveServerDraft(
            SavedServerDraft(profile, null, null, null, M35EndpointChange(false, false)),
        )
        h.coordinator.knownHostStore.trust(
            KnownHostEntry("203.0.113.50", 22, "ssh-ed25519", "SHA256:host-fp-v1", "2026-12-28T00:00:00Z"),
        )

        // Explicit interactive connect prompts biometric once and unlocks key.
        val tabId = h.coordinator.openNewShell("srv-bio")
        assertNotNull(tabId)
        assertEquals(1, h.biometricPromptCount.get())
        assertTrue(h.coordinator.serviceLeasePool.activeRefCount("srv-bio") > 0)

        // Configuration change does NOT start grace or disconnect.
        h.coordinator.onActivityStop(isChangingConfigurations = true)
        assertEquals(0, h.graceStarts.get())
        assertEquals(BackgroundGracePhase.FOREGROUND, h.coordinator.state.value.gracePhase)

        // Real background stop pauses surface immediately & starts 120s grace service.
        h.coordinator.onActivityStop(isChangingConfigurations = false)
        assertTrue(h.runtime.isPaused)
        assertEquals(1, h.graceStarts.get())
        assertEquals(BackgroundGracePhase.GRACE_ACTIVE, h.coordinator.state.value.gracePhase)

        // Lock device key again so silent reattach would fail if it tried interactive prompt.
        h.deviceKeyProvider.setUnlocked(false)
        val promptsBeforeGraceExpiry = h.biometricPromptCount.get()

        // Grace timeout captures snapshot and disconnects all SSH leases.
        h.coordinator.graceCoordinator.onGraceTimeout()
        runCurrent()
        assertEquals(BackgroundGracePhase.DISCONNECTED, h.coordinator.state.value.gracePhase)
        assertEquals(0, h.coordinator.serviceLeasePool.activeRefCount("srv-bio"))

        // Returning to foreground triggers SILENT reattach -> ZERO biometric prompts!
        h.coordinator.onActivityStart()
        runCurrent()
        assertEquals(
            "Silent foreground reattach must trigger 0 biometric prompts",
            promptsBeforeGraceExpiry,
            h.biometricPromptCount.get(),
        )
        assertEquals(BackgroundGracePhase.FOREGROUND, h.coordinator.state.value.gracePhase)
        assertFalse(h.runtime.isPaused)

        // Network path online transition updates state cleanly.
        h.coordinator.onNetworkStateChanged(NetworkPathState(NetworkPathKind.ONLINE_WIFI, isMetered = false, generation = 2L))
        assertEquals(NetworkPathKind.ONLINE_WIFI, h.coordinator.state.value.networkState.kind)
    }

    @Test
    fun pairingCompletedAndPredictiveBackPriorityOrderWorkCleanly() = runTest {
        val h = buildHarness()
        h.coordinator.initialize()

        val pairedProfile = ServerProfile(
            id = "srv-paired",
            name = "Paired Mac",
            host = "203.0.113.60",
            port = 22,
            username = "alice",
            authMethod = SshAuthMethod.DEVICE_KEY,
            identityKeyId = "se-p256:paired",
        )
        val hostKey = KnownHostEntry("203.0.113.60", 22, "ssh-ed25519", "SHA256:paired-fp", "2026-12-28T00:00:00Z")
        val dummyPairHost = SshPairHost(
            name = "Paired Mac",
            address = "203.0.113.60",
            port = 22,
            username = "alice",
            pins = setOf("SHA256:paired-fp"),
            helperHash = "abcdef123456",
            message = PairMessage(payload = "e30=", mac = "mac"),
        )
        h.coordinator.onPairingCompleted(PairingStage.Completed(pairedProfile, hostKey, dummyPairHost))
        advanceUntilIdle()

        assertEquals(AppDestination.HOME, h.coordinator.state.value.destination)
        assertEquals(
            HostKeyTrustResult.MATCHED,
            h.coordinator.knownHostStore.verify("203.0.113.60", 22, "ssh-ed25519", "SHA256:paired-fp"),
        )

        // Predictive back order: Terminal sheet -> selection -> Terminal -> Home -> false.
        h.coordinator.openLocalSandboxSession(title = "Sandbox")
        h.coordinator.terminalWorkspaceController.openAppearanceSheet()
        h.coordinator.terminalWorkspaceController.updateSelection(
            TerminalSelectionRange(TerminalCellPos(0, 0), TerminalCellPos(0, 5)),
        )
        assertTrue(h.coordinator.handleBackPress())
        assertEquals(TerminalOverlaySheet.NONE, h.coordinator.terminalWorkspaceController.state.value.activeSheet)

        assertTrue(h.coordinator.handleBackPress())
        assertNull(h.coordinator.terminalWorkspaceController.state.value.selectionRange)

        assertTrue(h.coordinator.handleBackPress())
        assertEquals(AppDestination.HOME, h.coordinator.state.value.destination)

        assertFalse(h.coordinator.handleBackPress())
    }

    @Test
    fun tofuRejectDoesNotTrustAndHomeRenameAndQuickSwitcherRouteCleanly() = runTest {
        val h = buildHarness()
        h.coordinator.initialize()

        val profile = ServerProfile(
            id = "srv-reject",
            name = "Untrusted Host",
            host = "203.0.113.70",
            port = 22,
            username = "dev",
            authMethod = SshAuthMethod.PASSWORD,
        )
        h.coordinator.saveServerDraft(
            SavedServerDraft(profile, "pw", null, null, M35EndpointChange(false, false)),
        )

        val rejectJob = async { h.coordinator.connectServer("srv-reject", AuthMode.INTERACTIVE) }
        runCurrent()
        assertTrue(h.coordinator.state.value.pendingTofu is PendingTofuPrompt.UnknownHost)
        h.coordinator.respondToTofu(HostKeyDecision.REJECT)
        runCurrent()
        assertFalse(rejectJob.await())
        assertEquals(
            HostKeyTrustResult.UNKNOWN,
            h.coordinator.knownHostStore.verify("203.0.113.70", 22, "ssh-ed25519", "SHA256:host-fp-v1"),
        )

        // Open two sandbox tabs and switch between them via Quick Switcher.
        val tabA = h.coordinator.openLocalSandboxSession(title = "Tab Alpha")
        val tabB = h.coordinator.openLocalSandboxSession(title = "Tab Beta")
        runCurrent()
        assertEquals(tabB, h.coordinator.state.value.activeTabId)

        h.coordinator.homeController.selectSwitcherPeer(tabA, nowMs = h.clock.nowMillis())
        runCurrent()
        assertEquals(tabA, h.coordinator.state.value.activeTabId)
        assertEquals("Tab Alpha", h.coordinator.terminalWorkspaceController.state.value.sessionTitle)

        // Terminal top-bar rename via HomeController activeRename updates registry + store + title.
        assertTrue(h.coordinator.beginRenameActiveSession())
        h.coordinator.homeController.updateRenameDraft("Alpha Renamed")
        assertTrue(h.coordinator.homeController.commitRename())
        runCurrent()
        assertEquals("Alpha Renamed", h.coordinator.terminalWorkspaceController.state.value.sessionTitle)
        assertEquals(
            "Alpha Renamed",
            h.coordinator.sessionCustomTitleStore.getByKey(ShinphonyAppCoordinator.LOCAL_SANDBOX_SERVER_ID, tabA),
        )
    }

    @Test
    fun tmuxWindowCardRoutesSilentReattachRestoresTargetWindowsAndRexAttachAndM35ClosesTabs() = runTest {
        val channels = CopyOnWriteArrayList<FakeShellChannel>()
        val h = buildHarness(shellFactory = { FakeShellChannel().also { channels.add(it) } })
        h.coordinator.initialize()

        val profile = ServerProfile(
            id = "srv-tmux-win",
            name = "Tmux Host",
            host = "203.0.113.75",
            port = 22,
            username = "dev",
            authMethod = SshAuthMethod.PASSWORD,
        )
        h.coordinator.saveServerDraft(
            SavedServerDraft(profile, "pw", null, null, M35EndpointChange(false, false)),
        )
        h.coordinator.knownHostStore.trust(
            KnownHostEntry("203.0.113.75", 22, "ssh-ed25519", "SHA256:host-fp-v1", "2026-12-28T00:00:00Z"),
        )
        assertTrue(h.coordinator.refreshServerDiscovery("srv-tmux-win"))
        runCurrent()

        // Clicking a tmux window card (id = "<canonical>:w<index>") routes and opens/attaches the tmux session!
        val tmuxCard = h.coordinator.homeController.state.value.snapshot.continueWorking.first { it.mux == "tmux" }
        assertTrue("Expected tmux window card ID with :w suffix, got ${tmuxCard.id}", tmuxCard.id.contains(":w"))
        h.coordinator.homeController.selectCard(tmuxCard)
        runCurrent()

        assertEquals(AppDestination.TERMINAL, h.coordinator.state.value.destination)
        val tabId = h.coordinator.state.value.activeTabId!!
        assertTrue(
            "Expected tmux attach command sent on initial open",
            channels.last().writtenBytes.any { it.contains("tmux attach-session") },
        )

        // >120s grace timeout + foreground return must silently reattach and re-send the tmux attach command!
        h.coordinator.onActivityStop(isChangingConfigurations = false)
        h.coordinator.graceCoordinator.onGraceTimeout()
        runCurrent()
        val channelCountBeforeReturn = channels.size
        h.coordinator.onActivityStart()
        runCurrent()
        assertTrue("Expected new shell channel opened on silent reattach", channels.size > channelCountBeforeReturn)
        assertTrue(
            "Silent reattach must restore tmux target instead of bare shell",
            channels.last().writtenBytes.any { it.contains("tmux attach-session") },
        )

        // Windows & Rex attach command builders handle PowerShell & Rex cleanly.
        val hcTarget = SessionTarget(provider = SessionProvider.HC, identity = "hc:t1", name = "t1")
        val winCmd = ShinphonyAppCoordinator.buildAttachCommandForPlatform(hcTarget, ServerPlatform.WINDOWS)
        assertNotNull(winCmd)
        assertTrue("Expected PowerShell-safe Windows attach command, got $winCmd", winCmd!!.contains("hc attach"))

        val rexTarget = SessionTarget(provider = SessionProvider.REX, identity = "rex:main", name = "main")
        val rexCmd = ShinphonyAppCoordinator.buildAttachCommandForPlatform(rexTarget, ServerPlatform.LINUX)
        assertNotNull(rexCmd)
        assertTrue("Expected rex attach command, got $rexCmd", rexCmd!!.contains("rex"))

        // M35 endpoint edit must close and remove stale open tabs & evict cached snapshots!
        h.coordinator.navigateToHome()
        assertTrue(h.coordinator.state.value.snapshots.containsKey(tabId))
        h.coordinator.saveServerDraft(
            SavedServerDraft(profile.copy(host = "203.0.113.76"), "pw", null, null, M35EndpointChange(true, false)),
        )
        runCurrent()
        assertTrue(
            "M35 endpoint edit must remove stale open tabs for invalidated server",
            h.coordinator.state.value.openRegistry.sessions.none { it.serverId == "srv-tmux-win" },
        )
        assertFalse(
            "M35 endpoint edit must evict cached snapshots for invalidated server tabs",
            h.coordinator.state.value.snapshots.containsKey(tabId),
        )
    }

    @Test
    fun switcherScrubResolverIgnoresSubSlopJitterAndStepsCleanlyAcrossPeers() {
        val peers = listOf("peer-0", "peer-1", "peer-2")
        val touchSlopPx = 24f
        val stepPx = 144f

        // Sub-slop vertical jitter (stationary finger tremor during 180 ms hold) must be ignored (null).
        assertNull(net.potafree.shinphony.resolveSwitcherScrubPeerId(0f, touchSlopPx, stepPx, peers))
        assertNull(net.potafree.shinphony.resolveSwitcherScrubPeerId(-10f, touchSlopPx, stepPx, peers))
        assertNull(net.potafree.shinphony.resolveSwitcherScrubPeerId(15f, touchSlopPx, stepPx, peers))

        // Crossing touchSlop upwards steps cleanly through peers and clamps at the top.
        assertEquals("peer-0", net.potafree.shinphony.resolveSwitcherScrubPeerId(-25f, touchSlopPx, stepPx, peers))
        assertEquals("peer-1", net.potafree.shinphony.resolveSwitcherScrubPeerId(-(24f + 144f + 10f), touchSlopPx, stepPx, peers))
        assertEquals("peer-2", net.potafree.shinphony.resolveSwitcherScrubPeerId(-(24f + 300f), touchSlopPx, stepPx, peers))
        assertEquals("peer-2", net.potafree.shinphony.resolveSwitcherScrubPeerId(-2000f, touchSlopPx, stepPx, peers))
    }

    @Test
    fun interactiveSshPtyAndRemoteScreenUseDistinctDedicatedSshSessionsAndCloseCleanly() = runTest {
        val h = buildHarness(screenRenderBridgeFactory = { FakeScreenRenderBridge() })
        h.coordinator.initialize()

        val profile = ServerProfile(
            id = "srv-dedicated",
            name = "Mac Mini LAN",
            host = "203.0.113.88",
            port = 22,
            username = "dev",
            authMethod = SshAuthMethod.PASSWORD,
        )
        h.coordinator.saveServerDraft(
            SavedServerDraft(profile, "pw", null, null, M35EndpointChange(false, false)),
        )
        h.coordinator.knownHostStore.trust(
            KnownHostEntry("203.0.113.88", 22, "ssh-ed25519", "SHA256:host-fp-v1", "2026-12-29T00:00:00Z"),
        )

        // 1. Open an interactive SSH PTY tab (falls back from Mosh on exit 127).
        val tabId = h.coordinator.openNewShell("srv-dedicated")
        assertNotNull(tabId)
        runCurrent()

        val pooledControlSession = h.sshClient.sessions.first()
        val ptySession = h.sshClient.sessions.firstOrNull { it.openedShells.isNotEmpty() }
        assertNotNull("Expected a session that opened the interactive PTY shell", ptySession)
        assertNotSame(
            "Interactive SSH PTY shell must use a dedicated SshSession, not the pooled control session",
            pooledControlSession,
            ptySession,
        )
        assertTrue(
            "Pooled control session must never open blocking interactive PTY shells",
            pooledControlSession.openedShells.isEmpty(),
        )

        // 2. Open Remote Screen while the PTY tab is still active.
        val screenCtrl = h.coordinator.openRemoteScreen("srv-dedicated", autoConnect = true)
        assertNotNull(screenCtrl)
        runCurrent()
        advanceUntilIdle()
        assertEquals(ScreenConnectionPhase.CONNECTED, screenCtrl!!.state.value.phase)

        val screenSession = h.sshClient.sessions.firstOrNull { it.openedDirectTcpChannels.isNotEmpty() }
        assertNotNull("Expected a session that opened Remote Screen direct-tcpip", screenSession)
        assertNotSame(
            "Remote Screen must use a dedicated SshSession distinct from pooled control session",
            pooledControlSession,
            screenSession,
        )
        assertNotSame(
            "Remote Screen must use a dedicated SshSession distinct from interactive PTY session",
            ptySession,
            screenSession,
        )
        assertTrue(ptySession!!.isAlive)
        assertTrue(screenSession!!.isAlive)
        assertTrue(pooledControlSession.isAlive)

        // 3. Closing the PTY tab closes ONLY its dedicated SshSession, keeping Screen & pooled control alive.
        h.coordinator.closeTab(tabId!!)
        runCurrent()
        assertFalse("Closing PTY tab must close its dedicated SshSession", ptySession.isAlive)
        assertTrue("Closing PTY tab must not close Remote Screen session", screenSession.isAlive)
        assertTrue("Closing PTY tab must not close pooled control session", pooledControlSession.isAlive)

        // 4. Closing Remote Screen closes its dedicated SshSession cleanly while keeping pooled control alive.
        h.coordinator.closeRemoteScreen()
        runCurrent()
        assertFalse("Closing Remote Screen must close its dedicated SshSession", screenSession.isAlive)
        assertTrue("Closing Remote Screen must not close pooled control session", pooledControlSession.isAlive)

        h.coordinator.release()
    }

    @Test
    fun sshPtyForwardsDrainedVtQueryResponsesWithoutLocalEchoAndHandlesClosedSessionSafely() = runTest {
        val shell = FakeShellChannel()
        val h = buildHarness(shellFactory = { shell })
        h.coordinator.initialize()

        val profile = ServerProfile(
            id = "srv-dsr-ssh",
            name = "DSR SSH Box",
            host = "203.0.113.91",
            port = 22,
            username = "dev",
            authMethod = SshAuthMethod.PASSWORD,
        )
        h.coordinator.saveServerDraft(
            SavedServerDraft(profile, "pw", null, null, M35EndpointChange(false, false)),
        )
        h.coordinator.knownHostStore.trust(
            KnownHostEntry("203.0.113.91", 22, "ssh-ed25519", "SHA256:host-fp-v1", "2026-12-29T00:00:00Z"),
        )

        val tabId = h.coordinator.openNewShell("srv-dsr-ssh")
        assertNotNull(tabId)
        runCurrent()

        val handle = h.runtime.handles[tabId!!]!!
        handle.responseGenerator = { bytes ->
            val text = bytes.toString(Charsets.UTF_8)
            when {
                text.contains("\u001b[6n") -> "\u001b[4;7R".toByteArray(Charsets.UTF_8)
                text.contains("\u001b[c") -> "\u001b[?62;22c".toByteArray(Charsets.UTF_8)
                else -> null
            }
        }

        // Normal output produces zero PTY writes back to remote SSH.
        shell.pushIncoming("welcome\r\n")
        runCurrent()
        assertTrue(handle.writtenChunks.any { it.contains("welcome") })
        assertTrue("Normal output must not write any response back to SSH PTY", shell.writtenBytes.isEmpty())

        // DSR \x1b[6n and DA1 \x1b[c responses are forwarded directly to SSH PTY without local echo.
        shell.pushIncoming("\u001b[4;7H\u001b[6n")
        shell.pushIncoming("\u001b[c")
        runCurrent()
        assertEquals(listOf("\u001b[4;7R", "\u001b[?62;22c"), shell.writtenBytes.toList())
        assertFalse(
            "PTY query responses must NEVER be echoed back into the local terminal",
            handle.writtenChunks.any { it.contains("\u001b[4;7R") || it.contains("\u001b[?62;22c") },
        )
        assertNull("Responses must be fully drained after forwarding", handle.drainPtyResponses())

        // Writing after remote channel failure/close must swallow errors cleanly (zero uncaught exceptions).
        shell.throwOnWrite = true
        shell.pushIncoming("\u001b[6n")
        runCurrent()

        h.coordinator.closeTab(tabId)
        runCurrent()
        h.coordinator.release()
    }

    @Test
    fun moshInboundHostBytesForwardsDrainedVtQueryResponsesWithoutLocalEchoAndStaysSafeWhenClosed() = runTest {
        val moshClock = VirtualMoshClock(20_000L)
        val key = MoshKey.fromRaw(ByteArray(16) { (it + 23).toByte() })
        val printableKey = key.printable()
        val (clientSocket, serverSocket) = InMemoryMoshUdpSocket.createLinkedPair(moshClock)
        serverSocket.open()

        val createdSessions = CopyOnWriteArrayList<MoshSession>()
        val serverTransport = MoshTransport(MoshDirection.TO_CLIENT, key, clock = moshClock)
        serverTransport.start(moshClock.nowMillis())
        val handshakeAck = TransportInstruction(
            protocolVersion = MoshWire.PROTOCOL_VERSION,
            oldNum = 0L,
            newNum = 1L,
            ackNum = 0L,
            diff = HostMessage(listOf(HostInstruction.HostBytes("mosh-ready\r\n".toByteArray()))).encoded(),
        )
        serverSocket.send(
            serverTransport.sendRawPayload(
                MoshCompression().compress(handshakeAck.encoded()),
                moshClock.nowMillis(),
            )[0],
        )

        val h = buildHarness(
            execHandler = { cmd ->
                when {
                    cmd.contains("mosh-server") -> SshExecResult(
                        exitCode = 0,
                        stdout = "\nMOSH CONNECT 60002 $printableKey\n\nmosh-server (mosh 1.4.0) [pid = 5432]\n".toByteArray(),
                        stderr = ByteArray(0),
                    )
                    else -> darwinDiscoveryExec(cmd)
                }
            },
            moshSessionFactory = { endpoint, onHostOutput ->
                MoshSession(
                    endpoint = endpoint,
                    config = MoshClientConfig(
                        sendMinDelayMs = 0L,
                        heartbeatIntervalMs = 3_000L,
                        networkTimeoutMs = 30_000L,
                    ),
                    clock = moshClock,
                    socketFactory = { _, _, _ -> clientSocket },
                    ioDispatcher = Dispatchers.IO,
                    onHostOutput = onHostOutput,
                ).also { createdSessions.add(it) }
            },
        )
        h.coordinator.initialize()

        val profile = ServerProfile(
            id = "srv-dsr-mosh",
            name = "DSR Mosh Box",
            host = "203.0.113.92",
            port = 22,
            username = "dev",
            authMethod = SshAuthMethod.PASSWORD,
        )
        h.coordinator.saveServerDraft(
            SavedServerDraft(profile, "pw", null, null, M35EndpointChange(false, false)),
        )
        h.coordinator.knownHostStore.trust(
            KnownHostEntry("203.0.113.92", 22, "ssh-ed25519", "SHA256:host-fp-v1", "2026-12-29T00:00:00Z"),
        )
        h.coordinator.serverPlatformStore.record("srv-dsr-mosh", ServerPlatform.LINUX)
        runCurrent()

        val tabId = h.coordinator.openNewShell("srv-dsr-mosh")
        assertNotNull(tabId)
        runCurrent()
        assertTrue("Expected Mosh transport active for tab", h.coordinator.isTabUsingMosh(tabId!!))

        val handle = h.runtime.handles[tabId]!!
        handle.responseGenerator = { bytes ->
            val text = bytes.toString(Charsets.UTF_8)
            if (text.contains("\u001b[6n")) "\u001b[12;34R".toByteArray(Charsets.UTF_8) else null
        }
        // Clear initial resize datagram from bootstrap before checking query writeback.
        serverSocket.takeSentInbox()

        // Deliver Mosh HostBytes containing DSR \x1b[6n query.
        val rxLatch = CountDownLatch(1)
        handle.outputLatch.set(rxLatch)
        val queryIns = TransportInstruction(
            protocolVersion = MoshWire.PROTOCOL_VERSION,
            oldNum = 1L,
            newNum = 2L,
            ackNum = 1L,
            diff = HostMessage(listOf(HostInstruction.HostBytes("\u001b[12;34H\u001b[6n".toByteArray()))).encoded(),
        )
        serverSocket.send(
            serverTransport.sendRawPayload(
                MoshCompression().compress(queryIns.encoded()),
                moshClock.nowMillis(),
            )[0],
        )
        assertTrue("Expected Mosh HostBytes delivered to handle", rxLatch.await(2, TimeUnit.SECONDS))

        // Event-driven wait via InMemoryMoshUdpSocket.receiveNext (zero polling/sleep) for the DSR reply.
        val receivedKeystrokes = mutableListOf<String>()
        val deadlineNs = System.nanoTime() + TimeUnit.SECONDS.toNanos(2)
        while (receivedKeystrokes.none { it == "\u001b[12;34R" }) {
            val remainingMs = TimeUnit.NANOSECONDS.toMillis(deadlineNs - System.nanoTime())
            if (remainingMs <= 0L) break
            val dg = serverSocket.receiveNext(remainingMs) ?: break
            val packet = MoshDatagramCodec(key).decodePacket(dg.data)
            val fragment = MoshFragment.decode(packet.payload)
            val decompressed = MoshCompression().decompress(fragment.contents)
            val ins = TransportInstruction.decode(decompressed)
            ins.diff?.let { diff ->
                for (userIns in UserMessage.decode(diff).instructions) {
                    if (userIns is UserInstruction.Keystroke) {
                        receivedKeystrokes.add(userIns.bytes.toString(Charsets.UTF_8))
                    }
                }
            }
        }

        assertTrue(
            "Expected Mosh server to receive DSR response '\\x1b[12;34R', got $receivedKeystrokes",
            receivedKeystrokes.contains("\u001b[12;34R"),
        )
        assertFalse(
            "Mosh DSR response must NEVER be echoed locally",
            handle.writtenChunks.any { it.contains("\u001b[12;34R") },
        )

        // Closing the Mosh tab cleans up safely with zero uncaught exceptions.
        h.coordinator.closeTab(tabId)
        runCurrent()
        assertEquals(MoshSessionState.STOPPED, createdSessions.single().state.value)

        serverSocket.close()
        key.clear()
        h.coordinator.release()
    }
}
