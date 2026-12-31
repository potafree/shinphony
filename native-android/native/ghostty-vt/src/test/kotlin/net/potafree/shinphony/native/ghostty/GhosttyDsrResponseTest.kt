package net.potafree.shinphony.native.ghostty

import java.io.File
import java.nio.file.Files
import java.util.Locale
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test

/**
 * Verifies libghostty-vt terminal query responses (DSR \x1b[6n / \x1b[5n, DA1 \x1b[c, DA2 \x1b[>c,
 * XTWINOPS CSI 14t/16t/18t, DECRQM, OSC 10/11 color queries) and bounded PTY response buffering.
 */
class GhosttyDsrResponseTest {

    @Test
    fun cSourceRegistersGhosttyQueryCallbacksAndBoundedNonRecursivePtyBuffer() {
        val header = resolveNativeCppFile("shin_ghostty_session.h").readText()
        val jni = resolveNativeCppFile("ghostty_jni.c").readText()

        assertTrue(
            "shin_ghostty_session.h must define bounded SHIN_GHOSTTY_PTY_OUT_MAX_BYTES",
            header.contains("SHIN_GHOSTTY_PTY_OUT_MAX_BYTES"),
        )
        assertTrue(
            "shin_ghostty_session_release must free pty_out buffer",
            header.contains("free(s->pty_out)"),
        )
        for (opt in listOf(
            "GHOSTTY_TERMINAL_OPT_USERDATA",
            "GHOSTTY_TERMINAL_OPT_WRITE_PTY",
            "GHOSTTY_TERMINAL_OPT_SIZE",
            "GHOSTTY_TERMINAL_OPT_DEVICE_ATTRIBUTES",
            "GHOSTTY_TERMINAL_OPT_COLOR_FOREGROUND",
            "GHOSTTY_TERMINAL_OPT_COLOR_BACKGROUND",
        )) {
            assertTrue("ghostty_jni.c must configure $opt", jni.contains(opt))
        }
        assertTrue(
            "ghostty_jni.c must export nativeDrainPtyResponses",
            jni.contains("GhosttyTerminalSession_nativeDrainPtyResponses"),
        )
        val writePtyFn = jni.substringAfter("static void shin_on_write_pty(", "")
            .substringBefore("\nstatic ")
        assertTrue("Missing shin_on_write_pty callback in ghostty_jni.c", writePtyFn.isNotBlank())
        assertFalse(
            "shin_on_write_pty is called inside ghostty_terminal_vt_write with s->mutex already held; must NEVER lock s->mutex",
            writePtyFn.contains("pthread_mutex_lock"),
        )
    }

    @Test
    fun cprQueryAfterCursorMoveReturnsExactCoordinatesAndSecondDrainReturnsNull() {
        assumeHostGhosttyLoaded()
        GhosttyTerminalSession.create(cols = 80, rows = 24).use { session ->
            session.write("\u001b[4;7H\u001b[6n".toByteArray(Charsets.UTF_8))

            val first = session.drainPtyResponses()
            assertNotNull("Expected DSR cursor position report reply", first)
            assertEquals("\u001b[4;7R", first!!.toString(Charsets.UTF_8))

            assertNull("Second drainPtyResponses() with no new queries must return null", session.drainPtyResponses())
        }
    }

    @Test
    fun normalOutputWithoutQueriesReturnsNull() {
        assumeHostGhosttyLoaded()
        GhosttyTerminalSession.create(cols = 80, rows = 24).use { session ->
            session.write("hello world\r\n\u001b[1;32mstyled output\u001b[0m\r\n".toByteArray(Charsets.UTF_8))
            assertNull(
                "Normal terminal output without VT queries must return null (zero response bytes)",
                session.drainPtyResponses(),
            )
        }
    }

