package net.potafree.shinphony.core.screenproto

import net.potafree.shinphony.core.models.server.ServerPlatform
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class ScreenHostHandoffTest {
    @Test
    fun platformMappingFromServerPlatformAndUname() {
        assertEquals(ScreenHostPlatform.MACOS, ScreenHostPlatform.fromServerPlatform(ServerPlatform.DARWIN))
        assertEquals(ScreenHostPlatform.LINUX, ScreenHostPlatform.fromServerPlatform(ServerPlatform.LINUX))
        assertEquals(ScreenHostPlatform.WINDOWS, ScreenHostPlatform.fromServerPlatform(ServerPlatform.WINDOWS))
        assertEquals(ScreenHostPlatform.UNKNOWN, ScreenHostPlatform.fromServerPlatform(ServerPlatform.UNKNOWN))
        assertEquals(ScreenHostPlatform.UNKNOWN, ScreenHostPlatform.fromServerPlatform(null))

        assertEquals(ScreenHostPlatform.MACOS, ScreenHostPlatform.fromUname("Darwin"))
        assertEquals(ScreenHostPlatform.WINDOWS, ScreenHostPlatform.fromUname("MINGW64_NT-10.0"))
        assertEquals(ScreenHostPlatform.WINDOWS, ScreenHostPlatform.fromUname("msys"))
        assertEquals(ScreenHostPlatform.LINUX, ScreenHostPlatform.fromUname("Linux"))
        assertEquals(ScreenHostPlatform.UNKNOWN, ScreenHostPlatform.fromUname("FreeBSD"))
    }

    @Test
    fun windowsHookCommandEnforcesPr1055And1068Hardening() {
        val hash = "a".repeat(64)
        for (registryBinary in listOf(null, hash)) {
            val command = ScreenCommandBuilder.hookCommand(
                args = listOf("screen", "status", "--json"),
                windows = true,
                registryBinary = registryBinary,
            )
            assertTrue(command.startsWith("powershell.exe -NoLogo -NoProfile -NonInteractive -EncodedCommand "))
            val script = ScreenCommandBuilder.decodePowerShell(command)

            // No slow PowerShell module cmdlets
            val banned = listOf(
                "Join-Path", "Test-Path", "Get-Content", "ConvertFrom-Json",
                "Split-Path", "Get-ChildItem", "Where-Object", "Sort-Object", "Select-Object",
            )
            assertEquals(emptyList<String>(), banned.filter { script.contains(it, ignoreCase = true) })

            val required = listOf(
                """${'$'}env:PSModulePath="${'$'}PSHOME\Modules"""",
                "[Environment]::GetFolderPath('UserProfile')",
                """if ([string]::IsNullOrEmpty(${'$'}u)) { [Console]::WriteLine('{"hook":"none"}'); exit 0 }""",
                "${'$'}env:USERPROFILE = ${'$'}u",
                "[IO.Path]::Combine",
                "[IO.File]::ReadAllText",
                "[regex]::Match",
                "[regex]::Unescape",
                "[IO.Path]::IsPathRooted(${'$'}p)",
                "[IO.Path]::GetDirectoryName([IO.Path]::GetFullPath(${'$'}p))",
                "[IO.File]::Exists(${'$'}p)",
                "[IO.Directory]::Exists",
                "EnumerateFiles('*.exe')",
                "LastWriteTimeUtc",
                """[Console]::WriteLine('{"hook":"none"}')""",
                "${'$'}ErrorActionPreference='Continue'; & ${'$'}b screen status --json; exit ${'$'}LASTEXITCODE",
            )
            for (needle in required) {
                assertTrue(script.contains(needle), "Missing required snippet: $needle")
            }

            if (registryBinary != null) {
                assertTrue(script.contains("shinphony-hook-$hash.exe"))
            }
        }
    }

    @Test
    fun hookCommandFiltersUnsafeArgsAndInvalidHashes() {
        val posix = ScreenCommandBuilder.hookCommand(
            args = listOf("screen", "arm", "--json", "; rm -rf /", "UPPER"),
            windows = false,
            registryBinary = "not-a-valid-hash;evil",
        )
        assertFalse(posix.contains("rm -rf"))
        assertFalse(posix.contains("not-a-valid-hash"))
        assertTrue(posix.endsWith("""exec "${'$'}b" screen arm --json"""))
    }

    @Test
    fun stderrNormalizationMapsOnlyExactStateDirTokensWhenStdoutHasNoJson() {
        val stateDirJson = """{"error":"state-dir"}"""
        val validJson = """{"installed":true}"""
        val cases = listOf(
            Triple("", "unsafe_state_directory", stateDirJson),
            Triple("", "warning\r\n  unsafe_state_directory_owner  \r\n", stateDirJson),
            Triple("", "unsafe_state_directory_acl", stateDirJson),
            Triple("", "state-dir", stateDirJson),
            Triple("", "usage: hook app", ""),
            Triple("", "unknown_command", ""),
            Triple("", "unsafe_state_directory_owner: details", ""),
            Triple("", "unsafe_state_directory_abcdefghijklmnopq", ""),
            Triple(validJson, "unsafe_state_directory", validJson),
            Triple("""{"hook":"none"}""", "unsafe_state_directory", """{"hook":"none"}"""),
        )
        for ((stdout, stderr, expected) in cases) {
            assertEquals(expected, ScreenCommandBuilder.normalizeHookOutput(stdout, stderr), "stderr=$stderr")
        }
    }

    @Test
    fun parsersEnforceBoundedErrorCodesAndClassifyAllowTcpForwarding() {
        assertEquals("state-dir", ScreenErrorCode.sanitize("state-dir"))
        assertEquals("app_not_installed", ScreenErrorCode.sanitize("app_not_installed"))
        assertNull(ScreenErrorCode.sanitize("bad error with spaces"))
        assertNull(ScreenErrorCode.sanitize("UPPER_CASE"))
        assertNull(ScreenErrorCode.sanitize("a".repeat(65)))
        assertNull(ScreenErrorCode.sanitize(""))

        val badOutcome = HookAppInstallOutcome.parse("""{"error":"rm -rf /; leak"}""")
        assertFalse(badOutcome.ok)
        assertNull(badOutcome.errorCode)

        val goodOutcome = HookAppInstallOutcome.parse("""{"installed":true,"version":"1.4.0"}""")
        assertTrue(goodOutcome.ok)
        assertEquals("1.4.0", goodOutcome.version)

        val stateDirApp = HookAppStatus.parse(
            appStatusStdout = "",
            appStatusStderr = "unsafe_state_directory_owner",
            platform = ScreenHostPlatform.WINDOWS,
        )
        assertEquals(HookAppState.STATE_DIR_ERROR, stateDirApp.state)

        val readyStatus = HookScreenStatus.parse(
            """{"v":1,"installed":true,"running":true,"enabled":true,"permissions":{"screen":true,"input":true},"desktop":"active","ports":[47312]}""",
        )
        assertNotNull(readyStatus)
        assertNull(readyStatus!!.notReadyReasonCode(ScreenHostPlatform.MACOS))
        assertEquals(47312, readyStatus.orderedPorts().first())

        assertEquals(
            ScreenForwardErrorKind.TCP_FORWARDING_BLOCKED,
            ScreenForwardErrorClassifier.classify(errorMessage = "SSH_OPEN_ADMINISTRATIVELY_PROHIBITED", sshOpenFailureCode = 1),
        )
        assertEquals(
            ScreenForwardErrorKind.TCP_FORWARDING_BLOCKED,
            ScreenForwardErrorClassifier.classify(errorMessage = "Channel open failed: administratively prohibited (AllowTcpForwarding no)"),
        )
        assertEquals(
            ScreenForwardErrorKind.CONNECTION_REFUSED,
            ScreenForwardErrorClassifier.classify(errorMessage = "Connection refused", sshOpenFailureCode = 2),
        )
    }

    @Test
    fun handoffTicketRedactsAndParsesStartUrl() {
        val token = "ab".repeat(32)
        val nonce = "0123456789abcdef"
        val ticket = requireNotNull(ScreenHostHandoffTicket.createOrNull(token, nonce))
        assertFalse(ticket.toString().contains(token))
        assertFalse(ticket.toString().contains(nonce))
        assertEquals("""{"v":1,"token":"$token","nonce":"$nonce"}""", ticket.armStdinJson())

        val parsed = ScreenHostHandoffUrl.parse("shinphony://screen-host/start?v=1&token=$token&nonce=$nonce")
        assertEquals(ticket, parsed)
        assertNull(ScreenHostHandoffUrl.parse("shinphony://screen-host/start?v=2&token=$token&nonce=$nonce"))
        assertNull(ScreenHostHandoffUrl.parse("shinphony://screen-host/start?v=1&token=${token.uppercase()}&nonce=$nonce"))
    }
}
