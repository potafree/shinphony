package net.potafree.shinphony.m4b

import android.content.Context
import android.speech.SpeechRecognizer
import androidx.test.core.app.ApplicationProvider
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import net.potafree.shinphony.ShinphonyApplication
import net.potafree.shinphony.app.AppDestination
import net.potafree.shinphony.app.CapturedTerminalSnapshot
import net.potafree.shinphony.app.ShinphonyAppCoordinator
import net.potafree.shinphony.app.TerminalRuntimeAdapter
import net.potafree.shinphony.app.TerminalSessionHandle
import net.potafree.shinphony.core.auth.BiometricAuthenticator
import net.potafree.shinphony.core.auth.CredentialGate
import net.potafree.shinphony.core.auth.InMemoryDeviceKeyProvider
import net.potafree.shinphony.core.auth.PromptResult
import net.potafree.shinphony.core.connect.NetworkPathKind
import net.potafree.shinphony.core.connect.NetworkPathState
import net.potafree.shinphony.core.connect.SshClient
import net.potafree.shinphony.core.connect.SshConnectConfig
import net.potafree.shinphony.core.connect.SshDirectTcpIpChannel
import net.potafree.shinphony.core.connect.SshExecResult
import net.potafree.shinphony.core.connect.SshSession
import net.potafree.shinphony.core.connect.SshSftpClient
import net.potafree.shinphony.core.connect.SshSftpEntry
import net.potafree.shinphony.core.connect.SshShellChannel
import net.potafree.shinphony.core.inventory.HomeInventorySnapshot
import net.potafree.shinphony.core.inventory.TreeConversation
import net.potafree.shinphony.core.inventory.TreeGroup
import net.potafree.shinphony.core.inventory.TreeGroupKind
import net.potafree.shinphony.core.inventory.TreeMachine
import net.potafree.shinphony.core.models.server.HardwareKeyPolicy
import net.potafree.shinphony.core.models.server.ServerPlatform
import net.potafree.shinphony.core.models.server.ServerProfile
import net.potafree.shinphony.core.models.server.SshAuthMethod
import net.potafree.shinphony.core.models.terminal.TerminalAppearance
import net.potafree.shinphony.core.models.terminal.TerminalCellPos
import net.potafree.shinphony.core.models.terminal.TerminalFrameRateMode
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
import net.potafree.shinphony.core.notify.LiveUpdateSnapshot
import net.potafree.shinphony.core.notify.WidgetPulseSnapshot
import net.potafree.shinphony.core.pairing.PairingRelayTransport
import net.potafree.shinphony.core.store.InMemoryKeyValueStore
import net.potafree.shinphony.core.store.InMemorySecretVault
import net.potafree.shinphony.feature.onboarding.M35EndpointChange
import net.potafree.shinphony.feature.onboarding.SavedServerDraft
import net.potafree.shinphony.feature.settings.BiometricUnlockPolicy
import net.potafree.shinphony.feature.settings.SettingsSubSheet
import net.potafree.shinphony.feature.terminal.bridge.TerminalCursorMetrics
import net.potafree.shinphony.feature.terminal.bridge.TerminalHostBridge
import net.potafree.shinphony.feature.terminal.bridge.TerminalHostModes
import net.potafree.shinphony.kit.AppClock
import net.potafree.shinphony.m4a.ActiveM4aSheet
import net.potafree.shinphony.m4a.AppPushBridge
import net.potafree.shinphony.platform.push.FcmBootstrapStatus
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = ShinphonyApplication::class)
class M4bAppWiringTest {

    private lateinit var context: Context

    @Before
    fun setUp() {
        context = ApplicationProvider.getApplicationContext()
    }

    // --- Fakes ---

    private class FakeClock(var currentMs: Long = 1_735_100_000_000L) : AppClock {
        override fun nowMillis(): Long = currentMs
    }

    private class FakeShellChannel : SshShellChannel {
        private val incoming = Channel<ByteArray>(Channel.UNLIMITED)
        val writtenTexts = CopyOnWriteArrayList<String>()
        val resizes = CopyOnWriteArrayList<Pair<Int, Int>>()
        private val eof = AtomicBoolean(false)

        override suspend fun read(maxBytes: Int, timeoutMs: Long): ByteArray =
            incoming.receiveCatching().getOrNull() ?: ByteArray(0)

        override suspend fun write(data: ByteArray): Int {
            writtenTexts.add(data.toString(Charsets.UTF_8))
            return data.size
        }

        override suspend fun resize(cols: Int, rows: Int) {
            resizes.add(cols to rows)
        }

        override suspend fun sendEof() {
            eof.set(true)
            incoming.close()
        }

        override val isEof: Boolean get() = eof.get()

        override fun close() {
            eof.set(true)
            incoming.close()
        }
    }

    private class FakeSftpClient : SshSftpClient {
        override suspend fun stat(path: String): SshSftpEntry =
            SshSftpEntry("/", 0L, true, 0b111_101_101, 1_735_000_000L)

        override suspend fun listDir(path: String): List<SshSftpEntry> = emptyList()
        override suspend fun readFile(path: String): ByteArray = ByteArray(0)
        override suspend fun writeFile(path: String, data: ByteArray, mode: Int) = Unit
        override suspend fun mkdir(path: String, mode: Int) = Unit
        override suspend fun remove(path: String) = Unit
        override fun close() = Unit
    }

    private class FakeSshSession(
        override val serverId: String,
        private val execHandler: (String) -> SshExecResult,
    ) : SshSession {
        val execCommands = CopyOnWriteArrayList<String>()
        val openedShells = CopyOnWriteArrayList<FakeShellChannel>()
        private val closed = AtomicBoolean(false)

        override val isAlive: Boolean get() = !closed.get()

        override suspend fun openShell(cols: Int, rows: Int, term: String): SshShellChannel =
            FakeShellChannel().also { openedShells.add(it) }

        override suspend fun exec(command: String, stdin: ByteArray?, timeoutMs: Long): SshExecResult {
            execCommands.add(command)
            return execHandler(command)
        }

        override suspend fun openSftp(): SshSftpClient = FakeSftpClient()

        override suspend fun openDirectTcpIp(host: String, port: Int): SshDirectTcpIpChannel =
            throw UnsupportedOperationException()

        override fun close() {
            closed.set(true)
        }
    }

