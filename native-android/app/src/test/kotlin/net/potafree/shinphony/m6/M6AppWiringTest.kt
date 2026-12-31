package net.potafree.shinphony.m6

import android.app.NotificationManager
import android.content.Context
import androidx.core.view.ViewCompat
import androidx.test.core.app.ApplicationProvider
import java.io.BufferedInputStream
import java.io.ByteArrayOutputStream
import java.net.InetAddress
import java.net.ServerSocket
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestCoroutineScheduler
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
import net.potafree.shinphony.core.connect.SshClient
import net.potafree.shinphony.core.connect.SshConnectConfig
import net.potafree.shinphony.core.connect.SshDirectTcpIpChannel
import net.potafree.shinphony.core.connect.SshException
import net.potafree.shinphony.core.connect.SshExecResult
import net.potafree.shinphony.core.connect.SshSession
import net.potafree.shinphony.core.connect.SshSftpClient
import net.potafree.shinphony.core.connect.SshSftpEntry
import net.potafree.shinphony.core.connect.SshShellChannel
import net.potafree.shinphony.core.git.HostMonitorLifecyclePhase
import net.potafree.shinphony.core.git.HostMonitorPollerState
import net.potafree.shinphony.core.models.notification.NotificationPreviewMode
import net.potafree.shinphony.core.models.notification.RelayInventoryItem
import net.potafree.shinphony.core.models.notification.RelayOfflineInventorySnapshot
import net.potafree.shinphony.core.models.server.KnownHostEntry
import net.potafree.shinphony.core.models.server.ServerPlatform
import net.potafree.shinphony.core.models.server.ServerProfile
import net.potafree.shinphony.core.models.server.SshAuthMethod
import net.potafree.shinphony.core.models.session.SessionProvider
import net.potafree.shinphony.core.models.session.SessionTarget
import net.potafree.shinphony.core.models.terminal.TerminalAppearance
import net.potafree.shinphony.core.models.terminal.TerminalCellPos
import net.potafree.shinphony.core.models.terminal.TerminalSelectionRange
import net.potafree.shinphony.core.models.voice.VoiceCloudConfig
import net.potafree.shinphony.core.models.voice.VoiceProviderMode
import net.potafree.shinphony.core.notify.DeliveredNotificationLedger
import net.potafree.shinphony.core.notify.DeliveredPush
import net.potafree.shinphony.core.notify.PushLane
import net.potafree.shinphony.core.notify.PushPayloadCrypto
import net.potafree.shinphony.core.notify.PushRelayProtocol
import net.potafree.shinphony.core.notify.X25519
import net.potafree.shinphony.core.pairing.PairingRelayTransport
import net.potafree.shinphony.core.sessions.DiscoveredSession
import net.potafree.shinphony.core.sessions.DiscoveryManager
import net.potafree.shinphony.core.sessions.RemoteDiscoveryResult
import net.potafree.shinphony.core.sessions.RemoteShellCapabilities
import net.potafree.shinphony.core.store.InMemoryKeyValueStore
import net.potafree.shinphony.core.store.InMemorySecretVault
import net.potafree.shinphony.core.store.RelayOfflineInventoryRepository
import net.potafree.shinphony.feature.onboarding.ConnectionFailureCause
import net.potafree.shinphony.feature.settings.SupportDiagnosticsBuilder
import net.potafree.shinphony.feature.settings.VoiceCloudClient
import net.potafree.shinphony.feature.terminal.bridge.TerminalCursorMetrics
import net.potafree.shinphony.feature.terminal.bridge.TerminalHostBridge
import net.potafree.shinphony.feature.terminal.bridge.TerminalHostModes
import net.potafree.shinphony.feature.terminal.input.TerminalInputView
import net.potafree.shinphony.feature.terminal.links.TerminalLink
import net.potafree.shinphony.feature.terminal.links.TerminalLinkKind
import net.potafree.shinphony.kit.AppClock
import net.potafree.shinphony.m4a.ActiveM4aSheet
import net.potafree.shinphony.m4a.AppPushBridge
import net.potafree.shinphony.m4a.FcmConfigStoreKeys
import net.potafree.shinphony.m4b.CloudAudioRecorder
import net.potafree.shinphony.m4b.SpeechRecognizerClient
import net.potafree.shinphony.m4b.VoiceDictationBridge
import net.potafree.shinphony.m4b.VoiceDictationStatus
import net.potafree.shinphony.native.ghostty.GhosttyCursorState
import net.potafree.shinphony.native.ghostty.GhosttyCursorStyle
import net.potafree.shinphony.native.ghostty.GhosttyViewportState
import net.potafree.shinphony.platform.push.NotificationPermissionPrimerDecision
import net.potafree.shinphony.platform.push.NotificationPermissionPrimerModel
import net.potafree.shinphony.platform.push.PushProcessResult
import net.potafree.shinphony.platform.push.PushRelayHttpClient
import net.potafree.shinphony.platform.push.QuestionSendResult
import net.potafree.shinphony.terminal.TerminalGlPaletteMapper
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = ShinphonyApplication::class)
class M6AppWiringTest {

    private lateinit var context: Context

    @Before
    fun setUp() {
        context = ApplicationProvider.getApplicationContext()
    }

    private class FakeClock(var currentMs: Long = 1_735_200_000_000L) : AppClock {
        override fun nowMillis(): Long = currentMs
    }

    private class FakeShellChannel : SshShellChannel {
        private val incoming = Channel<ByteArray>(Channel.UNLIMITED)
        val written = CopyOnWriteArrayList<String>()
        private val eof = AtomicBoolean(false)

        override suspend fun read(maxBytes: Int, timeoutMs: Long): ByteArray =
            incoming.receiveCatching().getOrNull() ?: ByteArray(0)

        override suspend fun write(data: ByteArray): Int {
            written.add(data.toString(Charsets.UTF_8))
            return data.size
        }

        override suspend fun resize(cols: Int, rows: Int) = Unit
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
            SshSftpEntry(path, 0L, path == "/" || path.endsWith("src") || path.endsWith("workspace"), 0b111_101_101, 1_735_200_000L)

        override suspend fun listDir(path: String): List<SshSftpEntry> = listOf(
            SshSftpEntry("src", 0L, true, 0b111_101_101, 1_735_200_000L),
            SshSftpEntry("README.md", 128L, false, 0b110_100_100, 1_735_200_000L),
        )

        override suspend fun readFile(path: String): ByteArray = "# Hello\n".toByteArray(Charsets.UTF_8)
        override suspend fun writeFile(path: String, data: ByteArray, mode: Int) = Unit
        override suspend fun mkdir(path: String, mode: Int) = Unit
        override suspend fun remove(path: String) = Unit
        override fun close() = Unit
    }

    private class FakeSshSession(
        override val serverId: String,
    ) : SshSession {
        val openedShells = CopyOnWriteArrayList<FakeShellChannel>()
        private val closed = AtomicBoolean(false)
        override val isAlive: Boolean get() = !closed.get()
        override suspend fun openShell(cols: Int, rows: Int, term: String): SshShellChannel =
            FakeShellChannel().also { openedShells.add(it) }

        override suspend fun exec(command: String, stdin: ByteArray?, timeoutMs: Long): SshExecResult =
            SshExecResult(0, "/workspace\n".toByteArray(), ByteArray(0))

        override suspend fun openSftp(): SshSftpClient = FakeSftpClient()
        override suspend fun openDirectTcpIp(host: String, port: Int): SshDirectTcpIpChannel =
            throw UnsupportedOperationException()

        override fun close() {
            closed.set(true)
        }
    }

