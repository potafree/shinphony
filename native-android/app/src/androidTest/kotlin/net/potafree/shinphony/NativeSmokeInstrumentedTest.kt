package net.potafree.shinphony

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import net.potafree.shinphony.native.ghostty.GhosttyVtNative
import net.potafree.shinphony.native.rex.RexSnapshotNative
import net.potafree.shinphony.native.rex.RexSnapshotResult
import net.potafree.shinphony.native.ssh.ShinSshNative
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class NativeSmokeInstrumentedTest {
    @Test
    fun ghosttyVtFeedsTextAndReportsGridDimensions() {
        val plain = GhosttyVtNative.smokeFeed("hello\r\n", cols = 80, rows = 24)
        assertEquals(80, plain.cols)
        assertEquals(24, plain.rows)
        assertTrue("Expected rendered text to contain 'hello', got: '${plain.text}'", plain.text.contains("hello"))
        assertTrue("Expected cursor row to advance after CRLF, got: ${plain.cursorY}", plain.cursorY >= 1)

        val styled = GhosttyVtNative.smokeFeed("Hello, \u001b[1;32mShinphony\u001b[0m!\r\n", cols = 60, rows = 12)
        assertEquals(60, styled.cols)
        assertEquals(12, styled.rows)
        assertTrue("Expected styled text to render cleanly, got: '${styled.text}'", styled.text.contains("Hello, Shinphony!"))
    }

    @Test
    fun rexSnapshotHandlesNullInvalidAndFixtureInput() {
        val nullResult = RexSnapshotNative.decodeSnapshot(null)
        assertTrue("Null snapshot must return Error, got $nullResult", nullResult is RexSnapshotResult.Error)

        val emptyResult = RexSnapshotNative.decodeSnapshot(ByteArray(0))
        assertTrue("Empty snapshot must return Error, got $emptyResult", emptyResult is RexSnapshotResult.Error)

        val garbageResult = RexSnapshotNative.decodeSnapshot("invalid-snapshot-payload".toByteArray(Charsets.UTF_8))
        assertTrue("Invalid snapshot must return Error, got $garbageResult", garbageResult is RexSnapshotResult.Error)

        val fixtureBytes = InstrumentationRegistry.getInstrumentation()
            .context
            .assets
            .open("preview25-restored.snapshot")
            .use { it.readBytes() }
        val decoded = RexSnapshotNative.decodeSnapshot(fixtureBytes)
        assertTrue("Expected preview25 fixture to decode cleanly, got $decoded", decoded is RexSnapshotResult.Success)
        val success = decoded as RexSnapshotResult.Success
        assertTrue("Expected consumed bytes > 0, got ${success.consumedBytes}", success.consumedBytes > 0L)
        assertTrue("Expected restored marker in VT output", success.vtText.contains("SHINPHONY_REX_RESTORED"))
        assertFalse("Raw snapshot header must not appear in VT output", success.vtText.contains("GHOSTSNP"))
    }

    @Test
    fun sshNativeReportsLibssh2AndOpenSslVersions() {
        val libssh2 = ShinSshNative.libssh2Version()
        assertTrue("Expected libssh2 1.11.1, got: '$libssh2'", libssh2.contains("1.11.1"))

        val openSsl = ShinSshNative.openSslVersion()
        assertTrue("Expected OpenSSL 3.5.10, got: '$openSsl'", openSsl.contains("3.5.10"))
    }
}
