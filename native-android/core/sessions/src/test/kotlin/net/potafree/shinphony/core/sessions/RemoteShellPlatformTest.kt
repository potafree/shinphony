package net.potafree.shinphony.core.sessions

import java.util.Base64
import kotlinx.coroutines.test.runTest
import net.potafree.shinphony.core.connect.SshExecResult
import net.potafree.shinphony.core.models.server.ServerPlatform
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class RemoteShellPlatformTest {

    @Test
    fun `detects Darwin POSIX host definitively`() = runTest {
        val detection = RemoteShellPlatform.detectWithCertainty { cmd ->
            when {
                cmd == "uname -s" -> execResult(0, "Darwin\n")
                cmd == RemoteShellPlatform.POSIX_PROBE_COMMAND -> execResult(0, "${RemoteShellPlatform.POSIX_MARKER}\n")
                else -> execResult(1, "")
            }
        }
        assertTrue(detection.isDefinite)
        assertEquals(ServerPlatform.DARWIN, detection.capabilities.platform)
        assertTrue(detection.capabilities.supportsPosix)
        assertFalse(detection.capabilities.usesPowerShell)
    }

    @Test
    fun `detects Linux POSIX host definitively`() = runTest {
        val detection = RemoteShellPlatform.detectWithCertainty { cmd ->
            when {
                cmd == "uname -s" -> execResult(0, "Linux\n")
                cmd == RemoteShellPlatform.POSIX_PROBE_COMMAND -> execResult(0, "${RemoteShellPlatform.POSIX_MARKER}\n")
                else -> execResult(1, "")
            }
        }
        assertTrue(detection.isDefinite)
        assertEquals(ServerPlatform.LINUX, detection.capabilities.platform)
        assertTrue(detection.capabilities.supportsPosix)
        assertFalse(detection.capabilities.usesPowerShell)
    }

    @Test
    fun `detects native Windows PowerShell host when POSIX probes fail`() = runTest {
        val detection = RemoteShellPlatform.detectWithCertainty { cmd ->
            when {
                cmd == "uname -s" -> execResult(1, "'uname' is not recognized")
                cmd == RemoteShellPlatform.POSIX_PROBE_COMMAND -> execResult(1, "")
                cmd.startsWith("powershell.exe") || cmd == RemoteShellPlatform.DIRECT_POWERSHELL_PROBE_COMMAND -> execResult(0, "${RemoteShellPlatform.WINDOWS_MARKER}\r\n")
                else -> execResult(1, "")
            }
        }
        assertTrue(detection.isDefinite)
        assertEquals(ServerPlatform.WINDOWS, detection.capabilities.platform)
        assertTrue(detection.capabilities.usesPowerShell)
        assertTrue(detection.capabilities.nativeWindows)
        assertFalse(detection.capabilities.windowsCmdShell)
        assertFalse(detection.capabilities.supportsPosix)
    }

    @Test
    fun `falls back to cmd probe when PowerShell probe fails on Windows`() = runTest {
        val detection = RemoteShellPlatform.detectWithCertainty { cmd ->
            when {
                cmd == RemoteShellPlatform.CMD_PROBE_COMMAND -> execResult(0, "${RemoteShellPlatform.WINDOWS_MARKER}\r\n")
                else -> execResult(1, "")
            }
        }
        assertTrue(detection.isDefinite)
        assertEquals(ServerPlatform.WINDOWS, detection.capabilities.platform)
        assertTrue(detection.capabilities.usesPowerShell)
        assertTrue(detection.capabilities.windowsCmdShell)
    }

    @Test
    fun `never clobbers known Windows platform with POSIX assumption when probes fail`() = runTest {
        val detection = RemoteShellPlatform.detectWithCertainty(
            knownPlatform = ServerPlatform.WINDOWS,
        ) {
            throw IllegalStateException("transient channel failure")
        }
        assertFalse(detection.isDefinite)
        assertEquals(ServerPlatform.WINDOWS, detection.capabilities.platform)
        assertTrue(detection.capabilities.usesPowerShell)
        assertFalse(detection.capabilities.supportsPosix)
    }

    @Test
    fun `powerShellCommand encodes UTF-16LE base64 payload`() {
        val script = "Write-Output 'hello'"
        val cmd = RemoteShellPlatform.powerShellCommand(script)
        assertTrue(cmd.startsWith("powershell.exe -NoLogo -NoProfile -EncodedCommand "))
        val encoded = cmd.substringAfter("-EncodedCommand ").trim()
        val decoded = String(Base64.getDecoder().decode(encoded), Charsets.UTF_16LE)
        assertEquals(script, decoded)
    }

    private fun execResult(exitCode: Int, stdout: String, stderr: String = ""): SshExecResult =
        SshExecResult(
            exitCode = exitCode,
            stdout = stdout.toByteArray(Charsets.UTF_8),
            stderr = stderr.toByteArray(Charsets.UTF_8),
        )
}