    private class FakeSshClient(
        private val failWith: Throwable? = null,
    ) : SshClient {
        val sessions = CopyOnWriteArrayList<FakeSshSession>()
        override suspend fun connect(config: SshConnectConfig): SshSession {
            failWith?.let { throw it }
            return FakeSshSession(config.serverId).also { sessions.add(it) }
        }
    }

    private class FakePairingRelay : PairingRelayTransport {
        override suspend fun post(path: String, auth: String?, bodyJson: String): String = "{}"
    }

    private class FakeTerminalBridge : TerminalHostBridge {
        override fun sendInput(bytes: ByteArray) = Unit
        override fun resizeGrid(cols: Int, rows: Int) = Unit
        override fun scrollViewportDelta(lines: Int) = Unit
        override fun setSelection(range: TerminalSelectionRange?) = Unit
        override fun extractSelectedText(range: TerminalSelectionRange): String = ""
        override fun setComposingText(text: String) = Unit
        override fun applyAppearance(appearance: TerminalAppearance, isDarkChrome: Boolean) = Unit
        override fun currentModes(): TerminalHostModes = TerminalHostModes()
        override fun cellAtPoint(xPx: Float, yPx: Float): TerminalCellPos? = null
        override fun showMagnifier(xPx: Float, yPx: Float) = Unit
        override fun dismissMagnifier() = Unit
        override fun cursorMetrics(): TerminalCursorMetrics = TerminalCursorMetrics()
    }

    private class FakeSessionHandle(override val sessionId: String) : TerminalSessionHandle {
        override fun writeOutput(bytes: ByteArray) = Unit
        override fun resize(cols: Int, rows: Int) = Unit
        override fun readPreviewLines(maxLines: Int): List<String> = listOf("ready>")
        override fun close() = Unit
    }

    private class FakeTerminalRuntime : TerminalRuntimeAdapter {
        val sandboxInputs = CopyOnWriteArrayList<String>()
        override fun createSession(sessionId: String, isSandbox: Boolean): TerminalSessionHandle =
            FakeSessionHandle(sessionId)

        override fun attachSession(handle: TerminalSessionHandle?) = Unit
        override fun setPaused(paused: Boolean) = Unit
        override fun onSandboxInput(handle: TerminalSessionHandle, bytes: ByteArray) {
            sandboxInputs.add(bytes.toString(Charsets.UTF_8))
        }

        override fun captureSnapshot(
            sessionId: String,
            handle: TerminalSessionHandle,
            onCaptured: (CapturedTerminalSnapshot?) -> Unit,
        ) {
            onCaptured(CapturedTerminalSnapshot(sessionId = sessionId, capturedAtMs = 1L))
        }
    }

    private data class LoopbackRequest(
        val method: String,
        val path: String,
        val headers: Map<String, String>,
        val body: ByteArray,
    )

    private class LoopbackHttpStub(
        private val handler: (LoopbackRequest) -> Pair<Int, ByteArray>,
    ) : AutoCloseable {
        private val serverSocket = ServerSocket(0, 16, InetAddress.getByName("127.0.0.1"))
        private val running = AtomicBoolean(true)
        val port: Int get() = serverSocket.localPort
        val baseUrl: String get() = "http://127.0.0.1:$port"

        private val worker = Thread {
            while (running.get()) {
                val sock = runCatching { serverSocket.accept() }.getOrNull() ?: break
                runCatching {
                    sock.use { client ->
                        val input = BufferedInputStream(client.getInputStream())
                        val headerBuf = ByteArrayOutputStream()
                        var prev3 = 0
                        var prev2 = 0
                        var prev1 = 0
                        while (true) {
                            val b = input.read()
                            if (b < 0) break
                            headerBuf.write(b)
                            if (prev3 == '\r'.code && prev2 == '\n'.code && prev1 == '\r'.code && b == '\n'.code) {
                                break
                            }
                            prev3 = prev2
                            prev2 = prev1
                            prev1 = b
                        }
                        val headerText = headerBuf.toString(Charsets.ISO_8859_1.name())
                        val lines = headerText.split("\r\n").filter { it.isNotEmpty() }
                        val firstParts = lines.firstOrNull().orEmpty().split(" ")
                        val method = firstParts.getOrNull(0).orEmpty()
                        val path = firstParts.getOrNull(1).orEmpty()
                        val headers = LinkedHashMap<String, String>()
                        for (line in lines.drop(1)) {
                            val idx = line.indexOf(':')
                            if (idx > 0) {
                                headers[line.substring(0, idx).trim().lowercase()] = line.substring(idx + 1).trim()
                            }
                        }
                        val contentLen = headers["content-length"]?.toIntOrNull()?.coerceAtLeast(0) ?: 0
                        val body = ByteArray(contentLen)
                        var offset = 0
                        while (offset < contentLen) {
                            val n = input.read(body, offset, contentLen - offset)
                            if (n <= 0) break
                            offset += n
                        }
                        val (status, respBody) = handler(LoopbackRequest(method, path, headers, body))
                        val out = client.getOutputStream()
                        val statusLine = "HTTP/1.1 $status OK\r\nContent-Type: application/json\r\nContent-Length: ${respBody.size}\r\nConnection: close\r\n\r\n"
                        out.write(statusLine.toByteArray(Charsets.US_ASCII))
                        out.write(respBody)
                        out.flush()
                    }
                }
            }
        }.apply { isDaemon = true; start() }

        override fun close() {
            running.set(false)
            runCatching { serverSocket.close() }
            runCatching { worker.join(500) }
        }
    }

    private fun buildCoordinator(
        scope: CoroutineScope,
        scheduler: TestCoroutineScheduler,
        kv: InMemoryKeyValueStore = InMemoryKeyValueStore(),
        vault: InMemorySecretVault = InMemorySecretVault(),
        sshClient: SshClient = FakeSshClient(),
        ledger: DeliveredNotificationLedger? = null,
        runtime: FakeTerminalRuntime = FakeTerminalRuntime(),
        onRequestPairingCode: (suspend (serverId: String) -> String?)? = null,
    ): ShinphonyAppCoordinator {
        val dispatcher = StandardTestDispatcher(scheduler)
        return ShinphonyAppCoordinator(
            scope = scope,
            ioDispatcher = dispatcher,
            clock = FakeClock(),
            keyValueStore = kv,
            secretVault = vault,
            sshClient = sshClient,
            deviceKeyProvider = InMemoryDeviceKeyProvider(),
            credentialGate = CredentialGate(BiometricAuthenticator { _, _ -> PromptResult.Authenticated }),
            pairingRelayTransport = FakePairingRelay(),
            terminalBridge = FakeTerminalBridge(),
            terminalRuntime = runtime,
            moshBootstrapEnabled = false,
            deliveredLedgerProvider = { ledger },
            onRequestPairingCode = onRequestPairingCode,
            appVersion = "1.4.0 (10000)",
        )
    }

