package net.potafree.shinphony.m4a

import android.content.Context
import android.content.Intent
import android.view.ViewGroup
import androidx.test.core.app.ApplicationProvider
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.io.OutputStream
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.channels.Channel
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
import net.potafree.shinphony.core.auth.DeviceKeyInfo
import net.potafree.shinphony.core.auth.DeviceKeyProvider
import net.potafree.shinphony.core.auth.DeviceKeyResult
import net.potafree.shinphony.core.auth.PromptResult
import net.potafree.shinphony.core.connect.ServiceLease
import net.potafree.shinphony.core.connect.SshClient
import net.potafree.shinphony.core.connect.SshConnectConfig
import net.potafree.shinphony.core.connect.SshDirectTcpIpChannel
import net.potafree.shinphony.core.connect.SshExecResult
import net.potafree.shinphony.core.connect.SshSession
import net.potafree.shinphony.core.connect.SshSftpClient
import net.potafree.shinphony.core.connect.SshSftpEntry
import net.potafree.shinphony.core.connect.SshSftpFileHandle
import net.potafree.shinphony.core.connect.SshSftpOpenMode
import net.potafree.shinphony.core.connect.SshShellChannel
import net.potafree.shinphony.core.files.AttachmentUploadItem
import net.potafree.shinphony.core.files.TransferDirection
import net.potafree.shinphony.core.files.UploadCancelReason
import net.potafree.shinphony.core.files.UploadPhase
import net.potafree.shinphony.core.files.UserInitiatedTransferSpec
import net.potafree.shinphony.core.inventory.HomeComputerSummary
import net.potafree.shinphony.core.inventory.HomeInventoryBuilder
import net.potafree.shinphony.core.inventory.HomeInventorySnapshot
import net.potafree.shinphony.core.models.server.HardwareKeyPolicy
import net.potafree.shinphony.core.models.server.ServerPlatform
import net.potafree.shinphony.core.models.server.ServerProfile
import net.potafree.shinphony.core.models.server.SshAuthMethod
import net.potafree.shinphony.core.models.session.OpenSessionRecord
import net.potafree.shinphony.core.models.session.SessionProvider
import net.potafree.shinphony.core.models.session.SessionTarget
import net.potafree.shinphony.core.models.terminal.TerminalAppearance
import net.potafree.shinphony.core.models.terminal.TerminalCellPos
import net.potafree.shinphony.core.models.terminal.TerminalSelectionRange
import net.potafree.shinphony.core.notify.DeliveredPush
import net.potafree.shinphony.core.notify.LiveUpdatePhase
import net.potafree.shinphony.core.notify.LiveUpdateSnapshot
import net.potafree.shinphony.core.notify.PushCipherSuite
import net.potafree.shinphony.core.notify.PushPayloadCrypto
import net.potafree.shinphony.core.notify.SensitiveKeyMaterial
import net.potafree.shinphony.core.notify.WidgetPulseSnapshot
import net.potafree.shinphony.core.pairing.PairingRelayTransport
import net.potafree.shinphony.core.sessions.DiscoveredSession
import net.potafree.shinphony.core.sessions.DiscoveryManager
import net.potafree.shinphony.core.sessions.RemoteDiscoveryResult
import net.potafree.shinphony.core.sessions.RemoteShellCapabilities
import net.potafree.shinphony.core.store.InMemoryKeyValueStore
import net.potafree.shinphony.core.store.InMemorySecretVault
import net.potafree.shinphony.feature.filesgit.HelperTreeNodeStatus
import net.potafree.shinphony.feature.terminal.bridge.TerminalCursorMetrics
import net.potafree.shinphony.feature.terminal.bridge.TerminalHostBridge
import net.potafree.shinphony.feature.terminal.bridge.TerminalHostModes
import net.potafree.shinphony.kit.AppClock
import net.potafree.shinphony.l10n.ShinStrings
import net.potafree.shinphony.platform.network.ScheduleResult
import net.potafree.shinphony.platform.network.UserInitiatedTransferJobService
import net.potafree.shinphony.platform.network.UserInitiatedTransferRequest
import net.potafree.shinphony.platform.push.FcmBootstrapStatus
import net.potafree.shinphony.platform.push.PushDisplayCopy
import net.potafree.shinphony.platform.push.PushProcessResult
import net.potafree.shinphony.platform.push.PushServiceHooks
import net.potafree.shinphony.platform.push.RejectionReason
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = ShinphonyApplication::class)
class M4aAppWiringTest {

    private lateinit var context: Context

    @Before
    fun setUp() {
        context = ApplicationProvider.getApplicationContext()
        PushServiceHooks.clear()
        AppFilesGitBridge.clearUidtHooks()
    }

    @After
    fun tearDown() {
        PushServiceHooks.clear()
        AppFilesGitBridge.clearUidtHooks()
    }

    // --- Fakes ---

    private class FakeClock(var currentMs: Long = 1_735_000_000_000L) : AppClock {
        override fun nowMillis(): Long = currentMs
    }

    private class FakeSftpClient(
        private val initialFiles: Map<String, ByteArray> = emptyMap(),
        private val writeGate: CompletableDeferred<Unit>? = null,
    ) : SshSftpClient {
        val files = LinkedHashMap<String, ByteArray>().apply {
            initialFiles.forEach { (k, v) -> put(k, v.copyOf()) }
        }
        val removedPaths = CopyOnWriteArrayList<String>()
        val writtenPaths = CopyOnWriteArrayList<String>()
        val closed = AtomicBoolean(false)

        override suspend fun stat(path: String): SshSftpEntry {
            val bytes = files[path]
            return if (bytes != null) {
                SshSftpEntry(
                    name = path.substringAfterLast('/'),
                    size = bytes.size.toLong(),
                    isDirectory = false,
                    permissions = 0b110_100_100,
                    modifiedEpochSeconds = 1_735_000_000L,
                )
            } else {
                SshSftpEntry(
                    name = path.substringAfterLast('/').ifEmpty { "/" },
                    size = 0L,
                    isDirectory = true,
                    permissions = 0b111_101_101,
                    modifiedEpochSeconds = 1_735_000_000L,
                )
            }
        }

        override suspend fun listDir(path: String): List<SshSftpEntry> {
            val prefix = if (path == "/") "/" else "${path.trimEnd('/')}/"
            return files.entries
                .filter { it.key.startsWith(prefix) && !it.key.removePrefix(prefix).contains('/') }
                .map { (fullPath, bytes) ->
                    SshSftpEntry(
                        name = fullPath.removePrefix(prefix),
                        size = bytes.size.toLong(),
                        isDirectory = false,
                        permissions = 0b110_100_100,
                        modifiedEpochSeconds = 1_735_000_000L,
                    )
                }
        }

        override suspend fun readFile(path: String): ByteArray =
            files[path]?.copyOf() ?: throw IllegalStateException("File not found: $path")

        override suspend fun writeFile(path: String, data: ByteArray, mode: Int) {
            writeGate?.await()
            files[path] = data.copyOf()
            writtenPaths.add(path)
        }

        override suspend fun openFile(
            path: String,
            mode: net.potafree.shinphony.core.connect.SshSftpOpenMode,
            permissions: Int,
        ): net.potafree.shinphony.core.connect.SshSftpFileHandle = when (mode) {
            net.potafree.shinphony.core.connect.SshSftpOpenMode.READ -> super.openFile(path, mode, permissions)
            net.potafree.shinphony.core.connect.SshSftpOpenMode.WRITE_TRUNCATE -> {
                val out = ByteArrayOutputStream()
                object : net.potafree.shinphony.core.connect.SshSftpFileHandle {
                    override suspend fun readChunk(maxBytes: Int): ByteArray =
                        throw UnsupportedOperationException("WRITE_TRUNCATE")

                    override suspend fun writeChunk(data: ByteArray, offset: Int, length: Int) {
                        writeGate?.await()
                        out.write(data, offset, length)
                    }

                    override fun close() {
                        files[path] = out.toByteArray()
                        writtenPaths.add(path)
                    }
                }
            }
        }

        override suspend fun mkdir(path: String, mode: Int) = Unit

        override suspend fun remove(path: String) {
            files.remove(path)
            removedPaths.add(path)
        }

        override fun close() {
            closed.set(true)
        }
    }

    private class FakeShellChannel : SshShellChannel {
        private val incoming = Channel<ByteArray>(Channel.UNLIMITED)
        val writtenTexts = CopyOnWriteArrayList<String>()
        private val eof = AtomicBoolean(false)