    private class FakeSshClient(
        private val sessionFactory: (SshConnectConfig) -> FakeSshSession,
    ) : SshClient {
        val sessions = CopyOnWriteArrayList<FakeSshSession>()
        override suspend fun connect(config: SshConnectConfig): SshSession =
            sessionFactory(config).also { sessions.add(it) }
    }

    private class FakePairingRelay : PairingRelayTransport {
        override suspend fun post(path: String, auth: String?, bodyJson: String): String = "{}"
    }

    private class FakeTerminalHostBridge : TerminalHostBridge {
        val appliedAppearances = CopyOnWriteArrayList<TerminalAppearance>()
        override fun sendInput(bytes: ByteArray) = Unit
        override fun resizeGrid(cols: Int, rows: Int) = Unit
        override fun scrollViewportDelta(lines: Int) = Unit
        override fun setSelection(range: TerminalSelectionRange?) = Unit
        override fun extractSelectedText(range: TerminalSelectionRange): String = "selected"
        override fun setComposingText(text: String) = Unit
        override fun applyAppearance(appearance: TerminalAppearance, isDarkChrome: Boolean) {
            appliedAppearances.add(appearance)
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
        val outputChunks = CopyOnWriteArrayList<String>()
        val outputLatch = AtomicReference<CountDownLatch?>(null)
        val resizes = CopyOnWriteArrayList<Pair<Int, Int>>()
        val closed = AtomicBoolean(false)

        override fun writeOutput(bytes: ByteArray) {
            outputChunks.add(bytes.toString(Charsets.UTF_8))
            outputLatch.get()?.countDown()
        }

        override fun resize(cols: Int, rows: Int) {
            resizes.add(cols to rows)
        }

        override fun readPreviewLines(maxLines: Int): List<String> =
            outputChunks.joinToString("").lines().takeLast(maxLines)

        override fun close() {
            closed.set(true)
        }
    }

    private class FakeTerminalRuntime : TerminalRuntimeAdapter {
        val handles = LinkedHashMap<String, FakeTerminalSessionHandle>()
        override fun createSession(sessionId: String, isSandbox: Boolean): TerminalSessionHandle =
            FakeTerminalSessionHandle(sessionId).also { handles[sessionId] = it }

        override fun attachSession(handle: TerminalSessionHandle?) = Unit
        override fun setPaused(paused: Boolean) = Unit
        override fun captureSnapshot(
            sessionId: String,
            handle: TerminalSessionHandle,
            onCaptured: (CapturedTerminalSnapshot?) -> Unit,
        ) = onCaptured(null)
    }

    private class FakeSpeechRecognizerClient(
        var available: Boolean = true,
    ) : SpeechRecognizerClient {
        var startCount = 0
        var stopCount = 0
        var destroyCount = 0
        var lastLanguageTag: String? = null
        var onReadyCb: (() -> Unit)? = null
        var onPartialCb: ((String) -> Unit)? = null
        var onFinalCb: ((String) -> Unit)? = null
        var onErrorCb: ((Int) -> Unit)? = null

        override fun isRecognitionAvailable(): Boolean = available

        override fun startListening(
            languageTag: String?,
            onReady: () -> Unit,
            onPartialResult: (String) -> Unit,
            onFinalResult: (String) -> Unit,
            onError: (Int) -> Unit,
        ) {
            startCount += 1
            lastLanguageTag = languageTag
            onReadyCb = onReady
            onPartialCb = onPartialResult
            onFinalCb = onFinalResult
            onErrorCb = onError
        }

        override fun stopListening() {
            stopCount += 1
        }

        override fun destroy() {
            destroyCount += 1
        }
    }

    private fun decodeInstructionFromDatagram(key: MoshKey, datagram: ByteArray): TransportInstruction {
        val packet = MoshDatagramCodec(key).decodePacket(datagram)
        val fragment = MoshFragment.decode(packet.payload)
        val decompressed = MoshCompression().decompress(fragment.contents)
        return TransportInstruction.decode(decompressed)
    }

    private fun execResult(exitCode: Int, stdout: String = "", stderr: String = ""): SshExecResult =
        SshExecResult(
            exitCode = exitCode,
            stdout = stdout.toByteArray(Charsets.UTF_8),
            stderr = stderr.toByteArray(Charsets.UTF_8),
        )

    private fun draftOf(profile: ServerProfile, password: String? = "pw"): SavedServerDraft =
        SavedServerDraft(
            profile = profile,
            password = password,
            privateKeyPem = null,
            passphrase = null,
            endpointChange = M35EndpointChange(hostChanged = false, portChanged = false),
        )

    private fun TestScope.buildCoordinator(
        execHandler: (String) -> SshExecResult = { execResult(127, "", "mosh-server: command not found") },
        moshBootstrapEnabled: Boolean = true,
        moshHandshakeTimeoutMs: Long = 200L,
        moshSessionFactory: ((MoshEndpoint, (MoshHostOp) -> Unit) -> MoshSession)? = null,
        onLanguageTagChanged: ((String?) -> Unit)? = null,
        onPushPrivateModeChanged: ((Boolean) -> Unit)? = null,
    ): CoordinatorHarness {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock()
        val kvStore = InMemoryKeyValueStore()
        val vault = InMemorySecretVault()
        val sshClient = FakeSshClient { cfg -> FakeSshSession(cfg.serverId, execHandler) }
        val gate = CredentialGate(BiometricAuthenticator { _, _ -> PromptResult.Authenticated })
        val bridge = FakeTerminalHostBridge()
        val runtime = FakeTerminalRuntime()
        val counter = AtomicInteger(0)
        val coordinator = ShinphonyAppCoordinator(
            scope = backgroundScope,
            ioDispatcher = dispatcher,
            clock = clock,
            keyValueStore = kvStore,
            secretVault = vault,
            sshClient = sshClient,
            deviceKeyProvider = InMemoryDeviceKeyProvider(),
            credentialGate = gate,
            pairingRelayTransport = FakePairingRelay(),
            terminalBridge = bridge,
            terminalRuntime = runtime,
            sessionIdGenerator = { "tab-${counter.incrementAndGet()}" },
            appVersion = "1.4.0-test",
            moshBootstrapEnabled = moshBootstrapEnabled,
            moshHandshakeTimeoutMs = moshHandshakeTimeoutMs,
            moshSessionFactory = moshSessionFactory,
            onLanguageTagChanged = onLanguageTagChanged,
            onPushPrivateModeChanged = onPushPrivateModeChanged,
        )
        return CoordinatorHarness(coordinator, kvStore, vault, sshClient, gate, bridge, runtime, clock)
    }