    @Test
    fun da1Da2DsrStatusSizeQueriesAndDecrqmReturnValidVtResponses() {
        assumeHostGhosttyLoaded()
        GhosttyTerminalSession.create(cols = 80, rows = 24).use { session ->
            session.resize(cols = 100, rows = 30, cellWidthPx = 9, cellHeightPx = 18)

            // DA1 (CSI c)
            session.write("\u001b[c".toByteArray(Charsets.UTF_8))
            assertEquals("\u001b[?62;22c", session.drainPtyResponses()?.toString(Charsets.UTF_8))

            // DA2 (CSI > c)
            session.write("\u001b[>c".toByteArray(Charsets.UTF_8))
            assertEquals("\u001b[>1;0;0c", session.drainPtyResponses()?.toString(Charsets.UTF_8))

            // DSR device status (CSI 5 n)
            session.write("\u001b[5n".toByteArray(Charsets.UTF_8))
            assertEquals("\u001b[0n", session.drainPtyResponses()?.toString(Charsets.UTF_8))

            // XTWINOPS size queries (CSI 18t / 16t / 14t)
            session.write("\u001b[18t".toByteArray(Charsets.UTF_8))
            assertEquals("\u001b[8;30;100t", session.drainPtyResponses()?.toString(Charsets.UTF_8))

            session.write("\u001b[16t".toByteArray(Charsets.UTF_8))
            assertEquals("\u001b[6;18;9t", session.drainPtyResponses()?.toString(Charsets.UTF_8))

            session.write("\u001b[14t".toByteArray(Charsets.UTF_8))
            assertEquals("\u001b[4;540;900t", session.drainPtyResponses()?.toString(Charsets.UTF_8))

            // DECRQM (bracketed paste mode 2004: initially reset=2, after enable set=1)
            session.write("\u001b[?2004\$p".toByteArray(Charsets.UTF_8))
            assertEquals("\u001b[?2004;2\$y", session.drainPtyResponses()?.toString(Charsets.UTF_8))

            session.write("\u001b[?2004h\u001b[?2004\$p".toByteArray(Charsets.UTF_8))
            assertEquals("\u001b[?2004;1\$y", session.drainPtyResponses()?.toString(Charsets.UTF_8))
        }
    }

