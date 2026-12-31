package net.potafree.shinphony.app

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicBoolean
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runTest
import net.potafree.shinphony.ShinphonyApplication
import net.potafree.shinphony.core.auth.BiometricAuthenticator
import net.potafree.shinphony.core.auth.CredentialGate
import net.potafree.shinphony.core.auth.InMemoryDeviceKeyProvider
import net.potafree.shinphony.core.auth.PromptResult
import net.potafree.shinphony.core.connect.SshClient
import net.potafree.shinphony.core.connect.SshConnectConfig
import net.potafree.shinphony.core.connect.SshDirectTcpIpChannel
import net.potafree.shinphony.core.connect.SshExecResult
import net.potafree.shinphony.core.connect.SshSession
import net.potafree.shinphony.core.connect.SshSftpClient
import net.potafree.shinphony.core.connect.SshSftpEntry
import net.potafree.shinphony.core.connect.SshShellChannel
import net.potafree.shinphony.core.models.server.HardwareKeyPolicy
import net.potafree.shinphony.core.models.server.ServerPlatform
import net.potafree.shinphony.core.models.server.ServerProfile
import net.potafree.shinphony.core.models.server.SshAuthMethod
import net.potafree.shinphony.core.models.terminal.TerminalAppearance
import net.potafree.shinphony.core.models.terminal.TerminalCellPos
import net.potafree.shinphony.core.models.terminal.TerminalSelectionRange
import net.potafree.shinphony.core.notify.LiveUpdateSnapshot
import net.potafree.shinphony.core.notify.PushPayloadCrypto
import net.potafree.shinphony.core.notify.WidgetPulseSnapshot
import net.potafree.shinphony.core.pairing.PairingRelayTransport
import net.potafree.shinphony.core.screenproto.ScreenCursorState
import net.potafree.shinphony.core.screenproto.ScreenUDPOffer
import net.potafree.shinphony.core.screenproto.ScreenViewport
import net.potafree.shinphony.core.store.InMemoryKeyValueStore
import net.potafree.shinphony.core.store.InMemorySecretVault
import net.potafree.shinphony.feature.screen.bridge.ScreenRenderBridge
import net.potafree.shinphony.feature.terminal.bridge.TerminalCursorMetrics
import net.potafree.shinphony.feature.terminal.bridge.TerminalHostBridge
import net.potafree.shinphony.feature.terminal.bridge.TerminalHostModes
import net.potafree.shinphony.kit.AppClock
import net.potafree.shinphony.m4a.ActiveM4aSheet
import net.potafree.shinphony.m4a.AppPushBridge
import net.potafree.shinphony.m4a.FcmConfigStoreKeys
import net.potafree.shinphony.platform.push.FcmBootstrapStatus
import net.potafree.shinphony.platform.push.PushProcessResult
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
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
class M51TerminalSettingsUxTest {

    private lateinit var context: Context

    @Before
    fun setUp() {
        context = ApplicationProvider.getApplicationContext()
    }

    private class FakeClock(var nowMs: Long = 1_735_400_000_000L) : AppClock {
        override fun nowMillis(): Long = nowMs
    }

    private data class RecordedExec(
        val serverId: String,
        val command: String,
        val stdinText: String?,
    )

    private class FakeShellChannel : SshShellChannel {
        private val incoming = Channel<ByteArray>(Channel.UNLIMITED)
        private val eof = AtomicBoolean(false)
        override suspend fun read(maxBytes: Int, timeoutMs: Long): ByteArray =
            incoming.receiveCatching().getOrNull() ?: ByteArray(0)
        override suspend fun write(data: ByteArray): Int = data.size
        override suspend fun resize(cols: Int, rows: Int) = Unit
        override suspend fun sendEof() { eof.set(true); incoming.close() }
        override val isEof: Boolean get() = eof.get()
        override fun close() { eof.set(true); incoming.close() }
    }

    private class FakeSftpClient : SshSftpClient {
        override suspend fun stat(path: String): SshSftpEntry =
            SshSftpEntry(path, 0L, true, 0b111_101_101, 1_735_000_000L)
        override suspend fun listDir(path: String): List<SshSftpEntry> = emptyList()
        override suspend fun readFile(path: String): ByteArray = ByteArray(0)
        override suspend fun writeFile(path: String, data: ByteArray, mode: Int) = Unit
        override suspend fun mkdir(path: String, mode: Int) = Unit
        override suspend fun remove(path: String) = Unit
        override fun close() = Unit
    }

