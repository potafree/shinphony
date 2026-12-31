package net.potafree.shinphony.feature.screen

import java.io.IOException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import net.potafree.shinphony.core.screenproto.HookAppInstallOutcome
import net.potafree.shinphony.core.screenproto.HookAppInstallResultKind
import net.potafree.shinphony.core.screenproto.HookAppState
import net.potafree.shinphony.core.screenproto.ScreenCommandBuilder
import net.potafree.shinphony.core.screenproto.ScreenHostCodec
import net.potafree.shinphony.core.screenproto.ScreenHostDesktopState
import net.potafree.shinphony.core.screenproto.ScreenHostHandoffTicket
import net.potafree.shinphony.core.screenproto.ScreenHostMessage
import net.potafree.shinphony.core.screenproto.ScreenHostPlatform
import net.potafree.shinphony.core.screenproto.ScreenInputMode
import net.potafree.shinphony.core.screenproto.ScreenQualityPreset
import net.potafree.shinphony.core.screenproto.ScreenUDPDeactivateReason
import net.potafree.shinphony.core.screenproto.ScreenUDPOffer
import net.potafree.shinphony.feature.screen.bridge.ScreenExecOutput
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ScreenSessionControllerTest {

    private val testTicket = requireNotNull(
        ScreenHostHandoffTicket.createOrNull(
            token = "a".repeat(64),
            nonce = "b".repeat(16),
        ),
    )

    private suspend fun awaitEvent(
        controller: ScreenSessionController,
        render: FakeScreenRenderBridge,
        timeoutMs: Long = 2_000L,
        predicate: () -> Boolean,
    ) {
        if (predicate()) return
        withTimeout(timeoutMs) {
            combine(controller.state, render.eventTick) { _, _ -> predicate() }
                .first { it }
        }
    }

    @Test
    fun refreshHostStatus_windowsSelfHealing_syncsPlatformOnSuccess() = runBlocking {
        val remote = FakeScreenHostRemoteBridge(platform = ScreenHostPlatform.UNKNOWN)
        remote.execHandler = { cmd, _, _ ->
            // Simulate PR #1068 platform self-healing during SSH probe.
            remote.platform = ScreenHostPlatform.WINDOWS
            when {
                cmd.contains("-EncodedCommand ") -> {
                    val decoded = ScreenCommandBuilder.decodePowerShell(cmd)
                    when {
                        decoded.contains("app status --json") ->
                            ScreenExecOutput("""{"installed":true,"version":"2.0.1"}""")
                        decoded.contains("app check --json") ->
                            ScreenExecOutput("""{"updateAvailable":false}""")
                        decoded.contains("screen status --json") ->
                            ScreenExecOutput("""{"v":1,"installed":true,"running":true,"enabled":true,"permissions":{"screen":true,"input":true},"desktop":"win","ports":[47310]}""")
                        else -> ScreenExecOutput("""{"installed":true,"version":"2.0.1"}""")
                    }
                }
                else -> ScreenExecOutput("""{"installed":true,"version":"2.0.1"}""")
            }
        }
        val render = FakeScreenRenderBridge()
        val controller = ScreenSessionController("win-box", remote, render, scope = this)

        val status = controller.refreshHostStatus()

        assertEquals(HookAppState.READY, status.state)
        assertEquals(ScreenHostPlatform.WINDOWS, controller.state.value.platform)
        assertTrue(remote.recordedPlatforms.contains(ScreenHostPlatform.WINDOWS))
    }

    @Test
    fun refreshHostStatus_windowsSelfHealing_syncsPlatformOnErrorAndException() = runBlocking {
        val remote = FakeScreenHostRemoteBridge(platform = ScreenHostPlatform.UNKNOWN)
        remote.execHandler = { _, _, _ ->
            remote.platform = ScreenHostPlatform.WINDOWS
            throw IOException("transient ssh reset")
        }
        val render = FakeScreenRenderBridge()
        val controller = ScreenSessionController("win-box", remote, render, scope = this)

        val status = controller.refreshHostStatus()

        assertEquals(HookAppState.UNKNOWN, status.state)
        assertEquals(ScreenHostPlatform.WINDOWS, controller.state.value.platform)
        assertTrue(remote.recordedPlatforms.contains(ScreenHostPlatform.WINDOWS))
        assertEquals(ScreenConnectionPhase.ERROR, controller.state.value.phase)
    }

    @Test
    fun refreshHostStatus_windowsCommandIncludesPsModulePathAndUserProfile() = runBlocking {
        val remote = FakeScreenHostRemoteBridge(platform = ScreenHostPlatform.WINDOWS)
        remote.execHandler = { _, _, _ ->
            ScreenExecOutput("""{"installed":false}""")
        }
        val render = FakeScreenRenderBridge()
        val controller = ScreenSessionController("win-box", remote, render, scope = this)

        val status = controller.refreshHostStatus()

        assertEquals(HookAppState.NOT_INSTALLED, status.state)
        assertTrue(remote.recordedCommands.isNotEmpty())
        val cmd = remote.recordedCommands.first().first
        assertTrue(cmd.contains("-EncodedCommand "))
        val decoded = ScreenCommandBuilder.decodePowerShell(cmd)
        assertTrue("Expected PSModulePath export in $decoded", decoded.contains("\$env:PSModulePath"))
        assertTrue("Expected USERPROFILE export in $decoded", decoded.contains("\$env:USERPROFILE"))
    }

    @Test
    fun refreshHostStatus_mapsUnsafeStateDirectoryToStateDirError() = runBlocking {
        val remote = FakeScreenHostRemoteBridge(platform = ScreenHostPlatform.LINUX)
        remote.execHandler = { _, _, _ ->
            ScreenExecOutput(stdout = "", stderr = "unsafe_state_directory_owner\n", exitCode = 1)
        }
        val render = FakeScreenRenderBridge()
        val controller = ScreenSessionController("linux-box", remote, render, scope = this)

        val status = controller.refreshHostStatus()

        assertEquals(HookAppState.STATE_DIR_ERROR, status.state)
        assertEquals("state-dir", status.errorCode)
        assertEquals(ScreenSetupErrorKind.STATE_DIR_ERROR, controller.state.value.setupErrorKind)
        assertEquals("state-dir", controller.state.value.errorCode)
    }

    @Test
    fun installOrUpdateHookApp_syncsPlatformOnFailure() = runBlocking {
        val remote = FakeScreenHostRemoteBridge(platform = ScreenHostPlatform.LINUX)
        remote.execHandler = { _, _, _ ->
            remote.platform = ScreenHostPlatform.WINDOWS
            ScreenExecOutput(stdout = """{"error":"screen_session_active"}""", exitCode = 1)
        }
        val render = FakeScreenRenderBridge()
        val controller = ScreenSessionController("win-box", remote, render, scope = this)

        val outcome = controller.installOrUpdateHookApp(isUpdate = true)

        assertFalse(outcome.ok)
        assertEquals(HookAppInstallResultKind.FAILED, outcome.kind)
        assertEquals("screen_session_active", outcome.errorCode)
        assertEquals(ScreenHostPlatform.WINDOWS, controller.state.value.platform)
        assertTrue(remote.recordedPlatforms.contains(ScreenHostPlatform.WINDOWS))
    }

    @Test
    fun performSetupAction_syncsPlatformOnException() = runBlocking {
        val remote = FakeScreenHostRemoteBridge(platform = ScreenHostPlatform.UNKNOWN)
        val render = FakeScreenRenderBridge()
        val controller = ScreenSessionController(
            hostName = "win-box",
            remoteBridge = remote,
            renderBridge = render,
            scope = this,
            onEnableSharing = {
                remote.platform = ScreenHostPlatform.WINDOWS
                throw IOException("remote failure")
            },
        )

        val outcome = controller.performSetupAction(ScreenSetupAction.ENABLE_SHARING)

        assertFalse(outcome.ok)
        assertEquals(ScreenHostPlatform.WINDOWS, controller.state.value.platform)
        assertTrue(remote.recordedPlatforms.contains(ScreenHostPlatform.WINDOWS))
    }

    @Test
    fun connect_classifiesAllowTcpForwardingBlocked() = runBlocking {
        val remote = FakeScreenHostRemoteBridge(platform = ScreenHostPlatform.LINUX)
        remote.execHandler = { cmd, _, _ ->
            when {
                cmd.contains("screen status --json") ->
                    ScreenExecOutput("""{"v":1,"installed":true,"running":true,"enabled":true,"permissions":{"screen":true,"input":true},"desktop":"wayland","ports":[47310]}""")
                cmd.contains("screen arm --json") ->
                    ScreenExecOutput("""{"ok":true}""")
                else -> ScreenExecOutput("""{}""")
            }
        }
        remote.openTcpHandler = {
            remote.platform = ScreenHostPlatform.LINUX
            throw IOException("SSH_OPEN_ADMINISTRATIVELY_PROHIBITED: AllowTcpForwarding is disabled")
        }
        val render = FakeScreenRenderBridge()
        val controller = ScreenSessionController(
            hostName = "locked-host",
            remoteBridge = remote,
            renderBridge = render,
            scope = this,
            candidatePorts = listOf(47310, 47311),
        )

        val connected = controller.connect(testTicket)

        assertFalse(connected)
        assertEquals(ScreenConnectionPhase.ERROR, controller.state.value.phase)
        assertEquals(ScreenSetupErrorKind.TCP_FORWARDING_BLOCKED, controller.state.value.setupErrorKind)
        assertEquals(1, remote.openedPorts.size)
        assertTrue(remote.recordedPlatforms.contains(ScreenHostPlatform.LINUX))
    }

    @Test
    fun connect_engineCHelloWelcomeVideoFrameCursorDesktopClipboard() = runBlocking(Dispatchers.Default) {
        val channel = FakeScreenTcpChannel()
        val remote = FakeScreenHostRemoteBridge(platform = ScreenHostPlatform.MACOS)
        remote.execHandler = { cmd, _, _ ->
            when {
                cmd.contains("screen status --json") ->
                    ScreenExecOutput("""{"v":1,"installed":true,"running":true,"enabled":true,"permissions":{"screen":true,"input":true},"desktop":"aqua","ports":[47310]}""")
                cmd.contains("screen arm --json") ->
                    ScreenExecOutput("""{"ok":true}""")
                else -> ScreenExecOutput("""{}""")
            }
        }
        remote.openTcpHandler = { channel }
        val render = FakeScreenRenderBridge()
        val clipboardReceived = CompletableDeferred<String>()
        val controller = ScreenSessionController(
            hostName = "studio-mac",
            remoteBridge = remote,
            renderBridge = render,
            scope = this,
            candidatePorts = listOf(47310),
            onHostClipboard = { clipboardReceived.complete(it) },
        )

        channel.enqueueFromHost(ScreenHostMessage.Welcome(1, 1920, 1080, ScreenHostCodec.H264))
        channel.enqueueFromHost(ScreenHostMessage.VideoFormat(ScreenHostCodec.H264, listOf(byteArrayOf(1, 2, 3))))
        channel.enqueueFromHost(ScreenHostMessage.VideoFrame(1000uL, keyframe = true, frameSeq = 7L, data = byteArrayOf(9, 8, 7)))
        channel.enqueueFromHost(ScreenHostMessage.Cursor(x = 320, y = 240, visible = true))
        channel.enqueueFromHost(ScreenHostMessage.DesktopState(ScreenHostDesktopState.LOCKED))
        channel.enqueueFromHost(ScreenHostMessage.HostClipboard("copied from host"))

        val connected = controller.connect(testTicket)
        assertTrue(connected)

        awaitEvent(controller, render) {
            render.submittedFrames.size == 1 &&
                render.cursors.isNotEmpty() &&
                controller.state.value.desktopState == ScreenHostDesktopState.LOCKED
        }
        assertEquals("copied from host", withTimeout(2_000L) { clipboardReceived.await() })

        val hello = channel.sentMessages.filterIsInstance<ScreenHostMessage.Hello>().firstOrNull()
        assertNotNull(hello)
        assertEquals(testTicket.token, hello?.token)
        assertTrue(channel.sentMessages.any { it is ScreenHostMessage.Settings })
        assertEquals(ScreenHostCodec.H264, controller.state.value.codec)
        assertEquals(1920, controller.state.value.frameWidth)
        assertEquals(1080, controller.state.value.frameHeight)
        assertEquals(7L, render.submittedFrames.first().frameSeq)
        assertEquals(320, render.cursors.last().x)
        assertEquals(240, render.cursors.last().y)

        controller.disconnect()
        controller.release()
    }

    @Test
    fun lifecycle_pauseAndResumeSendWireMessagesAndToggleRenderBridge() = runBlocking(Dispatchers.Default) {
        val channel = FakeScreenTcpChannel()
        val remote = readyRemote(channel)
        val render = FakeScreenRenderBridge()
        val controller = ScreenSessionController("studio-mac", remote, render, scope = this, candidatePorts = listOf(47310))

        channel.enqueueFromHost(ScreenHostMessage.Welcome(1, 1280, 720, ScreenHostCodec.HEVC))
        assertTrue(controller.connect(testTicket))
        awaitEvent(controller, render) { controller.state.value.phase == ScreenConnectionPhase.CONNECTED }

        controller.onBackgroundPaused()
        assertEquals(ScreenConnectionPhase.PAUSED, controller.state.value.phase)
        assertEquals(listOf(true), render.pauseStates)
        assertTrue(channel.sentMessages.contains(ScreenHostMessage.Pause))

        controller.onForegroundResumed()
        assertEquals(ScreenConnectionPhase.CONNECTED, controller.state.value.phase)
        assertEquals(listOf(true, false), render.pauseStates)
        assertTrue(channel.sentMessages.contains(ScreenHostMessage.Resume))
        assertTrue(channel.sentMessages.contains(ScreenHostMessage.KeyframeRequest))

        controller.release()
    }

    @Test
    fun udpOffer_activatesWhenEnabledAndStrictlyWipesKeysOnDeactivate() = runBlocking(Dispatchers.Default) {
        val channel = FakeScreenTcpChannel()
        val remote = readyRemote(channel)
        val render = FakeScreenRenderBridge(openUdpResult = true)
        val secret = ByteArray(32) { (it + 1).toByte() }
        attachAutoProbeAck(render, secret, 42uL)
        val controller = ScreenSessionController("studio-mac", remote, render, scope = this, candidatePorts = listOf(47310))

        val offer = ScreenUDPOffer(
            udpVersion = 1,
            udpPort = 47400,
            sessionId = 42uL,
            masterSecret = secret,
            maxUdpPayload = 1200,
            flags = 0,
        )
        channel.enqueueFromHost(ScreenHostMessage.Welcome(1, 1280, 720, ScreenHostCodec.H264))
        channel.enqueueFromHost(ScreenHostMessage.UdpOffer(offer))

        assertTrue(controller.connect(testTicket))
        awaitEvent(controller, render) { controller.state.value.transportKind == ScreenTransportKind.UDP_ACTIVE }
        assertEquals(1, render.openUdpCalls)
        assertTrue(channel.sentMessages.any { it is ScreenHostMessage.UdpActivate })
        assertFalse(controller.isUdpKeysWiped)

        channel.enqueueFromHost(
            ScreenHostMessage.HostUdpDeactivate(
                sessionId = 42uL,
                lastDecodedFrameSeq = 10L,
                reason = ScreenUDPDeactivateReason.LOSS_THRESHOLD.rawValue,
            ),
        )
        awaitEvent(controller, render) { controller.state.value.transportKind == ScreenTransportKind.SSH_ONLY }
        assertTrue(controller.isUdpKeysWiped)
        assertTrue(render.closeUdpCalls >= 1)

        controller.release()
    }

    @Test
    fun udpOffer_wipesKeysOnDisconnectAndRelease() = runBlocking(Dispatchers.Default) {
        val channel = FakeScreenTcpChannel()
        val remote = readyRemote(channel)
        val render = FakeScreenRenderBridge(openUdpResult = true)
        val secret = ByteArray(32) { 0x5A }
        attachAutoProbeAck(render, secret, 99uL)
        val controller = ScreenSessionController("studio-mac", remote, render, scope = this, candidatePorts = listOf(47310))

        val offer = ScreenUDPOffer(1, 47400, 99uL, secret, 1200, 0)
        channel.enqueueFromHost(ScreenHostMessage.Welcome(1, 1280, 720, ScreenHostCodec.H264))
        channel.enqueueFromHost(ScreenHostMessage.UdpOffer(offer))

        assertTrue(controller.connect(testTicket))
        awaitEvent(controller, render) { controller.state.value.transportKind == ScreenTransportKind.UDP_ACTIVE }
        assertFalse(controller.isUdpKeysWiped)

        controller.disconnect()
        assertTrue(controller.isUdpKeysWiped)
        assertTrue(render.closeUdpCalls >= 1)

        controller.release()
        assertTrue(controller.isUdpKeysWiped)
        assertEquals(1, render.releaseCalls)
    }

    @Test
    fun udpOffer_whenDisabled_staysSshOnlyAndWipesSecret() = runBlocking(Dispatchers.Default) {
        val channel = FakeScreenTcpChannel()
        val remote = readyRemote(channel)
        val render = FakeScreenRenderBridge(openUdpResult = true)
        val controller = ScreenSessionController(
            hostName = "studio-mac",
            remoteBridge = remote,
            renderBridge = render,
            scope = this,
            candidatePorts = listOf(47310),
            initialUdpEnabled = false,
        )

        val offer = ScreenUDPOffer(1, 47400, 7uL, ByteArray(32) { 0x33 }, 1200, 0)
        channel.enqueueFromHost(ScreenHostMessage.Welcome(1, 1280, 720, ScreenHostCodec.H264))
        channel.enqueueFromHost(ScreenHostMessage.UdpOffer(offer))
        channel.enqueueFromHost(ScreenHostMessage.Cursor(10, 20, true))

        assertTrue(controller.connect(testTicket))
        awaitEvent(controller, render) { render.cursors.isNotEmpty() }

        assertEquals(ScreenTransportKind.SSH_ONLY, controller.state.value.transportKind)
        assertEquals(0, render.openUdpCalls)
        assertTrue(controller.isUdpKeysWiped)

        controller.release()
    }

    @Test
    fun toolbarControls_qualityPreset_inputMode_clipboard_resetZoom() = runBlocking(Dispatchers.Default) {
        val channel = FakeScreenTcpChannel()
        val remote = readyRemote(channel)
        val render = FakeScreenRenderBridge()
        val controller = ScreenSessionController("studio-mac", remote, render, scope = this, candidatePorts = listOf(47310))

        channel.enqueueFromHost(ScreenHostMessage.Welcome(1, 1920, 1080, ScreenHostCodec.H264))
        assertTrue(controller.connect(testTicket))
        awaitEvent(controller, render) { controller.state.value.phase == ScreenConnectionPhase.CONNECTED }

        controller.selectQualityPreset(ScreenQualityPreset.DATA_SAVER)
        assertEquals(ScreenQualityPreset.DATA_SAVER, controller.state.value.qualityPreset)
        val lastSettings = channel.sentMessages.filterIsInstance<ScreenHostMessage.Settings>().last()
        assertEquals(2, lastSettings.preset)

        controller.toggleInputMode()
        assertEquals(ScreenInputMode.DIRECT_TOUCH, controller.state.value.inputMode)
        controller.toggleInputMode()
        assertEquals(ScreenInputMode.TRACKPAD, controller.state.value.inputMode)

        controller.sendClipboard("hello desktop")
        assertTrue(controller.state.value.clipboardSentNotice)
        assertTrue(channel.sentMessages.contains(ScreenHostMessage.Clipboard("hello desktop")))

        controller.resetZoom()
        assertEquals(1f, controller.state.value.zoom, 0.001f)
        assertTrue(render.viewports.isNotEmpty())

        controller.release()
    }

    @Test
    fun udpFastPath_probeReqAckActivatesReassemblesShardsAndSendsMediaFeedback() = runBlocking(Dispatchers.Default) {
        val channel = FakeScreenTcpChannel()
        val remote = readyRemote(channel)
        val render = FakeScreenRenderBridge(openUdpResult = true)
        var nowUs = 1_000_000L

        val secret = ByteArray(32) { (it + 0x10).toByte() }
        val sessionId = 0xCAFE_1234uL
        val hostKeys = net.potafree.shinphony.core.screenproto.ScreenUDPSessionKeys(secret, sessionId)
        val hostUdp = net.potafree.shinphony.core.screenproto.ScreenUDPSecureChannel(
            hostKeys,
            sessionId,
            net.potafree.shinphony.core.screenproto.ScreenUDPSecureChannel.Side.HOST,
        )

        val expectedPathToken = 0x0BAD_F00DL
        render.onUdpSent = { datagram ->
            val opened = hostUdp.openDetailed(datagram)
            if (opened is net.potafree.shinphony.core.screenproto.ScreenUDPSecureChannel.Opened.Ok &&
                opened.header.type == net.potafree.shinphony.core.screenproto.ScreenUDPPacketType.PROBE_REQ
            ) {
                val req = net.potafree.shinphony.core.screenproto.ScreenUDPProbeReq.decode(opened.inner)!!
                val ackInner = net.potafree.shinphony.core.screenproto.ScreenUDPProbeAck(
                    probeNonce = req.probeNonce,
                    clientMonoUs = req.clientMonoUs,
                    hostMonoUs = 2_000_000uL,
                    pathToken = expectedPathToken,
                ).encoded()
                val ackDatagram = hostUdp.seal(net.potafree.shinphony.core.screenproto.ScreenUDPPacketType.PROBE_ACK, ackInner)!!
                render.udpPacketSink?.invoke(ackDatagram)
            }
        }

        val controller = ScreenSessionController(
            hostName = "studio-mac",
            remoteBridge = remote,
            renderBridge = render,
            scope = this,
            candidatePorts = listOf(47310),
            monotonicMicrosProvider = { nowUs },
        )

        val offer = ScreenUDPOffer(1, 47400, sessionId, secret, 1200, 0)
        channel.enqueueFromHost(ScreenHostMessage.Welcome(1, 1280, 720, ScreenHostCodec.H264))
        channel.enqueueFromHost(ScreenHostMessage.UdpOffer(offer))

        assertTrue(controller.connect(testTicket))
        awaitEvent(controller, render) { controller.state.value.transportKind == ScreenTransportKind.UDP_ACTIVE }

        val activate = channel.sentMessages.filterIsInstance<ScreenHostMessage.UdpActivate>().firstOrNull()
        assertNotNull("Expected 0x28 UdpActivate after PROBE_ACK", activate)
        assertEquals(expectedPathToken, activate!!.pathToken)
        assertEquals(sessionId, activate.sessionId)

        // Deliver a sharded keyframe with inline VideoFormat meta (dropping 1 data shard -> recovered by FEC!).
        val sps = byteArrayOf(0x67, 0x42, 0x00, 0x1E)
        val pps = byteArrayOf(0x68, 0xCE.toByte(), 0x3C, 0x80.toByte())
        val meta = net.potafree.shinphony.core.screenproto.ScreenUDPInlineMeta(
            regionX = 0,
            regionY = 0,
            regionW = 1280,
            regionH = 720,
            codec = ScreenHostCodec.H264.rawValue,
            parameterSets = listOf(sps, pps),
        )
        val videoAu = ByteArray(2500) { (it * 7 + 3).toByte() }
        val envelope = net.potafree.shinphony.core.screenproto.ScreenUDPEnvelope.build(meta, videoAu)
        val shards = net.potafree.shinphony.core.screenproto.ScreenUDPSharder.packetize(
            frame = net.potafree.shinphony.core.screenproto.ScreenUDPFrameInfo(
                frameSeq = 1L,
                formatEpoch = 1,
                regionEpoch = 1,
                flags = net.potafree.shinphony.core.screenproto.ScreenUDPWire.FLAG_KEYFRAME or
                    net.potafree.shinphony.core.screenproto.ScreenUDPWire.FLAG_INLINE_META,
            ),
            envelope = envelope,
            fec = net.potafree.shinphony.core.screenproto.ScreenUDPFecParams(maxK = 4, m = 1),
        )
        assertTrue(shards.size >= 4)
        nowUs += 20_000L
        // Drop shard 0; deliver remaining data shards + parity shard to prove FEC recovery -> submitVideoFormat + submitVideoFrame!
        for (pkt in shards.drop(1)) {
            val sealed = hostUdp.seal(pkt.type, pkt.inner)!!
            render.udpPacketSink?.invoke(sealed)
        }

        awaitEvent(controller, render) { render.submittedFrames.any { it.frameSeq == 1L } }
        assertEquals(1, render.submittedFormats.size)
        assertEquals(ScreenHostCodec.H264, render.submittedFormats.first().first)
        assertEquals(1L, controller.state.value.lastDecodedFrameSeq)
        assertTrue(render.submittedFrames.first { it.frameSeq == 1L }.data.contentEquals(videoAu))

        // Background pause must tear down UDP, send UdpDeactivate(PATH_CHANGE), and wipe keys immediately!
        controller.onBackgroundPaused()
        assertEquals(ScreenTransportKind.SSH_ONLY, controller.state.value.transportKind)
        assertTrue(controller.isUdpKeysWiped)
        assertTrue(channel.sentMessages.any {
            it is ScreenHostMessage.UdpDeactivate && it.reason == ScreenUDPDeactivateReason.PATH_CHANGE.rawValue
        })

        controller.release()
    }

    @Test
    fun udpFastPath_probeTimeoutTearsDownWipesKeysAndStaysSshOnly() = runBlocking(Dispatchers.Default) {
        val channel = FakeScreenTcpChannel()
        val remote = readyRemote(channel)
        val render = FakeScreenRenderBridge(openUdpResult = true)
        val controller = ScreenSessionController(
            hostName = "studio-mac",
            remoteBridge = remote,
            renderBridge = render,
            scope = this,
            candidatePorts = listOf(47310),
            udpProbeAttempts = 2,
            udpProbeAttemptTimeoutMs = 40L,
        )

        val offer = ScreenUDPOffer(1, 47400, 55uL, ByteArray(32) { 0x22 }, 1200, 0)
        channel.enqueueFromHost(ScreenHostMessage.Welcome(1, 1280, 720, ScreenHostCodec.H264))
        channel.enqueueFromHost(ScreenHostMessage.UdpOffer(offer))

        assertTrue(controller.connect(testTicket))
        awaitEvent(controller, render) { render.closeUdpCalls >= 1 }

        assertEquals(ScreenTransportKind.SSH_ONLY, controller.state.value.transportKind)
        assertTrue(controller.isUdpKeysWiped)
        assertTrue(channel.sentMessages.none { it is ScreenHostMessage.UdpActivate })

        controller.release()
    }

    @Test
    fun udpFastPath_skipsWhenRemoteBridgeMarksLoopbackOrProxyJump() = runBlocking(Dispatchers.Default) {
        val channel = FakeScreenTcpChannel()
        val remote = readyRemote(channel).apply { skipUdpFastPath = true }
        val render = FakeScreenRenderBridge(openUdpResult = true)
        val controller = ScreenSessionController("jump-host", remote, render, scope = this, candidatePorts = listOf(47310))

        val offer = ScreenUDPOffer(1, 47400, 88uL, ByteArray(32) { 0x77 }, 1200, 0)
        channel.enqueueFromHost(ScreenHostMessage.Welcome(1, 1280, 720, ScreenHostCodec.H264))
        channel.enqueueFromHost(ScreenHostMessage.UdpOffer(offer))
        channel.enqueueFromHost(ScreenHostMessage.Cursor(10, 20, true))

        assertTrue(controller.connect(testTicket))
        awaitEvent(controller, render) { render.cursors.isNotEmpty() }

        assertEquals(ScreenTransportKind.SSH_ONLY, controller.state.value.transportKind)
        assertEquals(0, render.openUdpCalls)
        assertTrue(controller.isUdpKeysWiped)

        controller.release()
    }

    @Test
    fun hardening_cursorShapesLruCap64_preAuthMaxPayload4KiB_inputBlockedAndClipboardNoticeClear() = runBlocking(Dispatchers.Default) {
        // 1. Pre-auth oversized frame (> 4 KiB) before Welcome must be rejected.
        val badChannel = FakeScreenTcpChannel()
        val badRemote = readyRemote(badChannel)
        val badRender = FakeScreenRenderBridge()
        val badController = ScreenSessionController("bad-host", badRemote, badRender, scope = this, candidatePorts = listOf(47310))
        badChannel.enqueueFromHost(ScreenHostMessage.VideoFrame(0uL, true, 1L, ByteArray(8 * 1024) { 1 }))
        assertFalse("Pre-auth payload > 4 KiB must reject handshake", badController.connect(testTicket))
        badController.release()

        // 2. Normal session: cursorShapes capped at 64 LRU, InputBlocked suppresses inputs, clipboardSentNotice clears.
        val channel = FakeScreenTcpChannel()
        val remote = readyRemote(channel)
        val render = FakeScreenRenderBridge()
        val controller = ScreenSessionController("studio-mac", remote, render, scope = this, candidatePorts = listOf(47310))

        channel.enqueueFromHost(ScreenHostMessage.Welcome(1, 1280, 720, ScreenHostCodec.H264))
        for (id in 1L..80L) {
            channel.enqueueFromHost(ScreenHostMessage.CursorImage(id, 0, 0, 8, 8, byteArrayOf(1, 2, 3, 4)))
        }
        channel.enqueueFromHost(ScreenHostMessage.InputBlocked(true))

        assertTrue(controller.connect(testTicket))
        awaitEvent(controller, render) { controller.state.value.inputBlocked }

        assertTrue("cursorShapes cache must be capped at <= 64", controller.cursorShapeCacheSize() <= 64)

        val sentBeforeBlocked = channel.sentMessages.size
        controller.sendPointer(100, 100, 1)
        controller.sendScroll(100, 100, 0, 1)
        controller.sendKey(0xFF0DL, true)
        controller.sendText("blocked")
        assertEquals("InputBlocked must suppress pointer/scroll/key/text", sentBeforeBlocked, channel.sentMessages.size)

        // syncKeyboardVisible updates state without toggling loop.
        controller.syncKeyboardVisible(true)
        assertTrue(controller.state.value.isKeyboardVisible)
        controller.syncKeyboardVisible(false)
        assertFalse(controller.state.value.isKeyboardVisible)

        // clipboardSentNotice clears on subsequent interaction.
        controller.sendClipboard("hello")
        assertTrue(controller.state.value.clipboardSentNotice)
        controller.toggleInputMode()
        assertFalse(controller.state.value.clipboardSentNotice)

        controller.release()
        assertEquals(0, controller.cursorShapeCacheSize())
    }

    @Test
    fun udpHardening_reseedsRefTrackerAtUdpActivateSoPreUdpTcpFramesDoNotStallUdpDeltas() = runBlocking(Dispatchers.Default) {
        val channel = FakeScreenTcpChannel()
        val remote = readyRemote(channel)
        val render = FakeScreenRenderBridge(openUdpResult = true)
        var nowUs = 1_000_000L

        val secret = ByteArray(32) { (it + 0x21).toByte() }
        val sessionId = 0x5150_0001uL
        val hostKeys = net.potafree.shinphony.core.screenproto.ScreenUDPSessionKeys(secret, sessionId)
        val hostUdp = net.potafree.shinphony.core.screenproto.ScreenUDPSecureChannel(
            hostKeys,
            sessionId,
            net.potafree.shinphony.core.screenproto.ScreenUDPSecureChannel.Side.HOST,
        )

        val probeReqReceived = CompletableDeferred<net.potafree.shinphony.core.screenproto.ScreenUDPProbeReq>()
        render.onUdpSent = { datagram ->
            val opened = hostUdp.openDetailed(datagram)
            if (opened is net.potafree.shinphony.core.screenproto.ScreenUDPSecureChannel.Opened.Ok &&
                opened.header.type == net.potafree.shinphony.core.screenproto.ScreenUDPPacketType.PROBE_REQ
            ) {
                val req = net.potafree.shinphony.core.screenproto.ScreenUDPProbeReq.decode(opened.inner)!!
                probeReqReceived.complete(req)
            }
        }

        val controller = ScreenSessionController(
            hostName = "studio-mac",
            remoteBridge = remote,
            renderBridge = render,
            scope = this,
            candidatePorts = listOf(47310),
            udpProbeAttempts = 4,
            udpProbeAttemptTimeoutMs = 500L,
            monotonicMicrosProvider = { nowUs },
        )

        val offer = ScreenUDPOffer(1, 47400, sessionId, secret, 1200, 0)
        channel.enqueueFromHost(ScreenHostMessage.Welcome(1, 1280, 720, ScreenHostCodec.H264))
        // Frame 1 arrives over TCP before UdpOffer.
        channel.enqueueFromHost(ScreenHostMessage.VideoFrame(100uL, keyframe = true, frameSeq = 1L, data = byteArrayOf(1)))
        channel.enqueueFromHost(ScreenHostMessage.UdpOffer(offer))

        assertTrue(controller.connect(testTicket))
        // Wait until PROBE_REQ has been sent (UdpOffer has already created udpRefTracker seeded at seq 1).
        val req = withTimeout(2_000L) { probeReqReceived.await() }

        // While UDP probe is still in flight (before UdpActivate), TCP delivers frames 2 and 3.
        channel.enqueueFromHost(ScreenHostMessage.VideoFrame(200uL, keyframe = false, frameSeq = 2L, data = byteArrayOf(2)))
        channel.enqueueFromHost(ScreenHostMessage.VideoFrame(300uL, keyframe = false, frameSeq = 3L, data = byteArrayOf(3)))
        awaitEvent(controller, render) { controller.state.value.lastDecodedFrameSeq == 3L }

        // Now complete PROBE_ACK -> client sends UdpActivate and enters UDP_ACTIVE.
        nowUs += 10_000L
        val ackInner = net.potafree.shinphony.core.screenproto.ScreenUDPProbeAck(
            probeNonce = req.probeNonce,
            clientMonoUs = req.clientMonoUs,
            hostMonoUs = 2_000_000uL,
            pathToken = 0xCAFE_BABEL,
        ).encoded()
        render.udpPacketSink?.invoke(
            hostUdp.seal(net.potafree.shinphony.core.screenproto.ScreenUDPPacketType.PROBE_ACK, ackInner)!!,
        )
        awaitEvent(controller, render) { controller.state.value.transportKind == ScreenTransportKind.UDP_ACTIVE }

        // Host now sends delta frame 4 (non-keyframe) over UDP.
        // Without re-seeding udpRefTracker at UdpActivate, tracker waits for seq 2 and stalls seq 4!
        val deltaAu = byteArrayOf(0x41, 0x9A.toByte(), 0x11, 0x22, 0x33)
        val envelope = net.potafree.shinphony.core.screenproto.ScreenUDPEnvelope.build(null, deltaAu)
        val shards = net.potafree.shinphony.core.screenproto.ScreenUDPSharder.packetize(
            frame = net.potafree.shinphony.core.screenproto.ScreenUDPFrameInfo(
                frameSeq = 4L,
                formatEpoch = 0,
                regionEpoch = 0,
                flags = 0,
            ),
            envelope = envelope,
            fec = net.potafree.shinphony.core.screenproto.ScreenUDPFecParams(maxK = 4, m = 0),
        )
        nowUs += 16_000L
        for (pkt in shards) {
            render.udpPacketSink?.invoke(hostUdp.seal(pkt.type, pkt.inner)!!)
        }

        assertTrue(
            "Delta frame 4 must render immediately after UdpActivate re-seeds udpRefTracker to TCP seq 3",
            render.submittedFrames.any { it.frameSeq == 4L },
        )
        assertEquals(4L, controller.state.value.lastDecodedFrameSeq)
        assertTrue(channel.sentMessages.none { it is ScreenHostMessage.KeyframeRequest })

        controller.release()
    }

    @Test
    fun udpHardening_slidingWindowLossQ16RecoversAfterTransientLossBurst() = runBlocking(Dispatchers.Default) {
        val channel = FakeScreenTcpChannel()
        val remote = readyRemote(channel)
        val render = FakeScreenRenderBridge(openUdpResult = true)
        var nowUs = 1_000_000L

        val secret = ByteArray(32) { (it + 0x33).toByte() }
        val sessionId = 0x5150_0002uL
        val hostKeys = net.potafree.shinphony.core.screenproto.ScreenUDPSessionKeys(secret, sessionId)
        val hostUdp = net.potafree.shinphony.core.screenproto.ScreenUDPSecureChannel(
            hostKeys,
            sessionId,
            net.potafree.shinphony.core.screenproto.ScreenUDPSecureChannel.Side.HOST,
        )

        val receivedFeedbacks = java.util.concurrent.CopyOnWriteArrayList<net.potafree.shinphony.core.screenproto.ScreenUDPMediaFeedback>()
        render.onUdpSent = { datagram ->
            val opened = hostUdp.openDetailed(datagram)
            if (opened is net.potafree.shinphony.core.screenproto.ScreenUDPSecureChannel.Opened.Ok) {
                when (opened.header.type) {
                    net.potafree.shinphony.core.screenproto.ScreenUDPPacketType.PROBE_REQ -> {
                        val req = net.potafree.shinphony.core.screenproto.ScreenUDPProbeReq.decode(opened.inner)!!
                        val ackInner = net.potafree.shinphony.core.screenproto.ScreenUDPProbeAck(
                            probeNonce = req.probeNonce,
                            clientMonoUs = req.clientMonoUs,
                            hostMonoUs = 2_000_000uL,
                            pathToken = 0x0011_2233L,
                        ).encoded()
                        render.udpPacketSink?.invoke(
                            hostUdp.seal(net.potafree.shinphony.core.screenproto.ScreenUDPPacketType.PROBE_ACK, ackInner)!!,
                        )
                    }
                    net.potafree.shinphony.core.screenproto.ScreenUDPPacketType.MEDIA_FEEDBACK -> {
                        net.potafree.shinphony.core.screenproto.ScreenUDPMediaFeedback.decode(opened.inner)?.let {
                            receivedFeedbacks.add(it)
                        }
                    }
                    else -> Unit
                }
            }
        }

        val controller = ScreenSessionController(
            hostName = "studio-mac",
            remoteBridge = remote,
            renderBridge = render,
            scope = this,
            candidatePorts = listOf(47310),
            monotonicMicrosProvider = { nowUs },
        )

        val offer = ScreenUDPOffer(1, 47400, sessionId, secret, 1200, 0)
        channel.enqueueFromHost(ScreenHostMessage.Welcome(1, 1280, 720, ScreenHostCodec.H264))
        channel.enqueueFromHost(ScreenHostMessage.UdpOffer(offer))

        assertTrue(controller.connect(testTicket))
        awaitEvent(controller, render) { controller.state.value.transportKind == ScreenTransportKind.UDP_ACTIVE }

        var frameSeq = 1L
        fun makeSingleShard(seq: Long, keyframe: Boolean): net.potafree.shinphony.core.screenproto.ScreenUDPShardPacket {
            val env = net.potafree.shinphony.core.screenproto.ScreenUDPEnvelope.build(null, byteArrayOf(1, 2, 3, 4))
            return net.potafree.shinphony.core.screenproto.ScreenUDPSharder.packetize(
                frame = net.potafree.shinphony.core.screenproto.ScreenUDPFrameInfo(
                    frameSeq = seq,
                    flags = if (keyframe) net.potafree.shinphony.core.screenproto.ScreenUDPWire.FLAG_KEYFRAME else 0,
                ),
                envelope = env,
                fec = net.potafree.shinphony.core.screenproto.ScreenUDPFecParams(maxK = 4, m = 0),
            ).first()
        }

        // Burst 1: 50% transient loss (16 delivered, 15 dropped between them) within one feedback window.
        nowUs += 210_000L
        for (i in 0 until 16) {
            val delivered = makeSingleShard(frameSeq++, keyframe = true)
            val sealedDelivered = hostUdp.seal(delivered.type, delivered.inner)!!
            if (i < 15) {
                // Seal and intentionally drop an intervening packet to create a UDP seq gap.
                val dropped = makeSingleShard(frameSeq++, keyframe = false)
                hostUdp.seal(dropped.type, dropped.inner)
            }
            render.udpPacketSink?.invoke(sealedDelivered)
            nowUs += 1_000L
        }
        // Trigger one feedback emission covering the transient loss burst (streak = 1, still UDP_ACTIVE).
        nowUs += 210_000L
        val probeClean = makeSingleShard(frameSeq++, keyframe = true)
        render.udpPacketSink?.invoke(hostUdp.seal(probeClean.type, probeClean.inner)!!)
        assertEquals(ScreenTransportKind.UDP_ACTIVE, controller.state.value.transportKind)
        assertTrue(
            "Expected transient burst to report high lossQ16",
            receivedFeedbacks.any { it.lossQ16 >= 16_384 },
        )

        // Network recovers completely: advance past 200 ms sliding window and deliver 20 clean consecutive packets.
        nowUs += 250_000L
        val feedbacksBeforeRecovery = receivedFeedbacks.size
        for (i in 0 until 20) {
            val clean = makeSingleShard(frameSeq++, keyframe = true)
            render.udpPacketSink?.invoke(hostUdp.seal(clean.type, clean.inner)!!)
            nowUs += 5_000L
        }
        // Advance >= 200 ms from last feedback to emit post-recovery feedback.
        nowUs += 120_000L
        val finalClean = makeSingleShard(frameSeq++, keyframe = true)
        render.udpPacketSink?.invoke(hostUdp.seal(finalClean.type, finalClean.inner)!!)

        assertEquals(
            "Transient packet loss must recover cleanly without falsely deactivating UDP",
            ScreenTransportKind.UDP_ACTIVE,
            controller.state.value.transportKind,
        )
        assertTrue(
            "Expected post-recovery MEDIA_FEEDBACK",
            receivedFeedbacks.size > feedbacksBeforeRecovery,
        )
        assertEquals(
            "Post-recovery sliding-window lossQ16 must recover to 0",
            0,
            receivedFeedbacks.last().lossQ16,
        )

        controller.release()
    }

    @Test
    fun udpHardening_tcpStatsAndPingDetectStaleUdpBlackholeAndFallbackToTcp() = runBlocking(Dispatchers.Default) {
        // Sub-case A: TCP Ping after prolonged UDP silence detects blackhole and falls back cleanly.
        run {
            val channel = FakeScreenTcpChannel()
            val remote = readyRemote(channel)
            val render = FakeScreenRenderBridge(openUdpResult = true)
            var nowUs = 1_000_000L
            val secret = ByteArray(32) { 0x44 }
            attachAutoProbeAck(render, secret, 101uL)

            val controller = ScreenSessionController(
                hostName = "studio-mac",
                remoteBridge = remote,
                renderBridge = render,
                scope = this,
                candidatePorts = listOf(47310),
                monotonicMicrosProvider = { nowUs },
            )
            channel.enqueueFromHost(ScreenHostMessage.Welcome(1, 1280, 720, ScreenHostCodec.H264))
            channel.enqueueFromHost(ScreenHostMessage.UdpOffer(ScreenUDPOffer(1, 47400, 101uL, secret, 1200, 0)))

            assertTrue(controller.connect(testTicket))
            awaitEvent(controller, render) { controller.state.value.transportKind == ScreenTransportKind.UDP_ACTIVE }

            // Advance 2.5 seconds with zero UDP packets arriving (MTU blackhole / silent drop).
            nowUs += 2_500_000L
            channel.enqueueFromHost(ScreenHostMessage.Ping(777uL))

            awaitEvent(controller, render) { controller.state.value.transportKind == ScreenTransportKind.SSH_ONLY }
            assertTrue(controller.isUdpKeysWiped)
            assertTrue(channel.sentMessages.contains(ScreenHostMessage.Pong(777uL)))
            assertTrue(
                channel.sentMessages.any {
                    it is ScreenHostMessage.UdpDeactivate &&
                        it.sessionId == 101uL &&
                        it.reason == ScreenUDPDeactivateReason.TIMEOUT.rawValue
                },
            )
            controller.release()
        }

        // Sub-case B: TCP Stats detects asymmetric UDP MTU blackhole even when small heartbeats pass.
        run {
            val channel = FakeScreenTcpChannel()
            val remote = readyRemote(channel)
            val render = FakeScreenRenderBridge(openUdpResult = true)
            var nowUs = 5_000_000L
            val secret = ByteArray(32) { 0x55 }
            val sessionId = 102uL
            val hostKeys = net.potafree.shinphony.core.screenproto.ScreenUDPSessionKeys(secret, sessionId)
            val hostUdp = net.potafree.shinphony.core.screenproto.ScreenUDPSecureChannel(
                hostKeys,
                sessionId,
                net.potafree.shinphony.core.screenproto.ScreenUDPSecureChannel.Side.HOST,
            )
            render.onUdpSent = { datagram ->
                val opened = hostUdp.openDetailed(datagram)
                if (opened is net.potafree.shinphony.core.screenproto.ScreenUDPSecureChannel.Opened.Ok &&
                    opened.header.type == net.potafree.shinphony.core.screenproto.ScreenUDPPacketType.PROBE_REQ
                ) {
                    val req = net.potafree.shinphony.core.screenproto.ScreenUDPProbeReq.decode(opened.inner)!!
                    val ackInner = net.potafree.shinphony.core.screenproto.ScreenUDPProbeAck(
                        probeNonce = req.probeNonce,
                        clientMonoUs = req.clientMonoUs,
                        hostMonoUs = 5_000_000uL,
                        pathToken = 0x4242L,
                    ).encoded()
                    render.udpPacketSink?.invoke(
                        hostUdp.seal(net.potafree.shinphony.core.screenproto.ScreenUDPPacketType.PROBE_ACK, ackInner)!!,
                    )
                }
            }

            val controller = ScreenSessionController(
                hostName = "studio-mac",
                remoteBridge = remote,
                renderBridge = render,
                scope = this,
                candidatePorts = listOf(47310),
                monotonicMicrosProvider = { nowUs },
            )
            channel.enqueueFromHost(ScreenHostMessage.Welcome(1, 1280, 720, ScreenHostCodec.H264))
            channel.enqueueFromHost(ScreenHostMessage.UdpOffer(ScreenUDPOffer(1, 47400, sessionId, secret, 1200, 0)))

            assertTrue(controller.connect(testTicket))
            awaitEvent(controller, render) { controller.state.value.transportKind == ScreenTransportKind.UDP_ACTIVE }

            // Initial Stats establishes baseline frame count while within timeout window -> stays UDP_ACTIVE.
            nowUs += 200_000L
            channel.enqueueFromHost(
                ScreenHostMessage.Stats(
                    net.potafree.shinphony.core.screenproto.ScreenHostStats(
                        targetBitsPerSecond = 8_000_000L,
                        width = 1280,
                        height = 720,
                        refineMaxQP = 24,
                        frames = 10L,
                        refines = 0L,
                        bytes = 100_000uL,
                    ),
                ),
            )
            channel.enqueueFromHost(ScreenHostMessage.Cursor(10, 10, true))
            awaitEvent(controller, render) { render.cursors.isNotEmpty() }
            assertEquals(ScreenTransportKind.UDP_ACTIVE, controller.state.value.transportKind)

            // 2.5 s later: small UDP heartbeat still arrives, but ZERO large video shards arrive while host frames grew!
            nowUs += 2_400_000L
            val hbInner = net.potafree.shinphony.core.screenproto.ScreenUDPHeartbeat(
                senderMonoUs = nowUs.toULong(),
                echoedPeerMonoUs = 0uL,
            ).encoded()
            render.udpPacketSink?.invoke(
                hostUdp.seal(net.potafree.shinphony.core.screenproto.ScreenUDPPacketType.HEARTBEAT, hbInner)!!,
            )
            nowUs += 100_000L
            channel.enqueueFromHost(
                ScreenHostMessage.Stats(
                    net.potafree.shinphony.core.screenproto.ScreenHostStats(
                        targetBitsPerSecond = 8_000_000L,
                        width = 1280,
                        height = 720,
                        refineMaxQP = 24,
                        frames = 45L,
                        refines = 2L,
                        bytes = 900_000uL,
                    ),
                ),
            )
            // Wait for Stats(frames=45) to be processed at t=7.7s before advancing monotonic clock.
            channel.enqueueFromHost(ScreenHostMessage.Cursor(20, 20, true))
            awaitEvent(controller, render) { render.cursors.any { it.x == 20 } }
            assertEquals(ScreenTransportKind.UDP_ACTIVE, controller.state.value.transportKind)

            // Advance past the 2 s grace window AFTER frames actually advanced (still with small heartbeats passing).
            nowUs += 2_000_000L
            val hbInner2 = net.potafree.shinphony.core.screenproto.ScreenUDPHeartbeat(
                senderMonoUs = nowUs.toULong(),
                echoedPeerMonoUs = 0uL,
            ).encoded()
            render.udpPacketSink?.invoke(
                hostUdp.seal(net.potafree.shinphony.core.screenproto.ScreenUDPPacketType.HEARTBEAT, hbInner2)!!,
            )
            nowUs += 100_000L
            channel.enqueueFromHost(
                ScreenHostMessage.Stats(
                    net.potafree.shinphony.core.screenproto.ScreenHostStats(
                        targetBitsPerSecond = 8_000_000L,
                        width = 1280,
                        height = 720,
                        refineMaxQP = 24,
                        frames = 80L,
                        refines = 4L,
                        bytes = 1_600_000uL,
                    ),
                ),
            )

            awaitEvent(controller, render) { controller.state.value.transportKind == ScreenTransportKind.SSH_ONLY }
            assertTrue(controller.isUdpKeysWiped)
            assertTrue(
                channel.sentMessages.any {
                    it is ScreenHostMessage.UdpDeactivate &&
                        it.sessionId == sessionId &&
                        it.reason == ScreenUDPDeactivateReason.TIMEOUT.rawValue
                },
            )
            controller.release()
        }
    }

    @Test
    fun udpHardening_staticScreenAndFirstFrameAfterIdleDoNotFalseFallback() = runBlocking(Dispatchers.Default) {
        val channel = FakeScreenTcpChannel()
        val remote = readyRemote(channel)
        val render = FakeScreenRenderBridge(openUdpResult = true)
        var nowUs = 1_000_000L
        val secret = ByteArray(32) { 0x61 }
        val sessionId = 103uL
        val hostKeys = net.potafree.shinphony.core.screenproto.ScreenUDPSessionKeys(secret, sessionId)
        val hostUdp = net.potafree.shinphony.core.screenproto.ScreenUDPSecureChannel(
            hostKeys,
            sessionId,
            net.potafree.shinphony.core.screenproto.ScreenUDPSecureChannel.Side.HOST,
        )
        render.onUdpSent = { datagram ->
            val opened = hostUdp.openDetailed(datagram)
            if (opened is net.potafree.shinphony.core.screenproto.ScreenUDPSecureChannel.Opened.Ok &&
                opened.header.type == net.potafree.shinphony.core.screenproto.ScreenUDPPacketType.PROBE_REQ
            ) {
                val req = net.potafree.shinphony.core.screenproto.ScreenUDPProbeReq.decode(opened.inner)!!
                val ackInner = net.potafree.shinphony.core.screenproto.ScreenUDPProbeAck(
                    probeNonce = req.probeNonce,
                    clientMonoUs = req.clientMonoUs,
                    hostMonoUs = 1_000_000uL,
                    pathToken = 0x6161L,
                ).encoded()
                render.udpPacketSink?.invoke(
                    hostUdp.seal(net.potafree.shinphony.core.screenproto.ScreenUDPPacketType.PROBE_ACK, ackInner)!!,
                )
            }
        }

        val controller = ScreenSessionController(
            hostName = "studio-mac",
            remoteBridge = remote,
            renderBridge = render,
            scope = this,
            candidatePorts = listOf(47310),
            monotonicMicrosProvider = { nowUs },
        )
        channel.enqueueFromHost(ScreenHostMessage.Welcome(1, 1280, 720, ScreenHostCodec.H264))
        channel.enqueueFromHost(ScreenHostMessage.UdpOffer(ScreenUDPOffer(1, 47400, sessionId, secret, 1200, 0)))

        assertTrue(controller.connect(testTicket))
        awaitEvent(controller, render) { controller.state.value.transportKind == ScreenTransportKind.UDP_ACTIVE }

        // 1. Deliver an initial UDP video frame and establish baseline Stats(frames = 10).
        val env = net.potafree.shinphony.core.screenproto.ScreenUDPEnvelope.build(null, byteArrayOf(1, 2, 3, 4))
        val shard = net.potafree.shinphony.core.screenproto.ScreenUDPSharder.packetize(
            frame = net.potafree.shinphony.core.screenproto.ScreenUDPFrameInfo(
                frameSeq = 1L,
                flags = net.potafree.shinphony.core.screenproto.ScreenUDPWire.FLAG_KEYFRAME,
            ),
            envelope = env,
            fec = net.potafree.shinphony.core.screenproto.ScreenUDPFecParams(maxK = 4, m = 0),
        ).first()
        render.udpPacketSink?.invoke(hostUdp.seal(shard.type, shard.inner)!!)
        awaitEvent(controller, render) { render.submittedFrames.any { it.frameSeq == 1L } }

        nowUs += 100_000L
        channel.enqueueFromHost(
            ScreenHostMessage.Stats(
                net.potafree.shinphony.core.screenproto.ScreenHostStats(8_000_000L, 1280, 720, 24, 10L, 0L, 10_000uL),
            ),
        )
        channel.enqueueFromHost(ScreenHostMessage.Cursor(1, 1, true))
        awaitEvent(controller, render) { render.cursors.any { it.x == 1 } }

        // 2. Static screen for 5 seconds with periodic UDP heartbeats (no video shards).
        repeat(5) {
            nowUs += 1_000_000L
            val hbInner = net.potafree.shinphony.core.screenproto.ScreenUDPHeartbeat(nowUs.toULong(), 0uL).encoded()
            render.udpPacketSink?.invoke(
                hostUdp.seal(net.potafree.shinphony.core.screenproto.ScreenUDPPacketType.HEARTBEAT, hbInner)!!,
            )
        }
        // Bitrate-only Stats (unchanged frame count) -> MUST stay UDP_ACTIVE.
        channel.enqueueFromHost(
            ScreenHostMessage.Stats(
                net.potafree.shinphony.core.screenproto.ScreenHostStats(4_000_000L, 1280, 720, 28, 10L, 0L, 10_000uL),
            ),
        )
        channel.enqueueFromHost(ScreenHostMessage.Cursor(2, 2, true))
        awaitEvent(controller, render) { render.cursors.any { it.x == 2 } }
        assertEquals("Static screen with heartbeats must stay UDP_ACTIVE", ScreenTransportKind.UDP_ACTIVE, controller.state.value.transportKind)

        // 3. First new frame after 5 s idle advances hostFrames, and Stats arrives 1 ms later ->
        // grace window must start on the frame advance, NOT from the earlier idle period!
        nowUs += 1_000L
        channel.enqueueFromHost(
            ScreenHostMessage.Stats(
                net.potafree.shinphony.core.screenproto.ScreenHostStats(8_000_000L, 1280, 720, 24, 11L, 0L, 20_000uL),
            ),
        )
        channel.enqueueFromHost(ScreenHostMessage.Cursor(3, 3, true))
        awaitEvent(controller, render) { render.cursors.any { it.x == 3 } }
        assertEquals(
            "First frame advance after static idle must NOT trigger false UDP blackhole fallback",
            ScreenTransportKind.UDP_ACTIVE,
            controller.state.value.transportKind,
        )

        controller.release()
    }

    @Test
    fun udpHardening_lockedDesktopSuppressesFalseUdpFallback() = runBlocking(Dispatchers.Default) {
        val channel = FakeScreenTcpChannel()
        val remote = readyRemote(channel)
        val render = FakeScreenRenderBridge(openUdpResult = true)
        var nowUs = 1_000_000L
        val secret = ByteArray(32) { 0x62 }
        attachAutoProbeAck(render, secret, 104uL)

        val controller = ScreenSessionController(
            hostName = "studio-mac",
            remoteBridge = remote,
            renderBridge = render,
            scope = this,
            candidatePorts = listOf(47310),
            monotonicMicrosProvider = { nowUs },
        )
        channel.enqueueFromHost(ScreenHostMessage.Welcome(1, 1280, 720, ScreenHostCodec.H264))
        channel.enqueueFromHost(ScreenHostMessage.UdpOffer(ScreenUDPOffer(1, 47400, 104uL, secret, 1200, 0)))

        assertTrue(controller.connect(testTicket))
        awaitEvent(controller, render) { controller.state.value.transportKind == ScreenTransportKind.UDP_ACTIVE }

        // Host desktop locks; 5 seconds pass with zero UDP traffic while TCP Ping/Stats arrive.
        channel.enqueueFromHost(ScreenHostMessage.DesktopState(ScreenHostDesktopState.LOCKED))
        awaitEvent(controller, render) { controller.state.value.desktopState == ScreenHostDesktopState.LOCKED }

        nowUs += 5_000_000L
        channel.enqueueFromHost(ScreenHostMessage.Ping(999uL))
        channel.enqueueFromHost(
            ScreenHostMessage.Stats(
                net.potafree.shinphony.core.screenproto.ScreenHostStats(8_000_000L, 1280, 720, 24, 50L, 0L, 500_000uL),
            ),
        )
        channel.enqueueFromHost(ScreenHostMessage.Cursor(4, 4, true))
        awaitEvent(controller, render) { render.cursors.any { it.x == 4 } }

        assertEquals(
            "Locked desktop must suppress UDP staleness fallback",
            ScreenTransportKind.UDP_ACTIVE,
            controller.state.value.transportKind,
        )
        assertTrue(channel.sentMessages.contains(ScreenHostMessage.Pong(999uL)))
        assertTrue(channel.sentMessages.none { it is ScreenHostMessage.UdpDeactivate })

        controller.release()
    }

    @Test
    fun udpHardening_interleavedHeartbeatSeqsReportZeroLossQ16() = runBlocking(Dispatchers.Default) {
        val channel = FakeScreenTcpChannel()
        val remote = readyRemote(channel)
        val render = FakeScreenRenderBridge(openUdpResult = true)
        var nowUs = 1_000_000L
        val secret = ByteArray(32) { 0x63 }
        val sessionId = 105uL
        val hostKeys = net.potafree.shinphony.core.screenproto.ScreenUDPSessionKeys(secret, sessionId)
        val hostUdp = net.potafree.shinphony.core.screenproto.ScreenUDPSecureChannel(
            hostKeys,
            sessionId,
            net.potafree.shinphony.core.screenproto.ScreenUDPSecureChannel.Side.HOST,
        )

        val receivedFeedbacks = java.util.concurrent.CopyOnWriteArrayList<net.potafree.shinphony.core.screenproto.ScreenUDPMediaFeedback>()
        render.onUdpSent = { datagram ->
            val opened = hostUdp.openDetailed(datagram)
            if (opened is net.potafree.shinphony.core.screenproto.ScreenUDPSecureChannel.Opened.Ok) {
                when (opened.header.type) {
                    net.potafree.shinphony.core.screenproto.ScreenUDPPacketType.PROBE_REQ -> {
                        val req = net.potafree.shinphony.core.screenproto.ScreenUDPProbeReq.decode(opened.inner)!!
                        val ackInner = net.potafree.shinphony.core.screenproto.ScreenUDPProbeAck(
                            probeNonce = req.probeNonce,
                            clientMonoUs = req.clientMonoUs,
                            hostMonoUs = 1_000_000uL,
                            pathToken = 0x6363L,
                        ).encoded()
                        render.udpPacketSink?.invoke(
                            hostUdp.seal(net.potafree.shinphony.core.screenproto.ScreenUDPPacketType.PROBE_ACK, ackInner)!!,
                        )
                    }
                    net.potafree.shinphony.core.screenproto.ScreenUDPPacketType.MEDIA_FEEDBACK -> {
                        net.potafree.shinphony.core.screenproto.ScreenUDPMediaFeedback.decode(opened.inner)?.let {
                            receivedFeedbacks.add(it)
                        }
                    }
                    else -> Unit
                }
            }
        }

        val controller = ScreenSessionController(
            hostName = "studio-mac",
            remoteBridge = remote,
            renderBridge = render,
            scope = this,
            candidatePorts = listOf(47310),
            monotonicMicrosProvider = { nowUs },
        )
        channel.enqueueFromHost(ScreenHostMessage.Welcome(1, 1280, 720, ScreenHostCodec.H264))
        channel.enqueueFromHost(ScreenHostMessage.UdpOffer(ScreenUDPOffer(1, 47400, sessionId, secret, 1200, 0)))

        assertTrue(controller.connect(testTicket))
        awaitEvent(controller, render) { controller.state.value.transportKind == ScreenTransportKind.UDP_ACTIVE }

        var frameSeq = 1L
        fun sendVideo() {
            val env = net.potafree.shinphony.core.screenproto.ScreenUDPEnvelope.build(null, byteArrayOf(1, 2, 3, 4))
            val pkt = net.potafree.shinphony.core.screenproto.ScreenUDPSharder.packetize(
                frame = net.potafree.shinphony.core.screenproto.ScreenUDPFrameInfo(
                    frameSeq = frameSeq++,
                    flags = net.potafree.shinphony.core.screenproto.ScreenUDPWire.FLAG_KEYFRAME,
                ),
                envelope = env,
                fec = net.potafree.shinphony.core.screenproto.ScreenUDPFecParams(maxK = 4, m = 0),
            ).first()
            render.udpPacketSink?.invoke(hostUdp.seal(pkt.type, pkt.inner)!!)
        }
        fun sendHeartbeat() {
            val hbInner = net.potafree.shinphony.core.screenproto.ScreenUDPHeartbeat(nowUs.toULong(), 0uL).encoded()
            render.udpPacketSink?.invoke(
                hostUdp.seal(net.potafree.shinphony.core.screenproto.ScreenUDPPacketType.HEARTBEAT, hbInner)!!,
            )
        }

        // Interleave [VIDEO, HEARTBEAT, VIDEO] across 10 triples (30 consecutive seqs, 10 heartbeats = 33% of seqs!).
        nowUs += 10_000L
        repeat(10) {
            sendVideo()
            nowUs += 5_000L
            sendHeartbeat()
            nowUs += 5_000L
            sendVideo()
            nowUs += 5_000L
        }
        // Trigger feedback emission after >= 200 ms interval.
        nowUs += 60_000L
        sendVideo()

        assertEquals(ScreenTransportKind.UDP_ACTIVE, controller.state.value.transportKind)
        assertTrue("Expected MEDIA_FEEDBACK after interleaved video + heartbeat stream", receivedFeedbacks.isNotEmpty())
        assertEquals(
            "Interleaved HEARTBEAT packets must be counted in udpLossWindow so lossQ16 stays 0",
            0,
            receivedFeedbacks.last().lossQ16,
        )

        controller.release()
    }

    private fun attachAutoProbeAck(
        render: FakeScreenRenderBridge,
        secret: ByteArray,
        sessionId: ULong,
        pathToken: Long = 0x1234_5678L,
    ) {
        val hostKeys = net.potafree.shinphony.core.screenproto.ScreenUDPSessionKeys(secret, sessionId)
        val hostUdp = net.potafree.shinphony.core.screenproto.ScreenUDPSecureChannel(
            hostKeys,
            sessionId,
            net.potafree.shinphony.core.screenproto.ScreenUDPSecureChannel.Side.HOST,
        )
        render.onUdpSent = { datagram ->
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
                render.udpPacketSink?.invoke(ackDatagram)
            }
        }
    }

    private fun readyRemote(channel: FakeScreenTcpChannel): FakeScreenHostRemoteBridge {
        val remote = FakeScreenHostRemoteBridge(platform = ScreenHostPlatform.MACOS)
        remote.execHandler = { cmd, _, _ ->
            when {
                cmd.contains("screen status --json") ->
                    ScreenExecOutput("""{"v":1,"installed":true,"running":true,"enabled":true,"permissions":{"screen":true,"input":true},"desktop":"aqua","ports":[47310]}""")
                cmd.contains("screen arm --json") ->
                    ScreenExecOutput("""{"ok":true}""")
                else -> ScreenExecOutput("""{}""")
            }
        }
        remote.openTcpHandler = { channel }
        return remote
    }
}