    @Test
    fun osc10And11ColorQueriesRespondWithDefaultAndUpdatedPaletteColors() {
        assumeHostGhosttyLoaded()
        GhosttyTerminalSession.create(cols = 80, rows = 24).use { session ->
            // Default dark colors are configured on creation so OSC 10/11 reply immediately.
            session.write("\u001b]10;?\u0007\u001b]11;?\u0007".toByteArray(Charsets.UTF_8))
            val initialReply = session.drainPtyResponses()?.toString(Charsets.UTF_8)
            assertNotNull("Expected initial OSC 10/11 response", initialReply)
            assertTrue("Expected OSC 10 rgb reply, got: $initialReply", initialReply!!.contains("\u001b]10;rgb:"))
            assertTrue("Expected OSC 11 rgb reply, got: $initialReply", initialReply.contains("\u001b]11;rgb:"))

            // Updating default colors updates subsequent OSC 10/11 replies accurately.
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
    fun boundedPtyResponseBufferCapsGrowthAndRecoversAfterDrain() {
        assumeHostGhosttyLoaded()
        GhosttyTerminalSession.create(cols = 80, rows = 24).use { session ->
            // Move cursor to (2, 3) and flood 20,000 DSR \x1b[6n queries (~120 KB of replies > 64 KiB cap).
            val flood = buildString {
                append("\u001b[2;3H")
                repeat(20_000) { append("\u001b[6n") }
            }
            session.write(flood.toByteArray(Charsets.UTF_8))

            val drained = session.drainPtyResponses()
            assertNotNull("Expected capped PTY responses", drained)
            assertTrue(
                "PTY response buffer must never exceed ${GhosttyTerminalSession.MAX_PTY_RESPONSE_BYTES} bytes, got ${drained!!.size}",
                drained.size <= GhosttyTerminalSession.MAX_PTY_RESPONSE_BYTES,
            )
            assertTrue(
                "Expected buffer to fill near cap before dropping overflow, got ${drained.size}",
                drained.size >= GhosttyTerminalSession.MAX_PTY_RESPONSE_BYTES - 32,
            )
            assertNull("Buffer must be empty immediately after draining overflow", session.drainPtyResponses())

            // Subsequent queries recover cleanly after drain.
            session.write("\u001b[5;9H\u001b[6n".toByteArray(Charsets.UTF_8))
            assertEquals("\u001b[5;9R", session.drainPtyResponses()?.toString(Charsets.UTF_8))
        }
    }

    @Test
    fun drainPtyResponsesOnClosedSessionReturnsNullWithoutThrowing() {
        assumeHostGhosttyLoaded()
        val session = GhosttyTerminalSession.create(cols = 80, rows = 24)
        session.write("\u001b[6n".toByteArray(Charsets.UTF_8))
        session.close()
        assertNull("Draining a closed session must return null safely", session.drainPtyResponses())
    }

    companion object {
        private val hostJniReady: Boolean by lazy { compileAndLoadHostJni() }

        private fun assumeHostGhosttyLoaded() {
            assumeTrue(
                "Host macOS libShinphonyGhosttyVT.a JNI harness unavailable on this OS",
                hostJniReady,
            )
        }

        private fun resolveRepoRoot(): File {
            var dir: File? = File(System.getProperty("user.dir") ?: ".").canonicalFile
            while (dir != null) {
                if (File(dir, "native-android/native/ghostty-vt/src/main/cpp/ghostty_jni.c").isFile) {
                    return dir
                }
                dir = dir.parentFile
            }
            error("Could not locate Shinphony repo root from ${System.getProperty("user.dir")}")
        }

        private fun resolveNativeCppFile(name: String): File =
            File(resolveRepoRoot(), "native-android/native/ghostty-vt/src/main/cpp/$name")

        private fun compileAndLoadHostJni(): Boolean {
            val osName = (System.getProperty("os.name") ?: "").lowercase(Locale.US)
            if (!osName.contains("mac")) return false

            val repoRoot = resolveRepoRoot()
            val ghosttyArchive = File(
                repoRoot,
                "native/ghostty_vt/GhosttyVT.xcframework/macos-arm64_x86_64/libShinphonyGhosttyVT.a",
            )
            if (!ghosttyArchive.isFile) return false

            val javaHome = File(System.getProperty("java.home") ?: return false)
            val jniInclude = File(javaHome, "include")
            val jniDarwinInclude = File(jniInclude, "darwin")
            if (!File(jniInclude, "jni.h").isFile || !File(jniDarwinInclude, "jni_md.h").isFile) {
                return false
            }

            val ghosttyInclude = File(repoRoot, "native/ghostty_vt/android/include")
            val ghosttyJniC = resolveNativeCppFile("ghostty_jni.c")
            val outDylib = Files.createTempFile("shin_ghostty_jni_host_", ".dylib").toFile()
            outDylib.deleteOnExit()

            val proc = ProcessBuilder(
                "clang",
                "-std=c11",
                "-Wall",
                "-Wextra",
                "-Werror",
                "-shared",
                "-fPIC",
                "-I${jniInclude.absolutePath}",
                "-I${jniDarwinInclude.absolutePath}",
                "-I${ghosttyInclude.absolutePath}",
                ghosttyJniC.absolutePath,
                ghosttyArchive.absolutePath,
                "-o",
                outDylib.absolutePath,
            ).redirectErrorStream(true).start()
            val compilerOutput = proc.inputStream.bufferedReader().readText()
            val exitCode = proc.waitFor()
            if (exitCode != 0) {
                error("Failed to compile host ghostty_jni.c (exit=$exitCode):\n$compilerOutput")
            }

            GhosttyVtNative.loadHostLibraryForTest(outDylib.absolutePath)
            return true
        }
    }
}