    private class RecordingSshClient(
        private val execHandler: (serverId: String, command: String, stdin: ByteArray?) -> SshExecResult = { _, _, _ ->
            SshExecResult(exitCode = 0, stdout = ByteArray(0), stderr = ByteArray(0))
        },
    ) : SshClient {
        val execCalls = CopyOnWriteArrayList<RecordedExec>()

        override suspend fun connect(config: SshConnectConfig): SshSession = object : SshSession {
            override val serverId: String = config.serverId
            override val isAlive: Boolean = true
            override suspend fun exec(command: String, stdin: ByteArray?, timeoutMs: Long): SshExecResult {
                execCalls.add(RecordedExec(serverId, command, stdin?.toString(Charsets.UTF_8)))
                return execHandler(serverId, command, stdin)
            }
            override suspend fun openShell(cols: Int, rows: Int, term: String): SshShellChannel = FakeShellChannel()
            override suspend fun openDirectTcpIp(host: String, port: Int): SshDirectTcpIpChannel =
                throw UnsupportedOperationException("not needed")
            override suspend fun openSftp(): SshSftpClient = FakeSftpClient()
            override fun close() = Unit
        }
    }

    private class FakeTerminalHostBridge : TerminalHostBridge {
        override fun sendInput(bytes: ByteArray) = Unit
        override fun resizeGrid(cols: Int, rows: Int) = Unit
        override fun scrollViewportDelta(lines: Int) = Unit
        override fun setSelection(range: TerminalSelectionRange?) = Unit
        override fun extractSelectedText(range: TerminalSelectionRange): String = ""
        override fun setComposingText(text: String) = Unit
        override fun applyAppearance(appearance: TerminalAppearance, isDarkChrome: Boolean) = Unit
        override fun currentModes(): TerminalHostModes = TerminalHostModes()
        override fun cellAtPoint(xPx: Float, yPx: Float): TerminalCellPos? = TerminalCellPos(0, 0)
        override fun cursorMetrics(): TerminalCursorMetrics = TerminalCursorMetrics()
        override fun showMagnifier(xPx: Float, yPx: Float) = Unit
        override fun dismissMagnifier() = Unit
    }

    private class FakeTerminalRuntime : TerminalRuntimeAdapter {
        var surfacePaused: Boolean = true
        override fun createSession(sessionId: String, isSandbox: Boolean): TerminalSessionHandle =
            object : TerminalSessionHandle {
                override val sessionId: String = sessionId
                override fun writeOutput(bytes: ByteArray) = Unit
                override fun resize(cols: Int, rows: Int) = Unit
                override fun readPreviewLines(maxLines: Int): List<String> = emptyList()
                override fun close() = Unit
            }
        override fun attachSession(handle: TerminalSessionHandle?) = Unit
        override fun setPaused(paused: Boolean) { this.surfacePaused = paused }
        override fun captureSnapshot(
            sessionId: String,
            handle: TerminalSessionHandle,
            onCaptured: (CapturedTerminalSnapshot?) -> Unit,
        ) = onCaptured(null)
    }

    private class FakeScreenRenderBridge : ScreenRenderBridge {
        override fun submitVideoFrame(
            captureMicros: ULong,
            keyframe: Boolean,
            frameSeq: Long?,
            data: ByteArray,
        ) = Unit
        override fun updateViewport(viewport: ScreenViewport) = Unit
        override fun updateCursor(cursor: ScreenCursorState) = Unit
        override fun setPaused(paused: Boolean) = Unit
        override fun openUdpMedia(
            offer: ScreenUDPOffer,
            remoteHost: String,
            onPacket: (ByteArray) -> Unit,
        ): Boolean = false
        override fun closeUdpMedia() = Unit
        override fun release() = Unit
    }

    private class NoopPairingTransport : PairingRelayTransport {
        override suspend fun post(path: String, auth: String?, bodyJson: String): String = "{}"
    }

