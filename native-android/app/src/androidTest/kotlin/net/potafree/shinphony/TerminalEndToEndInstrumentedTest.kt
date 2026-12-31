package net.potafree.shinphony

import android.content.Intent
import android.view.ViewGroup
import android.view.inputmethod.EditorInfo
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import net.potafree.shinphony.core.models.terminal.LockableModifier
import net.potafree.shinphony.core.models.terminal.ModifierHold
import net.potafree.shinphony.core.models.terminal.TerminalBundledFont
import net.potafree.shinphony.core.models.terminal.TerminalPaletteChoice
import net.potafree.shinphony.native.terminalgl.TerminalSurfaceHost
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class TerminalEndToEndInstrumentedTest {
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

    @Test
    fun mainActivityWiresLiveTerminalRendersInputBurstPaletteIdleZeroDrawAndPauseResume() {
        val intent = Intent(
            ApplicationProvider.getApplicationContext(),
            MainActivity::class.java,
        ).putExtra(MainActivity.EXTRA_START_SANDBOX, true)
        ActivityScenario.launch<MainActivity>(intent).use { scenario ->
            lateinit var initialSurfaceHost: TerminalSurfaceHost
            var initialFrames = 0L

            // 1. Live MainActivity launches cleanly with TerminalSurfaceHost + GhosttyTerminalSession + real KeyBarHostView.
            scenario.onActivity { activity ->
                initialSurfaceHost = activity.terminalHost
                assertNotNull(activity.terminalSession)
                assertTrue(activity.terminalSession.nativeSessionPtr != 0L)
                assertNotNull(activity.workspaceController)
                assertEquals(
                    ViewGroup.FOCUS_BLOCK_DESCENDANTS,
                    activity.keyBarHostView.descendantFocusability,
                )
                assertTrue(
                    "keyBarHostView must host the real Compose KeyBar view",
                    activity.keyBarHostView.childCount > 0,
                )
                assertSame(
                    "TerminalInputView and TerminalWorkspaceController must share one ModifierLock",
                    activity.workspaceController.modifierLock,
                    activity.terminalInputView.modifierLock,
                )
                // Verify KeyBar Ctrl tap + commitText("c") produces ^C and resets Ctrl hold.
                activity.workspaceController.tapModifier(LockableModifier.CONTROL, atMs = 100L)
                assertEquals(
                    ModifierHold.ONCE,
                    activity.workspaceController.state.value.modifierHolds[LockableModifier.CONTROL],
                )
                val ic = activity.terminalInputView.onCreateInputConnection(EditorInfo())!!
                assertTrue(ic.commitText("c", 1))
                assertEquals(
                    ModifierHold.OFF,
                    activity.workspaceController.state.value.modifierHolds[LockableModifier.CONTROL],
                )
            }

            assertTrue(
                "Expected initial GL frame on live MainActivity",
                waitUntil(5_000L) {
                    var ready = false
                    scenario.onActivity { activity ->
                        val stats = activity.terminalHost.stats()
                        val text = activity.terminalSession.formatViewportText()
                        ready = stats.framesRendered >= 1L &&
                            stats.glErrorCount == 0L &&
                            text.contains("shinphony-local")
                        if (ready) {
                            initialFrames = stats.framesRendered
                        }
                    }
                    ready
                },
            )

            // 2. Typing via TerminalInputConnection.commitText("echo hi 中文 🚀\r", 1) reaches LocalTerminalSandbox -> Ghostty -> GLES 3.0.
            scenario.onActivity { activity ->
                val connection = activity.terminalInputView.onCreateInputConnection(EditorInfo())
                assertNotNull("Expected TerminalInputConnection", connection)
                assertTrue(connection!!.commitText("echo hi 中文 🚀\r", 1))
            }

            assertTrue(
                "Expected typed echo UTF-8/CJK/Emoji to render with zero GL errors",
                waitUntil(5_000L) {
                    var ok = false
                    scenario.onActivity { activity ->
                        val stats = activity.terminalHost.stats()
                        val text = activity.terminalSession.formatViewportText()
                        ok = stats.framesRendered > initialFrames &&
                            stats.glErrorCount == 0L &&
                            text.contains("hi 中文 🚀")
                    }
                    ok
                },
            )

            var framesBeforeBurst = 0L
            scenario.onActivity { activity ->
                framesBeforeBurst = activity.terminalHost.stats().framesRendered
                val connection = activity.terminalInputView.onCreateInputConnection(EditorInfo())
                assertNotNull(connection)
                assertTrue(connection!!.commitText("burst\r", 1))
            }

            // 3. Triggering burst writes 200 ANSI lines cleanly and renders without GL errors.
            assertTrue(
                "Expected 200 burst ANSI lines to render cleanly without GL errors",
                waitUntil(5_000L) {
                    var ok = false
                    scenario.onActivity { activity ->
                        val stats = activity.terminalHost.stats()
                        val vp = activity.terminalSession.viewportState()
                        val text = activity.terminalSession.formatViewportText()
                        ok = stats.framesRendered > framesBeforeBurst &&
                            stats.glErrorCount == 0L &&
                            vp.totalRows >= 200 &&
                            text.contains("/200]")
                    }
                    ok
                },
            )

            // 4. Switching appearance palette/font updates TerminalSurfaceHost without recreating SurfaceView instance.
            var framesBeforePalette = 0L
            scenario.onActivity { activity ->
                framesBeforePalette = activity.terminalHost.stats().framesRendered
                activity.workspaceController.updateAppearance { current ->
                    current.copy(
                        palette = TerminalPaletteChoice.SOLARIZED_LIGHT,
                        fontFamily = TerminalBundledFont.FIRA_CODE,
                        fontSize = 15.0,
                    )
                }
                assertSame(
                    "SurfaceView must not be recreated when appearance palette/font changes",
                    initialSurfaceHost,
                    activity.terminalHost,
                )
            }

            assertTrue(
                "Expected redraw after appearance palette/font update",
                waitUntil(5_000L) {
                    var ok = false
                    scenario.onActivity { activity ->
                        val stats = activity.terminalHost.stats()
                        ok = stats.framesRendered > framesBeforePalette && stats.glErrorCount == 0L
                    }
                    ok
                },
            )

            // 5. Setting blinkSettleMs = 400L, waiting 700ms idle, then waiting 800ms idle proves framesRendered delta == 0.
            scenario.onActivity { activity ->
                activity.terminalHost.blinkSettleMs = 400L
            }
            pauseMs(700L)

            var settledFrames = 0L
            scenario.onActivity { activity ->
                settledFrames = activity.terminalHost.stats().framesRendered
            }
            pauseMs(800L)

            scenario.onActivity { activity ->
                val afterIdleFrames = activity.terminalHost.stats().framesRendered
                assertEquals(
                    "Static settled terminal must emit 0 GPU draws (before=$settledFrames, after=$afterIdleFrames)",
                    settledFrames,
                    afterIdleFrames,
                )
            }

            // 6. Pausing (setPaused(true)) prevents draws even on dirty writes, and resuming restores rendering.
            scenario.onActivity { activity ->
                activity.terminalHost.setPaused(true)
                activity.terminalSession.write("paused-dirty-write\r\n".toByteArray(Charsets.UTF_8))
            }
            pauseMs(400L)

            var pausedFrames = 0L
            scenario.onActivity { activity ->
                pausedFrames = activity.terminalHost.stats().framesRendered
                assertEquals(
                    "Paused terminal must not draw on dirty writes",
                    settledFrames,
                    pausedFrames,
                )
                activity.terminalHost.setPaused(false)
            }

            assertTrue(
                "Resuming paused terminal must restore rendering of dirty write",
                waitUntil(5_000L) {
                    var ok = false
                    scenario.onActivity { activity ->
                        val stats = activity.terminalHost.stats()
                        ok = stats.framesRendered > pausedFrames &&
                            stats.glErrorCount == 0L &&
                            activity.terminalSession.formatViewportText().contains("paused-dirty-write")
                    }
                    ok
                },
            )

            // 7. Verify Ghostty DEC mode 2027 (ZWJ cluster width), DEC mode 1007 (alt scroll), and >10KB scrollback retention.
            scenario.onActivity { activity ->
                val s = activity.terminalSession
                s.write("\u001b[2J\u001b[H\uD83D\uDC68\u200D\uD83D\uDC69\u200D\uD83D\uDC67\u200D\uD83D\uDC66".toByteArray(Charsets.UTF_8))
                assertEquals(
                    "DEC mode 2027 must keep ZWJ family emoji in a single wide cluster (cursor col <= 2)",
                    2,
                    s.cursorState().col,
                )

                s.write("\u001b[?1007l".toByteArray(Charsets.UTF_8))
                assertFalse("DEC mode 1007 disabled must report alternateScroll=false", s.modeFlags().alternateScroll)
                s.write("\u001b[?1007h".toByteArray(Charsets.UTF_8))
                assertTrue("DEC mode 1007 enabled must report alternateScroll=true", s.modeFlags().alternateScroll)

                val bigPayload = buildString {
                    val pad = "x".repeat(500)
                    for (i in 1..400) {
                        append("SB-$i $pad\r\n")
                    }
                }
                s.write(bigPayload.toByteArray(Charsets.UTF_8))
                assertTrue(
                    "Expected > 10KB scrollback lines retained (totalRows=${s.viewportState().totalRows})",
                    s.viewportState().totalRows >= 350,
                )
            }
        }
    }
}