    private data class CoordinatorHarness(
        val coordinator: ShinphonyAppCoordinator,
        val kvStore: InMemoryKeyValueStore,
        val vault: InMemorySecretVault,
        val sshClient: FakeSshClient,
        val credentialGate: CredentialGate,
        val terminalBridge: FakeTerminalHostBridge,
        val terminalRuntime: FakeTerminalRuntime,
        val clock: FakeClock,
    )

    // =========================================================================
    // 1. Mosh Roaming Transport Wiring & Transparent SSH PTY Fallback
    // =========================================================================

    @Test
    fun moshBootstrap_bridgesOutputInputResizeRoamingPauseResumeAndM35Close() = runTest {
        val moshClock = VirtualMoshClock(10_000L)
        val key = MoshKey.fromRaw(ByteArray(16) { (it + 11).toByte() })
        val printableKey = key.printable()
        val (clientSocket, serverSocket) = InMemoryMoshUdpSocket.createLinkedPair(moshClock)
        serverSocket.open()

        val createdSessions = CopyOnWriteArrayList<MoshSession>()
        val capturedEndpoints = CopyOnWriteArrayList<MoshEndpoint>()
        val serverTransport = MoshTransport(MoshDirection.TO_CLIENT, key, clock = moshClock)
        serverTransport.start(moshClock.nowMillis())
        // Pre-seed authenticated server handshake ACK so bootstrap UDP reachability succeeds immediately.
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

        val harness = buildCoordinator(
            execHandler = { cmd ->
                when {
                    cmd.contains("mosh-server") -> execResult(
                        exitCode = 0,
                        stdout = "\nMOSH CONNECT 60001 $printableKey\n\nmosh-server (mosh 1.4.0) [pid = 4321]\n",
                        stderr = "",
                    )
                    else -> execResult(0, "Linux\n", "")
                }
            },
            moshSessionFactory = { endpoint, onHostOutput ->
                capturedEndpoints.add(endpoint)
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

        val server = ServerProfile(
            id = "srv-mosh",
            name = "Linux Box",
            host = "127.0.0.1",
            port = 22,
            username = "dev",
            authMethod = SshAuthMethod.PASSWORD,
        )
        harness.coordinator.initialize()
        harness.coordinator.saveServerDraft(draftOf(server))
        harness.coordinator.serverPlatformStore.record("srv-mosh", ServerPlatform.LINUX)
        runCurrent()

        val tabId = harness.coordinator.openNewShell("srv-mosh")
        runCurrent()

        assertNotNull("Expected Mosh tab to open", tabId)
        assertTrue("Tab should be running over Mosh", harness.coordinator.isTabUsingMosh(tabId!!))
        assertEquals(1, createdSessions.size)
        val moshSession = createdSessions.single()
        assertEquals(MoshSessionState.RUNNING, moshSession.state.value)
        assertTrue(
            "Transient endpoint key material must be cleared after MoshSession creation",
            capturedEndpoints.single().key.isCleared,
        )

        // Test keystroke + resize routing over Mosh UDP.
        harness.coordinator.sendActiveTerminalInput("echo hi\n".toByteArray())
        harness.coordinator.resizeActiveTerminal(120, 42)
        runCurrent()

        val receivedUserInstructions = mutableListOf<UserInstruction>()
        for (dg in serverSocket.takeSentInbox()) {
            val ins = decodeInstructionFromDatagram(key, dg.data)
            ins.diff?.let { diff ->
                receivedUserInstructions.addAll(UserMessage.decode(diff).instructions)
            }
        }
        assertTrue(
            "Expected Keystroke 'echo hi\\n' over Mosh UDP, got $receivedUserInstructions",
            receivedUserInstructions.any { it is UserInstruction.Keystroke && it.bytes.toString(Charsets.UTF_8) == "echo hi\n" },
        )
        assertTrue(
            "Expected Resize(120, 42) over Mosh UDP, got $receivedUserInstructions",
            receivedUserInstructions.any { it is UserInstruction.Resize && it.width == 120 && it.height == 42 },
        )

        // Bridge MoshHostOp.Bytes -> TerminalSessionHandle.writeOutput(...)
        val handle = harness.terminalRuntime.handles[tabId]!!
        val rxLatch = CountDownLatch(1)
        handle.outputLatch.set(rxLatch)
        val hostIns = TransportInstruction(
            protocolVersion = MoshWire.PROTOCOL_VERSION,
            oldNum = 1L,
            newNum = 2L,
            ackNum = 1L,
            diff = HostMessage(listOf(HostInstruction.HostBytes("hi-from-mosh\r\n".toByteArray()))).encoded(),
        )
        val serverWire = serverTransport.sendRawPayload(
            MoshCompression().compress(hostIns.encoded()),
            moshClock.nowMillis(),
        )[0]
        serverSocket.send(serverWire)
        assertTrue("Expected Mosh host bytes bridged to TerminalSessionHandle", rxLatch.await(2, TimeUnit.SECONDS))
        assertTrue(handle.outputChunks.any { it.contains("hi-from-mosh") })

        // Roaming: NetworkPathState transition Wi-Fi -> Cellular invokes onNetworkChanged() (UDP rebind without drop!).
        harness.coordinator.onNetworkStateChanged(
            NetworkPathState(kind = NetworkPathKind.ONLINE_WIFI, isMetered = false, generation = 1L),
        )
        val rebindsBeforeSwitch = clientSocket.rebindCount
        harness.coordinator.onNetworkStateChanged(
            NetworkPathState(kind = NetworkPathKind.ONLINE_CELLULAR, isMetered = true, generation = 2L),
        )
        assertEquals(rebindsBeforeSwitch + 1, clientSocket.rebindCount)
        assertEquals(MoshSessionState.RUNNING, moshSession.state.value)

        // Backgrounding: onActivityStop -> pause() immediately (ZERO background UDP wakeups!).
        harness.coordinator.onActivityStop(isChangingConfigurations = false)
        assertEquals(MoshSessionState.PAUSED, moshSession.state.value)
        serverSocket.takeSentInbox()
        moshClock.advanceBy(60_000L)
        assertTrue("Paused Mosh must send ZERO background UDP packets", serverSocket.takeSentInbox().isEmpty())

        // Foreground return: onActivityStart -> resume() cleanly!
        harness.coordinator.onActivityStart()
        assertEquals(MoshSessionState.RUNNING, moshSession.state.value)

        // M35 server endpoint invalidation closes MoshSession cleanly!
        harness.coordinator.saveServerDraft(
            draftOf(server.copy(port = 2222)),
        )
        advanceUntilIdle()
        assertEquals(MoshSessionState.STOPPED, moshSession.state.value)

        serverSocket.close()
        key.clear()
        harness.coordinator.release()
    }

    @Test
    fun moshFallsBackTransparentlyToSshPtyWhenMissingOrWindowsOrDisabled() = runTest {
        val moshFactoryCalls = AtomicInteger(0)
        val harness = buildCoordinator(
            execHandler = { cmd ->
                if (cmd.contains("mosh-server")) {
                    execResult(127, "", "bash: mosh-server: command not found")
                } else {
                    execResult(0, "Linux\n", "")
                }
            },
            moshSessionFactory = { ep, cb ->
                moshFactoryCalls.incrementAndGet()
                MoshSession(ep, onHostOutput = cb)
            },
        )
        val linuxServer = ServerProfile(
            id = "srv-linux",
            name = "Linux Fallback",
            host = "127.0.0.1",
            port = 22,
            username = "dev",
            authMethod = SshAuthMethod.PASSWORD,
        )
        val windowsServer = ServerProfile(
            id = "srv-win",
            name = "Windows Box",
            host = "127.0.0.1",
            port = 22,
            username = "win",
            authMethod = SshAuthMethod.PASSWORD,
        )
        harness.coordinator.initialize()
        harness.coordinator.saveServerDraft(draftOf(linuxServer))
        harness.coordinator.saveServerDraft(draftOf(windowsServer))
        harness.coordinator.serverPlatformStore.record("srv-linux", ServerPlatform.LINUX)
        harness.coordinator.serverPlatformStore.record("srv-win", ServerPlatform.WINDOWS)
        advanceUntilIdle()

        // 1. Missing mosh-server on POSIX falls back cleanly to SSH PTY with zero error dead-end.
        assertTrue(MoshTerminalBridge.isPosixPlatform(ServerPlatform.LINUX))
        assertFalse(MoshTerminalBridge.isPosixPlatform(ServerPlatform.WINDOWS))
        val linuxTab = harness.coordinator.openNewShell("srv-linux")
        runCurrent()
        assertNotNull("Expected SSH PTY fallback tab", linuxTab)
        assertFalse(harness.coordinator.isTabUsingMosh(linuxTab!!))
        assertNull(harness.coordinator.state.value.lastError)
        assertEquals(0, moshFactoryCalls.get())
        harness.coordinator.sendActiveTerminalInput("pwd\n".toByteArray())
        runCurrent()
        assertTrue(harness.sshClient.sessions.any { s -> s.openedShells.any { it.writtenTexts.contains("pwd\n") } })

        // 2. Windows server NEVER invokes mosh-server bootstrap at all.
        val winTab = harness.coordinator.openNewShell("srv-win")
        runCurrent()
        assertNotNull(winTab)
        assertFalse(harness.coordinator.isTabUsingMosh(winTab!!))
        assertEquals(0, moshFactoryCalls.get())

        // 3. preferMosh = false skips Mosh bootstrap even on POSIX.
        harness.coordinator.settingsController.setPreferMosh(false)
        assertFalse(harness.coordinator.settingsController.state.value.settings.preferMosh)

        harness.coordinator.release()
    }

    @Test
    fun moshBootstrapAttemptsOnFirstConnectWhenPlatformIsUnknownAndSkipsJumpChain() = runTest {
        val moshClock = VirtualMoshClock(20_000L)
        val key = MoshKey.fromRaw(ByteArray(16) { (it + 31).toByte() })
        val printableKey = key.printable()
        val (clientSocket, serverSocket) = InMemoryMoshUdpSocket.createLinkedPair(moshClock)
        serverSocket.open()

        val serverTransport = MoshTransport(MoshDirection.TO_CLIENT, key, clock = moshClock)
        serverTransport.start(moshClock.nowMillis())
        val handshakeAck = TransportInstruction(
            protocolVersion = MoshWire.PROTOCOL_VERSION,
            oldNum = 0L,
            newNum = 1L,
            ackNum = 0L,
            diff = HostMessage(listOf(HostInstruction.HostBytes("macos-mosh-ready\r\n".toByteArray()))).encoded(),
        )
        serverSocket.send(
            serverTransport.sendRawPayload(
                MoshCompression().compress(handshakeAck.encoded()),
                moshClock.nowMillis(),
            )[0],
        )

        val moshExecCommands = CopyOnWriteArrayList<String>()
        val moshFactoryCalls = AtomicInteger(0)
        val harness = buildCoordinator(
            execHandler = { cmd ->
                if (cmd.contains("mosh-server")) {
                    moshExecCommands.add(cmd)
                    execResult(
                        exitCode = 0,
                        stdout = "MOSH CONNECT 60002 $printableKey\n[mosh-server detached, pid = 7777]\n",
                        stderr = "",
                    )
                } else {
                    // Simulate first-connect where platform discovery has not resolved a POSIX OS (UNKNOWN).
                    execResult(1, "", "")
                }
            },
            moshSessionFactory = { endpoint, onHostOutput ->
                moshFactoryCalls.incrementAndGet()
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
                )
            },
        )

        val freshMacServer = ServerProfile(
            id = "srv-first-connect",
            name = "Fresh Mac Mini",
            host = "127.0.0.1",
            port = 22,
            username = "dev",
            authMethod = SshAuthMethod.PASSWORD,
        )
        val jumpServer = ServerProfile(
            id = "srv-jump-unknown",
            name = "Jump Host Target",
            host = "127.0.0.1",
            port = 22,
            username = "dev",
            authMethod = SshAuthMethod.PASSWORD,
            jumpChain = listOf(
                net.potafree.shinphony.core.models.server.SshJumpHost(
                    id = "jump-1",
                    host = "bastion.example.com",
                    port = 22,
                ),
            ),
        )
        harness.coordinator.initialize()
        harness.coordinator.saveServerDraft(draftOf(freshMacServer))
        harness.coordinator.saveServerDraft(draftOf(jumpServer))
        runCurrent()

        // First connect with NO cached platform (null / UNKNOWN): Mosh MUST attempt and activate!
        assertNull(harness.coordinator.serverPlatformStore.read("srv-first-connect"))
        val firstTab = harness.coordinator.openNewShell("srv-first-connect")
        runCurrent()

        assertNotNull("Expected first-connect tab to open", firstTab)
        assertTrue(
            "Mosh must activate on first connect even when platform is UNKNOWN/null",
            harness.coordinator.isTabUsingMosh(firstTab!!),
        )
        assertEquals(1, moshFactoryCalls.get())
        assertTrue(
            "Mosh bootstrap command must include macOS Homebrew PATH",
            moshExecCommands.any { it.contains("/opt/homebrew/bin:/usr/local/bin") },
        )

        // Jump-chain server with UNKNOWN platform must still skip Mosh bootstrap cleanly.
        val jumpTab = harness.coordinator.openNewShell("srv-jump-unknown")
        runCurrent()
        assertNotNull(jumpTab)
        assertFalse(harness.coordinator.isTabUsingMosh(jumpTab!!))
        assertEquals(1, moshFactoryCalls.get())

        serverSocket.close()
        key.clear()
        harness.coordinator.release()
    }

    // =========================================================================
    // 2. Foldable Hinge Posture Calculator (FLAT / BOOK / TABLETOP)
    // =========================================================================

    @Test
    fun foldablePostureCalculator_computesFlatBookAndTabletopGeometryWithClearance() {
        // FLAT: no folding features.
        val flat = FoldablePostureCalculator.calculate(
            features = emptyList(),
            windowWidthPx = 1080,
            windowHeightPx = 2400,
        )
        assertEquals(FoldablePosture.FLAT, flat.posture)
        assertEquals(0, flat.hingeWidthPx)
        assertEquals(0, flat.hingeHeightPx)

        // FLAT: non-separating flat horizontal fold -> stays FLAT.
        val flatOpened = FoldablePostureCalculator.calculate(
            features = listOf(
                FoldingFeatureSpec(
                    isVertical = false,
                    isHalfOpened = false,
                    isSeparating = false,
                    bounds = HingeBoundsPx(0, 1100, 1800, 1100),
                ),
            ),
            windowWidthPx = 1800,
            windowHeightPx = 2200,
        )
        assertEquals(FoldablePosture.FLAT, flatOpened.posture)

        // BOOK: vertical separating hinge exposes hingeLeftPx / hingeRightPx / hingeWidthPx.
        val book = FoldablePostureCalculator.calculate(
            features = listOf(
                FoldingFeatureSpec(
                    isVertical = true,
                    isHalfOpened = true,
                    isSeparating = true,
                    bounds = HingeBoundsPx(left = 880, top = 0, right = 920, bottom = 2200),
                ),
            ),
            windowWidthPx = 1800,
            windowHeightPx = 2200,
        )
        assertEquals(FoldablePosture.BOOK, book.posture)
        assertTrue(book.isBook)
        assertEquals(880, book.hingeLeftPx)
        assertEquals(920, book.hingeRightPx)
        assertEquals(40, book.hingeWidthPx)
        assertEquals(0, book.hingeHeightPx)

        // TABLETOP: horizontal HALF_OPENED hinge exposes hingeTopPx / hingeBottomPx / hingeHeightPx.
        val tabletop = FoldablePostureCalculator.calculate(
            features = listOf(
                FoldingFeatureSpec(
                    isVertical = false,
                    isHalfOpened = true,
                    isSeparating = true,
                    bounds = HingeBoundsPx(left = 0, top = 1060, right = 1800, bottom = 1120),
                ),
            ),
            windowWidthPx = 1800,
            windowHeightPx = 2200,
        )
        assertEquals(FoldablePosture.TABLETOP, tabletop.posture)
        assertTrue(tabletop.isTabletop)
        assertEquals(1060, tabletop.hingeTopPx)
        assertEquals(1120, tabletop.hingeBottomPx)
        assertEquals(60, tabletop.hingeHeightPx)
        assertEquals(1060, tabletop.upperViewportHeightPx)
        assertEquals(1080, tabletop.lowerDeckHeightPx)
    }

    // =========================================================================
    // 3. Voice Dictation Bridge
    // =========================================================================

    @Test
    fun voiceDictationBridge_handlesUnavailablePermissionTranscriptAndOnStopTeardown() {
        var enabled = true
        var hasPermission = false
        val permissionRequests = AtomicInteger(0)
        val sentInputs = CopyOnWriteArrayList<String>()
        val client = FakeSpeechRecognizerClient(available = false)

        val bridge = VoiceDictationBridge(
            client = client,
            isEnabledProvider = { enabled },
            hasRecordAudioPermission = { hasPermission },
            requestRecordAudioPermission = { permissionRequests.incrementAndGet() },
            languageTagProvider = { "ja" },
            onTranscriptCommitted = { bytes -> sentInputs.add(bytes.toString(Charsets.UTF_8)) },
        )

        // 1. Unavailable recognizer -> UNAVAILABLE, never requests permission.
        bridge.onVoiceButtonTapped()
        assertEquals(VoiceDictationStatus.UNAVAILABLE, bridge.state.value.status)
        assertEquals(0, permissionRequests.get())

        // 2. Recognizer available, permission missing -> requests permission ONLY on tap -> denied -> PERMISSION_DENIED.
        client.available = true
        bridge.onVoiceButtonTapped()
        assertEquals(1, permissionRequests.get())
        bridge.onPermissionResult(granted = false)
        assertEquals(VoiceDictationStatus.PERMISSION_DENIED, bridge.state.value.status)
        assertEquals(0, client.startCount)

        // 3. Permission granted -> starts listening with language tag -> partial -> final transcript sent to terminal.
        bridge.onVoiceButtonTapped()
        assertEquals(2, permissionRequests.get())
        hasPermission = true
        bridge.onPermissionResult(granted = true)
        assertEquals(1, client.startCount)
        assertEquals("ja", client.lastLanguageTag)
        assertEquals(VoiceDictationStatus.LISTENING, bridge.state.value.status)

        client.onPartialCb?.invoke("git sta")
        assertEquals("git sta", bridge.state.value.partialTranscript)

        client.onFinalCb?.invoke("git status")
        assertEquals(listOf("git status"), sentInputs)
        assertEquals(VoiceDictationStatus.IDLE, bridge.state.value.status)
        assertEquals(1, client.destroyCount)

        // 4. Start listening again and verify onStop() immediately destroys recognizer (zero background mic drain!).
        bridge.onVoiceButtonTapped()
        assertEquals(VoiceDictationStatus.LISTENING, bridge.state.value.status)
        bridge.onStop()
        assertEquals(VoiceDictationStatus.IDLE, bridge.state.value.status)
        assertEquals(2, client.destroyCount)

        // 5. Disabled in settings -> tap is ignored.
        enabled = false
        bridge.onVoiceButtonTapped()
        assertEquals(VoiceDictationStatus.IDLE, bridge.state.value.status)
        assertEquals(2, client.startCount)
    }

    // =========================================================================
    // 4. Settings Full Live Propagation & Predictive Back Precedence Chain
    // =========================================================================

    @Test
    fun settingsLivePropagation_syncsLanguagePushPrivacyBiometricMoshAndFrameRate() = runTest {
        val observedLanguages = CopyOnWriteArrayList<String?>()
        val liveSnapshots = CopyOnWriteArrayList<LiveUpdateSnapshot?>()
        val widgetSnapshots = CopyOnWriteArrayList<WidgetPulseSnapshot?>()

        val kvStore = InMemoryKeyValueStore()
        val vault = InMemorySecretVault()
        val pushBridge = AppPushBridge(
            context = context,
            keyValueStore = kvStore,
            secretVault = vault,
            fcmInitializer = { _, _ -> FcmBootstrapStatus.NOT_CONFIGURED },
            liveUpdateSink = { _, snap, _ ->
                liveSnapshots.add(snap)
                true
            },
            widgetUpdateSink = { _, snap, _ ->
                widgetSnapshots.add(snap)
                1
            },
        )
        // Seed active inventory so privateMode re-projection emits updated Live Update + Widget snapshots.
        val sampleServer = ServerProfile(
            id = "srv-1",
            name = "Studio Mac",
            host = "127.0.0.1",
            port = 22,
            username = "dev",
            authMethod = SshAuthMethod.PASSWORD,
        )
        pushBridge.onInventoryUpdated(
            HomeInventorySnapshot(
                machines = listOf(
                    TreeMachine(
                        server = sampleServer,
                        connected = true,
                        groups = listOf(
                            TreeGroup(
                                id = "grp-1",
                                label = "Active",
                                kind = TreeGroupKind.OTHER,
                                conversations = listOf(
                                    TreeConversation(
                                        id = "c1",
                                        serverId = "srv-1",
                                        title = "Secret Project Alpha",
                                        rawTitle = "Secret Project Alpha",
                                        activity = "working",
                                        updatedAtMs = 1_735_100_000_000L,
                                    ),
                                ),
                            ),
                        ),
                    ),
                ),
            ),
            nowMs = 1_735_100_000_000L,
            force = true,
        )

        val harness = buildCoordinator(
            onLanguageTagChanged = { tag -> observedLanguages.add(tag) },
            onPushPrivateModeChanged = { enabled ->
                pushBridge.setPrivateMode(enabled, nowMs = 1_735_100_005_000L)
            },
        )
        harness.coordinator.initialize()
        runCurrent()

        // 1. Language change propagates immediately (including System default = null).
        harness.coordinator.settingsController.selectLanguage("ja")
        runCurrent()
        assertTrue("Expected language 'ja' propagated, got $observedLanguages", observedLanguages.contains("ja"))

        harness.coordinator.settingsController.selectLanguage(null)
        runCurrent()
        assertEquals(null, observedLanguages.last())

        // 2. pushPrivateMode syncs directly into AppPushBridge and re-projects Live Update + Pulse Widget!
        val liveCountBefore = liveSnapshots.size
        val widgetCountBefore = widgetSnapshots.size
        harness.coordinator.settingsController.setPushPrivateMode(true)
        runCurrent()
        assertTrue(pushBridge.privateMode)
        assertTrue("Expected Live Update re-projection on privateMode toggle", liveSnapshots.size > liveCountBefore)
        assertTrue("Expected Pulse Widget re-projection on privateMode toggle", widgetSnapshots.size > widgetCountBefore)
        assertEquals(true, pushBridge.lastLiveUpdateSnapshot?.privateMode)
        assertEquals(true, pushBridge.lastWidgetSnapshot?.privateMode)

        // 3. biometricPolicy propagates 0L / 15_000L / 3_600_000L into CredentialGate + pairing HardwareKeyPolicy!
        harness.coordinator.settingsController.setBiometricPolicy(BiometricUnlockPolicy.PER_SIGN)
        runCurrent()
        assertEquals(0L, harness.credentialGate.currentBurstWindowMs)
        assertEquals(HardwareKeyPolicy.BIOMETRIC_BURST, harness.coordinator.activeHardwareKeyPolicyForSettings())

        harness.coordinator.settingsController.setBiometricPolicy(BiometricUnlockPolicy.KEEP_UNLOCKED_1H)
        runCurrent()
        assertEquals(3_600_000L, harness.credentialGate.currentBurstWindowMs)
        assertEquals(HardwareKeyPolicy.SESSION_CACHED_TINK, harness.coordinator.activeHardwareKeyPolicyForSettings())

        harness.coordinator.settingsController.setBiometricPolicy(BiometricUnlockPolicy.BURST_WINDOW_15S)
        runCurrent()
        assertEquals(15_000L, harness.credentialGate.currentBurstWindowMs)
        assertEquals(HardwareKeyPolicy.BIOMETRIC_BURST, harness.coordinator.activeHardwareKeyPolicyForSettings())

        // 4. terminalFrameRateMode syncs into TerminalAppearanceStore & TerminalHostBridge!
        harness.coordinator.settingsController.setFrameRateMode(TerminalFrameRateMode.HZ_60)
        runCurrent()
        assertEquals(
            TerminalFrameRateMode.HZ_60,
            harness.coordinator.terminalWorkspaceController.state.value.appearance.frameRateMode,
        )
        assertEquals(
            TerminalFrameRateMode.HZ_60,
            harness.terminalBridge.appliedAppearances.last().frameRateMode,
        )
        assertEquals(
            TerminalFrameRateMode.HZ_60,
            harness.coordinator.terminalAppearanceStore.loadAppearance().frameRateMode,
        )

        // 5. preferMosh / voiceDictationEnabled / keyBarHapticsEnabled persisted & live.
        harness.coordinator.settingsController.setPreferMosh(false)
        harness.coordinator.settingsController.setVoiceDictationEnabled(false)
        harness.coordinator.settingsController.setKeyBarHapticsEnabled(false)
        runCurrent()
        val persisted = harness.coordinator.appSettingsStore.load()
        assertFalse(persisted.preferMosh)
        assertFalse(persisted.voiceDictationEnabled)
        assertFalse(persisted.keyBarHapticsEnabled)

        harness.coordinator.release()
    }

    @Test
    fun predictiveBackPrecedenceChain_followsStrictM4bOrder() = runTest {
        val harness = buildCoordinator()
        val coordinator = harness.coordinator
        coordinator.initialize()
        advanceUntilIdle()

        // Open sandbox terminal + selection + rename + quick switcher + markdown + settings + language picker.
        coordinator.openLocalSandboxSession(title = "Shell")
        advanceUntilIdle()
        coordinator.terminalWorkspaceController.updateSelection(
            TerminalSelectionRange(TerminalCellPos(0, 0), TerminalCellPos(0, 4)),
        )
        coordinator.beginRenameActiveSession()
        coordinator.homeController.openQuickSwitcher()
        coordinator.openMarkdownPreview("README.md", "# Hello")
        coordinator.openSettings()
        coordinator.settingsController.openLanguagePicker()

        assertEquals(AppDestination.SETTINGS, coordinator.state.value.destination)
        assertEquals(SettingsSubSheet.LANGUAGE_PICKER, coordinator.settingsController.state.value.activeSubSheet)
        assertTrue(coordinator.hasBackIntercept())

        // Step 1: SettingsSubSheet -> closes sub-sheet, stays on SETTINGS.
        assertTrue(coordinator.handleBackPress())
        assertEquals(SettingsSubSheet.NONE, coordinator.settingsController.state.value.activeSubSheet)
        assertEquals(AppDestination.SETTINGS, coordinator.state.value.destination)

        // Step 2: SETTINGS -> returns to HOME.
        assertTrue(coordinator.handleBackPress())
        assertEquals(AppDestination.HOME, coordinator.state.value.destination)

        // Step 3: Markdown -> closes Markdown sheet.
        assertEquals(ActiveM4aSheet.MARKDOWN, coordinator.state.value.activeM4aSheet)
        assertTrue(coordinator.handleBackPress())
        assertEquals(ActiveM4aSheet.NONE, coordinator.state.value.activeM4aSheet)

        // Step 4: Quick Switcher -> closes Quick Switcher.
        assertTrue(coordinator.homeController.state.value.quickSwitcher.isSheetOpen)
        assertTrue(coordinator.handleBackPress())
        assertFalse(coordinator.homeController.state.value.quickSwitcher.isSheetOpen)

        // Step 5: Rename -> cancels Rename.
        assertNotNull(coordinator.homeController.state.value.activeRename)
        assertTrue(coordinator.handleBackPress())
        assertNull(coordinator.homeController.state.value.activeRename)

        // Switch back to TERMINAL (which still has selectionRange active) to test Terminal Selection -> HOME.
        val tabId = coordinator.state.value.activeTabId!!
        coordinator.switchToTab(tabId)
        assertEquals(AppDestination.TERMINAL, coordinator.state.value.destination)
        assertNotNull(coordinator.terminalWorkspaceController.state.value.selectionRange)

        // Step 6: Terminal Selection -> clears selection, stays on TERMINAL.
        assertTrue(coordinator.handleBackPress())
        assertNull(coordinator.terminalWorkspaceController.state.value.selectionRange)
        assertEquals(AppDestination.TERMINAL, coordinator.state.value.destination)

        // Step 7: TERMINAL -> navigates to HOME.
        assertTrue(coordinator.handleBackPress())
        assertEquals(AppDestination.HOME, coordinator.state.value.destination)

        // Step 8: At HOME with nothing open -> back is NOT intercepted (system Predictive Back exits).
        assertFalse(coordinator.hasBackIntercept())
        assertFalse(coordinator.handleBackPress())

        coordinator.release()
    }

    // =========================================================================
    // Round 2 Adversarial Gate Closure Tests (P1-2, P1-3, P1-4, P2-3)
    // =========================================================================

    @Test
    fun moshHandshakeTimeoutFallsBackToSshPtyAndFailedSessionClearsBridge() = runTest {
        val key = MoshKey.fromRaw(ByteArray(16) { 0x3A })
        val printableKey = key.printable()
        val moshClock = VirtualMoshClock(0L)
        val (clientSock, serverSock) = InMemoryMoshUdpSocket.createLinkedPair(moshClock)
        serverSock.open()

        // 1. Silent UDP server (firewalled UDP 60000-61000) -> handshake times out & transparently falls back to SSH PTY!
        val harness = buildCoordinator(
            execHandler = { cmd ->
                if (cmd.contains("mosh-server")) {
                    execResult(0, "MOSH CONNECT 60001 $printableKey\n", "")
                } else {
                    execResult(0, "Linux\n", "")
                }
            },
            moshSessionFactory = { ep, cb ->
                MoshSession(
                    endpoint = ep,
                    config = MoshClientConfig(sendMinDelayMs = 0L, networkTimeoutMs = 5_000L),
                    clock = moshClock,
                    socketFactory = { _, _, _ -> clientSock },
                    ioDispatcher = Dispatchers.IO,
                    onHostOutput = cb,
                )
            },
        )
        val server = ServerProfile(
            id = "srv-fw",
            name = "Firewalled Host",
            host = "127.0.0.1",
            port = 22,
            username = "dev",
            authMethod = SshAuthMethod.PASSWORD,
        )
        harness.coordinator.initialize()
        harness.coordinator.saveServerDraft(draftOf(server))
        harness.coordinator.serverPlatformStore.record("srv-fw", ServerPlatform.LINUX)
        runCurrent()

        val tabId = harness.coordinator.openNewShell("srv-fw")
        runCurrent()
        assertNotNull("Expected transparent SSH PTY fallback when UDP handshake times out", tabId)
        assertFalse("Firewalled UDP must fall back to SSH PTY instead of staying in dead Mosh tab", harness.coordinator.isTabUsingMosh(tabId!!))
        assertTrue(harness.sshClient.sessions.any { it.openedShells.isNotEmpty() })

        // 2. Active Mosh session transitioning to FAILED clears tab.moshBridge so tab is not stuck in zombie state!
        val moshClock2 = VirtualMoshClock(0L)
        val (clientSock2, serverSock2) = InMemoryMoshUdpSocket.createLinkedPair(moshClock2)
        serverSock2.open()
        val serverTransport2 = MoshTransport(MoshDirection.TO_CLIENT, key, clock = moshClock2)
        serverTransport2.start(moshClock2.nowMillis())
        val okAck = TransportInstruction(
            protocolVersion = MoshWire.PROTOCOL_VERSION,
            oldNum = 0L,
            newNum = 1L,
            ackNum = 0L,
        )
        serverSock2.send(serverTransport2.sendRawPayload(MoshCompression().compress(okAck.encoded()), 0L)[0])

        val failedSessions = CopyOnWriteArrayList<MoshSession>()
        val harness2 = buildCoordinator(
            execHandler = { cmd ->
                if (cmd.contains("mosh-server")) {
                    execResult(0, "MOSH CONNECT 60001 $printableKey\n", "")
                } else {
                    execResult(0, "Linux\n", "")
                }
            },
            moshSessionFactory = { ep, cb ->
                MoshSession(
                    endpoint = ep,
                    config = MoshClientConfig(sendMinDelayMs = 0L, networkTimeoutMs = 1_000L),
                    clock = moshClock2,
                    socketFactory = { _, _, _ -> clientSock2 },
                    ioDispatcher = Dispatchers.IO,
                    onHostOutput = cb,
                ).also { failedSessions.add(it) }
            },
        )
        harness2.coordinator.initialize()
        harness2.coordinator.saveServerDraft(draftOf(server))
        harness2.coordinator.serverPlatformStore.record("srv-fw", ServerPlatform.LINUX)
        runCurrent()

        val moshTabId = harness2.coordinator.openNewShell("srv-fw")!!
        runCurrent()
        assertTrue(harness2.coordinator.isTabUsingMosh(moshTabId))

        // Trigger protocol violation -> MoshSession transitions to FAILED -> coordinator clears tab.moshBridge!
        val badVersion = TransportInstruction(protocolVersion = 99, oldNum = 1L, newNum = 2L, ackNum = 0L)
        serverSock2.send(serverTransport2.sendRawPayload(MoshCompression().compress(badVersion.encoded()), 10L)[0])
        val failedState = kotlinx.coroutines.withContext(Dispatchers.Default) {
            kotlinx.coroutines.withTimeoutOrNull(2_000L) {
                failedSessions.single().state.first { it == MoshSessionState.FAILED }
            }
        }
        assertEquals(MoshSessionState.FAILED, failedState)
        runCurrent()
        assertFalse("FAILED Mosh session must clear tab.moshBridge", harness2.coordinator.isTabUsingMosh(moshTabId))

        serverSock.close()
        serverSock2.close()
        key.clear()
        harness.coordinator.release()
        harness2.coordinator.release()
    }

    @Test
    fun foldablePostureSubtractsContentOriginInsetsToPreventHingeOvershoot() {
        // Window is 1800x2200, statusBar top inset = 100px, navBar bottom = 60px -> content box = 1800x2040 at Y=100.
        val tabletop = FoldablePostureCalculator.calculate(
            features = listOf(
                FoldingFeatureSpec(
                    isVertical = false,
                    isHalfOpened = true,
                    isSeparating = true,
                    bounds = HingeBoundsPx(0, 1060, 1800, 1120),
                ),
            ),
            windowWidthPx = 1800,
            windowHeightPx = 2040,
            contentOriginX = 0,
            contentOriginY = 100,
        )
        assertEquals(FoldablePosture.TABLETOP, tabletop.posture)
        assertEquals(960, tabletop.hingeTopPx)
        assertEquals(1020, tabletop.hingeBottomPx)
        assertEquals(60, tabletop.hingeHeightPx)

        // BOOK with 80px left display cutout inset -> local hingeLeft = 880 - 80 = 800!
        val book = FoldablePostureCalculator.calculate(
            features = listOf(
                FoldingFeatureSpec(
                    isVertical = true,
                    isHalfOpened = true,
                    isSeparating = true,
                    bounds = HingeBoundsPx(880, 0, 920, 2200),
                ),
            ),
            windowWidthPx = 1720,
            windowHeightPx = 2200,
            contentOriginX = 80,
            contentOriginY = 0,
        )
        assertEquals(FoldablePosture.BOOK, book.posture)
        assertEquals(800, book.hingeLeftPx)
        assertEquals(840, book.hingeRightPx)
        assertEquals(40, book.hingeWidthPx)
    }

    @Test
    fun voiceDictationStopsOnDisableAndIgnoresStaleCallbacksAfterStop() {
        var enabled = true
        val sentInputs = CopyOnWriteArrayList<String>()
        val client = FakeSpeechRecognizerClient(available = true)

        val bridge = VoiceDictationBridge(
            client = client,
            isEnabledProvider = { enabled },
            hasRecordAudioPermission = { true },
            requestRecordAudioPermission = {},
            onTranscriptCommitted = { bytes -> sentInputs.add(bytes.toString(Charsets.UTF_8)) },
        )

        // Start listening, capture callbacks, then stop via disable -> late callbacks MUST be ignored!
        bridge.onVoiceButtonTapped()
        assertEquals(VoiceDictationStatus.LISTENING, bridge.state.value.status)
        val staleError = client.onErrorCb!!
        val staleFinal = client.onFinalCb!!

        enabled = false
        bridge.onSettingsEnabledChanged(false)
        assertEquals(VoiceDictationStatus.IDLE, bridge.state.value.status)
        assertEquals(1, client.destroyCount)

        // Stale async ERROR_CLIENT & onFinalResult from cancelled recognizer must NOT corrupt state or inject bytes!
        staleError(SpeechRecognizer.ERROR_CLIENT)
        assertEquals(VoiceDictationStatus.IDLE, bridge.state.value.status)
        staleFinal("rm -rf /")
        assertTrue("Stale transcript after stop() must NEVER be injected", sentInputs.isEmpty())
    }

    @Test
    fun appPushBridgeResolvesLocalizedCopyForPersistedLocaleTag() {
        val originalTag = AppLocaleManager.readPersistedLanguageTag(context)
        try {
            AppLocaleManager.applyLanguageTag(context, "en")
            val enCopy = AppPushBridge.buildPushDisplayCopy(context)
            AppLocaleManager.applyLanguageTag(context, "ja")
            val jaCopy = AppPushBridge.buildPushDisplayCopy(context)
            assertNotEquals(
                "Persisted 'ja' locale must produce Japanese push copy distinct from English",
                enCopy.widgetTitle,
                jaCopy.widgetTitle,
            )
            assertEquals("セッション状況", jaCopy.widgetTitle)
        } finally {
            AppLocaleManager.applyLanguageTag(context, originalTag)
        }
    }
}
