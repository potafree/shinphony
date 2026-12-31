package net.potafree.shinphony

import android.graphics.Bitmap
import android.graphics.Color
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference
import net.potafree.shinphony.native.ghostty.GhosttyTerminalSession
import net.potafree.shinphony.native.terminalgl.TerminalGlPalette
import net.potafree.shinphony.native.terminalgl.TerminalGlSelection
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class TerminalGlInstrumentedTest {
    private fun waitUntil(timeoutMs: Long, condition: () -> Boolean): Boolean {
        val deadline = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(timeoutMs)
        val latch = CountDownLatch(1)
        while (System.nanoTime() < deadline) {
            if (condition()) return true
            latch.await(25L, TimeUnit.MILLISECONDS)
        }
        return condition()
    }

    @Test
    fun ghosttyLiveSessionHandlesScrollbackModesResizeAndIdempotentClose() {
        val session = GhosttyTerminalSession.create(cols = 40, rows = 10, maxScrollback = 500)
        try {
            assertTrue(session.nativeSessionPtr != 0L)
            val lines = (1..30).joinToString("") { "line-$it\r\n" }
            session.write(lines.toByteArray(Charsets.UTF_8))

            val bottomState = session.viewportState()
            assertEquals(40, bottomState.cols)
            assertEquals(10, bottomState.rows)
            assertTrue("Expected scrollback totalRows > 10, got ${bottomState.totalRows}", bottomState.totalRows > 10)
            assertTrue(bottomState.isAtBottom)

            session.scrollViewportTop()
            val topState = session.viewportState()
            assertEquals(0, topState.viewportOffset)
            assertTrue("Expected top viewport to contain line-1", session.formatViewportText().contains("line-1"))

            session.scrollViewportDelta(2)
            assertTrue(session.viewportState().viewportOffset >= 2)

            session.scrollViewportBottom()
            assertTrue(session.viewportState().isAtBottom)

            // Enable alt screen + bracketed paste + app cursor keys + SGR mouse + focus events.
            val modeSeq = "\u001b[?1049h\u001b[?2004h\u001b[?1h\u001b[?1002h\u001b[?1006h\u001b[?1004h"
            session.write(modeSeq.toByteArray(Charsets.UTF_8))
            val modes = session.modeFlags()
            assertTrue(modes.isAltScreen)
            assertTrue(modes.bracketedPaste)
            assertTrue(modes.applicationCursorKeys)
            assertEquals(1002, modes.mouseTrackingMode)
            assertTrue(modes.mouseFormatSgr)
            assertTrue(modes.focusEvents)
            assertTrue(modes.cursorVisible)

            session.resize(60, 15)
            val resized = session.viewportState()
            assertEquals(60, resized.cols)
            assertEquals(15, resized.rows)

            val cursor = session.cursorState()
            assertTrue(cursor.visible)
            assertTrue(cursor.col in 0 until 60)
            assertTrue(cursor.row in 0 until 15)
        } finally {
            session.close()
            session.close() // Idempotent close must not crash.
            assertTrue(session.isClosed)
            assertEquals(0L, session.nativeSessionPtr)
        }
    }

    @Test
    fun rendersDualAtlasContentSettlesIdleToZeroDrawsAndHotSwapsSession() {
        val session1 = GhosttyTerminalSession.create(cols = 64, rows = 20, maxScrollback = 1_000)
        val session2 = GhosttyTerminalSession.create(cols = 64, rows = 20, maxScrollback = 1_000)
        try {
            val richPayload = buildString {
                append("\u001b[1;32mANSI-16 Green\u001b[0m ")
                append("\u001b[38;5;208mANSI-256 Orange\u001b[0m ")
                append("\u001b[38;2;90;200;250mTrueColor\u001b[0m\r\n")
                append("CJK: 中文 / 繁體 / 日本語 / 한국어\r\n")
                append("Emoji: 🚀👨‍👩‍👧‍👦🎉\r\n")
                append("Nerd: \ue0b0 \uf126 branch\r\n")
                append("\u001b[4mUnderlined\u001b[0m \u001b[9mStrike\u001b[0m \u001b[7mInverse\u001b[0m\r\n")
            }
            session1.write(richPayload.toByteArray(Charsets.UTF_8))
            assertTrue(session1.formatViewportText().contains("ANSI-16 Green"))
            assertTrue(session1.extractText(0, 0, 0, 12).contains("ANSI-16"))

            ActivityScenario.launch(TerminalGlTestActivity::class.java).use { scenario ->
                scenario.onActivity { activity ->
                    val host = activity.terminalHost
                    host.setPalette(TerminalGlPalette.defaultDark())
                    host.setSelection(TerminalGlSelection(startRow = 0, startCol = 0, endRow = 0, endCol = 12))
                    host.setComposingRange(row = 4, startCol = 0, length = 6)
                    host.attachSession(session1)
                }

                // 3. Wait for initial frame render & verify GL error count == 0 and atlas misses > 0.
                assertTrue(
                    "Expected initial GL frame to render",
                    waitUntil(5_000L) {
                        var ready = false
                        scenario.onActivity { activity ->
                            val s = activity.terminalHost.stats()
                            ready = s.framesRendered >= 1L && s.atlasMisses > 0L
                        }
                        ready
                    },
                )

                var framesAfterFirst = 0L
                scenario.onActivity { activity ->
                    val s = activity.terminalHost.stats()
                    assertTrue("Expected framesRendered >= 1, got ${s.framesRendered}", s.framesRendered >= 1L)
                    assertEquals("Expected zero GL errors", 0L, s.glErrorCount)
                    assertTrue("Expected atlasMisses > 0, got ${s.atlasMisses}", s.atlasMisses > 0L)
                    framesAfterFirst = s.framesRendered
                }

                // Feed second ASCII redraw to exercise warm atlas hits.
                session1.write("ANSI-16 Green redraw line\r\n".toByteArray(Charsets.UTF_8))
                assertTrue(
                    "Expected warm atlas cache hits on redraw",
                    waitUntil(3_000L) {
                        var hit = false
                        scenario.onActivity { activity ->
                            val s = activity.terminalHost.stats()
                            hit = s.framesRendered > framesAfterFirst && s.atlasHits > 0L
                        }
                        hit
                    },
                )

                // 4. Capture PixelCopy PNG (<=640px), verify non-blank non-uniform content, write to cache.
                val bitmapRef = AtomicReference<Bitmap?>(null)
                val copyLatch = CountDownLatch(1)
                var cacheDir: File? = null
                scenario.onActivity { activity ->
                    cacheDir = activity.cacheDir
                    activity.terminalHost.captureSnapshotAsync(maxWidthPx = 640) { bmp ->
                        bitmapRef.set(bmp)
                        copyLatch.countDown()
                    }
                }
                assertTrue("PixelCopy timed out", copyLatch.await(5L, TimeUnit.SECONDS))
                val snapshot = bitmapRef.get()
                assertNotNull("Expected non-null PixelCopy bitmap", snapshot)
                val bmp = snapshot!!
                assertTrue("Snapshot width must be <= 640, got ${bmp.width}", bmp.width in 1..640)
                assertTrue("Snapshot height must be > 0, got ${bmp.height}", bmp.height > 0)

                val firstPixel = bmp.getPixel(0, 0)
                var distinctColors = 0
                val seen = HashSet<Int>()
                val stepX = maxOf(1, bmp.width / 80)
                val stepY = maxOf(1, bmp.height / 80)
                var y = 0
                while (y < bmp.height) {
                    var x = 0
                    while (x < bmp.width) {
                        val px = bmp.getPixel(x, y)
                        if (seen.add(px) && px != firstPixel) {
                            distinctColors++
                        }
                        x += stepX
                    }
                    y += stepY
                }
                assertTrue(
                    "Expected non-blank non-uniform rendered terminal frame, distinct colors=$distinctColors",
                    distinctColors >= 4 && Color.alpha(firstPixel) > 0,
                )

                val outFile = File(cacheDir!!, "terminal_gl_snapshot.png")
                FileOutputStream(outFile).use { fos ->
                    assertTrue(bmp.compress(Bitmap.CompressFormat.PNG, 100, fos))
                }
                assertTrue("Expected PNG file to be written", outFile.length() > 128L)
                bmp.recycle()

                // 5. Set blinkSettleMs = 400ms, wait 700ms idle, snapshot framesRendered, wait 800ms -> 0 new draws!
                scenario.onActivity { activity ->
                    activity.terminalHost.blinkSettleMs = 400L
                }
                val idleWaitLatch = CountDownLatch(1)
                idleWaitLatch.await(700L, TimeUnit.MILLISECONDS)

                var settledFrames = 0L
                scenario.onActivity { activity ->
                    settledFrames = activity.terminalHost.stats().framesRendered
                }
                idleWaitLatch.await(800L, TimeUnit.MILLISECONDS)

                scenario.onActivity { activity ->
                    val afterIdleFrames = activity.terminalHost.stats().framesRendered
                    assertEquals(
                        "Static settled terminal must emit 0 GPU draws (before=$settledFrames, after=$afterIdleFrames)",
                        settledFrames,
                        afterIdleFrames,
                    )
                }

                // 6. Hot-swap attachSession(session2) without recreating SurfaceView.
                session2.write("Session 2 Hot-Swap OK\r\n".toByteArray(Charsets.UTF_8))
                scenario.onActivity { activity ->
                    activity.terminalHost.setSelection(null)
                    activity.terminalHost.setComposingRange(0, 0, 0)
                    activity.terminalHost.attachSession(session2)
                }
                assertTrue(
                    "Expected framesRendered to advance cleanly after session hot-swap",
                    waitUntil(3_000L) {
                        var advanced = false
                        scenario.onActivity { activity ->
                            val s = activity.terminalHost.stats()
                            advanced = s.framesRendered > settledFrames && s.glErrorCount == 0L
                        }
                        advanced
                    },
                )
            }
        } finally {
            session1.close()
            session2.close()
        }
    }
}