    // --- Track 6A: Terminal Wiring ---

    @Test
    fun track6a_terminalPaletteMapperCursorCellAndRowBoundsAndA11yAttachment() {
        val viewport = GhosttyViewportState(totalRows = 100, viewportOffset = 76, rows = 24, cols = 80, isAtBottom = true)
        assertEquals(0..79, TerminalGlPaletteMapper.rowExtractBounds(0, viewport))
        assertEquals(0..79, TerminalGlPaletteMapper.rowExtractBounds(23, viewport))
        assertNull(TerminalGlPaletteMapper.rowExtractBounds(-1, viewport))
        assertNull(TerminalGlPaletteMapper.rowExtractBounds(24, viewport))

        val cursor = GhosttyCursorState(col = 12, row = 4, visible = true, style = GhosttyCursorStyle.BLOCK)
        assertEquals(TerminalCellPos(row = 4, col = 12), TerminalGlPaletteMapper.cursorCell(cursor))

        // TerminalInputView attaches TerminalRowAccessibilityDelegate with 0 allocations when TalkBack is off.
        val inputView = TerminalInputView(context)
        assertSame(inputView.rowAccessibilityDelegate, ViewCompat.getAccessibilityDelegate(inputView))
        assertFalse(inputView.rowAccessibilityDelegate.isActive())
        assertEquals(0, inputView.rowAccessibilityDelegate.virtualNodeBuildCount)
    }

    @Test
    fun track6a_needsYouCapsuleReactsWhenAnotherSessionNeedsAttentionAndFileLinkOpensFilesSheet() = runTest {
        val coordinator = buildCoordinator(backgroundScope, testScheduler)
        val server = ServerProfile(
            id = "srv-term-1",
            name = "Dev Host",
            host = "dev.example.com",
            username = "dev",
            authMethod = SshAuthMethod.PASSWORD,
        )
        coordinator.serverRepository.add(server)
        coordinator.initialize()

        // Open active local sandbox tab so we are inside Terminal on a different session.
        coordinator.openLocalSandboxSession(sessionId = "tab-active", title = "Sandbox")

        // Inject a discovered session needing attention on srv-term-1.
        val otherTarget = SessionTarget(
            provider = SessionProvider.HC,
            identity = "hc:worker-2",
            name = "worker-2",
            hcTitle = "Deploy Agent",
        )
        coordinator.injectDiscoveryForTesting(
            serverId = server.id,
            discovery = RemoteDiscoveryResult(
                serverId = server.id,
                platform = ServerPlatform.LINUX,
                capabilities = RemoteShellCapabilities(usesPowerShell = false, supportsPosix = true, platform = ServerPlatform.LINUX),
                targets = emptyList(),
                sessions = listOf(
                    DiscoveredSession(
                        target = otherTarget,
                        manager = DiscoveryManager.HC,
                        agent = "claude",
                        activity = "question",
                        message = "Approve release?",
                        observedAtMs = 1_735_200_000_000L,
                        hcNameKnown = true,
                    ),
                ),
            ),
        )

        coordinator.refreshHomeInventory()
        advanceUntilIdle()

        val alert = coordinator.terminalWorkspaceController.state.value.needsYouAlert
        assertNotNull("Expected NeedsYouCapsuleOverlay alert for other session needing attention", alert)
        assertTrue(
            "Expected alert title to reference Deploy Agent or worker-2, got ${alert!!.title}",
            alert.title == "Deploy Agent" || alert.title == "worker-2",
        )

        // Open remote shell and tap a file link -> lands in FilesBrowserSheet + FilePreviewEditorSheet/Markdown.
        val remoteTab = coordinator.openNewShell(server.id)
        assertNotNull(remoteTab)
        val fileLink = TerminalLink(
            text = "/workspace/README.md",
            kind = TerminalLinkKind.FILE_PATH,
            filePath = "/workspace/README.md",
            startCol = 0,
            endCol = 20,
        )
        val filesCtrl = coordinator.openTerminalFileLink(fileLink)
        advanceUntilIdle()
        assertNotNull("Expected FilesBrowserController for tapped terminal file link", filesCtrl)
        assertEquals(ActiveM4aSheet.FILES, coordinator.state.value.activeM4aSheet)
        assertEquals("/workspace/README.md", filesCtrl!!.state.value.previewPath)
        coordinator.release()
    }

    // --- Track 6B: Push Relay, X25519 Lockstep, Quick-Reply & Permission Primer ---