    @Test
    fun terminalQuickToolsBackPressAndScreenReturnPreserveActiveTerminalTab() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val scope = TestScope(dispatcher)
        val kv = InMemoryKeyValueStore()
        val vault = InMemorySecretVault()
        val runtime = FakeTerminalRuntime()
        val ssh = RecordingSshClient()
        val coordinator = ShinphonyAppCoordinator(
            scope = scope,
            ioDispatcher = dispatcher,
            clock = FakeClock(),
            keyValueStore = kv,
            secretVault = vault,
            sshClient = ssh,
            deviceKeyProvider = InMemoryDeviceKeyProvider(),
            credentialGate = CredentialGate(BiometricAuthenticator { _, _ -> PromptResult.Authenticated }),
            pairingRelayTransport = NoopPairingTransport(),
            terminalBridge = FakeTerminalHostBridge(),
            terminalRuntime = runtime,
            moshBootstrapEnabled = false,
            screenRenderBridgeFactory = { FakeScreenRenderBridge() },
        )
        coordinator.initialize()

        // Local sandbox tab exposes null activeRemoteServerId.
        val sandboxId = coordinator.openLocalSandboxSession(title = "Sandbox")
        assertNotNull(sandboxId)
        assertNull(coordinator.state.value.activeRemoteServerId)

        // Add remote server and open remote terminal tab.
        val server = ServerProfile(
            id = "srv-prod",
            name = "Prod Mac",
            host = "prod.example.test",
            port = 22,
            username = "dev",
            authMethod = SshAuthMethod.PASSWORD,
        )
        coordinator.serverRepository.add(server)
        vault.putSecretString(ShinphonyAppCoordinator.passwordSecretKey(server.id), "pw")

        val remoteTabId = coordinator.openNewShell(server.id)
        advanceUntilIdle()
        assertNotNull(remoteTabId)
        assertEquals(AppDestination.TERMINAL, coordinator.state.value.destination)
        assertEquals(server.id, coordinator.state.value.activeRemoteServerId)

        // Open Files from Terminal -> Predictive Back returns directly to TERMINAL on exact tab.
        assertNotNull(coordinator.openFilesBrowser(server.id))
        assertEquals(ActiveM4aSheet.FILES, coordinator.state.value.activeM4aSheet)
        assertEquals(AppDestination.TERMINAL, coordinator.state.value.destination)
        assertTrue(coordinator.handleBackPress())
        assertEquals(ActiveM4aSheet.NONE, coordinator.state.value.activeM4aSheet)
        assertEquals(AppDestination.TERMINAL, coordinator.state.value.destination)
        assertEquals(remoteTabId, coordinator.state.value.activeTabId)

        // Open Git from Terminal -> Back returns directly to TERMINAL.
        assertNotNull(coordinator.openGitWorkspace(server.id))
        assertEquals(ActiveM4aSheet.GIT, coordinator.state.value.activeM4aSheet)
        assertTrue(coordinator.handleBackPress())
        assertEquals(ActiveM4aSheet.NONE, coordinator.state.value.activeM4aSheet)
        assertEquals(AppDestination.TERMINAL, coordinator.state.value.destination)
        assertEquals(remoteTabId, coordinator.state.value.activeTabId)

        // Open Host Monitor from Terminal -> Back returns directly to TERMINAL.
        assertNotNull(coordinator.openHostMonitor(server.id))
        assertEquals(ActiveM4aSheet.HOST_MONITOR, coordinator.state.value.activeM4aSheet)
        assertTrue(coordinator.handleBackPress())
        assertEquals(ActiveM4aSheet.NONE, coordinator.state.value.activeM4aSheet)
        assertEquals(AppDestination.TERMINAL, coordinator.state.value.destination)
        assertEquals(remoteTabId, coordinator.state.value.activeTabId)

        // Open Remote Screen from Terminal -> Closing returns cleanly to TERMINAL on exact tab & unpauses!
        assertNotNull(coordinator.openRemoteScreen(server.id, autoConnect = false))
        assertEquals(AppDestination.SCREEN, coordinator.state.value.destination)
        assertTrue(coordinator.handleBackPress())
        assertEquals(AppDestination.TERMINAL, coordinator.state.value.destination)
        assertEquals(remoteTabId, coordinator.state.value.activeTabId)
        assertFalse(coordinator.state.value.isSurfacePaused)
        assertFalse(runtime.surfacePaused)

