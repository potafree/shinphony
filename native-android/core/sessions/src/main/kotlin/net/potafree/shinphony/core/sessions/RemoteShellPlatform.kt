package net.potafree.shinphony.core.sessions

import java.util.Base64
import kotlinx.coroutines.CancellationException
import net.potafree.shinphony.core.connect.SshExecResult
import net.potafree.shinphony.core.connect.SshSession
import net.potafree.shinphony.core.models.server.ServerPlatform
import net.potafree.shinphony.core.models.server.ServerPlatformNormalizer

data class RemoteShellCapabilities(
    val usesPowerShell: Boolean,
    val supportsPosix: Boolean,
    val platform: ServerPlatform? = null,
    val windowsCmdShell: Boolean = false,
) {
    val nativeWindows: Boolean get() = usesPowerShell
}

data class RemoteShellCapabilitiesDetection(
    val capabilities: RemoteShellCapabilities,
    val isDefinite: Boolean,
)

/**
 * Remote shell & OS platform detector (POSIX `uname -s` + non-POSIX Windows PowerShell/cmd).
 * Mirrors iOS PR #1055: never clobbers a known Windows host with POSIX assumptions on transient errors.
 */
object RemoteShellPlatform {
    const val POSIX_MARKER: String = "__SHINPHONY_POSIX_SHELL__"
    const val WINDOWS_MARKER: String = "__SHINPHONY_NATIVE_WINDOWS__"

    const val POSIX_PROBE_COMMAND: String =
        "if [ \"\$(printf %s shinphony)\" = shinphony ]; then printf '%s\\n' '$POSIX_MARKER'; fi"

    val WINDOWS_PROBE_COMMAND: String
        get() = powerShellCommand(
            "if ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT) { [Console]::WriteLine('$WINDOWS_MARKER') }",
        )

    const val DIRECT_POWERSHELL_PROBE_COMMAND: String =
        "if (\$PSVersionTable.PSVersion.Major -ge 5) { [Console]::WriteLine('$WINDOWS_MARKER') }"

    const val CMD_PROBE_COMMAND: String =
        "cmd /c \"if /I %OS%==Windows_NT echo $WINDOWS_MARKER\""

    fun powerShellCommand(script: String, interactive: Boolean = false): String {
        val utf16Le = script.toByteArray(Charsets.UTF_16LE)
        val encoded = Base64.getEncoder().encodeToString(utf16Le)
        val noExit = if (interactive) "-NoExit " else ""
        return "powershell.exe -NoLogo -NoProfile ${noExit}-EncodedCommand $encoded"
    }

    fun shQuote(value: String): String = "'${value.replace("'", "'\\''")}'"

    fun psQuote(value: String): String = "'${value.replace("'", "''")}'"

    fun hasMarker(result: SshExecResult?, marker: String): Boolean {
        if (result == null || result.exitCode != 0) return false
        return result.stdoutText
            .split('\n')
            .any { it.replace("\r", "").trim() == marker }
    }

    suspend fun detectWithCertainty(
        knownPlatform: ServerPlatform? = null,
        run: suspend (String) -> SshExecResult,
    ): RemoteShellCapabilitiesDetection {
        suspend fun probe(command: String): SshExecResult? = try {
            run(command)
        } catch (e: CancellationException) {
            throw e
        } catch (_: Throwable) {
            null
        }

        val uname = probe("uname -s")
        val posixResult = probe(POSIX_PROBE_COMMAND)
        val posix = hasMarker(posixResult, POSIX_MARKER)
        val normalizedUname = uname
            ?.takeIf { it.exitCode == 0 }
            ?.stdoutText
            ?.let(ServerPlatformNormalizer::normalize)
        val unixPlatform = normalizedUname?.takeIf {
            it == ServerPlatform.DARWIN || it == ServerPlatform.LINUX
        }

        if (posix && unixPlatform != null) {
            return RemoteShellCapabilitiesDetection(
                capabilities = RemoteShellCapabilities(
                    usesPowerShell = false,
                    supportsPosix = true,
                    platform = unixPlatform,
                ),
                isDefinite = true,
            )
        }

        val psWindowsResult = probe(WINDOWS_PROBE_COMMAND)
        val psWindows = hasMarker(psWindowsResult, WINDOWS_MARKER)
        val cmdWindowsResult = if (!psWindows) probe(CMD_PROBE_COMMAND) else null
        val cmdWindows = hasMarker(cmdWindowsResult, WINDOWS_MARKER)
        val windowsDetected = psWindows || cmdWindows || normalizedUname == ServerPlatform.WINDOWS

        if (windowsDetected) {
            val directPowerShell = hasMarker(probe(DIRECT_POWERSHELL_PROBE_COMMAND), WINDOWS_MARKER)
            return RemoteShellCapabilitiesDetection(
                capabilities = RemoteShellCapabilities(
                    usesPowerShell = true,
                    supportsPosix = posix,
                    platform = ServerPlatform.WINDOWS,
                    windowsCmdShell = !posix && !directPowerShell,
                ),
                isDefinite = true,
            )
        }

        val anyWindowsProbeRan = psWindowsResult != null || cmdWindowsResult != null
        if (posixResult == null && !anyWindowsProbeRan) {
            // Transient probe failure: never clobber a known Windows host with POSIX assumptions (#1055).
            if (knownPlatform == ServerPlatform.WINDOWS) {
                return RemoteShellCapabilitiesDetection(
                    capabilities = RemoteShellCapabilities(
                        usesPowerShell = true,
                        supportsPosix = false,
                        platform = ServerPlatform.WINDOWS,
                    ),
                    isDefinite = false,
                )
            }
            return RemoteShellCapabilitiesDetection(
                capabilities = RemoteShellCapabilities(
                    usesPowerShell = false,
                    supportsPosix = true,
                    platform = unixPlatform ?: knownPlatform,
                ),
                isDefinite = unixPlatform != null,
            )
        }

        if (knownPlatform == ServerPlatform.WINDOWS && !posix && unixPlatform == null) {
            return RemoteShellCapabilitiesDetection(
                capabilities = RemoteShellCapabilities(
                    usesPowerShell = true,
                    supportsPosix = false,
                    platform = ServerPlatform.WINDOWS,
                ),
                isDefinite = false,
            )
        }

        val definite = (posixResult != null && anyWindowsProbeRan) || unixPlatform != null
        return RemoteShellCapabilitiesDetection(
            capabilities = RemoteShellCapabilities(
                usesPowerShell = false,
                supportsPosix = posix,
                platform = unixPlatform ?: knownPlatform,
            ),
            isDefinite = definite,
        )
    }

    suspend fun detect(
        session: SshSession,
        knownPlatform: ServerPlatform? = null,
    ): RemoteShellCapabilitiesDetection = detectWithCertainty(knownPlatform = knownPlatform) { cmd ->
        session.exec(cmd)
    }
}