    @Test
    fun track6b_appPushBridgeRelayRegistrationOfflineInventoryAndX25519PreviewModes() = runTest {
        val kv = InMemoryKeyValueStore()
        val vault = InMemorySecretVault()
        val validFcmToken = "fcm_tok_0123456789abcdef0123456789abcdef"
        kv.setString(FcmConfigStoreKeys.LAST_TOKEN, validFcmToken)

        val hostRef = PushPayloadCrypto.hostRefForProfile("srv-off-1")
        val receivedRegisterMethod = AtomicReference<String>()
        val receivedRegisterPath = AtomicReference<String>()
        val receivedRegisterBody = AtomicReference<String>()
        val receivedUpdateMethod = AtomicReference<String>()
        val receivedUpdatePath = AtomicReference<String>()
        val receivedUpdateAuth = AtomicReference<String>()
        val receivedUpdateBody = AtomicReference<String>()
        val phonePubRef = AtomicReference<ByteArray>()

        val server = LoopbackHttpStub { req ->
            when {
                req.method == "POST" && req.path == "/v1/register" -> {
                    receivedRegisterMethod.set(req.method)
                    receivedRegisterPath.set(req.path)
                    receivedRegisterBody.set(req.body.toString(Charsets.UTF_8))
                    val reqObj = JSONObject(req.body.toString(Charsets.UTF_8))
                    val ownerTok = reqObj.optString("ownerToken")
                    200 to """{"ownerToken":"$ownerTok","environment":"production"}""".toByteArray()
                }
                req.method == "PUT" && req.path == "/v1/device" -> {
                    receivedUpdateMethod.set(req.method)
                    receivedUpdatePath.set(req.path)
                    receivedUpdateAuth.set(req.headers["authorization"])
                    receivedUpdateBody.set(req.body.toString(Charsets.UTF_8))
                    200 to """{"ok":true}""".toByteArray()
                }
                req.method == "GET" && req.path == "/v1/inventory" -> {
                    val invJson = JSONObject().apply {
                        put("host", "srv-off-1")
                        put("generatedAt", 1_735_200_000_000L)
                        put(
                            "conversations",
                            JSONArray().put(
                                JSONObject().apply {
                                    put("id", "hc:relay-1")
                                    put("title", "Relay Offline Task")
                                    put("state", "attention")
                                    put("message", "Needs approval")
                                    put("since", 1_735_200_000_000L)
                                },
                            ),
                        )
                    }.toString().toByteArray(Charsets.UTF_8)
                    val sealed = PushRelayProtocol.sealInventoryEnvelope(
                        plaintext = invJson,
                        recipientPublicKey = phonePubRef.get(),
                        hostRef = hostRef,
                    )
                    val respArr = JSONArray().put(
                        JSONObject().apply {
                            put("hostRef", hostRef)
                            put("receivedAt", 1_735_200_000_000L)
                            put(
                                "envelope",
                                JSONObject().apply {
                                    put("v", sealed.v)
                                    put("epk", sealed.epk)
                                    put("n", sealed.n)
                                    put("ct", sealed.ct)
                                },
                            )
                        },
                    ).toString().toByteArray(Charsets.UTF_8)
                    200 to respArr
                }
                else -> 404 to "{}".toByteArray()
            }
        }
        server.use { stub ->
            val baseUrl = stub.baseUrl

            val pushBridge = AppPushBridge(
                context = context,
                keyValueStore = kv,
                secretVault = vault,
                relayHttpClient = PushRelayHttpClient(),
            )
            // Register unified per-host X25519 key + local hostRef binding!
            val hostKeyInfo = pushBridge.ensureHostPushX25519Key(serverId = "srv-off-1", profile = "srv-off-1")
            phonePubRef.set(PushPayloadCrypto.decodeBase64Url(hostKeyInfo.publicKeyB64Url)!!)

            // 1. Register with relay via POST /v1/register (CSPRNG 43-char ownerToken persisted in SecretVault!)
            val binding = pushBridge.registerWithRelay(
                relayUrl = baseUrl,
                serverIds = listOf("srv-off-1"),
                nowMs = 1_735_200_000_000L,
            )
            assertEquals("fcm", binding.transport)
            assertEquals("POST", receivedRegisterMethod.get())
            assertEquals("/v1/register", receivedRegisterPath.get())
            val storedOwnerToken = vault.getSecretString(FcmConfigStoreKeys.RELAY_AUTH_TOKEN)
            assertNotNull(storedOwnerToken)
            assertTrue(PushRelayProtocol.isValidOwnerToken(storedOwnerToken!!))
            assertTrue(receivedRegisterBody.get().contains("\"transport\":\"fcm\""))
            assertTrue(receivedRegisterBody.get().contains("\"ownerToken\":\"$storedOwnerToken\""))
            assertTrue(receivedRegisterBody.get().contains("\"deviceToken\":\"$validFcmToken\""))
            assertFalse(receivedRegisterBody.get().contains("device_id"))
            assertFalse("Raw token must never leak into binding hash", binding.fcmTokenHash.contains(validFcmToken))

            // 1b. Token rotation calls PUT /v1/device with Bearer ownerToken
            val rotatedToken = "fcm_rotated_token_" + "B".repeat(48)
            assertTrue(pushBridge.rotateRelayDeviceTokenIfBound(rotatedToken))
            assertEquals("PUT", receivedUpdateMethod.get())
            assertEquals("/v1/device", receivedUpdatePath.get())
            assertEquals("Bearer $storedOwnerToken", receivedUpdateAuth.get())
            assertTrue(receivedUpdateBody.get().contains("\"deviceToken\":\"$rotatedToken\""))

            // 2. Sync offline inventory on demand -> decrypts via per-host hostRef binding & caches
            val snapshots = pushBridge.syncOfflineInventory()
            assertEquals(1, snapshots.size)
            assertEquals("srv-off-1", snapshots[0].serverId)
            assertEquals("Relay Offline Task", snapshots[0].items.first().title)

            // 3. Real AppPushBridge.processIncomingPush using REAL hostRef binding + anti-spoofing (ignores spoofed outer server_id!)
            pushBridge.setPreviewMode(NotificationPreviewMode.GENERIC)
            val hookPlain = JSONObject().apply {
                put("category", "question")
                put("agent", "codex")
                put("session", "codex:q1")
                put("title", "Secret Prompt Title")
                put("body", "SUPER_SENSITIVE_BODY")
            }.toString().toByteArray(Charsets.UTF_8)
            val sealedPush = PushRelayProtocol.sealInventoryEnvelope(
                plaintext = hookPlain,
                recipientPublicKey = phonePubRef.get(),
                hostRef = hostRef,
            )
            val res = pushBridge.processIncomingPush(
                data = mapOf(
                    "v" to "1",
                    "event_id" to "evt-x25519-1",
                    "server_id" to "spoofed-evil-server",
                    "epk" to sealedPush.epk,
                    "n" to sealedPush.n,
                    "ct" to sealedPush.ct,
                    "host_ref" to hostRef,
                ),
                nowMs = 1_735_200_000_000L,
            )
            assertTrue("Expected X25519 push delivery via real hostRef binding, got $res", res is PushProcessResult.Delivered)
            val deliveredPush = (res as PushProcessResult.Delivered).push
            assertEquals("Must bind strictly to phone-local serverId, never spoofed outer server_id", "srv-off-1", deliveredPush.serverId)
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val posted = shadowOf(nm).getNotification(res.notificationId)!!
            assertFalse(posted.extras.getString(android.app.Notification.EXTRA_TEXT).orEmpty().contains("SUPER_SENSITIVE_BODY"))
        }
    }

    @Test
    fun track6b_offlineRelayInventorySurfacesInHomeWhenSshDisconnected() = runTest {
        val kv = InMemoryKeyValueStore()
        val coordinator = buildCoordinator(backgroundScope, testScheduler, kv = kv)
        val server = ServerProfile(
            id = "srv-off-1",
            name = "Mac Mini",
            host = "mac.example.com",
            username = "dev",
            authMethod = SshAuthMethod.PASSWORD,
        )
        coordinator.serverRepository.add(server)

        val offlineRepo = RelayOfflineInventoryRepository(kv)
        offlineRepo.save(
            RelayOfflineInventorySnapshot(
                serverId = server.id,
                capturedAtEpochMs = 1_735_200_000_000L,
                items = listOf(
                    RelayInventoryItem(
                        sessionKey = "hc:alpha",
                        title = "Offline Build Approval",
                        state = "attention",
                        summary = "Waiting for confirmation",
                        updatedAtEpochMs = 1_735_200_000_000L,
                    ),
                ),
            ),
        )

        coordinator.refreshHomeInventory()
        advanceUntilIdle()

        val needsYou = coordinator.homeController.state.value.snapshot.needsYou
        assertTrue(
            "Expected decrypted offline relay item to surface in HomeController.needsYou when SSH is disconnected",
            needsYou.any { it.serverId == server.id && it.title == "Offline Build Approval" && it.isPushOnly },
        )
        coordinator.release()
    }