        override suspend fun read(maxBytes: Int, timeoutMs: Long): ByteArray =
            incoming.receiveCatching().getOrNull() ?: ByteArray(0)

        override suspend fun write(data: ByteArray): Int {
            writtenTexts.add(data.toString(Charsets.UTF_8))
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

    private class FakeSshSession(
        override val serverId: String,
        var execHandler: suspend (String, ByteArray?, Long) -> SshExecResult = { _, _, _ ->
            SshExecResult(0, ByteArray(0), ByteArray(0))
        },
        var sftpFactory: () -> FakeSftpClient = { FakeSftpClient() },
    ) : SshSession {
        private val alive = AtomicBoolean(true)
        val openedSftpClients = CopyOnWriteArrayList<FakeSftpClient>()
        val openedShells = CopyOnWriteArrayList<FakeShellChannel>()
        val executedCommands = CopyOnWriteArrayList<String>()

        override val isAlive: Boolean get() = alive.get()

        override suspend fun exec(command: String, stdin: ByteArray?, timeoutMs: Long): SshExecResult {
            executedCommands.add(command)
            return execHandler(command, stdin, timeoutMs)
        }

        override suspend fun openShell(cols: Int, rows: Int, term: String): SshShellChannel =
            FakeShellChannel().also { openedShells.add(it) }

        override suspend fun openDirectTcpIp(host: String, port: Int): SshDirectTcpIpChannel =
            throw UnsupportedOperationException("not used")

        override suspend fun openSftp(): SshSftpClient =
            sftpFactory().also { openedSftpClients.add(it) }

        override fun close() {
            alive.set(false)
        }
    }

    private class FakeSshClient(
        private val sessionFactory: (SshConnectConfig) -> FakeSshSession,
    ) : SshClient {
        val sessions = CopyOnWriteArrayList<FakeSshSession>()
        override suspend fun connect(config: SshConnectConfig): SshSession =
            sessionFactory(config).also { sessions.add(it) }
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
        override fun cellAtPoint(xPx: Float, yPx: Float): TerminalCellPos? = null
        override fun cursorMetrics(): TerminalCursorMetrics = TerminalCursorMetrics()
        override fun showMagnifier(xPx: Float, yPx: Float) = Unit
        override fun dismissMagnifier() = Unit
    }

    private class FakeTerminalSessionHandle(
        override val sessionId: String,
    ) : TerminalSessionHandle {
        override fun writeOutput(bytes: ByteArray) = Unit
        override fun resize(cols: Int, rows: Int) = Unit
        override fun readPreviewLines(maxLines: Int): List<String> = listOf("ok")
        override fun close() = Unit
    }

    private class FakeTerminalRuntime : TerminalRuntimeAdapter {
        override fun createSession(sessionId: String, isSandbox: Boolean): TerminalSessionHandle =
            FakeTerminalSessionHandle(sessionId)

        override fun attachSession(handle: TerminalSessionHandle?) = Unit
        override fun setPaused(paused: Boolean) = Unit
        override fun captureSnapshot(
            sessionId: String,
            handle: TerminalSessionHandle,
            onCaptured: (CapturedTerminalSnapshot?) -> Unit,
        ) = onCaptured(null)
    }

    private fun createCoordinator(
        scope: TestScope,
        dispatcher: kotlinx.coroutines.CoroutineDispatcher,
        clock: FakeClock,
        kv: InMemoryKeyValueStore,
        vault: InMemorySecretVault,
        sshClient: SshClient,
        onPresenceChanged: ((Boolean, String?, String?, String?, String?, Long) -> Unit)? = null,
        onInventoryChanged: ((HomeInventorySnapshot, Long) -> Unit)? = null,
        transferScheduler: ((UserInitiatedTransferRequest) -> ScheduleResult)? = null,
        transferCanceller: ((String) -> Unit)? = null,
        onServerInvalidatedExternal: (suspend (String) -> Unit)? = null,
    ): ShinphonyAppCoordinator {
        val deviceKeyProvider = object : DeviceKeyProvider {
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
                    publicKeyBlob = ByteArray(32),
                    openSshPublicKey = "ecdsa-sha2-nistp256 AAAA $comment",
                    fingerprintSha256 = "SHA256:test",
                    isHardwareBacked = true,
                    isStrongBoxBacked = false,
                    policy = policy,
                ),
            )

            override suspend fun publicKeyInfo(alias: String): DeviceKeyResult<DeviceKeyInfo> =
                ensureKey(alias)

            override suspend fun sign(alias: String, payload: ByteArray): DeviceKeyResult<ByteArray> =
                DeviceKeyResult.Success(ByteArray(64))

            override suspend fun deleteKey(alias: String): Boolean = true

            override suspend fun isHardwareBacked(alias: String): Boolean = true
        }
        val gate = CredentialGate(
            authenticator = BiometricAuthenticator { _, _ -> PromptResult.Authenticated },
        )
        val relay = object : PairingRelayTransport {
            override suspend fun post(path: String, auth: String?, bodyJson: String): String = "{}"
        }
        var nextId = 1
        return ShinphonyAppCoordinator(
            scope = scope.backgroundScope,
            ioDispatcher = dispatcher,
            clock = clock,
            keyValueStore = kv,
            secretVault = vault,
            sshClient = sshClient,
            deviceKeyProvider = deviceKeyProvider,
            credentialGate = gate,
            pairingRelayTransport = relay,
            terminalBridge = FakeTerminalHostBridge(),
            terminalRuntime = FakeTerminalRuntime(),
            sessionIdGenerator = { "tab-${nextId++}" },
            onPresenceChanged = onPresenceChanged,
            onInventoryChanged = onInventoryChanged,
            transferScheduler = transferScheduler,
            transferCanceller = transferCanceller,
            onServerInvalidatedExternal = onServerInvalidatedExternal,
        )
    }

    private fun encryptPushData(
        keyBytes: ByteArray,
        serverId: String,
        payloadJson: String,
        cipher: PushCipherSuite = PushCipherSuite.AES_256_GCM,
    ): Map<String, String> {
        val nonce = ByteArray(PushPayloadCrypto.NONCE_SIZE_BYTES) { (it + 3).toByte() }
        val envelope = SensitiveKeyMaterial(keyBytes.copyOf()).use { key ->
            PushPayloadCrypto.encrypt(
                plaintext = payloadJson.toByteArray(Charsets.UTF_8),
                key = key,
                cipher = cipher,
                nonce = nonce,
                aad = PushPayloadCrypto.AAD_PREFIX_V1,
            )
        }
        return mapOf(
            "v" to "1",
            "cipher" to if (cipher == PushCipherSuite.AES_256_GCM) "aes-256-gcm" else "chacha20-poly1305",
            "server_id" to serverId,
            "n" to PushPayloadCrypto.encodeBase64Url(envelope.nonce),
            "ct" to PushPayloadCrypto.encodeBase64Url(envelope.ciphertextAndTag),
        )
    }

    @Test
    fun filePickerCapturesUploadDestinationAcrossStopAndStart() = runTest {
        val requests = mutableListOf<UserInitiatedTransferRequest>()
        val vault = InMemorySecretVault()
        val coordinator = createCoordinator(
            scope = this,
            dispatcher = StandardTestDispatcher(testScheduler),
            clock = FakeClock(),
            kv = InMemoryKeyValueStore(),
            vault = vault,
            sshClient = FakeSshClient { FakeSshSession("srv-upload") },
            transferScheduler = { requests += it; ScheduleResult.SCHEDULED },
        )
        coordinator.serverRepository.add(ServerProfile(
            id = "srv-upload", name = "Upload Host", host = "203.0.113.80",
            username = "dev", authMethod = SshAuthMethod.PASSWORD,
        ))
        vault.putSecretString(ShinphonyAppCoordinator.passwordSecretKey("srv-upload"), "pw")
        assertNotNull(coordinator.openFilesBrowser("srv-upload", initialPath = "/workspace/captured"))
        assertEquals("srv-upload", coordinator.state.value.activeM4aServerId)
        coordinator.beginFileUploadPicker("srv-upload", "/workspace/captured")
        coordinator.onActivityStop(false)
        assertNull(coordinator.state.value.activeM4aServerId)
        coordinator.onActivityStart()

        assertEquals(ScheduleResult.SCHEDULED, coordinator.completeFileUploadPicker(
            "content://fixture/source", "document.txt", 12,
        ))
        val request = requests.single()
        assertEquals("srv-upload", request.serverId)
        assertEquals("/workspace/captured/document.txt", request.remotePath)
        assertTrue(request.isUpload)
        assertNull(coordinator.state.value.pendingTransferFailure)

        val entry = net.potafree.shinphony.core.files.RemoteFileEntry(
            name = "download.txt", path = "/workspace/captured/download.txt",
            kind = net.potafree.shinphony.core.files.RemoteEntryKind.FILE,
            sizeBytes = 123, permissions = 420, modifiedEpochSeconds = 0,
        )
        coordinator.beginFileDownloadPicker("srv-upload", entry)
        coordinator.onActivityStop(false)
        coordinator.onActivityStart()
        assertEquals(ScheduleResult.SCHEDULED, coordinator.completeFileDownloadPicker("content://fixture/destination"))
        assertEquals(entry.path, requests.last().remotePath)
        assertEquals("srv-upload", requests.last().serverId)
        assertFalse(requests.last().isUpload)
        coordinator.release()
    }

