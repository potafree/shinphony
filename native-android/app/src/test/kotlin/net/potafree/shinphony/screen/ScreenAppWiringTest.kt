package net.potafree.shinphony.screen

import java.io.IOException
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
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
import net.potafree.shinphony.core.connect.HostKeyDecision
import net.potafree.shinphony.core.connect.ServiceLeasePool
import net.potafree.shinphony.core.connect.SshClient
import net.potafree.shinphony.core.connect.SshConnectConfig
import net.potafree.shinphony.core.connect.SshDirectTcpIpChannel
import net.potafree.shinphony.core.connect.SshExecResult
import net.potafree.shinphony.core.connect.SshSession
import net.potafree.shinphony.core.connect.SshSftpClient
import net.potafree.shinphony.core.connect.SshShellChannel
import net.potafree.shinphony.core.models.server.HardwareKeyPolicy
import net.potafree.shinphony.core.models.server.ServerPlatform
import net.potafree.shinphony.core.models.server.ServerProfile
import net.potafree.shinphony.core.models.server.SshAuthMethod
import net.potafree.shinphony.core.models.terminal.TerminalAppearance
import net.potafree.shinphony.core.models.terminal.TerminalCellPos
import net.potafree.shinphony.core.models.terminal.TerminalSelectionRange
import net.potafree.shinphony.core.pairing.PairingRelayTransport
import net.potafree.shinphony.core.screenproto.ScreenCursorShape
import net.potafree.shinphony.core.screenproto.ScreenCursorState
import net.potafree.shinphony.core.screenproto.ScreenFrameDecoder
import net.potafree.shinphony.core.screenproto.ScreenHostCodec
import net.potafree.shinphony.core.screenproto.ScreenHostMessage
import net.potafree.shinphony.core.screenproto.ScreenHostPlatform
import net.potafree.shinphony.core.screenproto.ScreenSize
import net.potafree.shinphony.core.screenproto.ScreenUDPOffer
import net.potafree.shinphony.core.screenproto.ScreenViewport
import net.potafree.shinphony.core.store.InMemoryKeyValueStore
import net.potafree.shinphony.core.store.InMemorySecretVault
import net.potafree.shinphony.core.store.ServerPlatformStore
import net.potafree.shinphony.feature.screen.ScreenConnectionPhase
import net.potafree.shinphony.feature.screen.ScreenTransportKind
import net.potafree.shinphony.feature.screen.bridge.ScreenRenderBridge
import net.potafree.shinphony.feature.terminal.bridge.TerminalCursorMetrics
import net.potafree.shinphony.feature.terminal.bridge.TerminalHostBridge
import net.potafree.shinphony.feature.terminal.bridge.TerminalHostModes
import net.potafree.shinphony.kit.AppClock
import net.potafree.shinphony.native.screencodec.ScreenCodecStats
import net.potafree.shinphony.native.screencodec.ScreenUdpDatagram
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class ScreenAppWiringTest {

    // --- Fakes ---

    private class FakeSurfaceSink : ScreenSurfaceSink {
        data class SubmittedFrame(
            val codec: ScreenHostCodec,
            val width: Int,
            val height: Int,
            val bytes: ByteArray,
            val ptsUs: Long,
            val isKeyFrame: Boolean,
            val isConfig: Boolean,
        )

        data class CursorCall(
            val rgba: ByteArray?,
            val width: Int,
            val height: Int,
            val hotX: Int,
            val hotY: Int,
            val normX: Float,
            val normY: Float,
            val visible: Boolean,
        )

        val frames = CopyOnWriteArrayList<SubmittedFrame>()
        val viewports = CopyOnWriteArrayList<ScreenViewport>()
        val cursors = CopyOnWriteArrayList<CursorCall>()
        val pauseHistory = CopyOnWriteArrayList<Boolean>()
        var releaseCount: Int = 0
        var codecStats: ScreenCodecStats = ScreenCodecStats(
            framesDecoded = 5L,
            framesRendered = 5L,
            framesDropped = 0L,
            glErrorCount = 0L,
        )

        override fun submitVideoFrame(
            codec: ScreenHostCodec,
            width: Int,
            height: Int,
            accessUnitBytes: ByteArray,
            ptsUs: Long,
            isKeyFrame: Boolean,
            isConfig: Boolean,
        ) {
            frames.add(SubmittedFrame(codec, width, height, accessUnitBytes.copyOf(), ptsUs, isKeyFrame, isConfig))
        }

        override fun updateViewport(viewport: ScreenViewport) {
            viewports.add(viewport)
        }

        override fun updateCursor(
            rgbaBytes: ByteArray?,
            width: Int,
            height: Int,
            hotspotX: Int,
            hotspotY: Int,
            normX: Float,
            normY: Float,
            visible: Boolean,
        ) {
            cursors.add(CursorCall(rgbaBytes?.copyOf(), width, height, hotspotX, hotspotY, normX, normY, visible))
        }

        override fun setPaused(paused: Boolean) {
            pauseHistory.add(paused)
        }

        override fun stats(): ScreenCodecStats = codecStats

        override fun release() {
            releaseCount++
        }
    }

    private class FakeUdpSocketHandle(
        private val boundPort: Int = 51234,
    ) : ScreenUdpSocketHandle {
        private val closedFlag = AtomicBoolean(false)
        private val incoming = java.util.concurrent.LinkedBlockingQueue<ScreenUdpDatagram>()
        val sent = CopyOnWriteArrayList<Triple<String, Int, ByteArray>>()
        val recvTimeouts = CopyOnWriteArrayList<Int>()
        val recvMaxBytes = CopyOnWriteArrayList<Int>()
        val closeSignal = CountDownLatch(1)

        override val isClosed: Boolean get() = closedFlag.get()

        override fun localPort(): Int = if (closedFlag.get()) 0 else boundPort

        override fun sendTo(host: String, port: Int, data: ByteArray, offset: Int, length: Int): Int {
            if (closedFlag.get()) return -1
            sent.add(Triple(host, port, data.copyOfRange(offset, offset + length)))
            return length
        }

        override fun recvFrom(maxBytes: Int, timeoutMs: Int): ScreenUdpDatagram? {
            recvMaxBytes.add(maxBytes)
            recvTimeouts.add(timeoutMs)
            while (!closedFlag.get()) {
                val item = incoming.poll(20L, TimeUnit.MILLISECONDS)
                if (item != null) return item
            }
            return null
        }

        fun enqueueIncoming(datagram: ScreenUdpDatagram) {
            incoming.put(datagram)
        }

        override fun close() {
            if (closedFlag.compareAndSet(false, true)) {
                closeSignal.countDown()
            }
        }
    }

    private class FakeDirectTcpChannel : SshDirectTcpIpChannel {
        private val inbound = Channel<ByteArray>(Channel.UNLIMITED)
        val writtenBytes = CopyOnWriteArrayList<ByteArray>()
        val sentMessages = CopyOnWriteArrayList<ScreenHostMessage>()
        val readTimeouts = CopyOnWriteArrayList<Long>()
        private val decoder = ScreenFrameDecoder()
        val closed = AtomicBoolean(false)

        fun enqueueFromHost(vararg messages: ScreenHostMessage) {
            for (msg in messages) {
                inbound.trySend(msg.encoded())
            }
        }

        fun sendEof() {
            inbound.close()
        }

        override suspend fun read(maxBytes: Int, timeoutMs: Long): ByteArray {
            readTimeouts.add(timeoutMs)
            if (closed.get()) return ByteArray(0)
            val result = inbound.receiveCatching()
            return result.getOrNull() ?: ByteArray(0)
        }

        override suspend fun write(data: ByteArray): Int {
            if (closed.get()) throw IOException("closed")
            writtenBytes.add(data.copyOf())
            sentMessages.addAll(decoder.feed(data, 0, data.size))
            return data.size
        }

        override fun close() {
            if (closed.compareAndSet(false, true)) {
                inbound.close()
            }
        }
    }

    private class FakeScreenSshSession(
        override val serverId: String,
        var execHandler: suspend (String, ByteArray?, Long) -> SshExecResult = { _, _, _ ->
            SshExecResult(0, ByteArray(0), ByteArray(0))
        },
        var directTcpHandler: suspend (String, Int) -> SshDirectTcpIpChannel = { _, _ -> FakeDirectTcpChannel() },
    ) : SshSession {
        private val closedFlag = AtomicBoolean(false)
        val execCalls = CopyOnWriteArrayList<Triple<String, ByteArray?, Long>>()
        val openedForwards = CopyOnWriteArrayList<Pair<String, Int>>()

        override val isAlive: Boolean get() = !closedFlag.get()

        override suspend fun exec(command: String, stdin: ByteArray?, timeoutMs: Long): SshExecResult {
            execCalls.add(Triple(command, stdin?.copyOf(), timeoutMs))
            return execHandler(command, stdin, timeoutMs)
        }

        override suspend fun openShell(cols: Int, rows: Int, term: String): SshShellChannel =
            throw UnsupportedOperationException("not used")

        override suspend fun openDirectTcpIp(host: String, port: Int): SshDirectTcpIpChannel {
            openedForwards.add(host to port)
            return directTcpHandler(host, port)
        }

        override suspend fun openSftp(): SshSftpClient = throw UnsupportedOperationException("not used")

        override fun close() {
            closedFlag.set(true)
        }
    }

    private class FakeSshClient(
        private val sessionFactory: (SshConnectConfig) -> FakeScreenSshSession,
    ) : SshClient {
        val connectCount = AtomicInteger(0)
        val configs = CopyOnWriteArrayList<SshConnectConfig>()

        override suspend fun connect(config: SshConnectConfig): SshSession {
            connectCount.incrementAndGet()
            configs.add(config)
            return sessionFactory(config)
        }
    }

    private class FakeRenderBridge(
        private val openUdpResult: Boolean = true,
    ) : ScreenRenderBridge {
        val pauseStates = CopyOnWriteArrayList<Boolean>()
        val submittedFrames = CopyOnWriteArrayList<Long?>()
        val formats = CopyOnWriteArrayList<ScreenHostCodec>()
        val sentUdpDatagrams = CopyOnWriteArrayList<ByteArray>()
        var openUdpCalls: Int = 0
        var closeUdpCalls: Int = 0
        var releaseCalls: Int = 0

        @Volatile
        var udpPacketSink: ((ByteArray) -> Unit)? = null

        @Volatile
        var onUdpSent: ((ByteArray) -> Unit)? = null

        override fun submitVideoFormat(codec: ScreenHostCodec, parameterSets: List<ByteArray>) {
            formats.add(codec)
        }

        override fun submitVideoFrame(
            captureMicros: ULong,
            keyframe: Boolean,
            frameSeq: Long?,
            data: ByteArray,
        ) {
            submittedFrames.add(frameSeq)
        }

        override fun updateViewport(viewport: ScreenViewport) = Unit
        override fun updateCursor(cursor: ScreenCursorState) = Unit
        override fun setPaused(paused: Boolean) {
            pauseStates.add(paused)
        }

        override fun openUdpMedia(
            offer: ScreenUDPOffer,
            remoteHost: String,
            onPacket: (ByteArray) -> Unit,
        ): Boolean {
            openUdpCalls++
            udpPacketSink = onPacket
            return openUdpResult
        }

        override fun sendUdpMedia(datagram: ByteArray): Boolean {
            val copy = datagram.copyOf()
            sentUdpDatagrams.add(copy)
            onUdpSent?.invoke(copy)
            return true
        }

        override fun closeUdpMedia() {
            closeUdpCalls++
            udpPacketSink = null
        }

        override fun release() {
            releaseCalls++
        }
    }

    // --- 1. NativeScreenRenderBridge tests ---

    @Test
    fun nativeScreenRenderBridge_forwardsFormatVideoViewportCursorPauseReleaseAndStats() = runTest {
        val sink = FakeSurfaceSink()
        val decodedRgba = ByteArray(4 * 4 * 4) { 0x7F.toByte() }
        val bridge = NativeScreenRenderBridge(
            surfaceSink = sink,
            udpScope = this,
            ioDispatcher = StandardTestDispatcher(testScheduler),
            pngDecoder = { DecodedCursorRgba(decodedRgba, 4, 4) },
        )

        // Submit VideoFormat BEFORE viewport sets dimensions -> deferred until updateViewport.
        bridge.submitVideoFormat(ScreenHostCodec.H264, listOf(byteArrayOf(0x67, 0x42), byteArrayOf(0x68, 0xCE.toByte())))
        assertEquals(0, sink.frames.size)

        val vp = ScreenViewport(ScreenSize(1080f, 1920f), ScreenSize(1280f, 720f))
        bridge.updateViewport(vp)
        assertEquals(1, sink.viewports.size)
        // Deferred CSD flushed with real dimensions and Annex-B start codes!
        assertEquals(1, sink.frames.size)
        assertTrue(sink.frames[0].isConfig)
        assertEquals(ScreenHostCodec.H264, sink.frames[0].codec)
        assertEquals(1280, sink.frames[0].width)
        assertEquals(720, sink.frames[0].height)

        // Submit video frame.
        bridge.submitVideoFrame(captureMicros = 33_333uL, keyframe = true, frameSeq = 1L, data = byteArrayOf(1, 2, 3))
        assertEquals(2, sink.frames.size)
        assertFalse(sink.frames[1].isConfig)
        assertTrue(sink.frames[1].isKeyFrame)
        assertEquals(33_333L, sink.frames[1].ptsUs)

        // Update cursor -> normalized coords + decoded RGBA8.
        val shape = ScreenCursorShape(pngData = byteArrayOf(9, 9, 9), hotX = 1, hotY = 2, width = 4, height = 4)
        bridge.updateCursor(ScreenCursorState(x = 640, y = 360, isVisible = true, shape = shape))
        assertEquals(1, sink.cursors.size)
        assertEquals(0.5f, sink.cursors[0].normX, 0.001f)
        assertEquals(0.5f, sink.cursors[0].normY, 0.001f)
        assertEquals(4, sink.cursors[0].width)
        assertEquals(4, sink.cursors[0].height)
        assertEquals(1, sink.cursors[0].hotX)
        assertEquals(2, sink.cursors[0].hotY)
        assertTrue(sink.cursors[0].visible)
        assertArrayEquals(decodedRgba, sink.cursors[0].rgba)

        bridge.setPaused(true)
        bridge.setPaused(false)
        assertEquals(listOf(true, false), sink.pauseHistory)

        assertEquals(5L, bridge.stats().framesDecoded)
        assertEquals(5L, bridge.stats().framesRendered)
        assertEquals(0L, bridge.stats().glErrorCount)

        bridge.release()
        bridge.release() // idempotent
        assertEquals(1, sink.releaseCount)
    }

    @Test
    fun nativeScreenRenderBridge_udpOpenRecvSendAndCloseZeroIdleWakeups() = runTest {
        val sink = FakeSurfaceSink()
        val fakeSocket = FakeUdpSocketHandle(boundPort = 54321)
        val received = CompletableDeferred<ByteArray>()
        val bridge = NativeScreenRenderBridge(
            surfaceSink = sink,
            udpScope = this,
            ioDispatcher = Dispatchers.IO,
            udpSocketOpener = { fakeSocket },
        )

        val offer = ScreenUDPOffer(
            udpVersion = 1,
            udpPort = 47400,
            sessionId = 77uL,
            masterSecret = ByteArray(32) { 0x11 },
            maxUdpPayload = 1200,
            flags = 0,
        )
        assertTrue(bridge.openUdpMedia(offer, "203.0.113.50") { packet -> received.complete(packet) })
        assertEquals(54321, bridge.localUdpPort())

        // Send UDP packet to offered host & port.
        val outPayload = byteArrayOf(0x53, 0x11, 0x00, 0x01)
        assertEquals(outPayload.size, bridge.sendUdpPacket(outPayload))
        assertEquals(1, fakeSocket.sent.size)
        assertEquals("203.0.113.50", fakeSocket.sent[0].first)
        assertEquals(47400, fakeSocket.sent[0].second)
        assertArrayEquals(outPayload, fakeSocket.sent[0].third)

        // Enqueue incoming datagram and verify blocking reader delivers it with timeoutMs = -1, maxBytes = 2048.
        val inPayload = byteArrayOf(0x53, 0x12, 0x00, 0x02)
        fakeSocket.enqueueIncoming(ScreenUdpDatagram(inPayload, "203.0.113.50", 47400))
        // The socket reads on a real IO thread, so the wait must use the real clock as well.
        val got = withContext(Dispatchers.Default) { withTimeout(5_000L) { received.await() } }
        assertArrayEquals(inPayload, got)
        assertTrue(fakeSocket.recvTimeouts.all { it == -1 })
        assertTrue(fakeSocket.recvMaxBytes.all { it == 2048 })

        // Close unblocks reader and disables sends.
        bridge.closeUdpMedia()
        assertTrue(fakeSocket.isClosed)
        assertEquals(-1, bridge.sendUdpPacket(outPayload))

        bridge.release()
    }

    // --- 2. SshScreenHostRemoteBridge tests ---

    @Test
    fun sshScreenHostRemoteBridge_reusesLeaseExecsForwardsBlockingTcpAndSelfHealsPlatform() = runTest {
        val kv = InMemoryKeyValueStore()
        val platformStore = ServerPlatformStore(kv)
        platformStore.record("srv-win", ServerPlatform.LINUX) // stale cached platform

        val directChannel = FakeDirectTcpChannel()
        val sshSession = FakeScreenSshSession(
            serverId = "srv-win",
            execHandler = { cmd, _, _ ->
                if (!cmd.contains("-EncodedCommand ")) {
                    // Simulate Windows cmd.exe rejecting POSIX shell script.
                    SshExecResult(
                        exitCode = 1,
                        stdout = ByteArray(0),
                        stderr = "'d' is not recognized as an internal or external command.\r\n".toByteArray(),
                    )
                } else {
                    SshExecResult(0, """{"ok":true}""".toByteArray(), ByteArray(0))
                }
            },
            directTcpHandler = { _, _ -> directChannel },
        )
        val sshClient = FakeSshClient { sshSession }
        val leasePool = ServiceLeasePool(sshClient)

        val bridge = SshScreenHostRemoteBridge(
            serverId = "srv-win",
            remoteHost = "203.0.113.60",
            platformStore = platformStore,
            scope = this,
            ioDispatcher = StandardTestDispatcher(testScheduler),
            initialPlatform = ScreenHostPlatform.LINUX,
            leaseAcquirer = {
                leasePool.acquire(
                    SshConnectConfig(
                        serverId = "srv-win",
                        host = "203.0.113.60",
                        username = "tester",
                        auth = net.potafree.shinphony.core.connect.SshAuthSpec.Password("pw"),
                        hostKeyVerifier = { HostKeyDecision.ACCEPT },
                    ),
                )
            },
        )
        advanceUntilIdle()

        assertEquals(ScreenHostPlatform.LINUX, bridge.currentPlatform())
        assertEquals("203.0.113.60", bridge.remoteHostAddress())

        // Exec on stale POSIX platform -> detects Windows cmd.exe stderr & self-heals ServerPlatformStore!
        val out1 = bridge.exec("d=\"\$HOME/.shinphony-agent\"; exec hook")
        advanceUntilIdle()
        assertEquals(1, out1.exitCode)
        assertEquals(ScreenHostPlatform.WINDOWS, bridge.currentPlatform())
        assertEquals(ServerPlatform.WINDOWS, platformStore.read("srv-win"))

        // Explicit recordPlatform persists to ServerPlatformStore too.
        bridge.recordPlatform(ScreenHostPlatform.MACOS)
        advanceUntilIdle()
        assertEquals(ScreenHostPlatform.MACOS, bridge.currentPlatform())
        assertEquals(ServerPlatform.DARWIN, platformStore.read("srv-win"))

        // Open loopback TCP channel reuses the same SSH session (connectCount stays 1!) and reads with timeoutMs = -1L.
        val tcp = bridge.openLoopbackTcp(47310)
        assertEquals(1, sshClient.connectCount.get())
        assertEquals(listOf("127.0.0.1" to 47310), sshSession.openedForwards)

        val payload = ScreenHostMessage.Hello(1, "a".repeat(64), 1920, 1080).encoded()
        tcp.write(payload)
        assertEquals(1, directChannel.sentMessages.size)

        directChannel.enqueueFromHost(ScreenHostMessage.Welcome(1, 1920, 1080, ScreenHostCodec.H264))
        val buf = ByteArray(1024)
        val n = tcp.read(buf)
        assertTrue(n > 0)
        assertTrue(directChannel.readTimeouts.all { it == -1L })

        directChannel.sendEof()
        assertEquals(-1, tcp.read(buf))

        tcp.close()
        bridge.close()
        assertEquals(0, leasePool.activeRefCount("srv-win"))
    }

    // --- 3. ScreenSoftInputMapper tests ---

    @Test
    fun screenSoftInputMapper_mapsUnicodeTextBackspaceAndEnterToEngineCMessages() {
        assertEquals(
            listOf(ScreenSoftInputAction.Text("Hello 世界 🚀")),
            ScreenSoftInputMapper.fromCommittedText("Hello 世界 🚀"),
        )
        assertEquals(
            listOf(
                ScreenSoftInputAction.Text("line1"),
                ScreenSoftInputAction.KeyTap(ScreenSoftInputMapper.KEYSYM_RETURN),
                ScreenSoftInputAction.Text("line2"),
            ),
            ScreenSoftInputMapper.fromCommittedText("line1\nline2"),
        )
        assertEquals(
            listOf(
                ScreenSoftInputAction.KeyTap(ScreenSoftInputMapper.KEYSYM_BACKSPACE),
                ScreenSoftInputAction.KeyTap(ScreenSoftInputMapper.KEYSYM_BACKSPACE),
            ),
            ScreenSoftInputMapper.fromDeleteSurrounding(beforeLength = 2),
        )
        assertEquals(
            ScreenSoftInputMapper.KEYSYM_BACKSPACE,
            ScreenSoftInputMapper.keysymForKeyCode(android.view.KeyEvent.KEYCODE_DEL),
        )
        assertEquals(
            ScreenSoftInputMapper.KEYSYM_RETURN,
            ScreenSoftInputMapper.keysymForKeyCode(android.view.KeyEvent.KEYCODE_ENTER),
        )
    }

    // --- 4. ShinphonyAppCoordinator AppDestination.SCREEN full wiring tests ---

    @Test
    fun coordinator_screenOpenPauseResumeClipboardPredictiveBackAndRelease() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val kv = InMemoryKeyValueStore()
        val vault = InMemorySecretVault()
        val directChannel = FakeDirectTcpChannel()
        val sshSession = FakeScreenSshSession(
            serverId = "srv-mac",
            execHandler = { cmd, _, _ ->
                when {
                    cmd.contains("screen status --json") -> SshExecResult(
                        0,
                        """{"v":1,"installed":true,"running":true,"enabled":true,"permissions":{"screen":true,"input":true},"desktop":"aqua","ports":[47310]}""".toByteArray(),
                        ByteArray(0),
                    )
                    cmd.contains("screen arm --json") -> SshExecResult(0, """{"ok":true}""".toByteArray(), ByteArray(0))
                    else -> SshExecResult(0, """{}""".toByteArray(), ByteArray(0))
                }
            },
            directTcpHandler = { _, _ -> directChannel },
        )
        val sshClient = FakeSshClient { sshSession }
        val renderBridge = FakeRenderBridge(openUdpResult = true)
        val clipboardCopied = CopyOnWriteArrayList<String>()
        val keyboardStates = CopyOnWriteArrayList<Boolean>()
        var screenClosedCallbacks = 0

        val coordinator = createCoordinator(
            scope = backgroundScope,
            ioDispatcher = dispatcher,
            kv = kv,
            vault = vault,
            sshClient = sshClient,
            renderBridgeFactory = { renderBridge },
            onCopyToClipboard = { clipboardCopied.add(it) },
            onScreenKeyboardToggle = { keyboardStates.add(it) },
            onScreenClosed = { screenClosedCallbacks++ },
        )

        val profile = ServerProfile(
            id = "srv-mac",
            name = "Studio Mac",
            host = "203.0.113.70",
            username = "dev",
            authMethod = SshAuthMethod.PASSWORD,
        )
        coordinator.serverRepository.add(profile)
        coordinator.serverPlatformStore.record("srv-mac", ServerPlatform.DARWIN)
        vault.putSecretString(ShinphonyAppCoordinator.passwordSecretKey("srv-mac"), "secret")

        val secret = ByteArray(32) { 0x42 }
        attachAutoProbeAck(renderBridge, secret, 101uL)
        val offer = ScreenUDPOffer(1, 47400, 101uL, secret, 1200, 0)
        directChannel.enqueueFromHost(
            ScreenHostMessage.Welcome(1, 1920, 1080, ScreenHostCodec.H264),
            ScreenHostMessage.UdpOffer(offer),
            ScreenHostMessage.HostClipboard("desktop clip"),
        )

        // Open Remote Screen -> AppDestination.SCREEN
        val screenCtrl = coordinator.openRemoteScreen("srv-mac", autoConnect = true)
        assertNotNull(screenCtrl)
        assertEquals(AppDestination.SCREEN, coordinator.state.value.destination)
        assertEquals("srv-mac", coordinator.state.value.activeScreenServerId)
        assertEquals("Studio Mac", coordinator.state.value.activeScreenHostName)
        assertTrue(coordinator.hasBackIntercept())

        runCurrent()
        advanceUntilIdle()

        assertEquals(ScreenConnectionPhase.CONNECTED, screenCtrl!!.state.value.phase)
        assertEquals(ScreenTransportKind.UDP_ACTIVE, screenCtrl.state.value.transportKind)
        assertFalse(screenCtrl.isUdpKeysWiped)
        assertEquals(listOf("desktop clip"), clipboardCopied)

        // Keyboard toggle wires to MainActivity callback.
        screenCtrl.toggleKeyboardVisible()
        assertEquals(listOf(true), keyboardStates)

        // Background pause -> sends Pause + tears down UDP + wipes keys + renderBridge.setPaused(true).
        coordinator.onScreenBackgroundPaused()
        advanceUntilIdle()
        assertEquals(ScreenConnectionPhase.PAUSED, screenCtrl.state.value.phase)
        assertEquals(ScreenTransportKind.SSH_ONLY, screenCtrl.state.value.transportKind)
        assertTrue(screenCtrl.isUdpKeysWiped)
        assertTrue(renderBridge.pauseStates.last())
        assertTrue(directChannel.sentMessages.contains(ScreenHostMessage.Pause))

        // Foreground resume -> renderBridge.setPaused(false) + Resume + KeyframeRequest.
        coordinator.onScreenForegroundResumed()
        advanceUntilIdle()
        assertEquals(ScreenConnectionPhase.CONNECTED, screenCtrl.state.value.phase)
        assertFalse(renderBridge.pauseStates.last())
        assertTrue(directChannel.sentMessages.contains(ScreenHostMessage.Resume))
        assertTrue(directChannel.sentMessages.contains(ScreenHostMessage.KeyframeRequest))

        // Predictive Back #1: Quality sheet open -> dismiss sheet, stay on SCREEN.
        screenCtrl.openQualitySheet()
        assertTrue(coordinator.handleBackPress())
        assertEquals(AppDestination.SCREEN, coordinator.state.value.destination)
        assertEquals(net.potafree.shinphony.feature.screen.ScreenActiveSheet.NONE, screenCtrl.state.value.activeSheet)

        // Predictive Back #2: Setup sheet open -> dismiss sheet, stay on SCREEN.
        screenCtrl.openSetupSheet()
        assertTrue(coordinator.handleBackPress())
        assertEquals(AppDestination.SCREEN, coordinator.state.value.destination)
        assertEquals(net.potafree.shinphony.feature.screen.ScreenActiveSheet.NONE, screenCtrl.state.value.activeSheet)

        // Predictive Back #3: no sheet -> close & disconnect Remote Screen, wipe UDP keys, release render bridge, return HOME!
        assertTrue(coordinator.handleBackPress())
        assertEquals(AppDestination.HOME, coordinator.state.value.destination)
        assertNull(coordinator.activeScreenController.value)
        assertNull(coordinator.state.value.activeScreenServerId)
        assertTrue(screenCtrl.isUdpKeysWiped)
        assertTrue(renderBridge.closeUdpCalls >= 1)
        assertEquals(1, renderBridge.releaseCalls)
        assertEquals(1, screenClosedCallbacks)
        assertEquals(false, keyboardStates.last())
        assertFalse(coordinator.hasBackIntercept())

        coordinator.release()
    }

    @Test
    fun coordinator_releaseWipesUdpKeysAndReleasesScreenResources() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val kv = InMemoryKeyValueStore()
        val vault = InMemorySecretVault()
        val directChannel = FakeDirectTcpChannel()
        val sshSession = FakeScreenSshSession(
            serverId = "srv-linux",
            execHandler = { cmd, _, _ ->
                when {
                    cmd.contains("screen status --json") -> SshExecResult(
                        0,
                        """{"v":1,"installed":true,"running":true,"enabled":true,"permissions":{"screen":true,"input":true},"desktop":"x11","ports":[47310]}""".toByteArray(),
                        ByteArray(0),
                    )
                    cmd.contains("screen arm --json") -> SshExecResult(0, """{"ok":true}""".toByteArray(), ByteArray(0))
                    else -> SshExecResult(0, """{}""".toByteArray(), ByteArray(0))
                }
            },
            directTcpHandler = { _, _ -> directChannel },
        )
        val sshClient = FakeSshClient { sshSession }
        val renderBridge = FakeRenderBridge(openUdpResult = true)

        val coordinator = createCoordinator(
            scope = backgroundScope,
            ioDispatcher = dispatcher,
            kv = kv,
            vault = vault,
            sshClient = sshClient,
            renderBridgeFactory = { renderBridge },
        )
        coordinator.serverRepository.add(
            ServerProfile(
                id = "srv-linux",
                name = "Linux Box",
                host = "203.0.113.71",
                username = "ci",
                authMethod = SshAuthMethod.PASSWORD,
            ),
        )
        vault.putSecretString(ShinphonyAppCoordinator.passwordSecretKey("srv-linux"), "pw")

        val secret = ByteArray(32) { 0x33 }
        attachAutoProbeAck(renderBridge, secret, 202uL)
        val offer = ScreenUDPOffer(1, 47401, 202uL, secret, 1200, 0)
        directChannel.enqueueFromHost(
            ScreenHostMessage.Welcome(1, 1280, 720, ScreenHostCodec.H264),
            ScreenHostMessage.UdpOffer(offer),
        )

        val screenCtrl = coordinator.openRemoteScreen("srv-linux", autoConnect = true)!!
        runCurrent()
        advanceUntilIdle()
        assertFalse(
            "Expected active UDP keys; state=${screenCtrl.state.value} execs=${sshSession.execCalls.size} fwds=${sshSession.openedForwards} udpCalls=${renderBridge.openUdpCalls}",
            screenCtrl.isUdpKeysWiped,
        )

        coordinator.release()
        assertTrue(screenCtrl.isUdpKeysWiped)
        assertTrue(renderBridge.closeUdpCalls >= 1)
        assertEquals(1, renderBridge.releaseCalls)
        assertNull(coordinator.activeScreenController.value)
    }

    @Test
    fun pngBomb16384x16384IsRejectedWithoutAllocatingPixels() {
        // Minimal valid PNG signature + IHDR chunk claiming 16384 x 16384 pixels (1 GiB RGBA).
        val pngBomb = byteArrayOf(
            0x89.toByte(), 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, // PNG signature
            0x00, 0x00, 0x00, 0x0D, // IHDR length = 13
            0x49, 0x48, 0x44, 0x52, // "IHDR"
            0x00, 0x00, 0x40, 0x00, // width = 16384
            0x00, 0x00, 0x40, 0x00, // height = 16384
            0x08, 0x06, 0x00, 0x00, 0x00, // bit depth, color type, etc.
            0x00, 0x00, 0x00, 0x00, // CRC placeholder
        )
        assertNull(decodeAndroidPngToRgba(pngBomb))
    }

    @Test
    fun sshScreenHostRemoteBridge_closeDuringSuspendedLeaseAcquireClosesLeaseWithoutLeak() = runTest {
        val kv = InMemoryKeyValueStore()
        val platformStore = ServerPlatformStore(kv)
        val leaseGate = CompletableDeferred<Unit>()
        val leaseClosed = AtomicBoolean(false)
        val fakeSession = FakeScreenSshSession("srv-race")
        val fakeLease = object : net.potafree.shinphony.core.connect.ServiceLease {
            override val serverId: String = "srv-race"
            override val session: SshSession = fakeSession
            override val isReleased: Boolean get() = leaseClosed.get()
            override fun close() {
                leaseClosed.set(true)
                fakeSession.close()
            }
        }

        val bridge = SshScreenHostRemoteBridge(
            serverId = "srv-race",
            remoteHost = "203.0.113.65",
            platformStore = platformStore,
            scope = backgroundScope,
            ioDispatcher = StandardTestDispatcher(testScheduler),
            leaseAcquirer = {
                leaseGate.await()
                fakeLease
            },
        )

        val execJob = async {
            runCatching { bridge.exec("echo hi") }
        }
        runCurrent()
        // Close bridge while leaseAcquirer() is suspended!
        bridge.close()
        // Now release leaseAcquirer() -> bridge must immediately close fakeLease instead of leaking it!
        leaseGate.complete(Unit)
        val result = execJob.await()
        assertTrue("Exec after close must fail cleanly", result.isFailure)
        assertTrue("ServiceLease acquired concurrently with close() must be closed immediately", leaseClosed.get())
    }

    @Test
    fun sshScreenHostRemoteBridge_skipsUdpFastPathForLoopbackAndProxyJump() = runTest {
        val kv = InMemoryKeyValueStore()
        val platformStore = ServerPlatformStore(kv)
        val dummyLease = { throw UnsupportedOperationException() }

        val directBridge = SshScreenHostRemoteBridge(
            serverId = "srv-direct",
            remoteHost = "203.0.113.90",
            platformStore = platformStore,
            scope = backgroundScope,
            hasJumpChain = false,
            leaseAcquirer = dummyLease,
        )
        assertFalse(directBridge.shouldSkipUdpFastPath())
        directBridge.close()

        val jumpBridge = SshScreenHostRemoteBridge(
            serverId = "srv-jump",
            remoteHost = "203.0.113.90",
            platformStore = platformStore,
            scope = backgroundScope,
            hasJumpChain = true,
            leaseAcquirer = dummyLease,
        )
        assertTrue(jumpBridge.shouldSkipUdpFastPath())
        jumpBridge.close()

        for (loopback in listOf("127.0.0.1", "::1", "[::1]", "localhost")) {
            val lb = SshScreenHostRemoteBridge(
                serverId = "srv-lb",
                remoteHost = loopback,
                platformStore = platformStore,
                scope = backgroundScope,
                hasJumpChain = false,
                leaseAcquirer = dummyLease,
            )
            assertTrue("Expected $loopback to skip UDP fast path", lb.shouldSkipUdpFastPath())
            lb.close()
        }
    }

    private fun attachAutoProbeAck(
        renderBridge: FakeRenderBridge,
        secret: ByteArray,
        sessionId: ULong,
        pathToken: Long = 0x55AA_1234L,
    ) {
        val hostKeys = net.potafree.shinphony.core.screenproto.ScreenUDPSessionKeys(secret, sessionId)
        val hostUdp = net.potafree.shinphony.core.screenproto.ScreenUDPSecureChannel(
            hostKeys,
            sessionId,
            net.potafree.shinphony.core.screenproto.ScreenUDPSecureChannel.Side.HOST,
        )
        renderBridge.onUdpSent = { datagram ->
            val opened = hostUdp.openDetailed(datagram)
            if (opened is net.potafree.shinphony.core.screenproto.ScreenUDPSecureChannel.Opened.Ok &&
                opened.header.type == net.potafree.shinphony.core.screenproto.ScreenUDPPacketType.PROBE_REQ
            ) {
                val req = net.potafree.shinphony.core.screenproto.ScreenUDPProbeReq.decode(opened.inner)!!
                val ackInner = net.potafree.shinphony.core.screenproto.ScreenUDPProbeAck(
                    probeNonce = req.probeNonce,
                    clientMonoUs = req.clientMonoUs,
                    hostMonoUs = 1_000_000uL,
                    pathToken = pathToken,
                ).encoded()
                val ackDatagram = hostUdp.seal(net.potafree.shinphony.core.screenproto.ScreenUDPPacketType.PROBE_ACK, ackInner)!!
                renderBridge.udpPacketSink?.invoke(ackDatagram)
            }
        }
    }

    private fun createCoordinator(
        scope: kotlinx.coroutines.CoroutineScope,
        ioDispatcher: kotlinx.coroutines.CoroutineDispatcher,
        kv: InMemoryKeyValueStore,
        vault: InMemorySecretVault,
        sshClient: SshClient,
        renderBridgeFactory: () -> ScreenRenderBridge,
        onCopyToClipboard: (String) -> Unit = {},
        onScreenKeyboardToggle: (Boolean) -> Unit = {},
        onScreenClosed: () -> Unit = {},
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
        val credentialGate = CredentialGate(
            authenticator = BiometricAuthenticator { _, _ -> PromptResult.Authenticated },
        )
        val pairingRelay = object : PairingRelayTransport {
            override suspend fun post(path: String, auth: String?, bodyJson: String): String = "{}"
        }
        val terminalBridge = object : TerminalHostBridge {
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
        val terminalRuntime = object : TerminalRuntimeAdapter {
            override fun createSession(sessionId: String, isSandbox: Boolean): TerminalSessionHandle =
                object : TerminalSessionHandle {
                    override val sessionId: String = sessionId
                    override fun writeOutput(bytes: ByteArray) = Unit
                    override fun resize(cols: Int, rows: Int) = Unit
                    override fun readPreviewLines(maxLines: Int): List<String> = emptyList()
                    override fun close() = Unit
                }

            override fun attachSession(handle: TerminalSessionHandle?) = Unit
            override fun setPaused(paused: Boolean) = Unit
            override fun captureSnapshot(
                sessionId: String,
                handle: TerminalSessionHandle,
                onCaptured: (CapturedTerminalSnapshot?) -> Unit,
            ) = onCaptured(null)
        }
        return ShinphonyAppCoordinator(
            scope = scope,
            ioDispatcher = ioDispatcher,
            clock = AppClock { 1_000_000L },
            keyValueStore = kv,
            secretVault = vault,
            sshClient = sshClient,
            deviceKeyProvider = deviceKeyProvider,
            credentialGate = credentialGate,
            pairingRelayTransport = pairingRelay,
            terminalBridge = terminalBridge,
            terminalRuntime = terminalRuntime,
            onCopyToClipboard = onCopyToClipboard,
            screenRenderBridgeFactory = renderBridgeFactory,
            onScreenKeyboardToggle = onScreenKeyboardToggle,
            onScreenClosed = onScreenClosed,
        )
    }
}
