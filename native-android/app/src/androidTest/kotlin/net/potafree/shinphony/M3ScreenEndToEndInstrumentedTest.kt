package net.potafree.shinphony

import android.graphics.Color
import android.graphics.Paint
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.view.Surface
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference
import kotlinx.coroutines.runBlocking
import net.potafree.shinphony.app.AppDestination
import net.potafree.shinphony.core.models.server.SshAuthMethod
import net.potafree.shinphony.core.screenproto.ScreenHostCodec
import net.potafree.shinphony.core.screenproto.ScreenSize
import net.potafree.shinphony.core.screenproto.ScreenUDPOffer
import net.potafree.shinphony.core.screenproto.ScreenViewport
import net.potafree.shinphony.feature.onboarding.ServerFormState
import net.potafree.shinphony.native.screencodec.ScreenUdpSocketNative
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class M3ScreenEndToEndInstrumentedTest {

    private data class EncodedAccessUnit(
        val bytes: ByteArray,
        val ptsUs: Long,
        val isKeyFrame: Boolean,
        val isConfig: Boolean,
    )

    private fun waitUntil(timeoutMs: Long, condition: () -> Boolean): Boolean {
        val deadline = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(timeoutMs)
        val latch = CountDownLatch(1)
        while (System.nanoTime() < deadline) {
            if (condition()) return true
            latch.await(25L, TimeUnit.MILLISECONDS)
        }
        return condition()
    }

    private fun pauseMs(ms: Long) {
        CountDownLatch(1).await(ms, TimeUnit.MILLISECONDS)
    }

    /**
     * Hardware-encodes a synthetic color-bar H.264 stream (SPS/PPS + IDR + P-frames)
     * via Android's `MediaCodec.createEncoderByType("video/avc")` using `COLOR_FormatSurface`.
     */
    private fun encodeSyntheticColorBarH264(
        width: Int = 640,
        height: Int = 368,
        frameCount: Int = 10,
    ): List<EncodedAccessUnit> {
        val format = MediaFormat.createVideoFormat("video/avc", width, height).apply {
            setInteger(
                MediaFormat.KEY_COLOR_FORMAT,
                MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface,
            )
            setInteger(MediaFormat.KEY_BIT_RATE, 1_500_000)
            setInteger(MediaFormat.KEY_FRAME_RATE, 30)
            setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 1)
        }

        val encoder = MediaCodec.createEncoderByType("video/avc")
        var inputSurface: Surface? = null
        val units = ArrayList<EncodedAccessUnit>()
        val info = MediaCodec.BufferInfo()
        val barColors = intArrayOf(
            Color.rgb(235, 64, 52),
            Color.rgb(245, 210, 45),
            Color.rgb(48, 215, 225),
            Color.rgb(52, 200, 90),
            Color.rgb(215, 64, 215),
            Color.rgb(48, 105, 235),
            Color.rgb(240, 240, 240),
            Color.rgb(36, 42, 54),
        )

        fun drainEncoder(endOfStream: Boolean) {
            if (endOfStream) {
                encoder.signalEndOfInputStream()
            }
            var idlePolls = 0
            while (true) {
                val outIndex = encoder.dequeueOutputBuffer(info, 25_000L)
                if (outIndex == MediaCodec.INFO_TRY_AGAIN_LATER) {
                    if (!endOfStream || ++idlePolls >= 20) break
                } else if (outIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    val outFmt = encoder.outputFormat
                    val csd0 = outFmt.getByteBuffer("csd-0")
                    val csd1 = outFmt.getByteBuffer("csd-1")
                    if (csd0 != null) {
                        val b0 = ByteArray(csd0.remaining())
                        csd0.duplicate().get(b0)
                        val combined = if (csd1 != null) {
                            val b1 = ByteArray(csd1.remaining())
                            csd1.duplicate().get(b1)
                            b0 + b1
                        } else {
                            b0
                        }
                        if (combined.isNotEmpty() && units.none { it.isConfig }) {
                            units.add(
                                EncodedAccessUnit(
                                    bytes = combined,
                                    ptsUs = 0L,
                                    isKeyFrame = false,
                                    isConfig = true,
                                ),
                            )
                        }
                    }
                } else if (outIndex >= 0) {
                    val buf = encoder.getOutputBuffer(outIndex)
                    if (buf != null && info.size > 0) {
                        buf.position(info.offset)
                        buf.limit(info.offset + info.size)
                        val bytes = ByteArray(info.size)
                        buf.get(bytes)
                        val isConfig = (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) != 0
                        val isKeyFrame = (info.flags and MediaCodec.BUFFER_FLAG_KEY_FRAME) != 0
                        units.add(
                            EncodedAccessUnit(
                                bytes = bytes,
                                ptsUs = info.presentationTimeUs,
                                isKeyFrame = isKeyFrame,
                                isConfig = isConfig,
                            ),
                        )
                    }
                    encoder.releaseOutputBuffer(outIndex, false)
                    if ((info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                        break
                    }
                }
            }
        }

        try {
            encoder.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            inputSurface = encoder.createInputSurface()
            encoder.start()

            val paint = Paint(Paint.ANTI_ALIAS_FLAG)
            val barWidth = width.toFloat() / barColors.size.toFloat()
            val paceLatch = CountDownLatch(1)

            for (frameIdx in 0 until frameCount) {
                val canvas = inputSurface.lockCanvas(null)
                try {
                    for (i in barColors.indices) {
                        paint.color = barColors[i]
                        canvas.drawRect(i * barWidth, 0f, (i + 1) * barWidth, height.toFloat(), paint)
                    }
                    paint.color = Color.WHITE
                    val markerX = ((frameIdx * 48) % (width - 48)).toFloat()
                    canvas.drawRect(markerX, height * 0.4f, markerX + 48f, height * 0.6f, paint)
                } finally {
                    inputSurface.unlockCanvasAndPost(canvas)
                }
                drainEncoder(endOfStream = false)
                paceLatch.await(16L, TimeUnit.MILLISECONDS)
            }
            drainEncoder(endOfStream = true)
        } finally {
            runCatching { encoder.stop() }
            runCatching { encoder.release() }
            runCatching { inputSurface?.release() }
        }
        return units
    }

    @Test
    fun mainActivityRemoteScreenMountsDecodesH264PausesToZeroDrawsAndClosesCleanly() {
        val videoW = 640
        val videoH = 368
        val encodedUnits = encodeSyntheticColorBarH264(width = videoW, height = videoH, frameCount = 10)
        assertTrue("Expected encoded H.264 access units", encodedUnits.size >= 2)
        assertTrue("Expected at least one keyframe", encodedUnits.any { it.isKeyFrame })

        val udpPeer = ScreenUdpSocketNative.open(bindPort = 0)
        var savedServerId: String? = null

        try {
            ActivityScenario.launch(MainActivity::class.java).use { scenario ->
                // 1. Cold launch lands on HOME; save a server & navigate to AppDestination.SCREEN.
                scenario.onActivity { activity ->
                    val coord = activity.appCoordinator
                    assertEquals(AppDestination.HOME, coord.state.value.destination)
                    coord.onboardingController.openManualForm(
                        ServerFormState(
                            name = "K40 Screen Host",
                            host = "203.0.113.82",
                            portText = "22",
                            username = "tester",
                            authMethod = SshAuthMethod.PASSWORD,
                            password = "test-password",
                        ),
                    )
                    val draft = requireNotNull(coord.onboardingController.submitForm())
                    savedServerId = draft.profile.id
                    runBlocking {
                        coord.saveServerDraft(draft)
                        val ctrl = coord.openRemoteScreen(draft.profile.id, autoConnect = false)
                        assertNotNull("Expected ScreenSessionController on openRemoteScreen", ctrl)
                    }
                    assertEquals(AppDestination.SCREEN, coord.state.value.destination)
                    assertNotNull("Expected ScreenSurfaceHost mounted", activity.screenHost)
                    assertNotNull("Expected NativeScreenRenderBridge wired", activity.screenRenderBridge)
                }

                // Wait until ScreenSurfaceHost has measured non-zero dimensions inside ScreenViewerOverlay.
                assertTrue(
                    "Expected ScreenSurfaceHost inside ScreenViewerOverlay to measure non-zero bounds",
                    waitUntil(5_000L) {
                        var ready = false
                        scenario.onActivity { activity ->
                            val host = activity.screenHost
                            ready = host != null && host.width > 0 && host.height > 0
                        }
                        ready
                    },
                )

                // Verify NativeScreenRenderBridge UDP media loopback open + recv + send on real device.
                val udpReceived = AtomicReference<ByteArray?>(null)
                val udpLatch = CountDownLatch(1)
                scenario.onActivity { activity ->
                    val bridge = requireNotNull(activity.screenRenderBridge)
                    val offer = ScreenUDPOffer(
                        udpVersion = 1,
                        udpPort = udpPeer.localPort(),
                        sessionId = 1105uL,
                        masterSecret = ByteArray(32) { (it + 7).toByte() },
                        maxUdpPayload = 1200,
                        flags = 0,
                    )
                    assertTrue(
                        "Expected NativeScreenRenderBridge.openUdpMedia to succeed",
                        bridge.openUdpMedia(offer, "127.0.0.1") { pkt ->
                            udpReceived.set(pkt)
                            udpLatch.countDown()
                        },
                    )
                    val ping = "m3-udp-ping".toByteArray(Charsets.UTF_8)
                    assertEquals(ping.size, bridge.sendUdpPacket(ping))
                    val fromBridge = udpPeer.recvFrom(maxBytes = 2048, timeoutMs = 2_000)
                    assertNotNull("Expected UDP peer to receive packet from NativeScreenRenderBridge", fromBridge)
                    assertArrayEquals(ping, fromBridge!!.data)

                    val pong = "m3-udp-pong".toByteArray(Charsets.UTF_8)
                    assertEquals(pong.size, udpPeer.sendTo("127.0.0.1", bridge.localUdpPort(), pong))
                }
                assertTrue("Expected NativeScreenRenderBridge UDP reader to deliver datagram", udpLatch.await(2L, TimeUnit.SECONDS))
                assertArrayEquals("m3-udp-pong".toByteArray(Charsets.UTF_8), udpReceived.get())

                // 2. Feed real hardware-encoded H.264 color-bar stream through NativeScreenRenderBridge.
                scenario.onActivity { activity ->
                    val host = requireNotNull(activity.screenHost)
                    val bridge = requireNotNull(activity.screenRenderBridge)
                    bridge.updateViewport(
                        ScreenViewport(
                            viewSize = ScreenSize(host.width.toFloat(), host.height.toFloat()),
                            frameSize = ScreenSize(videoW.toFloat(), videoH.toFloat()),
                        ),
                    )
                    var seq = 1L
                    for (au in encodedUnits) {
                        if (au.isConfig) {
                            bridge.submitVideoFormat(ScreenHostCodec.H264, listOf(au.bytes))
                        } else {
                            bridge.submitVideoFrame(
                                captureMicros = au.ptsUs.coerceAtLeast(0L).toULong(),
                                keyframe = au.isKeyFrame,
                                frameSeq = seq++,
                                data = au.bytes,
                            )
                        }
                    }
                }

                assertTrue(
                    "Expected NativeScreenRenderBridge to decode & render >= 1 H.264 frame on Adreno GPU",
                    waitUntil(8_000L) {
                        var ready = false
                        scenario.onActivity { activity ->
                            val stats = activity.screenRenderBridge?.stats()
                            ready = stats != null && stats.framesDecoded >= 1L && stats.framesRendered >= 1L
                        }
                        ready
                    },
                )

                scenario.onActivity { activity ->
                    val stats = requireNotNull(activity.screenRenderBridge).stats()
                    assertTrue("Expected framesDecoded >= 1, got ${stats.framesDecoded}", stats.framesDecoded >= 1L)
                    assertTrue("Expected framesRendered >= 1, got ${stats.framesRendered}", stats.framesRendered >= 1L)
                    assertEquals("Expected glErrorCount == 0", 0L, stats.glErrorCount)
                }

                // 3. Trigger onBackgroundPaused() -> halts decoder & GLES (framesRendered delta == 0 while paused).
                var framesAtPause = 0L
                scenario.onActivity { activity ->
                    activity.appCoordinator.onScreenBackgroundPaused()
                }
                // Allow any in-flight GL swap already queued before pause to settle.
                pauseMs(100L)
                scenario.onActivity { activity ->
                    val bridge = requireNotNull(activity.screenRenderBridge)
                    framesAtPause = bridge.stats().framesRendered
                    val lastAu = encodedUnits.last { !it.isConfig }
                    bridge.submitVideoFrame(
                        captureMicros = (lastAu.ptsUs + 33_333L).coerceAtLeast(0L).toULong(),
                        keyframe = lastAu.isKeyFrame,
                        frameSeq = 999L,
                        data = lastAu.bytes,
                    )
                }
                pauseMs(300L)
                scenario.onActivity { activity ->
                    val afterPause = requireNotNull(activity.screenRenderBridge).stats()
                    assertEquals(
                        "Paused Remote Screen must emit 0 GPU draws (before=$framesAtPause, after=${afterPause.framesRendered})",
                        framesAtPause,
                        afterPause.framesRendered,
                    )
                    assertEquals("Expected glErrorCount == 0 while paused", 0L, afterPause.glErrorCount)
                }

                // 4. Closing Remote Screen returns to AppDestination.HOME & cleanly releases decoder/UDP resources.
                scenario.onActivity { activity ->
                    val coord = activity.appCoordinator
                    val ctrl = requireNotNull(coord.activeScreenController.value)
                    assertTrue("Predictive back on SCREEN must close Remote Screen", coord.handleBackPress())
                    assertEquals(AppDestination.HOME, coord.state.value.destination)
                    assertNull(coord.activeScreenController.value)
                    assertNull(activity.screenHost)
                    assertNull(activity.screenRenderBridge)
                    assertTrue("UDP keys must be wiped on close", ctrl.isUdpKeysWiped)

                    savedServerId?.let { id ->
                        runBlocking { coord.deleteServer(id) }
                    }
                }
            }
        } finally {
            udpPeer.close()
        }
    }
}