    @Test
    fun track6b_questionPanelQuickReplySendsBytesToTargetSessionAndPrimerDecision() = runTest {
        val ledger = DeliveredNotificationLedger()
        val sshClient = FakeSshClient()
        val coordinator = buildCoordinator(backgroundScope, testScheduler, sshClient = sshClient, ledger = ledger)
        val server = ServerProfile(
            id = "srv-q-1",
            name = "Agent Host",
            host = "agent.example.com",
            username = "dev",
            authMethod = SshAuthMethod.PASSWORD,
        )
        coordinator.serverRepository.add(server)
        coordinator.initialize()

        val target = SessionTarget(provider = SessionProvider.HC, identity = "hc:pane-9", name = "pane-9")
        val tabId = coordinator.attachRemoteTarget(server.id, target)
        assertNotNull(tabId)
        runCurrent()

        val questionPush = DeliveredPush(
            id = "evt-q-9",
            serverId = server.id,
            targetIdentity = target.canonicalIdentity,
            provider = "hc",
            lane = PushLane.NEEDS_YOU,
            title = "Proceed with release?",
            body = "1. Yes\n2. No",
            createdAtMs = 1_735_200_000_000L,
            routeUri = DeliveredPush.buildRouteUri(server.id, target.canonicalIdentity, "hc"),
            category = "question",
        )
        ledger.record(questionPush, nowMs = 1_735_200_000_000L)

        val panelCtrl = coordinator.openQuestionPanelForPush(questionPush)
        assertNotNull("Expected QuestionPanelController for NEEDS_YOU question push", panelCtrl)
        assertNotNull(coordinator.state.value.activeQuestionPanel)

        val sendRes = panelCtrl!!.sendOption(0)
        runCurrent()
        assertTrue("Expected Sent result, got $sendRes", sendRes is QuestionSendResult.Sent)
        val shellWritten = sshClient.sessions.flatMap { it.openedShells }.flatMap { it.written }
        assertTrue(
            "Expected reply bytes 'Yes\\r' written to target session (written=$shellWritten)",
            shellWritten.any { it.contains("Yes\r") },
        )

        // Verify Android 13+ notification permission primer shows before requesting system permission.
        var systemRequested = false
        val primer = NotificationPermissionPrimerModel(
            sdkInt = 35,
            initialGranted = false,
            onRequestSystemPermission = { systemRequested = true },
        )
        assertEquals(NotificationPermissionPrimerDecision.SHOW_PRIMER, primer.decision)
        primer.onAllowTapped()
        assertTrue(systemRequested)
        coordinator.release()
    }

    // --- Track 6C: Files/Git/HostMonitor Wiring ---

    @Test
    fun track6c_openGitWorkspaceProvidesSftpFileBrowserForDirectoryPicker() = runTest {
        val coordinator = buildCoordinator(backgroundScope, testScheduler)
        val server = ServerProfile(
            id = "srv-git-1",
            name = "Build Box",
            host = "build.example.com",
            username = "dev",
            authMethod = SshAuthMethod.PASSWORD,
        )
        coordinator.serverRepository.add(server)
        coordinator.initialize()

        val gitCtrl = coordinator.openGitWorkspace(server.id, "/workspace")
        advanceUntilIdle()

        assertNotNull("Expected GitWorkspaceController", gitCtrl)
        assertNotNull("GitWorkspaceController must receive SftpFileBrowser for DirectoryPickerSheet", gitCtrl!!.fileBrowser)
        assertTrue("canPickDirectory must be enabled when SFTP is available", gitCtrl.state.value.canPickDirectory)
        coordinator.release()
    }

    @Test
    fun track6c_closeM4aSheetStopsLiveHostMonitorPoller() = runTest {
        val coordinator = buildCoordinator(backgroundScope, testScheduler)
        val server = ServerProfile(
            id = "srv-mon-1",
            name = "Monitor Box",
            host = "mon.example.com",
            username = "dev",
            authMethod = SshAuthMethod.PASSWORD,
        )
        coordinator.serverRepository.add(server)
        coordinator.initialize()

        val monCtrl = coordinator.openHostMonitor(server.id)
        assertNotNull("Expected HostMonitorController", monCtrl)
        monCtrl!!.startLive(backgroundScope)
        runCurrent()
        assertEquals(HostMonitorPollerState.Running, monCtrl.state.value.pollerState)

        coordinator.onActivityPause(isChangingConfigurations = false)
        runCurrent()
        assertFalse(
            "HostMonitorPoller must pause immediately when activity pauses",
            monCtrl.state.value.pollerState == HostMonitorPollerState.Running,
        )

        monCtrl.onLifecycleChanged(HostMonitorLifecyclePhase.ACTIVE)
        runCurrent()
        coordinator.closeM4aSheet()
        runCurrent()
        assertNull("Expected activeHostMonitorController cleared after closeM4aSheet", coordinator.activeHostMonitorController.value)
        assertFalse(
            "HostMonitorPoller must not stay Running after HostMonitorSheet is closed",
            monCtrl.state.value.pollerState == HostMonitorPollerState.Running,
        )
        coordinator.release()
    }

    // --- Track 6D: Settings, Security, Server Overlays & Cloud Voice ---

    @Test
    fun track6d_settingsControllerWiresRealKnownHostStoreAndSecretVault() = runTest {
        val kv = InMemoryKeyValueStore()
        val vault = InMemorySecretVault()
        val coordinator = buildCoordinator(backgroundScope, testScheduler, kv, vault)

        coordinator.knownHostStore.trust(
            KnownHostEntry(
                host = "prod.example.com",
                port = 22,
                keyType = "ssh-ed25519",
                fingerprintSha256 = "SHA256:abcdef1234567890",
                trustedAtIso = "2026-12-29T00:00:00Z",
            ),
        )

        coordinator.initialize()
        advanceUntilIdle()

        assertEquals(
            "SettingsController must load known hosts from coordinator.knownHostStore",
            1,
            coordinator.settingsController.state.value.knownHosts.size,
        )
        val savedKey = coordinator.settingsController.saveVoiceCloudApiKey("test-voice-token-placeholder")
        assertTrue("SettingsController must persist cloud voice API key into SecretVault", savedKey)
        assertTrue(coordinator.settingsController.state.value.hasVoiceCloudApiKey)
        assertTrue(coordinator.settingsController.removeKnownHost("prod.example.com:22"))
        assertTrue(coordinator.settingsController.state.value.knownHosts.isEmpty())

        // Key generate, import PEM, rename, delete (PEM strictly in SecretVault).
        val generated = coordinator.generateDeviceSshKey()
        assertNotNull(generated)
        val stableKeyId = generated!!.keyId
        coordinator.settingsController.openKeyDetail(stableKeyId)
        assertTrue(coordinator.renameSshKey(stableKeyId, "Work Pixel Key"))
        val renamed = coordinator.settingsController.state.value.deviceSshKeys.firstOrNull { it.keyId == stableKeyId }
        assertNotNull("Immutable keyId must keep KEY_DETAIL selection valid after rename", renamed)
        assertEquals("Work Pixel Key", renamed!!.alias)

        val samplePem = "-----BEGIN OPENSSH PRIVATE KEY-----\n${"A".repeat(80)}\n-----END OPENSSH PRIVATE KEY-----"
        assertTrue(coordinator.importSshPrivateKey("Imported Laptop", samplePem, passphrase = null))
        assertTrue(coordinator.settingsController.state.value.deviceSshKeys.any { it.alias == "Imported Laptop" })
        assertTrue(coordinator.deleteSshKey("Imported Laptop"))
        assertFalse(coordinator.settingsController.state.value.deviceSshKeys.any { it.alias == "Imported Laptop" })

        // Diagnostics report includes real metadata and stays strictly scrubbed.
        val report = coordinator.buildSupportDiagnostics(
            androidSdkInt = 35,
            abi = "arm64-v8a",
            pageSizeKb = 16,
            hasStrongBoxHardware = true,
            moduleCount = 35,
        )
        assertTrue(report.contains("format=${SupportDiagnosticsBuilder.FORMAT_ID}"))
        assertTrue(report.contains("modules=35"))
        assertTrue(report.contains("page_size=16 KB"))
        assertTrue(report.contains("hardware_backing=StrongBox"))
        coordinator.release()
    }

