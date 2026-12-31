package net.potafree.shinphony

import net.potafree.shinphony.native.ghostty.GhosttySmokeResult
import net.potafree.shinphony.native.ghostty.GhosttyVtNative
import net.potafree.shinphony.native.rex.RexSnapshotNative
import net.potafree.shinphony.native.rex.RexSnapshotResult
import net.potafree.shinphony.native.ssh.ShinSshNative
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class NativeBridgeContractTest {
    @Test
    fun ghosttyRejectsNonPositiveDimensionsBeforeLoadingJni() {
        assertThrows(IllegalArgumentException::class.java) {
            GhosttyVtNative.smokeFeed("hello\r\n", cols = 0, rows = 24)
        }
        assertThrows(IllegalArgumentException::class.java) {
            GhosttyVtNative.smokeFeed("hello\r\n", cols = 80, rows = 0)
        }
        val sample = GhosttySmokeResult(cols = 80, rows = 24, cursorX = 0, cursorY = 1, text = "hello")
        assertEquals(80, sample.cols)
        assertEquals("hello", sample.text)
    }

    @Test
    fun rexResultModelsSuccessAndErrorCleanly() {
        val ok = RexSnapshotResult.Success("hello".toByteArray(Charsets.UTF_8), consumedBytes = 42L)
        assertEquals("hello", ok.vtText)
        assertEquals(42L, ok.consumedBytes)
        val err = RexSnapshotResult.Error(-1, "invalid")
        assertEquals(-1, err.code)
        assertTrue(RexSnapshotNative::class.java.simpleName == "RexSnapshotNative")
    }

    @Test
    fun sshNativeWrapperClassIsPresentOnClasspath() {
        assertEquals("ShinSshNative", ShinSshNative::class.java.simpleName)
    }
}
