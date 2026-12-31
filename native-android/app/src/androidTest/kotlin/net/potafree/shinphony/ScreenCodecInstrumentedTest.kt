package net.potafree.shinphony

import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.Paint
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.view.Surface
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference
import net.potafree.shinphony.core.screenproto.ScreenHostCodec
import net.potafree.shinphony.core.screenproto.ScreenPoint
import net.potafree.shinphony.core.screenproto.ScreenSize
import net.potafree.shinphony.core.screenproto.ScreenViewport
import net.potafree.shinphony.native.screencodec.ScreenUdpDatagram
import net.potafree.shinphony.native.screencodec.ScreenUdpSocketNative
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class ScreenCodecInstrumentedTest {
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
                    // Moving white marker bar so consecutive frames produce real P-frame deltas.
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

    private fun buildSyntheticCursorRgba(size: Int = 32): ByteArray {
        val rgba = ByteArray(size * size * 4)
        for (y in 0 until size) {
            for (x in 0 until size) {
                val idx = (y * size + x) * 4
                val insidePointer = x <= y && y < size - 4 && x < size / 2
                if (insidePointer) {
                    val isBorder = x == 0 || x == y || y == size - 5
                    rgba[idx] = if (isBorder) 0xFF.toByte() else 0x10.toByte()
                    rgba[idx + 1] = if (isBorder) 0xFF.toByte() else 0xFF.toByte()
                    rgba[idx + 2] = if (isBorder) 0xFF.toByte() else 0xCC.toByte()
                    rgba[idx + 3] = 0xFF.toByte()
                }
            }
        }
        return rgba
    }

    @Test
    fun decodesH264StreamRendersZoomedOesWithCursorCapturesSnapshotAndPausesToZeroDraws() {
        val videoW = 640
        val videoH = 368
        val encodedUnits = encodeSyntheticColorBarH264(width = videoW, height = videoH, frameCount = 10)
        assertTrue("Expected encoded H.264 units (SPS/PPS + IDR + P), got ${encodedUnits.size}", encodedUnits.size >= 2)
        assertTrue("Expected at least one keyframe in encoded H.264 stream", encodedUnits.any { it.isKeyFrame })

        val cursorRgba = buildSyntheticCursorRgba(32)

        ActivityScenario.launch(ScreenCodecTestActivity::class.java).use { scenario ->
            // Wait for SurfaceView layout to have non-zero bounds.
            assertTrue(
                "Expected ScreenSurfaceHost to measure non-zero dimensions",
                waitUntil(5_000L) {
                    var ready = false
                    scenario.onActivity { activity ->
                        ready = activity.screenHost.width > 0 && activity.screenHost.height > 0
                    }
                    ready
                },
            )

            scenario.onActivity { activity ->
                val host = activity.screenHost
                val viewport = ScreenViewport(
                    viewSize = ScreenSize(host.width.toFloat(), host.height.toFloat()),
                    frameSize = ScreenSize(videoW.toFloat(), videoH.toFloat()),
                )
                viewport.zoomTo(
                    newZoom = 1.5f,
                    anchor = ScreenPoint(videoW / 2f, videoH / 2f),
                    atViewPoint = ScreenPoint(host.width / 2f, host.height / 2f),
                )
                host.updateViewport(viewport)
                host.updateCursor(
                    rgbaBytes = cursorRgba,
                    width = 32,
                    height = 32,
                    hotspotX = 2,
                    hotspotY = 2,
                    normX = 0.5f,
                    normY = 0.5f,
                    visible = true,
                )

                for (au in encodedUnits) {
                    host.submitVideoFrame(
                        codec = ScreenHostCodec.H264,
                        width = videoW,
                        height = videoH,
                        accessUnitBytes = au.bytes,
                        ptsUs = au.ptsUs,
                        isKeyFrame = au.isKeyFrame,
                        isConfig = au.isConfig,
                    )
                }
            }

            assertTrue(
                "Expected hardware decoder & GLES OES composite to decode and render >= 1 frame",
                waitUntil(8_000L) {
                    var ready = false
                    scenario.onActivity { activity ->
                        val s = activity.screenHost.stats()
                        ready = s.framesDecoded >= 1L && s.framesRendered >= 1L
                    }
                    ready
                },
            )

            scenario.onActivity { activity ->
                val s = activity.screenHost.stats()
                assertTrue("Expected framesDecoded >= 1, got ${s.framesDecoded}", s.framesDecoded >= 1L)
                assertTrue("Expected framesRendered >= 1, got ${s.framesRendered}", s.framesRendered >= 1L)
                assertEquals("Expected zero GL errors", 0L, s.glErrorCount)
            }

            // Capture PixelCopy PNG (<=640px), verify non-blank multi-color frame, save to cache.
            val bitmapRef = AtomicReference<Bitmap?>(null)
            val copyLatch = CountDownLatch(1)
            var cacheDir: File? = null
            scenario.onActivity { activity ->
                cacheDir = activity.cacheDir
                activity.screenHost.captureSnapshotAsync(maxWidthPx = 640) { bmp ->
                    bitmapRef.set(bmp)
                    copyLatch.countDown()
                }
            }
            assertTrue("PixelCopy timed out", copyLatch.await(5L, TimeUnit.SECONDS))
            val bmp = bitmapRef.get()
            assertNotNull("Expected non-null PixelCopy bitmap", bmp)
            val snapshot = bmp!!
            assertTrue("Snapshot width must be <= 640, got ${snapshot.width}", snapshot.width in 1..640)
            assertTrue("Snapshot height must be > 0, got ${snapshot.height}", snapshot.height > 0)

            val firstPixel = snapshot.getPixel(0, 0)
            val seen = HashSet<Int>()
            var distinctColors = 0
            val stepX = maxOf(1, snapshot.width / 80)
            val stepY = maxOf(1, snapshot.height / 80)
            var y = 0
            while (y < snapshot.height) {
                var x = 0
                while (x < snapshot.width) {
                    val px = snapshot.getPixel(x, y)
                    if (seen.add(px) && px != firstPixel) {
                        distinctColors++
                    }
                    x += stepX
                }
                y += stepY
            }
            assertTrue(
                "Expected non-blank color-bar video + cursor snapshot, distinctColors=$distinctColors",
                distinctColors >= 4 && Color.alpha(firstPixel) > 0,
            )

            val outFile = File(cacheDir!!, "screen_codec_snapshot.png")
            FileOutputStream(outFile).use { fos ->
                assertTrue(snapshot.compress(Bitmap.CompressFormat.PNG, 100, fos))
            }
            assertTrue("Expected PNG file to be written", outFile.length() > 128L)
            snapshot.recycle()

            // Pause: verify 0 background GL draws over 300ms (even if another frame is submitted).
            var pausedFrameCount = 0L
            scenario.onActivity { activity ->
                activity.screenHost.setPaused(true)
                pausedFrameCount = activity.screenHost.stats().framesRendered
                val lastAu = encodedUnits.last()
                activity.screenHost.submitVideoFrame(
                    codec = ScreenHostCodec.H264,
                    width = videoW,
                    height = videoH,
                    accessUnitBytes = lastAu.bytes,
                    ptsUs = lastAu.ptsUs + 33_333L,
                    isKeyFrame = lastAu.isKeyFrame,
                    isConfig = lastAu.isConfig,
                )
            }
            val pauseLatch = CountDownLatch(1)
            pauseLatch.await(300L, TimeUnit.MILLISECONDS)

            scenario.onActivity { activity ->
                val afterPause = activity.screenHost.stats()
                assertEquals(
                    "Paused ScreenSurfaceHost must emit 0 GPU draws (before=$pausedFrameCount, after=${afterPause.framesRendered})",
                    pausedFrameCount,
                    afterPause.framesRendered,
                )
                assertEquals("Expected zero GL errors after pause", 0L, afterPause.glErrorCount)
                activity.screenHost.release()
            }
        }
    }

    @Test
    fun udpSocketLoopbackRoundTripAndWakePipeUnblocksIndefiniteRecvOnClose() {
        val server = ScreenUdpSocketNative.open(bindPort = 0)
        val client = ScreenUdpSocketNative.open(bindPort = 0)
        try {
            val serverPort = server.localPort()
            val clientPort = client.localPort()
            assertTrue("Expected ephemeral server port > 0, got $serverPort", serverPort > 0)
            assertTrue("Expected ephemeral client port > 0, got $clientPort", clientPort > 0)

            val requestPayload = "shinphony-udp-ping-1101".toByteArray(Charsets.UTF_8)
            assertTrue("Expected setPeer to resolve and cache loopback target", client.setPeer("127.0.0.1", serverPort))
            val sent = client.sendTo("127.0.0.1", serverPort, requestPayload)
            assertEquals(requestPayload.size, sent)

            val received = server.recvFrom(maxBytes = 2048, timeoutMs = 2_000)
            assertNotNull("Expected UDP datagram on loopback server", received)
            assertArrayEquals(requestPayload, received!!.data)
            assertEquals("127.0.0.1", received.host)
            assertEquals(clientPort, received.port)

            val replyPayload = "shinphony-udp-pong-1101".toByteArray(Charsets.UTF_8)
            val replySent = server.sendTo(received.host, received.port, replyPayload)
            assertEquals(replyPayload.size, replySent)

            val reply = client.recvFrom(maxBytes = 2048, timeoutMs = 2_000)
            assertNotNull("Expected UDP reply on loopback client", reply)
            assertArrayEquals(replyPayload, reply!!.data)
            assertEquals(serverPort, reply.port)

            // Prove blocked recvFrom(timeoutMs = -1) unblocks in < 100ms when close() is called.
            val startedLatch = CountDownLatch(1)
            val finishedLatch = CountDownLatch(1)
            val recvResult = AtomicReference<ScreenUdpDatagram?>(ScreenUdpDatagram(ByteArray(1), "sentinel", 1))
            val wakeFinishNanos = AtomicLong(0L)

            val reader = Thread {
                startedLatch.countDown()
                val res = server.recvFrom(maxBytes = 2048, timeoutMs = -1)
                wakeFinishNanos.set(System.nanoTime())
                recvResult.set(res)
                finishedLatch.countDown()
            }
            reader.start()
            assertTrue("Reader thread failed to start", startedLatch.await(1L, TimeUnit.SECONDS))

            // Give reader thread a short window to enter poll([sock, wake_fd], 2, -1).
            val enterPollWait = CountDownLatch(1)
            enterPollWait.await(40L, TimeUnit.MILLISECONDS)

            val closeStartNanos = System.nanoTime()
            server.close()

            assertTrue(
                "Blocked recvFrom(timeoutMs=-1) did not unblock after close()",
                finishedLatch.await(1L, TimeUnit.SECONDS),
            )
            reader.join(1_000L)

            val elapsedMs = TimeUnit.NANOSECONDS.toMillis(
                maxOf(0L, wakeFinishNanos.get() - closeStartNanos),
            )
            assertNull("Expected null datagram when closed during blocking recvFrom", recvResult.get())
            assertTrue(
                "Expected wake_pipe close() to unblock recvFrom in < 100ms, took ${elapsedMs}ms",
                elapsedMs < 100L,
            )

            // Idempotent close must not throw or crash.
            server.close()
            assertTrue(server.isClosed)
        } finally {
            server.close()
            client.close()
        }
    }
}