    @Test
    fun track6d_deleteComputerOverlayAndConnectionFailureOverlayFlows() = runTest {
        val failingSsh = FakeSshClient(failWith = SshException.AuthFailed("Permission denied (publickey)"))
        val coordinator = buildCoordinator(backgroundScope, testScheduler, sshClient = failingSsh)
        val server = ServerProfile(
            id = "srv-fail-1",
            name = "Staging Box",
            host = "staging.example.com",
            username = "dev",
            authMethod = SshAuthMethod.PASSWORD,
        )
        coordinator.serverRepository.add(server)
        coordinator.initialize()

        // Connection failure -> classifies as AUTH_FAILED with server name
        assertFalse(coordinator.connectServer(server.id))
        val failure = coordinator.state.value.connectionFailure
        assertNotNull("Expected ConnectionFailureDiagnosis", failure)
        assertEquals(ConnectionFailureCause.AUTH_FAILED, failure!!.cause)
        assertEquals("Staging Box", failure.serverName)

        // Edit server action navigates to onboarding manual form and clears overlay
        assertTrue(coordinator.editFailedConnectionServer())
        assertNull(coordinator.state.value.connectionFailure)
        assertEquals(AppDestination.ONBOARDING, coordinator.state.value.destination)

        // Delete computer confirmation overlay flow
        assertTrue(coordinator.requestDeleteServer(server.id))
        assertEquals(server.id, coordinator.state.value.pendingDeleteServerId)
        assertEquals("Staging Box", coordinator.state.value.pendingDeleteServerName)
        assertTrue(coordinator.confirmDeleteServer())
        assertNull(coordinator.state.value.pendingDeleteServerId)
        assertNull(coordinator.serverRepository.get(server.id))
        coordinator.release()
    }

    @Test
    fun track6d_voiceDictationBridgeCloudWhisperRecordsAndTranscribesViaVoiceCloudClient() = runTest {
        val receivedAuth = AtomicReference<String>()
        LoopbackHttpStub { req ->
            receivedAuth.set(req.headers["authorization"])
            200 to """{"text":"git status"}""".toByteArray(Charsets.UTF_8)
        }.use { stub ->
            val endpoint = "${stub.baseUrl}/v1/audio/transcriptions"

            val committed = CopyOnWriteArrayList<String>()
            val fakeRecorder = object : CloudAudioRecorder {
                var started = false
                override fun startRecording(): Boolean {
                    started = true
                    return true
                }

                override fun stopAndReadAudio(): ByteArray = byteArrayOf(1, 2, 3, 4, 5, 6, 7, 8)
                override fun cancelAndCleanup() {
                    started = false
                }
            }
            val unusedDeviceClient = object : SpeechRecognizerClient {
                override fun isRecognitionAvailable(): Boolean = false
                override fun startListening(
                    languageTag: String?,
                    onReady: () -> Unit,
                    onPartialResult: (String) -> Unit,
                    onFinalResult: (String) -> Unit,
                    onError: (Int) -> Unit,
                ) = Unit

                override fun stopListening() = Unit
                override fun destroy() = Unit
            }

            val bridge = VoiceDictationBridge(
                client = unusedDeviceClient,
                isEnabledProvider = { true },
                hasRecordAudioPermission = { true },
                requestRecordAudioPermission = {},
                onTranscriptCommitted = { bytes -> committed.add(bytes.toString(Charsets.UTF_8)) },
                providerModeProvider = { VoiceProviderMode.CLOUD_WHISPER },
                cloudConfigProvider = { VoiceCloudConfig(endpointUrl = endpoint, model = "whisper-1", languageHint = "en") },
                cloudApiKeyProvider = { "vault-whisper-secret" },
                cloudRecorder = fakeRecorder,
                cloudClient = VoiceCloudClient(),
                scope = backgroundScope,
            )

            // Tap 1: start bounded recording
            bridge.onVoiceButtonTapped()
            assertEquals(VoiceDictationStatus.LISTENING, bridge.state.value.status)
            assertTrue(fakeRecorder.started)

            // Tap 2: stop recording and upload to VoiceCloudClient
            bridge.onVoiceButtonTapped()
            advanceUntilIdle()
            val deadline = System.currentTimeMillis() + 3_000L
            while (committed.isEmpty() && System.currentTimeMillis() < deadline) {
                Thread.yield()
            }

            assertEquals("Bearer vault-whisper-secret", receivedAuth.get())
            assertEquals(listOf("git status"), committed)
            assertEquals(VoiceDictationStatus.IDLE, bridge.state.value.status)
        }
    }

    @Test
    fun round2_p1c_quickReplyRefusesToFallbackToNewShellWhenTargetSessionEnded() = runTest {
        val ledger = DeliveredNotificationLedger()
        val sshClient = FakeSshClient()
        val coordinator = buildCoordinator(backgroundScope, testScheduler, sshClient = sshClient, ledger = ledger)
        val server = ServerProfile(
            id = "srv-ended-1",
            name = "Agent Host",
            host = "agent.example.com",
            username = "dev",
            authMethod = SshAuthMethod.PASSWORD,
        )
        coordinator.serverRepository.add(server)
        coordinator.initialize()
        // Mark server connected with ZERO discovered remote sessions (target session has ended!)
        coordinator.connectServer(server.id)

        val questionPush = DeliveredPush(
            id = "evt-ended-1",
            serverId = server.id,
            targetIdentity = "ssh:gone-session",
            provider = "ssh",
            lane = PushLane.NEEDS_YOU,
            title = "Run rm -rf?",
            body = "1. Yes\n2. No",
            createdAtMs = 1_735_200_000_000L,
            routeUri = DeliveredPush.buildRouteUri(server.id, "ssh:gone-session", "ssh"),
            category = "question",
        )
        ledger.record(questionPush, nowMs = 1_735_200_000_000L)

        val panelCtrl = coordinator.openQuestionPanelForPush(questionPush)!!
        val sendRes = panelCtrl.sendOption(0)
        runCurrent()
        advanceUntilIdle()

        val openedShells = sshClient.sessions.flatMap { it.openedShells }
        val shellWritten = openedShells.flatMap { it.written }
        assertTrue(
            "Quick-Reply MUST NEVER open a fresh shell and type reply bytes when target session ended (written=$shellWritten)",
            shellWritten.none { it.contains("Yes") },
        )
        assertEquals(
            "sendRes=$sendRes open=${coordinator.state.value.openRegistry.sessions} shells=${openedShells.size} state=${panelCtrl.state.value}",
            net.potafree.shinphony.core.notify.QuestionAvailability.SESSION_ENDED,
            panelCtrl.state.value.availability,
        )
        coordinator.release()
    }

