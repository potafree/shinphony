package net.potafree.shinphony.app

import android.graphics.Bitmap
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.unit.dp
import java.util.concurrent.CopyOnWriteArrayList
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import net.potafree.shinphony.core.auth.BiometricAuthenticator
import net.potafree.shinphony.core.auth.CredentialGate
import net.potafree.shinphony.core.auth.DeviceKeyError
import net.potafree.shinphony.core.auth.DeviceKeyInfo
import net.potafree.shinphony.core.auth.DeviceKeyProvider
import net.potafree.shinphony.core.auth.DeviceKeyResult
import net.potafree.shinphony.core.auth.PromptResult
import net.potafree.shinphony.core.connect.SshClient
import net.potafree.shinphony.core.connect.SshConnectConfig
import net.potafree.shinphony.core.connect.SshDirectTcpIpChannel
import net.potafree.shinphony.core.connect.SshExecResult
import net.potafree.shinphony.core.connect.SshHostKey
import net.potafree.shinphony.core.connect.SshSession
import net.potafree.shinphony.core.connect.SshSftpClient
import net.potafree.shinphony.core.connect.SshSftpEntry
import net.potafree.shinphony.core.connect.SshShellChannel
import net.potafree.shinphony.core.hcformat.HcMessageBackend
import net.potafree.shinphony.core.hcformat.HcMessageFormatter
import net.potafree.shinphony.core.files.UploadPhase
import net.potafree.shinphony.core.models.AttachmentQualityPreset
import net.potafree.shinphony.core.models.ImageAnnotationStroke
import net.potafree.shinphony.core.models.ImageCropRect
import net.potafree.shinphony.core.models.NewSessionDraft
import net.potafree.shinphony.core.models.NewSessionPreset
import net.potafree.shinphony.core.models.server.HardwareKeyPolicy
import net.potafree.shinphony.core.models.server.KnownHostEntry
import net.potafree.shinphony.core.models.server.OpenSshConfigParser
import net.potafree.shinphony.core.models.server.ServerPlatform
import net.potafree.shinphony.core.models.server.ServerProfile
import net.potafree.shinphony.core.models.server.SshAuthMethod
import net.potafree.shinphony.core.models.session.SessionProvider
import net.potafree.shinphony.core.models.session.SessionTarget
import net.potafree.shinphony.core.models.terminal.TerminalAppearance
import net.potafree.shinphony.core.models.terminal.TerminalCellPos
import net.potafree.shinphony.core.models.terminal.TerminalCustomAction
import net.potafree.shinphony.core.models.terminal.TerminalSelectionRange
import net.potafree.shinphony.core.models.voice.VoiceProviderMode
import net.potafree.shinphony.core.notify.AgentQuestion
import net.potafree.shinphony.core.pairing.PairMessage
import net.potafree.shinphony.core.pairing.PairingRelayTransport
import net.potafree.shinphony.core.pairing.PairingStage
import net.potafree.shinphony.core.pairing.SshPairHost
import net.potafree.shinphony.core.sessions.DiscoveredSession
import net.potafree.shinphony.core.sessions.RemoteDiscoveryResult
import net.potafree.shinphony.core.sessions.RemoteShellCapabilities
import net.potafree.shinphony.core.store.InMemoryKeyValueStore
import net.potafree.shinphony.core.store.InMemorySecretVault
import net.potafree.shinphony.design.compose.ShinTheme
import net.potafree.shinphony.feature.onboarding.M35EndpointChange
import net.potafree.shinphony.feature.onboarding.SavedServerDraft
import net.potafree.shinphony.feature.terminal.bridge.TerminalCursorMetrics
import net.potafree.shinphony.feature.terminal.bridge.TerminalHostBridge
import net.potafree.shinphony.feature.terminal.bridge.TerminalHostModes
import net.potafree.shinphony.kit.AppClock
import net.potafree.shinphony.platform.push.NotificationPermissionPrimerModel
import net.potafree.shinphony.platform.push.QuestionPanelController
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "en-rUS-w840dp-h700dp-notnight-xhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class M11AppWiringTest {

    @get:Rule
    val compose = createComposeRule()

    private var savedHcBackend: HcMessageBackend? = null

    @Before
    fun resetNativeHcBackendForJvmTest() {
        savedHcBackend = HcMessageFormatter.nativeBackend
        HcMessageFormatter.nativeBackend = null
    }

    @After
    fun restoreNativeHcBackend() {
        HcMessageFormatter.nativeBackend = savedHcBackend
    }

    private class FakeClock(var currentMs: Long = 1_767_000_000_000L) : AppClock {
        override fun nowMillis(): Long = currentMs
    }

    private class FakeTerminalHostBridge : TerminalHostBridge {
        val sentInputs = CopyOnWriteArrayList<ByteArray>()
        override fun sendInput(bytes: ByteArray) { sentInputs.add(bytes.copyOf()) }
        override fun resizeGrid(cols: Int, rows: Int) = Unit
        override fun scrollViewportDelta(lines: Int) = Unit
        override fun setSelection(range: TerminalSelectionRange?) = Unit
        override fun extractSelectedText(range: TerminalSelectionRange): String = ""
        override fun setComposingText(text: String) = Unit
        override fun applyAppearance(appearance: TerminalAppearance, isDarkChrome: Boolean) = Unit
        override fun currentModes(): TerminalHostModes = TerminalHostModes()
        override fun cellAtPoint(xPx: Float, yPx: Float): TerminalCellPos? = null
        override fun cursorMetrics(): TerminalCursorMetrics = TerminalCursorMetrics()
        override fun showMagnifier(xPx: Float, yPx: Float) = Unit
        override fun dismissMagnifier() = Unit
    }

    private class FakeHandle(override val sessionId: String) : TerminalSessionHandle {
        val outputs = CopyOnWriteArrayList<String>()
        override fun writeOutput(bytes: ByteArray) { outputs.add(bytes.toString(Charsets.UTF_8)) }
        override fun resize(cols: Int, rows: Int) = Unit
        override fun readPreviewLines(maxLines: Int): List<String> =
            outputs.joinToString("").lines().filter { it.isNotBlank() }.takeLast(maxLines)
        override fun close() = Unit
    }

    private class FakeRuntime : TerminalRuntimeAdapter {
        val handles = LinkedHashMap<String, FakeHandle>()
        val sandboxInputs = CopyOnWriteArrayList<Pair<String, String>>()
        override fun createSession(sessionId: String, isSandbox: Boolean): TerminalSessionHandle =
            FakeHandle(sessionId).also { handles[sessionId] = it }
        override fun attachSession(handle: TerminalSessionHandle?) = Unit
        override fun setPaused(paused: Boolean) = Unit
        override fun captureSnapshot(
            sessionId: String,
            handle: TerminalSessionHandle,
            onCaptured: (CapturedTerminalSnapshot?) -> Unit,
        ) = onCaptured(null)
        override fun onSandboxInput(handle: TerminalSessionHandle, bytes: ByteArray) {
            sandboxInputs.add(handle.sessionId to bytes.toString(Charsets.UTF_8))
        }
    }

    private class FakeShellChannel : SshShellChannel {
        private val incoming = Channel<ByteArray>(Channel.UNLIMITED)
        val written = CopyOnWriteArrayList<String>()
        private var eofFlag = false
        override suspend fun read(maxBytes: Int, timeoutMs: Long): ByteArray =
            incoming.receiveCatching().getOrNull() ?: ByteArray(0)
        override suspend fun write(data: ByteArray): Int {
            written.add(data.toString(Charsets.UTF_8))
            return data.size
        }
        override suspend fun resize(cols: Int, rows: Int) = Unit
        override suspend fun sendEof() { eofFlag = true; incoming.close() }
        override val isEof: Boolean get() = eofFlag
        override fun close() { eofFlag = true; incoming.close() }
    }

    private class FakeSftpClient : SshSftpClient {
        val files = LinkedHashMap<String, ByteArray>()
        val createdDirs = CopyOnWriteArrayList<String>()

        override suspend fun listDir(path: String): List<SshSftpEntry> = emptyList()
        override suspend fun stat(path: String): SshSftpEntry {
            val bytes = files[path]
            return if (bytes != null) {
                SshSftpEntry(path, bytes.size.toLong(), false, 0b110_100_100, 1L)
            } else {
                SshSftpEntry(path, 0L, true, 0b111_101_101, 1L)
            }
        }
        override suspend fun readFile(path: String): ByteArray = files[path] ?: ByteArray(0)
        override suspend fun writeFile(path: String, data: ByteArray, mode: Int) {
            files[path] = data.copyOf()
        }
        override suspend fun mkdir(path: String, mode: Int) { createdDirs.add(path) }
        override suspend fun rename(oldPath: String, newPath: String) {
            val data = files.remove(oldPath)
            if (data != null) files[newPath] = data
        }
        override suspend fun remove(path: String) { files.remove(path) }
        override fun close() = Unit
    }

    private class FakeSshSession(
        override val serverId: String,
        val shellChannel: FakeShellChannel,
        val sftpClient: FakeSftpClient,
        val execCommands: CopyOnWriteArrayList<String>,
    ) : SshSession {
        override val isAlive: Boolean = true
        override suspend fun exec(command: String, stdin: ByteArray?, timeoutMs: Long): SshExecResult {
            execCommands.add(command)
            return SshExecResult(exitCode = 0, stdout = ByteArray(0), stderr = ByteArray(0))
        }
        override suspend fun openShell(cols: Int, rows: Int, term: String): SshShellChannel = shellChannel
        override suspend fun openSftp(): SshSftpClient = sftpClient
        override suspend fun openDirectTcpIp(host: String, port: Int): SshDirectTcpIpChannel {
            throw UnsupportedOperationException("not needed in test")
        }
        override fun close() = Unit
    }

    private class FakeSshClient : SshClient {
        val shellChannel = FakeShellChannel()
        val sftpClient = FakeSftpClient()
        val execCommands = CopyOnWriteArrayList<String>()
        override suspend fun connect(config: SshConnectConfig): SshSession =
            FakeSshSession(config.serverId, shellChannel, sftpClient, execCommands)
    }

    private class FakeDeviceKeyProvider : DeviceKeyProvider {
        override suspend fun ensureKey(
            alias: String,
            policy: HardwareKeyPolicy,
            requireBiometricAuth: Boolean,
            burstWindowSeconds: Int,
            comment: String,
        ): DeviceKeyResult<DeviceKeyInfo> = DeviceKeyResult.Error(DeviceKeyError.KeyNotFound(alias))
        override suspend fun publicKeyInfo(alias: String): DeviceKeyResult<DeviceKeyInfo> =
            DeviceKeyResult.Error(DeviceKeyError.KeyNotFound(alias))
        override suspend fun sign(alias: String, payload: ByteArray): DeviceKeyResult<ByteArray> =
            DeviceKeyResult.Error(DeviceKeyError.KeyNotFound(alias))
        override suspend fun deleteKey(alias: String): Boolean = false
        override suspend fun isHardwareBacked(alias: String): Boolean = false
        override suspend fun listKeyAliases(): List<String> = emptyList()
    }

    private class FakePairingRelay : PairingRelayTransport {
        override suspend fun post(path: String, auth: String?, bodyJson: String): String = "{}"
    }

    private class FakeBiometricAuth : BiometricAuthenticator {
        override suspend fun authenticate(keyAlias: String, reason: String): PromptResult =
            PromptResult.Authenticated
    }

    private data class Harness(
        val coordinator: ShinphonyAppCoordinator,
        val kv: InMemoryKeyValueStore,
        val vault: InMemorySecretVault,
        val sshClient: FakeSshClient,
        val runtime: FakeRuntime,
        val bridge: FakeTerminalHostBridge,
        val clock: FakeClock,
    )

    private fun TestScope.buildHarness(
        kv: InMemoryKeyValueStore = InMemoryKeyValueStore(),
        vault: InMemorySecretVault = InMemorySecretVault(),
        onVoiceCloudRewrite: (suspend (String, net.potafree.shinphony.core.models.voice.VoiceCloudConfig, String?) -> String?)? = null,
    ): Harness {
        val dispatcher = UnconfinedTestDispatcher(testScheduler)
        val clock = FakeClock()
        val ssh = FakeSshClient()
        val runtime = FakeRuntime()
        val bridge = FakeTerminalHostBridge()
        var seq = 0
        val coordinator = ShinphonyAppCoordinator(
            scope = CoroutineScope(this.backgroundScope.coroutineContext + dispatcher),
            ioDispatcher = dispatcher,
            clock = clock,
            keyValueStore = kv,
            secretVault = vault,
            sshClient = ssh,
            deviceKeyProvider = FakeDeviceKeyProvider(),
            credentialGate = CredentialGate(FakeBiometricAuth()),
            pairingRelayTransport = FakePairingRelay(),
            terminalBridge = bridge,
            terminalRuntime = runtime,
            moshBootstrapEnabled = false,
            sessionIdGenerator = { "m11-tab-${++seq}" },
            onVoiceCloudRewrite = onVoiceCloudRewrite,
        )
        return Harness(coordinator, kv, vault, ssh, runtime, bridge, clock)
    }

    @Test
    fun newSessionDraftLaunchesRemoteTabAndSendsBuildNewSessionCommand() = runTest {
        val h = buildHarness()
        h.coordinator.initialize()
        val server = ServerProfile(
            id = "srv-studio",
            name = "Studio",
            host = "203.0.113.20",
            port = 22,
            username = "dev",
            authMethod = SshAuthMethod.PASSWORD,
            workspacePath = "/srv/fieldnotes",
        )
        h.coordinator.saveServerDraft(
            SavedServerDraft(server, "pw", null, null, M35EndpointChange(false, false)),
        )
        h.coordinator.dismissConnectedSummary()

        h.coordinator.homeController.requestNewShell(server.id)
        assertTrue(h.coordinator.state.value.isNewSessionSheetOpen)
        assertEquals(server.id, h.coordinator.state.value.newSessionInitialServerId)

        val tabId = h.coordinator.startNewSession(
            NewSessionDraft(
                serverId = server.id,
                directory = "/srv/fieldnotes",
                preset = NewSessionPreset.CLAUDE,
                title = "Claude Audit",
            ),
        )
        advanceUntilIdle()

        assertNotNull(tabId)
        assertFalse(h.coordinator.state.value.isNewSessionSheetOpen)
        assertEquals(AppDestination.TERMINAL, h.coordinator.state.value.destination)
        assertEquals("Claude Audit", h.coordinator.state.value.activeTabTitle)
        assertTrue(
            "Expected launch command written to SSH shell; actual=${h.sshClient.shellChannel.written}",
            h.sshClient.shellChannel.written.any { it.contains("cd '/srv/fieldnotes' && claude\r") },
        )
        assertTrue(h.coordinator.recentNewSessionDirectories().contains("/srv/fieldnotes"))
    }

    @Test
    fun openSshImportBatchSavesProfilesAndConnectedSummaryFlowsWork() = runTest {
        val h = buildHarness()
        h.coordinator.initialize()

        h.coordinator.openAddComputer()
        h.coordinator.openOpenSshImportSheet()
        assertTrue(h.coordinator.state.value.isOpenSshImportOpen)
        assertTrue(h.coordinator.hasBackIntercept())

        val configText = """
            Host prod-api
                HostName 203.0.113.50
                User deploy
                Port 2222
                ProxyJump bastion@203.0.113.10:22

            Host staging-box
                HostName 203.0.113.51
                User ops
        """.trimIndent()
        val parsed = OpenSshConfigParser.parse(configText, defaultUsername = "fallback")
        assertEquals(2, parsed.size)

        val saved = h.coordinator.importOpenSshHosts(parsed)
        advanceUntilIdle()

        assertEquals(2, saved.size)
        assertFalse(h.coordinator.state.value.isOpenSshImportOpen)
        assertEquals(AppDestination.HOME, h.coordinator.state.value.destination)
        val stored = h.coordinator.serverRepository.list()
        assertEquals(2, stored.size)
        assertEquals("prod-api", stored.first { it.name == "prod-api" }.name)
        assertEquals(1, stored.first { it.name == "prod-api" }.jumpChain.size)

        // Pairing completion surfaces ConnectedSummarySheet with Open Terminal & Done handoff.
        val pairedProfile = ServerProfile(
            id = "srv-paired-m11",
            name = "Paired Host",
            host = "203.0.113.60",
            port = 22,
            username = "alice",
            authMethod = SshAuthMethod.DEVICE_KEY,
            identityKeyId = "se-p256:paired",
        )
        val hostKey = KnownHostEntry("203.0.113.60", 22, "ssh-ed25519", "SHA256:m11-fp", "2026-12-29T00:00:00Z")
        val dummyHost = SshPairHost(
            name = "Paired Host",
            address = "203.0.113.60",
            port = 22,
            username = "alice",
            pins = setOf("SHA256:m11-fp"),
            helperHash = "0123456789ab",
            message = PairMessage(payload = "e30=", mac = "mac"),
        )
        h.coordinator.onPairingCompleted(PairingStage.Completed(pairedProfile, hostKey, dummyHost))
        advanceUntilIdle()
        assertEquals(pairedProfile.id, h.coordinator.state.value.connectedSummaryServer?.id)

        val openedTab = h.coordinator.openTerminalFromConnectedSummary()
        advanceUntilIdle()
        assertNotNull(openedTab)
        assertNull(h.coordinator.state.value.connectedSummaryServer)
        assertEquals(AppDestination.TERMINAL, h.coordinator.state.value.destination)
    }

    @Test
    fun voicePreviewConfirmSendsToActiveTerminalAndSupportsCloudRewrite() = runTest {
        val h = buildHarness(
            onVoiceCloudRewrite = { raw, _, _ -> "git status -sb # from: $raw" },
        )
        h.coordinator.initialize()
        h.coordinator.settingsController.setVoiceProviderMode(VoiceProviderMode.CLOUD_WHISPER)
        h.coordinator.settingsController.configureVoiceRewrite(true, "test-model")
        advanceUntilIdle()

        val tabId = h.coordinator.openLocalSandboxSession(title = "Voice Sandbox")
        h.coordinator.presentVoicePreview("check git status short")
        advanceUntilIdle()

        val preview = h.coordinator.state.value.voicePreviewState
        assertNotNull(preview)
        assertEquals("check git status short", preview?.rawTranscript)
        assertEquals("git status -sb # from: check git status short", preview?.rewrittenTranscript)
        assertTrue(preview?.useRewritten == true)

        h.coordinator.setVoicePreviewUseRewritten(false)
        assertFalse(h.coordinator.state.value.voicePreviewState?.useRewritten == true)
        h.coordinator.setVoicePreviewUseRewritten(true)
        assertTrue(h.coordinator.state.value.voicePreviewState?.useRewritten == true)

        val sent = h.coordinator.confirmVoicePreview("git status -sb")
        assertTrue(sent)
        assertNull(h.coordinator.state.value.voicePreviewState)
        assertTrue(h.runtime.sandboxInputs.any { it.first == tabId && it.second == "git status -sb" })
    }

    @Test
    fun customKeyBarActionPersistsAcrossCoordinatorRestart() = runTest {
        val sharedKv = InMemoryKeyValueStore()
        val h1 = buildHarness(kv = sharedKv)
        h1.coordinator.initialize()

        val custom = TerminalCustomAction(
            id = "custom-deploy",
            label = "Deploy",
            text = "git status -sb",
            appendEnter = true,
        )
        h1.coordinator.terminalWorkspaceController.saveCustomAction(custom)
        advanceUntilIdle()

        assertTrue(
            h1.coordinator.terminalWorkspaceController.state.value.keyBarConfig.customActions
                .any { it.id == "custom-deploy" && it.label == "Deploy" && it.appendEnter },
        )

        val h2 = buildHarness(kv = sharedKv)
        h2.coordinator.initialize()
        advanceUntilIdle()

        val reloaded = h2.coordinator.terminalWorkspaceController.state.value.keyBarConfig.customActions
        assertEquals(1, reloaded.size)
        assertEquals("custom-deploy", reloaded.single().id)
        assertEquals("Deploy", reloaded.single().label)
        assertEquals("git status -sb", reloaded.single().text)
        assertTrue(reloaded.single().appendEnter)

        h2.coordinator.terminalWorkspaceController.deleteCustomAction("custom-deploy")
        advanceUntilIdle()

        val h3 = buildHarness(kv = sharedKv)
        h3.coordinator.initialize()
        advanceUntilIdle()
        assertTrue(h3.coordinator.terminalWorkspaceController.state.value.keyBarConfig.customActions.isEmpty())
    }

    @Test
    fun imageAnnotatorCompressedUploadTriggersSftpUploadAndInsertsPath() = runTest {
        val h = buildHarness()
        h.coordinator.initialize()
        val server = ServerProfile(
            id = "srv-img",
            name = "Image Host",
            host = "203.0.113.80",
            port = 22,
            username = "dev",
            authMethod = SshAuthMethod.PASSWORD,
        )
        h.coordinator.saveServerDraft(
            SavedServerDraft(server, "pw", null, null, M35EndpointChange(false, false)),
        )
        h.coordinator.dismissConnectedSummary()
        val tabId = h.coordinator.openNewShell(server.id)
        advanceUntilIdle()
        assertNotNull(tabId)

        val bmp = Bitmap.createBitmap(320, 200, Bitmap.Config.ARGB_8888)
        // Decode failures and target changes must both stop before starting an upload.
        h.coordinator.openImageAnnotator(
            PendingImageAttachment("invalid.png", byteArrayOf(1), "image/png", null, server.id, tabId!!),
        )
        assertNull(h.coordinator.submitAnnotatedImage(emptyList(), null, AttachmentQualityPreset.ORIGINAL))
        h.coordinator.openImageAnnotator(
            PendingImageAttachment("wrong-target.png", byteArrayOf(1), "image/png", bmp, "other-server", tabId),
        )
        assertNull(h.coordinator.submitAnnotatedImage(emptyList(), null, AttachmentQualityPreset.ORIGINAL))
        assertTrue(h.sshClient.sftpClient.files.isEmpty())
        h.coordinator.openImageAnnotator(
            PendingImageAttachment(
                fileName = "screenshot.png",
                sourceBytes = byteArrayOf(1, 2, 3, 4),
                mimeType = "image/png",
                bitmap = bmp,
                targetServerId = server.id,
                targetTabId = tabId!!,
            ),
        )
        assertNotNull(h.coordinator.state.value.pendingImageAttachment)

        val batch = h.coordinator.submitAnnotatedImage(
            strokes = listOf(
                ImageAnnotationStroke(ImageAnnotationStroke.Kind.BOX, 0.1f, 0.1f, 0.5f, 0.5f),
                ImageAnnotationStroke(ImageAnnotationStroke.Kind.ARROW, 0.8f, 0.8f, 0.55f, 0.55f),
            ),
            crop = ImageCropRect(0.05f, 0.05f, 0.95f, 0.95f),
            quality = AttachmentQualityPreset.COMPACT,
            stamp = "1767000000",
        )
        advanceUntilIdle()

        assertNotNull(batch)
        assertNull(h.coordinator.state.value.pendingImageAttachment)
        assertEquals(UploadPhase.COMPLETED, h.coordinator.state.value.activeUploadCapsule?.phase)
        val uploadedEntry = h.sshClient.sftpClient.files.entries.firstOrNull { it.key.endsWith(".jpg") }
        assertNotNull("Expected compressed .jpg upload in SFTP backend", uploadedEntry)
        assertTrue((uploadedEntry?.value?.size ?: 0) > 0)
        assertTrue(
            "Expected uploaded remote path inserted into terminal input",
            h.sshClient.shellChannel.written.any { it.contains(".jpg") },
        )
        val metadataSentinel = "Exif GPS metadata must not be uploaded".toByteArray()
        h.coordinator.openImageAnnotator(
            PendingImageAttachment("original.jpg", metadataSentinel, "image/jpeg", bmp, server.id, tabId),
        )
        assertNotNull(h.coordinator.submitAnnotatedImage(emptyList(), null, AttachmentQualityPreset.ORIGINAL, "original"))
        advanceUntilIdle()
        val original = h.sshClient.sftpClient.files.entries.firstOrNull { it.key.endsWith(".png") }
        assertNotNull(original)
        assertFalse(original!!.value.contentEquals(metadataSentinel))
        assertFalse(original.value.toString(Charsets.ISO_8859_1).contains("GPS metadata"))
    }

    @Test
    fun herdrHelpersAndHcHistorySheetTransitionsAndBackHandling() = runTest {
        val h = buildHarness()
        h.coordinator.initialize()
        val server = ServerProfile(
            id = "srv-hc",
            name = "Herdr Host",
            host = "203.0.113.90",
            port = 22,
            username = "dev",
            authMethod = SshAuthMethod.PASSWORD,
        )
        h.coordinator.saveServerDraft(
            SavedServerDraft(server, "pw", null, null, M35EndpointChange(false, false)),
        )
        h.coordinator.dismissConnectedSummary()

        val parentTarget = SessionTarget(SessionProvider.HC, "hc:p1", "p1", hcTitle = "Coordinator")
        val helperTarget = SessionTarget(SessionProvider.HC, "hc:h1", "h1", hcTitle = "Worker 1")
        h.coordinator.injectDiscoveryForTesting(
            server.id,
            RemoteDiscoveryResult(
                serverId = server.id,
                platform = ServerPlatform.LINUX,
                capabilities = RemoteShellCapabilities(false, true, ServerPlatform.LINUX),
                targets = listOf(parentTarget, helperTarget),
                sessions = listOf(
                    DiscoveredSession(
                        target = parentTarget,
                        hcNameKnown = true,
                        agent = "claude",
                    ),
                    DiscoveredSession(
                        target = helperTarget,
                        hcParent = "p1",
                        hcNameKnown = true,
                        agent = "codex",
                    ),
                ),
            ),
        )
        h.coordinator.refreshHomeInventory()
        val tabId = h.coordinator.attachRemoteTarget(server.id, parentTarget)
        advanceUntilIdle()
        assertNotNull(tabId)

        h.coordinator.openHerdrHelpersSheet()
        assertTrue(h.coordinator.state.value.isHerdrHelpersSheetOpen)
        assertTrue(h.coordinator.state.value.herdrHelperNodes.size >= 2)
        assertTrue(h.coordinator.handleBackPress())
        assertFalse(h.coordinator.state.value.isHerdrHelpersSheetOpen)

        h.coordinator.openHcHistorySheetForActiveSession()
        assertTrue(h.sshClient.execCommands.any { it.startsWith("hc read ") && it.endsWith("--lines 200") })
        h.coordinator.closeHcHistorySheet()

        val chunk = """
            <hc from="p1" to="h1" kind="task" timestamp="1767000000">Run tests</hc>
            <hc from="h1" to="p1" kind="report" timestamp="1767000060">All 42 passed</hc>
        """.trimIndent()
        h.coordinator.openHcHistorySheet(initialChunk = chunk, hasMore = true)
        assertTrue(h.coordinator.state.value.isHcHistorySheetOpen)
        assertEquals(2, h.coordinator.state.value.hcHistoryEntries.size)
        assertTrue(h.coordinator.state.value.hcHistoryHasMore)

        val olderChunk = """<hc from="p1" to="h1" kind="init" timestamp="1766999000">Boot</hc>"""
        h.coordinator.appendOlderHcHistoryChunk(olderChunk, hasMore = false)
        assertEquals(3, h.coordinator.state.value.hcHistoryEntries.size)
        assertFalse(h.coordinator.state.value.hcHistoryHasMore)

        assertTrue(h.coordinator.handleBackPress())
        assertFalse(h.coordinator.state.value.isHcHistorySheetOpen)
    }

    @Test
    fun tofuHostKeyOverlayClearsBookHinge() {
        val hostKey = SshHostKey(
            host = "203.0.113.42",
            port = 22,
            keyType = "ssh-ed25519",
            fingerprintSha256 = "SHA256:book-hinge-test",
            rawKeyBytes = byteArrayOf(1, 2, 3),
        )
        compose.setContent {
            ShinTheme(dark = false) {
                TofuHostKeyOverlay(
                    prompt = PendingTofuPrompt.UnknownHost(hostKey),
                    onTrust = {},
                    onReject = {},
                    bookHingeLeftDp = 408.dp,
                    bookHingeWidthDp = 24.dp,
                )
            }
        }
        val bounds = compose.onNodeWithTag("tofu-host-key-card")
            .assertIsDisplayed()
            .getUnclippedBoundsInRoot()
        assertTrue(
            "TofuHostKeyOverlay card [${bounds.left}, ${bounds.right}] must clear Book hinge [408dp, 432dp]",
            bounds.right <= 408.dp + 1.dp || bounds.left >= 432.dp - 1.dp,
        )
    }

    @Test
    fun notificationPermissionPromptOverlayClearsBookHinge() {
        val model = NotificationPermissionPrimerModel(
            sdkInt = 35,
            initialGranted = false,
            initialHasRequestedBefore = false,
            initialShouldShowRationale = false,
            onRequestSystemPermission = {},
            onDismiss = {},
        )
        compose.setContent {
            ShinTheme(dark = true) {
                NotificationPermissionPromptOverlay(
                    model = model,
                    onDismiss = {},
                    bookHingeLeftDp = 408.dp,
                    bookHingeWidthDp = 24.dp,
                )
            }
        }
        val bounds = compose.onNodeWithTag("notification-permission-primer-card")
            .assertIsDisplayed()
            .getUnclippedBoundsInRoot()
        assertTrue(
            "NotificationPermissionPromptOverlay card [${bounds.left}, ${bounds.right}] must clear Book hinge [408dp, 432dp]",
            bounds.right <= 408.dp + 1.dp || bounds.left >= 432.dp - 1.dp,
        )
    }

    @Test
    fun questionPanelOverlayClearsBookHinge() {
        val controller = QuestionPanelController(
            question = AgentQuestion(
                text = "Approve migration?",
                options = listOf("Yes", "No"),
            ),
            contextText = "Studio · migration",
            target = "tmux:main",
            eventId = "evt-1",
            availabilityProvider = { net.potafree.shinphony.core.notify.QuestionAvailability.ANSWERABLE },
            onSend = { _, _, _ -> },
            onConnect = {},
            onCancel = {},
        )
        compose.setContent {
            ShinTheme(dark = false) {
                QuestionPanelOverlay(
                    controller = controller,
                    onOpenTerminal = {},
                    onDismiss = {},
                    bookHingeLeftDp = 408.dp,
                    bookHingeWidthDp = 24.dp,
                )
            }
        }
        val bounds = compose.onNodeWithTag("question-panel-card")
            .assertIsDisplayed()
            .getUnclippedBoundsInRoot()
        assertTrue(
            "QuestionPanelOverlay card [${bounds.left}, ${bounds.right}] must clear Book hinge [408dp, 432dp]",
            bounds.right <= 408.dp + 1.dp || bounds.left >= 432.dp - 1.dp,
        )
    }
}