    @Test
    fun failedAndUnavailableTransferRetainsSpecAcrossLifecycleForRetry() = runTest {
        val requests = mutableListOf<UserInitiatedTransferRequest>()
        var result = ScheduleResult.FAILED
        val coordinator = createCoordinator(
            this, StandardTestDispatcher(testScheduler), FakeClock(),
            InMemoryKeyValueStore(), InMemorySecretVault(),
            FakeSshClient { FakeSshSession("srv-upload") },
            transferScheduler = { requests += it; result },
        )
        coordinator.beginFileUploadPicker("srv-upload", "/workspace")
        assertEquals(ScheduleResult.FAILED, coordinator.completeFileUploadPicker(
            "content://fixture/source", "document.txt", 12,
        ))
        val initial = coordinator.state.value.pendingTransferFailure!!.spec
        coordinator.onActivityStop(false)
        coordinator.onActivityStart()
        result = ScheduleResult.UNAVAILABLE
        assertEquals(ScheduleResult.UNAVAILABLE, coordinator.retryPendingFileTransfer())
        assertEquals(initial, coordinator.state.value.pendingTransferFailure!!.spec)
        result = ScheduleResult.SCHEDULED
        assertEquals(ScheduleResult.SCHEDULED, coordinator.retryPendingFileTransfer())
        assertNull(coordinator.state.value.pendingTransferFailure)
        assertEquals(3, requests.size)
        assertTrue(requests.all { it.transferId == initial.transferId })
    }

    @Test
    fun fcmMessagingActivationWaitsForExplicitRegistration() = runTest {
        val kv = InMemoryKeyValueStore()
        var activations = 0
        val token = "fixture-token-" + "x".repeat(120)
        val bridge = AppPushBridge(
            context = context,
            keyValueStore = kv,
            secretVault = InMemorySecretVault(),
            fcmInitializer = { _, _ -> FcmBootstrapStatus.INITIALIZED },
            fcmMessagingActivator = { activations++; token },
        )
        bridge.start()
        assertEquals(0, activations)
        assertNull(kv.getString(FcmConfigStoreKeys.LAST_TOKEN))
        assertEquals(token, bridge.enablePushMessagingForRegistration())
        assertEquals(1, activations)
        assertEquals(token, kv.getString(FcmConfigStoreKeys.LAST_TOKEN))
    }

    // --- 1. Push E2E decrypt + presence suppression + dedup + event-driven Live Update & Widget ---

    @Test
    fun pushBridge_localizedCopyDecryptPresenceSuppressionDedupAndEventDrivenUpdates() = runTest {
        val kv = InMemoryKeyValueStore()
        val vault = InMemorySecretVault()
        val secretKey = ByteArray(32) { (it + 11).toByte() }
        vault.putSecret(FcmConfigStoreKeys.pushSecretKey("srv-mac"), secretKey)

        val liveUpdates = CopyOnWriteArrayList<Pair<LiveUpdateSnapshot?, PushDisplayCopy>>()
        val widgetUpdates = CopyOnWriteArrayList<Pair<WidgetPulseSnapshot?, PushDisplayCopy>>()
        val cancelledIds = CopyOnWriteArrayList<Int>()

        val bridge = AppPushBridge(
            context = context,
            keyValueStore = kv,
            secretVault = vault,
            liveUpdateSink = { _, snap, copy ->
                liveUpdates.add(snap to copy)
                true
            },
            widgetUpdateSink = { _, snap, copy ->
                widgetUpdates.add(snap to copy)
                1
            },
            cancelNotification = { _, id -> cancelledIds.add(id) },
        )

        // Localized copy comes strictly from :platform:l10n.
        val localizedCopy = AppPushBridge.buildPushDisplayCopy(context)
        assertEquals(context.getString(ShinStrings.NotifyChannelNeedsYou.resourceId), localizedCopy.channelNeedsYouName)
        assertEquals(context.getString(ShinStrings.NotifyLiveUpdateTitle.resourceId), localizedCopy.liveUpdateTitle)
        assertEquals(context.getString(ShinStrings.NotifyWidgetTitle.resourceId), localizedCopy.widgetTitle)
        assertEquals(context.getString(ShinStrings.NotifyWidgetEmpty.resourceId), localizedCopy.widgetEmpty)
        assertEquals(context.getString(ShinStrings.NotifyWidgetNeedsYouCount.resourceId), localizedCopy.widgetNeedsYouCountFormat)
        assertEquals(context.getString(ShinStrings.HelperWorkingCount.resourceId), localizedCopy.widgetWorkingCountFormat)

        // Start without FCM runtime config -> graceful NOT_CONFIGURED no-op, hooks wired!
        assertEquals(FcmBootstrapStatus.NOT_CONFIGURED, bridge.start())
        assertNotNull(PushServiceHooks.processor)

        val nowMs = 1_735_000_100_000L
        val targetId = "hc:default:/tmp/hc.sock:c1:t1:100"
        val push1Json = """
            {
              "id": "push-1",
              "serverId": "srv-mac",
              "targetIdentity": "$targetId",
              "provider": "hc",
              "category": "approval_required",
              "title": "Auth Review",
              "body": "Approve deployment?",
              "session": "t1",
              "createdAtMs": $nowMs
            }
        """.trimIndent()
        val data1 = encryptPushData(secretKey, "srv-mac", push1Json)

        // Background push -> decrypted, NOT suppressed, NOT duplicate, updates Widget & Live Update.
        val res1 = bridge.processIncomingPush(context, data1, nowMs = nowMs)
        assertTrue(res1 is PushProcessResult.Delivered)
        val del1 = res1 as PushProcessResult.Delivered
        assertFalse(del1.suppressedByPresence)
        assertFalse(del1.duplicate)
        assertEquals("Auth Review", del1.push.title)
        assertTrue("Expected event-driven Live Update emission", liveUpdates.isNotEmpty())
        assertTrue("Expected event-driven Widget update emission", widgetUpdates.isNotEmpty())
        assertEquals(1, liveUpdates.last().first?.needsYouCount)

        // Exact duplicate push ID -> deduplicated cleanly.
        val dup = bridge.processIncomingPush(context, data1, nowMs = nowMs + 1_000L)
        assertTrue(dup is PushProcessResult.Delivered && dup.duplicate)

        // Focus target session -> clears delivered notification + suppresses next push for same session!
        bridge.syncPresence(
            isForeground = true,
            serverId = "srv-mac",
            targetIdentity = targetId,
            sessionName = "t1",
            nowMs = nowMs + 2_000L,
        )
        assertTrue(cancelledIds.contains(del1.notificationId))
        assertTrue(bridge.ledger.active().isEmpty())

        val push2Json = """
            {
              "id": "push-2",
              "serverId": "srv-mac",
              "targetIdentity": "$targetId",
              "provider": "hc",
              "category": "question",
              "title": "Auth Review",
              "body": "Second prompt while focused",
              "session": "t1",
              "createdAtMs": ${nowMs + 3_000L}
            }
        """.trimIndent()
        val res2 = bridge.processIncomingPush(
            context,
            encryptPushData(secretKey, "srv-mac", push2Json),
            nowMs = nowMs + 3_000L,
        )
        assertTrue(res2 is PushProcessResult.Delivered && res2.suppressedByPresence)

        // Deep link intent round-trip parsing.
        val routeUri = DeliveredPush.buildRouteUri("srv-mac", targetId, "hc")
        val intent = AppPushBridge.buildDeepLinkIntent(context, routeUri)
        val parsed = AppPushBridge.parseDeepLinkIntent(intent)
        assertEquals(PushDeepLinkTarget("srv-mac", targetId, "hc"), parsed)

        bridge.stop()
        assertNull(PushServiceHooks.processor)
    }