    @Test
    fun round2_p0b_registerServerPushViaSshSendsX25519PublicKeyNeverPrivateOrSymmetricKey() = runTest {
        val kv = InMemoryKeyValueStore()
        val vault = InMemorySecretVault()
        val capturedCommands = CopyOnWriteArrayList<String>()
        val capturedStdin = CopyOnWriteArrayList<String>()
        val customSsh = object : SshClient {
            override suspend fun connect(config: SshConnectConfig): SshSession = object : SshSession {
                override val serverId: String = config.serverId
                override val isAlive: Boolean = true
                override suspend fun exec(command: String, stdin: ByteArray?, timeoutMs: Long): SshExecResult {
                    capturedCommands.add(command)
                    stdin?.let { capturedStdin.add(it.toString(Charsets.UTF_8)) }
                    return SshExecResult(0, """{"paired":true,"private":true}""".toByteArray(), ByteArray(0))
                }

                override suspend fun openShell(cols: Int, rows: Int, term: String): SshShellChannel = error("unused")
                override suspend fun openDirectTcpIp(host: String, port: Int): SshDirectTcpIpChannel = error("unused")
                override suspend fun openSftp(): SshSftpClient = error("unused")
                override fun close() = Unit
            }
        }
        val coordinator = buildCoordinator(backgroundScope, testScheduler, kv = kv, vault = vault, sshClient = customSsh)
        val server = ServerProfile(
            id = "srv-pair-1",
            name = "Pair Box",
            host = "pair.example.com",
            username = "dev",
            authMethod = SshAuthMethod.PASSWORD,
        )
        coordinator.serverRepository.add(server)
        coordinator.initialize()

        val ok = coordinator.registerServerPushViaSsh(server.id)
        assertTrue("Expected SSH pairing to succeed", ok)
        assertTrue(
            "Must invoke real shinphony-hook pair command, got $capturedCommands",
            capturedCommands.any { it.contains(" pair") && !it.contains("push register") },
        )
        val stdinText = capturedStdin.joinToString("\n")
        assertFalse("MUST NEVER send raw symmetric/private keyB64Url over SSH", stdinText.contains("keyB64Url"))
        assertTrue("Must send e2e public key object {\"v\":1,\"pub\":...}, got $stdinText", stdinText.contains("\"pub\""))
        coordinator.release()
    }

    @Test
    fun round2_p1d_voiceCloudIgnoresResultIfUserSwitchedTabsMidTranscription() = runTest {
        val gate = kotlinx.coroutines.CompletableDeferred<Unit>()
        LoopbackHttpStub { _ ->
            kotlinx.coroutines.runBlocking { gate.await() }
            200 to """{"text":"rm -rf"}""".toByteArray(Charsets.UTF_8)
        }.use { stub ->
            var currentTab = "tab-A"
            val committed = CopyOnWriteArrayList<String>()
            val fakeRecorder = object : CloudAudioRecorder {
                var listener: (() -> Unit)? = null
                override fun setOnLimitReachedListener(listener: (() -> Unit)?) {
                    this.listener = listener
                }

                override fun startRecording(): Boolean = true
                override fun stopAndReadAudio(): ByteArray = byteArrayOf(1, 2, 3, 4)
                override fun cancelAndCleanup() = Unit
            }
            val unusedClient = object : SpeechRecognizerClient {
                override fun isRecognitionAvailable(): Boolean = false
                override fun startListening(
                    languageTag: String?,
                    onReady: () -> Unit,
                    onPartialResult: (String) -> Unit,
                    onFinalResult: (String) -> Unit,
                    onError: (Int) -> Unit,
                ) = Unit

                override fun stopListening() = Unit
                override fun destroy() = Unit
            }
            val bridge = VoiceDictationBridge(
                client = unusedClient,
                isEnabledProvider = { true },
                hasRecordAudioPermission = { true },
                requestRecordAudioPermission = {},
                onTranscriptCommitted = { committed.add(it.toString(Charsets.UTF_8)) },
                providerModeProvider = { VoiceProviderMode.CLOUD_WHISPER },
                cloudConfigProvider = { VoiceCloudConfig(endpointUrl = "${stub.baseUrl}/v1/audio/transcriptions") },
                cloudRecorder = fakeRecorder,
                cloudClient = VoiceCloudClient(),
                scope = backgroundScope,
                activeTabIdProvider = { currentTab },
            )
            bridge.onVoiceButtonTapped()
            // Simulate MediaRecorder max-duration callback triggering automatic transcription
            fakeRecorder.listener?.invoke()
            // User switches tab while Whisper is in flight
            currentTab = "tab-B"
            gate.complete(Unit)
            advanceUntilIdle()
            val deadline = System.currentTimeMillis() + 2_000L
            while (bridge.state.value.status == VoiceDictationStatus.LISTENING && System.currentTimeMillis() < deadline) {
                Thread.yield()
            }
            assertTrue("Transcript must NEVER commit into switched tab-B", committed.isEmpty())
        }
    }

    @Test
    fun round3_p1_relayUrlLaneSuffixNormalizesBaseUrlAndPersistsExactLaneWithoutDoublePrefix() = runTest {
        val paths = CopyOnWriteArrayList<String>()
        val stub = LoopbackHttpStub { req ->
            paths.add("${req.method} ${req.path}")
            when {
                req.method == "POST" && req.path.endsWith("/v1/register") ->
                    200 to """{"ok":true,"deviceId":"and-lane-1"}""".toByteArray()
                req.method == "PUT" && req.path.endsWith("/v1/device") ->
                    200 to """{"ok":true}""".toByteArray()
                req.method == "POST" && req.path.endsWith("/v1/pair") ->
                    200 to """{"pairingCode":"${"P".repeat(43)}","expiresIn":300}""".toByteArray()
                else -> 404 to "{}".toByteArray()
            }
        }
        stub.use { server ->
            val validToken = "fcm_lane_token_" + "L".repeat(48)
            val rotatedToken = "fcm_lane_rot_" + "R".repeat(48)

            // 1. /production suffix stripped from baseUrl and persisted as lanePrefix="/production"
            val kvProd = InMemoryKeyValueStore().apply { setString(FcmConfigStoreKeys.LAST_TOKEN, validToken) }
            val vaultProd = InMemorySecretVault()
            val bridgeProd = AppPushBridge(
                context = context,
                keyValueStore = kvProd,
                secretVault = vaultProd,
                relayHttpClient = PushRelayHttpClient(),
            )
            val prodBinding = bridgeProd.registerWithRelay(
                relayUrl = "${server.baseUrl}/production/",
                serverIds = listOf("srv-1"),
            )
            assertEquals("Base URL must strip /production suffix", server.baseUrl, prodBinding.relayUrl)
            assertEquals("/production", kvProd.getString(FcmConfigStoreKeys.RELAY_LANE_PREFIX))
            assertTrue(bridgeProd.rotateRelayDeviceTokenIfBound(rotatedToken))
            assertEquals("P".repeat(43), bridgeProd.requestPairingCodeForHost("srv-1"))
            assertTrue("Expected POST /production/v1/register in $paths", paths.contains("POST /production/v1/register"))
            assertTrue("Expected PUT /production/v1/device (no double prefix!) in $paths", paths.contains("PUT /production/v1/device"))
            assertTrue("Expected POST /production/v1/pair (no double prefix!) in $paths", paths.contains("POST /production/v1/pair"))

            // 2. /testflight suffix -> lanePrefix="/testflight"
            paths.clear()
            val kvTf = InMemoryKeyValueStore().apply { setString(FcmConfigStoreKeys.LAST_TOKEN, validToken) }
            val bridgeTf = AppPushBridge(
                context = context,
                keyValueStore = kvTf,
                secretVault = InMemorySecretVault(),
                relayHttpClient = PushRelayHttpClient(),
            )
            val tfBinding = bridgeTf.registerWithRelay(relayUrl = "${server.baseUrl}/testflight")
            assertEquals(server.baseUrl, tfBinding.relayUrl)
            assertEquals("/testflight", kvTf.getString(FcmConfigStoreKeys.RELAY_LANE_PREFIX))
            assertTrue("Expected POST /testflight/v1/register in $paths", paths.contains("POST /testflight/v1/register"))

            // 3. /sandbox suffix -> lanePrefix=""
            paths.clear()
            val kvSb = InMemoryKeyValueStore().apply { setString(FcmConfigStoreKeys.LAST_TOKEN, validToken) }
            val bridgeSb = AppPushBridge(
                context = context,
                keyValueStore = kvSb,
                secretVault = InMemorySecretVault(),
                relayHttpClient = PushRelayHttpClient(),
            )
            val sbBinding = bridgeSb.registerWithRelay(relayUrl = "${server.baseUrl}/sandbox")
            assertEquals(server.baseUrl, sbBinding.relayUrl)
            assertEquals("", kvSb.getString(FcmConfigStoreKeys.RELAY_LANE_PREFIX))
            assertTrue("Expected POST /v1/register in $paths", paths.contains("POST /v1/register"))
        }
    }

