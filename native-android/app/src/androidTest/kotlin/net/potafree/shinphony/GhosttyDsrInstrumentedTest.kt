package net.potafree.shinphony

import androidx.test.ext.junit.runners.AndroidJUnit4
import net.potafree.shinphony.native.ghostty.GhosttyTerminalSession
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Real Android JNI verification of libghostty-vt VT query responses (DSR \x1b[6n / \x1b[5n,
 * DA1 \x1b[c, DA2 \x1b[>c, XTWINOPS CSI 14t/16t/18t, DECRQM, OSC 10/11) and bounded buffer cap.
 */
@RunWith(AndroidJUnit4::class)
class GhosttyDsrInstrumentedTest {

    @Test
    fun ghosttyJniAnswersDsrDaSizeDecrqmAndOscColorQueries() {
        GhosttyTerminalSession.create(cols = 80, rows = 24).use { session ->
            // Normal output produces null (zero-allocation fast path).
            session.write("hello android\r\n".toByteArray(Charsets.UTF_8))
            assertNull(session.drainPtyResponses())

            // DSR \x1b[6n cursor position report after cursor move, then second drain -> null.
            session.write("\u001b[4;7H\u001b[6n".toByteArray(Charsets.UTF_8))
            assertEquals("\u001b[4;7R", session.drainPtyResponses()?.toString(Charsets.UTF_8))
            assertNull(session.drainPtyResponses())

            // DSR \x1b[5n device status report.
            session.write("\u001b[5n".toByteArray(Charsets.UTF_8))
            assertEquals("\u001b[0n", session.drainPtyResponses()?.toString(Charsets.UTF_8))

            // DA1 \x1b[c and DA2 \x1b[>c.
            session.write("\u001b[c".toByteArray(Charsets.UTF_8))
            assertEquals("\u001b[?62;22c", session.drainPtyResponses()?.toString(Charsets.UTF_8))

            session.write("\u001b[>c".toByteArray(Charsets.UTF_8))
            assertEquals("\u001b[>1;0;0c", session.drainPtyResponses()?.toString(Charsets.UTF_8))

            // XTWINOPS size queries after resize with explicit cell pixel dimensions.
            session.resize(cols = 100, rows = 30, cellWidthPx = 9, cellHeightPx = 18)
            session.write("\u001b[18t".toByteArray(Charsets.UTF_8))
            assertEquals("\u001b[8;30;100t", session.drainPtyResponses()?.toString(Charsets.UTF_8))

            session.write("\u001b[16t".toByteArray(Charsets.UTF_8))
            assertEquals("\u001b[6;18;9t", session.drainPtyResponses()?.toString(Charsets.UTF_8))

            session.write("\u001b[14t".toByteArray(Charsets.UTF_8))
            assertEquals("\u001b[4;540;900t", session.drainPtyResponses()?.toString(Charsets.UTF_8))

            // DECRQM.
            session.write("\u001b[?2004\$p".toByteArray(Charsets.UTF_8))
            assertEquals("\u001b[?2004;2\$y", session.drainPtyResponses()?.toString(Charsets.UTF_8))

            // OSC 10/11 color queries after palette color update.
            session.setDefaultColors(
                fgArgb = 0xFFD8DEE9.toInt(),
                bgArgb = 0xFF1B1F26.toInt(),
                cursorArgb = 0xFFFFCC00.toInt(),
            )
            session.write("\u001b]10;?\u001b\\\u001b]11;?\u0007".toByteArray(Charsets.UTF_8))
            assertEquals(
                "\u001b]10;rgb:d8d8/dede/e9e9\u001b\\\u001b]11;rgb:1b1b/1f1f/2626\u0007",
                session.drainPtyResponses()?.toString(Charsets.UTF_8),
            )
        }
    }

    @Test
    fun ghosttyJniBoundedPtyResponseBufferDropsOverflowAndRecovers() {
        GhosttyTerminalSession.create(cols = 80, rows = 24).use { session ->
            val flood = buildString {
                append("\u001b[2;3H")
                repeat(20_000) { append("\u001b[6n") }
            }
            session.write(flood.toByteArray(Charsets.UTF_8))

            val drained = session.drainPtyResponses()
            assertNotNull(drained)
            assertTrue(drained!!.size <= GhosttyTerminalSession.MAX_PTY_RESPONSE_BYTES)
            assertTrue(drained.size >= GhosttyTerminalSession.MAX_PTY_RESPONSE_BYTES - 32)
            assertNull(session.drainPtyResponses())

            session.write("\u001b[5;9H\u001b[6n".toByteArray(Charsets.UTF_8))
            assertEquals("\u001b[5;9R", session.drainPtyResponses()?.toString(Charsets.UTF_8))
        }
    }
}