        // Opening Remote Screen from HOME still returns to HOME when closed.
        coordinator.navigateToHome()
        assertEquals(AppDestination.HOME, coordinator.state.value.destination)
        assertNotNull(coordinator.openRemoteScreen(server.id, autoConnect = false))
        assertEquals(AppDestination.SCREEN, coordinator.state.value.destination)
        assertTrue(coordinator.handleBackPress())
        assertEquals(AppDestination.HOME, coordinator.state.value.destination)

        coordinator.release()
    }

    @Test
    fun refreshDeviceSshKeysLoadsManagedKeysAndPairedServerNames() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val scope = TestScope(dispatcher)
        val kv = InMemoryKeyValueStore()
        val vault = InMemorySecretVault()
        val keyProvider = InMemoryDeviceKeyProvider()
        val ensured = keyProvider.ensureKey(
            alias = "se-p256:studio",
            policy = HardwareKeyPolicy.BIOMETRIC_BURST,
            requireBiometricAuth = false,
            comment = "shinphony-android",
        )
        val expectedInfo = (ensured as net.potafree.shinphony.core.auth.DeviceKeyResult.Success).value

        val coordinator = ShinphonyAppCoordinator(
            scope = scope,
            ioDispatcher = dispatcher,
            clock = FakeClock(),
            keyValueStore = kv,
            secretVault = vault,
            sshClient = RecordingSshClient(),
            deviceKeyProvider = keyProvider,
            credentialGate = CredentialGate(BiometricAuthenticator { _, _ -> PromptResult.Authenticated }),
            pairingRelayTransport = NoopPairingTransport(),
            terminalBridge = FakeTerminalHostBridge(),
            terminalRuntime = FakeTerminalRuntime(),
            moshBootstrapEnabled = false,
        )
        coordinator.serverRepository.add(
            ServerProfile(
                id = "srv-studio",
                name = "Studio Mac",
                host = "studio.example.test",
                port = 22,
                username = "dev",
                authMethod = SshAuthMethod.DEVICE_KEY,
                identityKeyId = "se-p256:studio",
            ),
        )

        coordinator.initialize()
        coordinator.refreshDeviceSshKeys()

        val keys = coordinator.settingsController.state.value.deviceSshKeys
        assertEquals(1, keys.size)
        val ui = keys.single()
        assertEquals("se-p256:studio", ui.alias)
        assertEquals("ecdsa-sha2-nistp256", ui.algorithm)
        assertEquals(expectedInfo.openSshPublicKey, ui.openSshPublicKey)
        assertEquals(expectedInfo.fingerprintSha256, ui.fingerprintSha256)
        assertEquals(listOf("Studio Mac"), ui.serverNames)

        coordinator.release()
    }

    @Test
    fun pushRegistrationOverSshHonorsPlatformSecretsHygieneAndLocalE2eTestNotificationFiresLiveUpdateAndWidget() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val scope = TestScope(dispatcher)
        val kv = InMemoryKeyValueStore()
        val vault = InMemorySecretVault()
        val ssh = RecordingSshClient()
        val liveSnapshots = CopyOnWriteArrayList<LiveUpdateSnapshot?>()
        val widgetSnapshots = CopyOnWriteArrayList<WidgetPulseSnapshot?>()
        val pushBridge = AppPushBridge(
            context = context,
            keyValueStore = kv,
            secretVault = vault,
            scope = scope,
            fcmInitializer = { _, _ -> FcmBootstrapStatus.NOT_CONFIGURED },
            liveUpdateSink = { _, snap, _ -> liveSnapshots.add(snap); true },
            widgetUpdateSink = { _, snap, _ -> widgetSnapshots.add(snap); 1 },
        )
        pushBridge.start()

        val coordinator = ShinphonyAppCoordinator(
            scope = scope,
            ioDispatcher = dispatcher,
            clock = FakeClock(),
            keyValueStore = kv,
            secretVault = vault,
            sshClient = ssh,
            deviceKeyProvider = InMemoryDeviceKeyProvider(),
            credentialGate = CredentialGate(BiometricAuthenticator { _, _ -> PromptResult.Authenticated }),
            pairingRelayTransport = NoopPairingTransport(),
            terminalBridge = FakeTerminalHostBridge(),
            terminalRuntime = FakeTerminalRuntime(),
            moshBootstrapEnabled = false,
            pushStatusProvider = {
                pushBridge.isFcmConfigured to pushBridge.readRedactedTokenPreview()
            },
            onSendLocalTestNotification = { serverId, serverName ->
                pushBridge.sendLocalTestNotification(
                    serverId = serverId,
                    serverName = serverName,
                    nowMs = 1_735_400_000_000L,
                ) is PushProcessResult.Delivered
            },
        )
        coordinator.serverRepository.add(
            ServerProfile(
                id = "srv-posix",
                name = "Linux Host",
                host = "linux.example.test",
                port = 22,
                username = "dev",
                authMethod = SshAuthMethod.PASSWORD,
            ),
        )
        coordinator.serverRepository.add(
            ServerProfile(
                id = "srv-win",
                name = "Windows Host",
                host = "win.example.test",
                port = 22,
                username = "dev",
                authMethod = SshAuthMethod.PASSWORD,
            ),
        )
        coordinator.serverPlatformStore.record("srv-posix", ServerPlatform.LINUX)
        coordinator.serverPlatformStore.record("srv-win", ServerPlatform.WINDOWS)
        coordinator.initialize()
        coordinator.openSettings()

        // Honest FCM status when unconfigured.
        val initialPush = coordinator.settingsController.state.value.pushSetup
        assertFalse(initialPush.fcmConfigured)
        assertNull(initialPush.fcmTokenPreview)
        assertEquals(2, initialPush.servers.size)
        assertTrue(initialPush.servers.none { it.isRegistered })

        // Register POSIX server via SSH: generates 32-byte X25519 key in vault, passes ONLY public key via stdin (never private key or CLI!).
        assertTrue(coordinator.registerServerPushViaSsh("srv-posix"))
        val posixKey = vault.getSecret(FcmConfigStoreKeys.pushSecretKey("srv-posix"))
        assertNotNull(posixKey)
        assertEquals(PushPayloadCrypto.KEY_SIZE_BYTES, posixKey!!.size)
        val posixPrivB64 = PushPayloadCrypto.encodeBase64Url(posixKey)
        val posixPubB64 = PushPayloadCrypto.encodeBase64Url(net.potafree.shinphony.core.notify.X25519.publicKeyFromPrivate(posixKey))
        val posixExec = ssh.execCalls.last { it.serverId == "srv-posix" }
        assertTrue(posixExec.command.contains("shinphony-hook"))
        assertTrue(posixExec.command.contains(" pair"))
        assertFalse("Secret private key must never appear in SSH command line", posixExec.command.contains(posixPrivB64))
        assertNotNull(posixExec.stdinText)
        assertFalse("Secret private key must never appear in SSH stdin", posixExec.stdinText!!.contains(posixPrivB64))
        assertTrue("Expected derived X25519 public key in SSH stdin", posixExec.stdinText!!.contains(posixPubB64))

        // Register Windows server via SSH: honors ServerPlatformStore -> PowerShell EncodedCommand.
        assertTrue(coordinator.registerServerPushViaSsh("srv-win"))
        val winExec = ssh.execCalls.last { it.serverId == "srv-win" }
        assertTrue(winExec.command.contains("powershell"))
        assertTrue(winExec.command.contains("-EncodedCommand"))
        val winKey = vault.getSecret(FcmConfigStoreKeys.pushSecretKey("srv-win"))
        assertNotNull(winKey)
        assertEquals(PushPayloadCrypto.KEY_SIZE_BYTES, winKey!!.size)

        // Registered state persisted & reflected in PushSetupUiState (without leaking secret!).
        val updatedPush = coordinator.settingsController.state.value.pushSetup
        assertTrue(updatedPush.servers.first { it.serverId == "srv-posix" }.isRegistered)
        assertTrue(updatedPush.servers.first { it.serverId == "srv-win" }.isRegistered)
        assertFalse(updatedPush.lastActionMessage.orEmpty().contains(posixPrivB64))

        // Local E2E test notification fires real E2E decrypt + LiveUpdate + PulseWidget even without FCM!
        assertTrue(coordinator.sendLocalTestPushNotification())
        assertTrue("Expected LiveUpdateNotificationManager update", liveSnapshots.any { it != null })
        assertTrue("Expected ShinphonyPulseWidgetUpdater update", widgetSnapshots.any { it != null })
        assertNotNull(pushBridge.lastLiveUpdateSnapshot)
        assertNotNull(pushBridge.lastWidgetSnapshot)

        coordinator.release()
    }
}