    // --- 2. UIDT Spec -> Request + localized TransferNotificationCopy + SftpTransferJobRunner ---

    @Test
    fun uidtBridge_mapsSpecLocalizedCopyAndExecutesSftpTransferOverLease() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val copy = AppFilesGitBridge.buildTransferNotificationCopy(context)
        assertEquals(context.getString(ShinStrings.FilesTitle.resourceId), copy.channelName)
        assertEquals(context.getString(ShinStrings.TransferUploadingTitle.resourceId), copy.uploadingTitle)
        assertEquals(context.getString(ShinStrings.TransferDownloadingTitle.resourceId), copy.downloadingTitle)
        assertEquals(context.getString(ShinStrings.TransferCompletedTitle.resourceId), copy.completedTitle)
        assertEquals(context.getString(ShinStrings.TransferFailedTitle.resourceId), copy.failedTitle)

        val spec = UserInitiatedTransferSpec(
            transferId = "tx-42",
            serverId = "srv-mac",
            localUri = "content://local/report.md",
            remotePath = "/srv/work/report.md",
            totalBytes = 12L,
            direction = TransferDirection.UPLOAD,
            requiresUnmeteredNetwork = true,
        )
        val req = AppFilesGitBridge.toTransferRequest(spec)
        assertEquals("tx-42", req.transferId)
        assertEquals("srv-mac", req.serverId)
        assertEquals("content://local/report.md", req.localUri)
        assertEquals("/srv/work/report.md", req.remotePath)
        assertEquals(12L, req.totalBytes)
        assertTrue(req.isUpload)
        assertEquals("report.md", req.displayName)
        assertTrue(req.requiresUnmeteredNetwork)

        // SftpTransferJobRunner uploads via SFTP and closes BOTH SFTP handle and ServiceLease!
        val fakeSftp = FakeSftpClient()
        val fakeSession = FakeSshSession("srv-mac", sftpFactory = { fakeSftp })
        val leaseClosed = AtomicBoolean(false)
        val fakeLease = object : ServiceLease {
            override val serverId: String = "srv-mac"
            override val session: SshSession = fakeSession
            override val isReleased: Boolean get() = leaseClosed.get()
            override fun close() {
                leaseClosed.set(true)
            }
        }
        val localStore = LinkedHashMap<String, ByteArray>().apply {
            put("content://local/report.md", "hello-report".toByteArray(Charsets.UTF_8))
        }
        val deletedPartialUris = CopyOnWriteArrayList<String>()
        val localIo = object : LocalTransferFileIo {
            override suspend fun openInputStream(localUri: String): InputStream =
                ByteArrayInputStream(localStore[localUri]!!)

            override suspend fun openOutputStream(localUri: String): OutputStream =
                object : ByteArrayOutputStream() {
                    override fun close() {
                        super.close()
                        localStore[localUri] = toByteArray()
                    }
                }

            override suspend fun deletePartialOutput(localUri: String) {
                deletedPartialUris.add(localUri)
                localStore.remove(localUri)
            }
        }

        val runner = SftpTransferJobRunner(
            leaseAcquirer = { fakeLease },
            localFileIo = localIo,
            ioDispatcher = dispatcher,
        )
        val progressEvents = CopyOnWriteArrayList<Pair<Long, Long>>()
        runner.run(req) { done, total -> progressEvents.add(done to total) }