    @Test
    fun round3_p1_registerServerPushViaSshMapsEmptyPrefixToSandboxAndFailsClosedOnPairingCodeError() = runTest {
        val kv = InMemoryKeyValueStore()
        val vault = InMemorySecretVault()
        val capturedStdin = CopyOnWriteArrayList<String>()
        val execCount = java.util.concurrent.atomic.AtomicInteger(0)
        val customSsh = object : SshClient {
            override suspend fun connect(config: SshConnectConfig): SshSession = object : SshSession {
                override val serverId: String = config.serverId
                override val isAlive: Boolean = true
                override suspend fun exec(command: String, stdin: ByteArray?, timeoutMs: Long): SshExecResult {
                    execCount.incrementAndGet()
                    stdin?.let { capturedStdin.add(it.toString(Charsets.UTF_8)) }
                    return SshExecResult(0, """{"paired":true}""".toByteArray(), ByteArray(0))
                }

                override suspend fun openShell(cols: Int, rows: Int, term: String): SshShellChannel = error("unused")
                override suspend fun openDirectTcpIp(host: String, port: Int): SshDirectTcpIpChannel = error("unused")
                override suspend fun openSftp(): SshSftpClient = error("unused")
                override fun close() = Unit
            }
        }
        val server = ServerProfile(
            id = "srv-lane-1",
            name = "Lane Box",
            host = "lane.example.com",
            username = "dev",
            authMethod = SshAuthMethod.PASSWORD,
        )

        // Case 1: Empty RELAY_LANE_PREFIX MUST map to "sandbox" (1:1 with edge-guard.mjs), NEVER "production"!
        kv.setString(FcmConfigStoreKeys.RELAY_LANE_PREFIX, "")
        val coordSandbox = buildCoordinator(backgroundScope, testScheduler, kv = kv, vault = vault, sshClient = customSsh)
        coordSandbox.serverRepository.add(server)
        coordSandbox.initialize()
        assertTrue(coordSandbox.registerServerPushViaSsh(server.id))
        val stdinObj = JSONObject(capturedStdin.last())
        assertEquals("Empty lane prefix must map to sandbox", "sandbox", stdinObj.getString("lane"))
        coordSandbox.release()

        // Case 2: When PushRelayBinding exists and onRequestPairingCode throws, MUST fail closed & NOT exec SSH!
        val kvBound = InMemoryKeyValueStore()
        val coordBound = buildCoordinator(
            backgroundScope,
            testScheduler,
            kv = kvBound,
            vault = InMemorySecretVault(),
            sshClient = customSsh,
            onRequestPairingCode = { throw IllegalStateException("relay 503 unavailable") },
        )
        coordBound.serverRepository.add(server)
        coordBound.pushRelayBindingRepository.save(
            net.potafree.shinphony.core.models.notification.PushRelayBinding(
                relayUrl = "https://relay.example.com",
                deviceId = "and-bound-1",
                fcmTokenHash = "a".repeat(64),
                registeredAtEpochMs = 1_735_200_000_000L,
            ),
        )
        coordBound.initialize()
        val beforeExec = execCount.get()
        val ok = coordBound.registerServerPushViaSsh(server.id)
        assertFalse("Pairing MUST fail closed when relay pairing-code request fails", ok)
        assertEquals("SSH exec MUST NOT run without pairing code when bound to relay", beforeExec, execCount.get())
        coordBound.release()
    }

    @Test
    fun round3_p3_terminalInputViewEnsureConnectionNotesKeystrokeAndKoTimeoutUsesAsciiPeriod() {
        // 1. TerminalInputView.ensureConnection() must wire onInputDispatched -> outputAnnouncer.noteKeystroke
        val inputView = TerminalInputView(context)
        inputView.bindBridge(FakeTerminalBridge())
        var a11yEnabled = true
        val announcerField = TerminalInputView::class.java.getDeclaredField("outputAnnouncer")
        announcerField.isAccessible = true
        val announcer = net.potafree.shinphony.feature.terminal.accessibility.TerminalOutputAnnouncer(
            isAccessibilityActive = { a11yEnabled },
        )
        announcerField.set(inputView, announcer)
        val ensureMethod = TerminalInputView::class.java.getDeclaredMethod("ensureConnection")
        ensureMethod.isAccessible = true
        val conn = ensureMethod.invoke(inputView) as net.potafree.shinphony.feature.terminal.input.TerminalInputConnection
        conn.commitText("x", 1)
        // Echo within 300ms of keystroke must be suppressed because ensureConnection wired onInputDispatched!
        assertNull(
            "ensureConnection() MUST wire onInputDispatched -> outputAnnouncer.noteKeystroke",
            announcer.noteOutput("x", atMs = System.currentTimeMillis() + 50L),
        )

        // 2. Korean server_failure_timeout must end with ASCII period '.' rather than CJK '。'
        val koConfig = android.content.res.Configuration(context.resources.configuration).apply {
            setLocale(java.util.Locale.KOREAN)
        }
        val koCtx = context.createConfigurationContext(koConfig)
        val koTimeout = koCtx.getString(net.potafree.shinphony.l10n.ShinStrings.ServerFailureTimeout.resourceId)
        assertFalse("Korean server_failure_timeout must not contain fullwidth '。': $koTimeout", koTimeout.contains('。'))
        assertTrue("Korean server_failure_timeout must end with '.': $koTimeout", koTimeout.endsWith("."))
    }
}