        assertArrayEquals("hello-report".toByteArray(Charsets.UTF_8), fakeSftp.files["/srv/work/report.md"])
        assertTrue("Expected SFTP handle closed after UIDT run", fakeSftp.closed.get())
        assertTrue("Expected ServiceLease closed after UIDT run", leaseClosed.get())
        assertTrue(progressEvents.any { it.first == 12L && it.second == 12L })
    }

    // --- 3. Files / Git / Host Monitor / Markdown + SFTP cleanup + PR #1055 Windows persistence + Predictive Back ---

    @Test
    fun coordinator_filesGitHostMonitorMarkdownSftpCleanupWindowsPersistAndBackPrecedence() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock()
        val kv = InMemoryKeyValueStore()
        val vault = InMemorySecretVault()

        val fakeSftp = FakeSftpClient(
            initialFiles = mapOf(
                "/README.md" to "# Hello\n\nOffline markdown".toByteArray(Charsets.UTF_8),
            ),
        )
        val probeCalls = AtomicInteger(0)
        val fakeSession = FakeSshSession(
            serverId = "srv-win",
            sftpFactory = { fakeSftp },
            execHandler = { cmd, _, _ ->
                when {
                    cmd.contains("__SHINMON_V1__") -> {
                        probeCalls.incrementAndGet()
                        val sample = """
                            __SHINMON_V1__
                            __SHINMON_OS__
                            Linux
                            __SHINMON_HOST__
                            build-box
                            __SHINMON_CORES__
                            8
                            __SHINMON_UPTIME__
                            3600.0
                            __SHINMON_LOAD__
                            0.50 0.40 0.30
                        """.trimIndent()
                        SshExecResult(0, sample.toByteArray(), ByteArray(0))
                    }
                    cmd.contains("git") && !cmd.contains("-EncodedCommand ") -> {
                        // Simulate Windows cmd.exe rejecting POSIX single-quoted git command.
                        SshExecResult(
                            1,
                            ByteArray(0),
                            "'git' is not recognized as an internal or external command".toByteArray(),
                        )
                    }
                    cmd.contains("-EncodedCommand ") -> {
                        // Windows PowerShell git fallback succeeds!
                        SshExecResult(0, "## main\u0000".toByteArray(), ByteArray(0))
                    }
                    else -> SshExecResult(0, ByteArray(0), ByteArray(0))
                }
            },
        )
        val sshClient = FakeSshClient { fakeSession }
        val coordinator = createCoordinator(
            scope = this,
            dispatcher = dispatcher,
            clock = clock,
            kv = kv,
            vault = vault,
            sshClient = sshClient,
        )
        coordinator.serverRepository.add(
            ServerProfile(
                id = "srv-win",
                name = "Win Box",
                host = "203.0.113.90",
                username = "dev",
                authMethod = SshAuthMethod.PASSWORD,
            ),
        )
        vault.putSecretString(ShinphonyAppCoordinator.passwordSecretKey("srv-win"), "pw")

        // Open Terminal + set Selection + open Quick Switcher + open Files + open README.md preview + standalone Markdown!
        coordinator.openLocalSandboxSession(title = "Main Shell")
        coordinator.terminalWorkspaceController.updateSelection(
            TerminalSelectionRange(TerminalCellPos(0, 0), TerminalCellPos(0, 5)),
        )
        coordinator.homeController.openQuickSwitcher()

        val filesCtrl = coordinator.openFilesBrowser("srv-win", initialPath = "/")
        runCurrent()
        advanceUntilIdle()
        assertNotNull(filesCtrl)
        assertEquals(ActiveM4aSheet.FILES, coordinator.state.value.activeM4aSheet)
        assertEquals(1, filesCtrl!!.state.value.entries.size)
        assertFalse("SFTP handle stays open while Files sheet is open", fakeSftp.closed.get())

        // Open .md preview inside Files browser -> Predictive Back closes Markdown preview FIRST, keeping Files open!
        val readmeEntry = filesCtrl.state.value.entries.first { it.name == "README.md" }
        filesCtrl.openPreview(readmeEntry)
        assertTrue(filesCtrl.state.value.isMarkdownPreview)
        assertEquals("/README.md", filesCtrl.state.value.previewPath)

        // Back #1: Markdown preview inside Files -> closes preview, keeps Files open.
        assertTrue(coordinator.handleBackPress())
        assertNull(filesCtrl.state.value.previewPath)
        assertEquals(ActiveM4aSheet.FILES, coordinator.state.value.activeM4aSheet)
        assertFalse(fakeSftp.closed.get())

        // Back #2: Files sheet -> closes Files sheet AND cleans up SFTP handle!
        assertTrue(coordinator.handleBackPress())
        assertEquals(ActiveM4aSheet.NONE, coordinator.state.value.activeM4aSheet)
        assertNull(coordinator.activeFilesController.value)
        assertTrue("SFTP handle MUST be closed cleanly on Files dismiss", fakeSftp.closed.get())

        // Standalone Markdown sheet -> Back dismisses Markdown before Quick Switcher!
        coordinator.openMarkdownPreview(title = "Notes.md", markdown = "# Notes")
        assertEquals(ActiveM4aSheet.MARKDOWN, coordinator.state.value.activeM4aSheet)
        assertTrue(coordinator.handleBackPress())
        assertEquals(ActiveM4aSheet.NONE, coordinator.state.value.activeM4aSheet)

        // Back #3: Quick Switcher -> closes Quick Switcher.
        assertTrue(coordinator.homeController.state.value.quickSwitcher.isSheetOpen)
        assertTrue(coordinator.handleBackPress())
        assertFalse(coordinator.homeController.state.value.quickSwitcher.isSheetOpen)

        // Back #4: Terminal Selection -> clears selection.
        assertNotNull(coordinator.terminalWorkspaceController.state.value.selectionRange)
        assertTrue(coordinator.handleBackPress())
        assertNull(coordinator.terminalWorkspaceController.state.value.selectionRange)

        // Back #5: Terminal -> navigates Home.
        assertTrue(coordinator.handleBackPress())
        assertEquals(AppDestination.HOME, coordinator.state.value.destination)

        // Git workspace on unknown platform -> PR #1055 Windows fallback persists ServerPlatform.WINDOWS to ServerPlatformStore!
        assertNull(coordinator.serverPlatformStore.read("srv-win"))
        val gitCtrl = coordinator.openGitWorkspace("srv-win", repoRoot = "C:\\work\\repo")
        runCurrent()
        advanceUntilIdle()
        assertNotNull(gitCtrl)
        assertEquals(ActiveM4aSheet.GIT, coordinator.state.value.activeM4aSheet)
        assertEquals(ServerPlatform.WINDOWS, coordinator.serverPlatformStore.read("srv-win"))
        coordinator.closeM4aSheet()
        assertEquals(ActiveM4aSheet.NONE, coordinator.state.value.activeM4aSheet)

        // Host Monitor strictly on-demand: opening performs 0 eager probes until poller Tick 0 / explicit refresh!
        coordinator.serverPlatformStore.remove("srv-win")
        val monCtrl = coordinator.openHostMonitor("srv-win")
        runCurrent()
        advanceUntilIdle()
        assertNotNull(monCtrl)
        assertEquals(ActiveM4aSheet.HOST_MONITOR, coordinator.state.value.activeM4aSheet)
        assertEquals(0, probeCalls.get())
        monCtrl!!.refresh()
        assertEquals(1, probeCalls.get())
        assertEquals(ServerPlatform.LINUX, coordinator.serverPlatformStore.read("srv-win"))
        coordinator.closeM4aSheet()
        assertEquals(ActiveM4aSheet.NONE, coordinator.state.value.activeM4aSheet)

        coordinator.release()
    }

    // --- 4. Upload Capsule cancel invariants (H1-H5) ---

    @Test
    fun coordinator_uploadCapsuleCancelInvariantCleansUpAndInsertsNothing() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock()
        val kv = InMemoryKeyValueStore()
        val vault = InMemorySecretVault()
        val writeGate = CompletableDeferred<Unit>()
        val fakeSftp = FakeSftpClient(writeGate = writeGate)
        val fakeSession = FakeSshSession("srv-up", sftpFactory = { fakeSftp })
        val sshClient = FakeSshClient { fakeSession }

        val coordinator = createCoordinator(
            scope = this,
            dispatcher = dispatcher,
            clock = clock,
            kv = kv,
            vault = vault,
            sshClient = sshClient,
        )
        coordinator.serverRepository.add(
            ServerProfile(
                id = "srv-up",
                name = "Upload Box",
                host = "203.0.113.91",
                username = "dev",
                authMethod = SshAuthMethod.PASSWORD,
            ),
        )
        vault.putSecretString(ShinphonyAppCoordinator.passwordSecretKey("srv-up"), "pw")

        val tabId = coordinator.openNewShell("srv-up")
        assertNotNull(tabId)
        advanceUntilIdle()

        val batch = coordinator.startAttachmentUpload(
            items = listOf(AttachmentUploadItem("screenshot.png", byteArrayOf(1, 2, 3, 4))),
            targetRoot = "/tmp",
            stamp = "20261228",
        )
        assertNotNull(batch)
        runCurrent()
        assertEquals(UploadPhase.UPLOADING, coordinator.state.value.activeUploadCapsule?.phase)

        // Cancel mid-upload -> release gate -> remote file cleaned up, ZERO text inserted into shell, SFTP closed!
        assertTrue(coordinator.cancelActiveUpload(UploadCancelReason.USER))
        writeGate.complete(Unit)
        runCurrent()
        advanceUntilIdle()

        assertEquals(UploadPhase.CANCELLED, coordinator.state.value.activeUploadCapsule?.phase)
        assertTrue("Cancelled upload must remove attempted remote path", fakeSftp.removedPaths.isNotEmpty())
        assertTrue("Cancelled upload must close SFTP handle", fakeSftp.closed.get())
        assertTrue(
            "Cancelled upload must insert NOTHING into terminal (H1-H5)",
            fakeSession.openedShells.all { shell ->
                shell.writtenTexts.none { it.contains("shinphony-20261228") }
            },
        )

        coordinator.dismissUploadCapsule()
        assertNull(coordinator.state.value.activeUploadCapsule)
        coordinator.release()
    }

    // --- 5. Helper Tree Peek mapping & [↩ Parent] navigation ---

    @Test
    fun helperTreePeek_mapsParentAndHelpersAndNavigatesBackToParent() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock()
        val kv = InMemoryKeyValueStore()
        val vault = InMemorySecretVault()

        val parentTarget = SessionTarget(
            provider = SessionProvider.HC,
            identity = SessionTarget.hcIdentity("default", "/tmp/hc.sock", "c1", "t-parent", 100L),
            name = "t-parent",
            hcName = "Coordinator",
            hcSpace = "Shinphony",
            hcSocket = "/tmp/hc.sock",
            hcCoreId = "c1",
            hcCreatedMs = 100L,
        )
        val helperTarget = SessionTarget(
            provider = SessionProvider.HC,
            identity = SessionTarget.hcIdentity("default", "/tmp/hc.sock", "c1", "t-helper-1", 200L),
            name = "t-helper-1",
            hcName = "Worker 1",
            hcSpace = "Shinphony",
            hcSocket = "/tmp/hc.sock",
            hcCoreId = "c1",
            hcCreatedMs = 200L,
        )
        val mac = ServerProfile(
            id = "srv-hc",
            name = "Studio Mac",
            host = "203.0.113.92",
            username = "dev",
            authMethod = SshAuthMethod.PASSWORD,
        )
        val discovery = RemoteDiscoveryResult(
            serverId = mac.id,
            platform = ServerPlatform.DARWIN,
            capabilities = RemoteShellCapabilities(false, true, ServerPlatform.DARWIN),
            targets = listOf(parentTarget, helperTarget),
            sessions = listOf(
                DiscoveredSession(
                    target = parentTarget,
                    manager = DiscoveryManager.HC,
                    agent = "claude-code",
                    activity = "working",
                    hcNameKnown = true,
                ),
                DiscoveredSession(
                    target = helperTarget,
                    manager = DiscoveryManager.HC,
                    agent = "codex",
                    activity = "working",
                    hcParent = parentTarget.name,
                    hcNameKnown = true,
                ),
            ),
        )

        val openParent = OpenSessionRecord(
            id = "tab-parent",
            serverId = mac.id,
            title = "Coordinator",
            target = parentTarget,
        )
        val openHelper = OpenSessionRecord(
            id = "tab-helper",
            serverId = mac.id,
            title = "Worker 1",
            target = helperTarget,
        )
        val snapshot = HomeInventoryBuilder.build(
            servers = listOf(mac),
            discoveries = mapOf(mac.id to discovery),
            openSessions = listOf(openParent, openHelper),
            connectedServerIds = setOf(mac.id),
        )

        // When viewing parent: shows 1 working helper, isViewingHelper == false.
        val parentPeek = AppFilesGitBridge.buildHelperTreePeekState(
            activeSession = openParent,
            machines = snapshot.machines,
            expanded = false,
        )
        assertNotNull(parentPeek)
        assertFalse(parentPeek!!.isViewingHelper)
        assertEquals(1, parentPeek.totalHelpers)
        assertEquals(1, parentPeek.workingCount)
        assertEquals(HelperTreeNodeStatus.WORKING, parentPeek.helpers.single().status)

        // When viewing helper: shows [↩ Parent] (isViewingHelper == true) pointing to Coordinator!
        val helperPeek = AppFilesGitBridge.buildHelperTreePeekState(
            activeSession = openHelper,
            machines = snapshot.machines,
            expanded = true,
        )
        assertNotNull(helperPeek)
        assertTrue(helperPeek!!.isViewingHelper)
        assertEquals("Coordinator", helperPeek.parentTitle)
        assertTrue(helperPeek.helpers.single().isCurrent)

        // Verify coordinator navigation from helper back to parent tab!
        val fakeSession = FakeSshSession("srv-hc")
        val sshClient = FakeSshClient { fakeSession }
        val coordinator = createCoordinator(
            scope = this,
            dispatcher = dispatcher,
            clock = clock,
            kv = kv,
            vault = vault,
            sshClient = sshClient,
        )
        coordinator.serverRepository.add(mac)
        vault.putSecretString(ShinphonyAppCoordinator.passwordSecretKey(mac.id), "pw")

        val parentTabId = coordinator.attachRemoteTarget(mac.id, parentTarget)!!
        val helperTabId = coordinator.attachRemoteTarget(mac.id, helperTarget)!!
        coordinator.injectDiscoveryForTesting(mac.id, discovery)
        coordinator.refreshHomeInventory()

        assertEquals(helperTabId, coordinator.state.value.activeTabId)
        assertTrue(coordinator.state.value.helperTreePeek?.isViewingHelper == true)

        coordinator.toggleHelperTreeExpanded()
        assertTrue(coordinator.state.value.helperTreePeek?.isExpanded == true)

        assertTrue(coordinator.navigateToHelperParent())
        assertEquals(parentTabId, coordinator.state.value.activeTabId)
        assertFalse(coordinator.state.value.helperTreePeek?.isViewingHelper == true)

        coordinator.release()
    }

    // --- 6. Round 2 P0-1: ShinphonyApplication process singletons & cold-start hooks ---

    @Test
    fun application_installsPushAndUidtHooksBeforeMainActivityAndSharesSingletons() {
        val app = context.applicationContext as ShinphonyApplication
        // Re-run onCreate hook installation check (setUp cleared hooks, simulate fresh Application.onCreate).
        app.installProcessHooks()
        val initialProcessor = PushServiceHooks.processor
        val initialRunner = UserInitiatedTransferJobService.runner
        assertNotNull("PushServiceHooks.processor must be installed by ShinphonyApplication", initialProcessor)
        assertNotNull("UserInitiatedTransferJobService.runner must be installed by ShinphonyApplication", initialRunner)

        val kv1 = app.keyValueStore
        val kv2 = app.keyValueStore
        val vault1 = app.secretVault
        val vault2 = app.secretVault
        assertSame("DataStoreKeyValueStore must be a process singleton", kv1, kv2)
        assertSame("TinkSecretVault must be a process singleton", vault1, vault2)

        // Simulating MainActivity stop/destroy presence teardown MUST NOT clear process-scoped push/UIDT hooks!
        app.appPushBridge.syncPresence(isForeground = false, serverId = null, targetIdentity = null)
        assertSame("Process PushServiceHooks must survive Activity destroy", initialProcessor, PushServiceHooks.processor)
        assertSame("Process UIDT runner must survive Activity destroy", initialRunner, UserInitiatedTransferJobService.runner)
    }

    @Test
    fun sftpTransferJobRunner_streamsMultipleChunksAndDeletesPartialOutputOnCancel() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val payload = ByteArray(200 * 1024) { (it % 251).toByte() } // > 128 KiB -> multiple chunks
        val fakeSftp = FakeSftpClient(initialFiles = mapOf("/srv/big.bin" to payload))
        val fakeSession = FakeSshSession("srv-stream", sftpFactory = { fakeSftp })
        val leaseClosed = AtomicBoolean(false)
        val fakeLease = object : ServiceLease {
            override val serverId: String = "srv-stream"
            override val session: SshSession = fakeSession
            override val isReleased: Boolean get() = leaseClosed.get()
            override fun close() {
                leaseClosed.set(true)
            }
        }
        val localStore = LinkedHashMap<String, ByteArray>().apply {
            put("content://local/up.bin", payload)
        }
        val deletedPartialUris = CopyOnWriteArrayList<String>()
        val localIo = object : LocalTransferFileIo {
            override suspend fun openInputStream(localUri: String): InputStream =
                ByteArrayInputStream(localStore[localUri]!!)

            override suspend fun openOutputStream(localUri: String): OutputStream =
                object : ByteArrayOutputStream() {
                    override fun close() {
                        super.close()
                        localStore[localUri] = toByteArray()
                    }
                }

            override suspend fun deletePartialOutput(localUri: String) {
                deletedPartialUris.add(localUri)
                localStore.remove(localUri)
            }
        }

        val runner = SftpTransferJobRunner(
            leaseAcquirer = { fakeLease },
            localFileIo = localIo,
            ioDispatcher = dispatcher,
        )
        val uploadTicks = CopyOnWriteArrayList<Pair<Long, Long>>()
        val uploadReq = AppFilesGitBridge.toTransferRequest(
            UserInitiatedTransferSpec(
                transferId = "tx-stream-up",
                serverId = "srv-stream",
                localUri = "content://local/up.bin",
                remotePath = "/srv/uploaded.bin",
                totalBytes = payload.size.toLong(),
                direction = TransferDirection.UPLOAD,
            ),
        )
        runner.run(uploadReq) { done, total -> uploadTicks.add(done to total) }

        assertArrayEquals(payload, fakeSftp.files["/srv/uploaded.bin"])
        assertTrue(
            "Expected intermediate chunk progress ticks between 0 and total, got $uploadTicks",
            uploadTicks.any { it.first in 1L until payload.size.toLong() },
        )

        // Failed/cancelled download must clean up partial local output!
        val failingIo = object : LocalTransferFileIo {
            override suspend fun openInputStream(localUri: String): InputStream = ByteArrayInputStream(ByteArray(0))
            override suspend fun openOutputStream(localUri: String): OutputStream = object : OutputStream() {
                private var written = 0
                override fun write(b: Int) {
                    written += 1
                }
                override fun write(b: ByteArray, off: Int, len: Int) {
                    written += len
                    if (written > 64 * 1024) throw java.io.IOException("Simulated cancel/disk error")
                }
            }
            override suspend fun deletePartialOutput(localUri: String) {
                deletedPartialUris.add(localUri)
            }
        }
        val downloadRunner = SftpTransferJobRunner(
            leaseAcquirer = { fakeLease },
            localFileIo = failingIo,
            ioDispatcher = dispatcher,
        )
        val downloadReq = AppFilesGitBridge.toTransferRequest(
            UserInitiatedTransferSpec(
                transferId = "tx-stream-down",
                serverId = "srv-stream",
                localUri = "content://local/partial.bin",
                remotePath = "/srv/big.bin",
                totalBytes = payload.size.toLong(),
                direction = TransferDirection.DOWNLOAD,
            ),
        )
        val failed = runCatching { downloadRunner.run(downloadReq) { _, _ -> } }.isFailure
        assertTrue("Expected failing download to propagate error", failed)
        assertTrue("Expected partial local output to be deleted", deletedPartialUris.contains("content://local/partial.bin"))
    }

    // --- 7. Round 2 P1-3: Cold-start deep link resolution (hc:[...] / tmux:[...]) ---

    @Test
    fun coordinator_coldStartDeepLinkConnectsResolvesCanonicalIdentityAndNeverSendsRawJson() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock()
        val kv = InMemoryKeyValueStore()
        val vault = InMemorySecretVault()

        val fakeSession = FakeSshSession("srv-cold")
        val sshClient = FakeSshClient { fakeSession }
        val coordinator = createCoordinator(
            scope = this,
            dispatcher = dispatcher,
            clock = clock,
            kv = kv,
            vault = vault,
            sshClient = sshClient,
        )
        coordinator.serverRepository.add(
            ServerProfile(
                id = "srv-cold",
                name = "Cold Box",
                host = "203.0.113.95",
                username = "dev",
                authMethod = SshAuthMethod.PASSWORD,
            ),
        )
        vault.putSecretString(ShinphonyAppCoordinator.passwordSecretKey("srv-cold"), "pw")

        val hcIdentity = SessionTarget.hcIdentity("default", "/tmp/hc.sock", "c1", "t3g1", 100L)
        assertEquals("t3g1", AppPushBridge.extractAttachNameFromIdentity("hc", hcIdentity))
        val tmuxIdentity = SessionTarget.tmuxIdentity(4001, "\$2", 1730000100L)
        assertEquals("\$2", AppPushBridge.extractAttachNameFromIdentity("tmux", tmuxIdentity))

        val uri = DeliveredPush.buildRouteUri("srv-cold", hcIdentity, "hc")
        val handled = coordinator.handleDeepLinkUri(uri)
        runCurrent()
        advanceUntilIdle()

        assertTrue("Expected cold-start deep link to attach", handled)
        val sentCommands = fakeSession.openedShells.flatMap { it.writtenTexts }
        assertTrue("Expected attach command for t3g1, got $sentCommands", sentCommands.any { it.contains("hc attach") && it.contains("t3g1") })
        assertTrue("Must NEVER pass raw JSON array to hc attach", sentCommands.none { it.contains("[\"default\"") })

        coordinator.release()
    }

    // --- 8. Round 2 P1-4 + P1-6: No fallback to default push key, non-expiring foreground presence, M4a sheet occlusion ---

    @Test
    fun pushBridge_doesNotFallbackUnknownServerToDefaultKeyAndHonorsNonExpiringPresenceAndSheetOcclusion() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock(currentMs = 1_735_000_000_000L)
        val kv = InMemoryKeyValueStore()
        val vault = InMemorySecretVault()
        val defaultKey = ByteArray(32) { 0x22 }
        val srvKey = ByteArray(32) { 0x33 }
        vault.putSecret(FcmConfigStoreKeys.pushSecretKey(""), defaultKey)
        vault.putSecret(FcmConfigStoreKeys.pushSecretKey("srv-known"), srvKey)

        val bridge = AppPushBridge(
            context = context,
            keyValueStore = kv,
            secretVault = vault,
            liveUpdateSink = { _, _, _ -> true },
            widgetUpdateSink = { _, _, _ -> 0 },
        )

        // Unknown non-blank server_id MUST NOT fall back to push.key.default!
        val unknownPayload = encryptPushData(
            keyBytes = defaultKey,
            serverId = "srv-unknown",
            payloadJson = """
                {
                  "id": "p-unk",
                  "serverId": "srv-unknown",
                  "targetIdentity": "hc:t1",
                  "provider": "hc",
                  "category": "question",
                  "title": "Spoof",
                  "body": "Should reject",
                  "createdAtMs": ${clock.nowMillis()}
                }
            """.trimIndent(),
        )
        assertEquals(
            PushProcessResult.Rejected(RejectionReason.KEY_NOT_FOUND),
            bridge.processIncomingPush(context, unknownPayload, nowMs = clock.nowMillis()),
        )

        // Wire coordinator -> AppPushBridge presence & test >60s foreground + M4a sheet occlusion!
        val fakeSftp = FakeSftpClient()
        val fakeSession = FakeSshSession("srv-known", sftpFactory = { fakeSftp })
        val sshClient = FakeSshClient { fakeSession }
        val coordinator = createCoordinator(
            scope = this,
            dispatcher = dispatcher,
            clock = clock,
            kv = kv,
            vault = vault,
            sshClient = sshClient,
            onPresenceChanged = { fg, srvId, targetId, sessName, winName, ts ->
                bridge.syncPresence(fg, srvId, targetId, sessName, winName, ts)
            },
        )
        coordinator.serverRepository.add(
            ServerProfile(
                id = "srv-known",
                name = "Known Box",
                host = "203.0.113.96",
                username = "dev",
                authMethod = SshAuthMethod.PASSWORD,
            ),
        )
        vault.putSecretString(ShinphonyAppCoordinator.passwordSecretKey("srv-known"), "pw")

        val tabId = coordinator.openNewShell("srv-known")!!
        runCurrent()
        advanceUntilIdle()

        // 60 seconds later with ZERO heartbeats: still suppressed in foreground Terminal!
        val laterMs = clock.nowMillis() + 60_000L
        val pushAfter60s = DeliveredPush(
            id = "p-60s",
            serverId = "srv-known",
            targetIdentity = tabId,
            provider = "ssh",
            lane = net.potafree.shinphony.core.notify.PushLane.NEEDS_YOU,
            title = "Prompt",
            body = "Still focused",
            createdAtMs = laterMs,
            routeUri = DeliveredPush.buildRouteUri("srv-known", tabId, "ssh"),
        )
        assertTrue("Foreground Terminal must still suppress after 60s with 0 timers", bridge.presenceTracker.shouldSuppress(pushAfter60s, laterMs))

        // Opening Files sheet occludes Terminal -> MUST NOT suppress!
        coordinator.openFilesBrowser("srv-known")
        runCurrent()
        assertFalse("Occluded Terminal (Files sheet open) must NOT suppress", bridge.presenceTracker.shouldSuppress(pushAfter60s, laterMs + 1_000L))

        // Closing Files sheet restores Terminal focus -> suppresses again!
        coordinator.closeM4aSheet()
        assertTrue("Closing M4a sheet must restore Terminal suppression", bridge.presenceTracker.shouldSuppress(pushAfter60s, laterMs + 2_000L))

        coordinator.release()
    }

    // --- 9. Round 2 P2-1 + P2-2: Filename sanitization, serialized M4a sheet open (0 leaks), Windows upload root ---

    @Test
    fun filesGitBridge_sanitizesPickerNamesSerializesM4aOpensAndUsesPlatformAwareUploadRoot() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock()
        val kv = InMemoryKeyValueStore()
        val vault = InMemorySecretVault()

        // P2-1: Sanitize untrusted picker DISPLAY_NAME.
        assertEquals("report.pdf", AppFilesGitBridge.sanitizeUploadFileName("report.pdf"))
        assertEquals("attachment", AppFilesGitBridge.sanitizeUploadFileName(".."))
        assertEquals("attachment", AppFilesGitBridge.sanitizeUploadFileName("."))
        assertFalse(AppFilesGitBridge.sanitizeUploadFileName("../../etc/passwd").contains("/"))
        assertFalse(AppFilesGitBridge.sanitizeUploadFileName("bad\u0000name.txt").contains('\u0000'))

        // P2-2: Rapid open-then-close mid-flight must close superseded SFTP + lease cleanly (0 leaks)!
        val connectGate = CompletableDeferred<Unit>()
        val createdSftp = FakeSftpClient()
        val fakeSession = FakeSshSession("srv-race", sftpFactory = { createdSftp })
        val gatedClient = object : SshClient {
            override suspend fun connect(config: SshConnectConfig): SshSession {
                connectGate.await()
                return fakeSession
            }
        }
        val coordinator = createCoordinator(
            scope = this,
            dispatcher = dispatcher,
            clock = clock,
            kv = kv,
            vault = vault,
            sshClient = gatedClient,
        )
        coordinator.serverRepository.add(
            ServerProfile(
                id = "srv-race",
                name = "Race Box",
                host = "203.0.113.97",
                username = "dev",
                authMethod = SshAuthMethod.PASSWORD,
            ),
        )
        vault.putSecretString(ShinphonyAppCoordinator.passwordSecretKey("srv-race"), "pw")

        val openDeferred = async { coordinator.openFilesBrowser("srv-race") }
        runCurrent()
        // Dismiss while openFilesBrowser is still suspended inside connect()!
        coordinator.closeM4aSheet()
        connectGate.complete(Unit)
        runCurrent()
        advanceUntilIdle()

        assertNull("Superseded openFilesBrowser must return null", openDeferred.await())
        assertEquals(ActiveM4aSheet.NONE, coordinator.state.value.activeM4aSheet)
        assertEquals("Superseded lease must be released (refCount == 0)", 0, coordinator.serviceLeasePool.activeRefCount("srv-race"))

        // P2-2: Platform-aware upload targetRoot (Windows != /tmp; POSIX == /tmp).
        assertEquals("/tmp", coordinator.resolveAttachmentUploadRoot("srv-race"))
        coordinator.serverPlatformStore.record("srv-race", ServerPlatform.WINDOWS)
        val winRoot = coordinator.resolveAttachmentUploadRoot("srv-race")
        assertNotEquals("/tmp", winRoot)
        assertTrue("Expected Windows-safe upload root, got $winRoot", winRoot.isNotBlank() && !winRoot.startsWith("/tmp"))

        coordinator.release()
    }

    // --- 10. Round 2 P1-5: UploadCapsuleView inside TerminalKeyBarHostView blocks focus & tracks IME translation ---

    @Test
    fun terminalKeyBarHostView_blocksFocusAndTranslatesWithImeForUploadCapsule() {
        val host = net.potafree.shinphony.feature.terminal.ui.TerminalKeyBarHostView(context)
        val capsuleChild = android.widget.FrameLayout(context).apply {
            isFocusable = true
            isFocusableInTouchMode = true
        }
        host.addView(capsuleChild)
        host.applyImeTranslationY(-420f)
        assertEquals(-420f, host.translationY, 0.01f)
        assertEquals(ViewGroup.FOCUS_BLOCK_DESCENDANTS, host.descendantFocusability)
        assertFalse(capsuleChild.isFocusable)
        assertFalse(capsuleChild.isFocusableInTouchMode)
    }

    // --- 11. Round 3 R2-P2-2: M35 ServerInvalidationEvent evicts external backgroundLeasePool ---

    @Test
    fun coordinator_serverInvalidationEvictsBackgroundLeasePoolOnEditAndDelete() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock()
        val kv = InMemoryKeyValueStore()
        val vault = InMemorySecretVault()

        val bgSession = FakeSshSession("srv-inv")
        val bgClient = FakeSshClient { bgSession }
        val backgroundLeasePool = net.potafree.shinphony.core.connect.ServiceLeasePool(bgClient)
        val fgClient = FakeSshClient { FakeSshSession("srv-inv") }
        val externallyInvalidated = CopyOnWriteArrayList<String>()

        val coordinator = createCoordinator(
            scope = this,
            dispatcher = dispatcher,
            clock = clock,
            kv = kv,
            vault = vault,
            sshClient = fgClient,
            onServerInvalidatedExternal = { serverId ->
                externallyInvalidated.add(serverId)
                backgroundLeasePool.evict(serverId)
            },
        )
        val profile = ServerProfile(
            id = "srv-inv",
            name = "Invalidation Box",
            host = "203.0.113.99",
            username = "dev",
            authMethod = SshAuthMethod.PASSWORD,
        )
        coordinator.serverRepository.add(profile)
        vault.putSecretString(ShinphonyAppCoordinator.passwordSecretKey("srv-inv"), "pw")

        // Acquire an active lease in backgroundLeasePool (simulating an in-flight UIDT background transfer).
        val bgLease = backgroundLeasePool.acquire(
            net.potafree.shinphony.core.connect.SshConnectConfig(
                serverId = "srv-inv",
                host = "203.0.113.99",
                port = 22,
                username = "dev",
                auth = net.potafree.shinphony.core.connect.SshAuthSpec.Password("pw"),
                hostKeyVerifier = { net.potafree.shinphony.core.connect.HostKeyDecision.ACCEPT },
            ),
        )
        assertTrue("Background session should be alive before invalidation", bgSession.isAlive)
        assertEquals(1, backgroundLeasePool.activeRefCount("srv-inv"))

        // Updating endpoint (host/port/username) triggers M35 ServerInvalidationEvent.EndpointChanged -> evicts backgroundLeasePool!
        coordinator.serverRepository.update(profile.copy(host = "203.0.113.100"))
        runCurrent()
        advanceUntilIdle()
        assertTrue("Expected external invalidation callback on endpoint edit", externallyInvalidated.contains("srv-inv"))
        assertFalse("Expected backgroundLeasePool session evicted/closed on endpoint edit", bgSession.isAlive)
        assertEquals(0, backgroundLeasePool.activeRefCount("srv-inv"))
        bgLease.close()

        // Deleting server triggers M35 ServerInvalidationEvent.Deleted -> invokes external invalidation again!
        externallyInvalidated.clear()
        coordinator.serverRepository.delete("srv-inv")
        runCurrent()
        advanceUntilIdle()
        assertTrue("Expected external invalidation callback on server delete", externallyInvalidated.contains("srv-inv"))

        coordinator.release()
    }

    // --- 12. Issue #1133: openFilesBrowser resolves remote home directory & falls back cleanly ---

    @Test
    fun coordinator_openFilesBrowserResolvesRemoteHomeDirectoryAndFallsBackToRoot() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val clock = FakeClock()
        val kv = InMemoryKeyValueStore()
        val vault = InMemorySecretVault()

        val posixSftp = FakeSftpClient(
            initialFiles = mapOf(
                "/srv/home/dev/notes.txt" to "hello home".toByteArray(Charsets.UTF_8),
                "/var/log/app.log" to "log".toByteArray(Charsets.UTF_8),
            ),
        )
        var posixExecResult = SshExecResult(0, "/srv/home/dev\n".toByteArray(Charsets.UTF_8), ByteArray(0))
        val posixSession = FakeSshSession(
            serverId = "srv-posix",
            sftpFactory = { posixSftp },
            execHandler = { _, _, _ -> posixExecResult },
        )

        val winSftp = FakeSftpClient(
            initialFiles = mapOf(
                "C:\\work\\dev\\todo.md" to "# todo".toByteArray(Charsets.UTF_8),
            ),
        )
        var winExecResult = SshExecResult(0, "C:\\work\\dev\r\n".toByteArray(Charsets.UTF_8), ByteArray(0))
        val winSession = FakeSshSession(
            serverId = "srv-win-home",
            sftpFactory = { winSftp },
            execHandler = { _, _, _ -> winExecResult },
        )

        val sshClient = FakeSshClient { cfg ->
            if (cfg.serverId == "srv-win-home") winSession else posixSession
        }
        val coordinator = createCoordinator(
            scope = this,
            dispatcher = dispatcher,
            clock = clock,
            kv = kv,
            vault = vault,
            sshClient = sshClient,
        )
        coordinator.serverRepository.add(
            ServerProfile(
                id = "srv-posix",
                name = "Posix Box",
                host = "203.0.113.101",
                username = "dev",
                authMethod = SshAuthMethod.PASSWORD,
            ),
        )
        coordinator.serverRepository.add(
            ServerProfile(
                id = "srv-win-home",
                name = "Win Home Box",
                host = "203.0.113.102",
                username = "dev",
                authMethod = SshAuthMethod.PASSWORD,
            ),
        )
        vault.putSecretString(ShinphonyAppCoordinator.passwordSecretKey("srv-posix"), "pw")
        vault.putSecretString(ShinphonyAppCoordinator.passwordSecretKey("srv-win-home"), "pw")
        coordinator.serverPlatformStore.record("srv-win-home", ServerPlatform.WINDOWS)

        // Default open on POSIX resolves home via pwd -> /srv/home/dev
        val posixCtrl = coordinator.openFilesBrowser("srv-posix")
        runCurrent()
        advanceUntilIdle()
        assertNotNull(posixCtrl)
        assertEquals("/srv/home/dev", posixCtrl!!.state.value.currentPath)
        assertTrue(posixCtrl.state.value.entries.any { it.name == "notes.txt" })
        coordinator.closeM4aSheet()

        // Explicit non-null initialPath is respected as-is without overriding.
        val explicitCtrl = coordinator.openFilesBrowser("srv-posix", initialPath = "/var/log")
        runCurrent()
        advanceUntilIdle()
        assertNotNull(explicitCtrl)
        assertEquals("/var/log", explicitCtrl!!.state.value.currentPath)
        coordinator.closeM4aSheet()

        // Failed pwd (non-zero exit) falls back cleanly to "/".
        posixExecResult = SshExecResult(1, ByteArray(0), "failed".toByteArray(Charsets.UTF_8))
        val fallbackFailCtrl = coordinator.openFilesBrowser("srv-posix")
        runCurrent()
        advanceUntilIdle()
        assertNotNull(fallbackFailCtrl)
        assertEquals("/", fallbackFailCtrl!!.state.value.currentPath)
        coordinator.closeM4aSheet()

        // Invalid RemotePath (traversal / control char) falls back cleanly to "/".
        posixExecResult = SshExecResult(0, "/srv/home/dev/..\n".toByteArray(Charsets.UTF_8), ByteArray(0))
        val fallbackInvalidCtrl = coordinator.openFilesBrowser("srv-posix")
        runCurrent()
        advanceUntilIdle()
        assertNotNull(fallbackInvalidCtrl)
        assertEquals("/", fallbackInvalidCtrl!!.state.value.currentPath)
        coordinator.closeM4aSheet()

        // Windows host resolves home via Windows command -> C:\work\dev.
        val winCtrl = coordinator.openFilesBrowser("srv-win-home")
        runCurrent()
        advanceUntilIdle()
        assertNotNull(winCtrl)
        assertEquals("C:\\work\\dev", winCtrl!!.state.value.currentPath)
        coordinator.closeM4aSheet()

        // Windows host failure falls back cleanly to "/".
        winExecResult = SshExecResult(1, ByteArray(0), "err".toByteArray(Charsets.UTF_8))
        val winFallbackCtrl = coordinator.openFilesBrowser("srv-win-home")
        runCurrent()
        advanceUntilIdle()
        assertNotNull(winFallbackCtrl)
        assertEquals("/", winFallbackCtrl!!.state.value.currentPath)
        coordinator.closeM4aSheet()

        coordinator.release()
    }
}
