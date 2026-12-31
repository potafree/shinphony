package net.potafree.shinphony.core.screenproto

import java.net.URI
import java.security.SecureRandom
import java.util.Base64
import net.potafree.shinphony.core.models.server.ServerPlatform

/**
 * Host OS classification, Windows-hardened Hook discovery commands (PR #1055/#1068 parity),
 * Hook JSON parsers, bounded error sanitization, and SSH port-forward error classification.
 */
enum class ScreenHostPlatform {
    MACOS,
    LINUX,
    WINDOWS,
    UNKNOWN,
    ;

    companion object {
        fun fromServerPlatform(platform: ServerPlatform?): ScreenHostPlatform = when (platform) {
            ServerPlatform.DARWIN -> MACOS
            ServerPlatform.LINUX -> LINUX
            ServerPlatform.WINDOWS -> WINDOWS
            ServerPlatform.UNKNOWN, null -> UNKNOWN
        }

        fun fromUname(uname: String?): ScreenHostPlatform {
            val value = uname?.trim()?.lowercase().orEmpty()
            return when {
                value == "darwin" || value == "macos" -> MACOS
                value == "windows" ||
                    value.startsWith("mingw") ||
                    value.startsWith("msys") ||
                    value.startsWith("cygwin") -> WINDOWS
                value == "linux" -> LINUX
                else -> UNKNOWN
            }
        }
    }
}

/**
 * Single-use Engine C handoff token (64 lowercase hex) + nonce (16 lowercase hex).
 * Delivered to Hook via `screen arm --json` stdin (never CLI args); [toString] is always redacted.
 */
class ScreenHostHandoffTicket private constructor(
    val token: String,
    val nonce: String,
) {
    fun armStdinJson(): String = """{"v":1,"token":"$token","nonce":"$nonce"}"""

    override fun toString(): String = "ScreenHostHandoffTicket(<redacted>)"

    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is ScreenHostHandoffTicket) return false
        return token == other.token && nonce == other.nonce
    }

    override fun hashCode(): Int = 31 * token.hashCode() + nonce.hashCode()

    companion object {
        val DEFAULT_LOOPBACK_PORTS: List<Int> = (47310..47319).toList()
        private val rng = SecureRandom()
        private const val HEX_CHARS = "0123456789abcdef"

        fun createOrNull(token: String, nonce: String): ScreenHostHandoffTicket? {
            if (!isLowercaseHex(token, 64) || !isLowercaseHex(nonce, 16)) return null
            return ScreenHostHandoffTicket(token, nonce)
        }

        fun generate(randomBytes: ((Int) -> ByteArray)? = null): ScreenHostHandoffTicket {
            val maker = randomBytes ?: { count -> ByteArray(count).also { rng.nextBytes(it) } }
            return ScreenHostHandoffTicket(
                token = toHex(maker(32)),
                nonce = toHex(maker(8)),
            )
        }

        internal fun isLowercaseHex(value: String, expectedLen: Int): Boolean =
            value.length == expectedLen && value.all { it in '0'..'9' || it in 'a'..'f' }

        private fun toHex(bytes: ByteArray): String {
            val sb = StringBuilder(bytes.size * 2)
            for (b in bytes) {
                val v = b.toInt() and 0xFF
                sb.append(HEX_CHARS[v ushr 4])
                sb.append(HEX_CHARS[v and 0x0F])
            }
            return sb.toString()
        }
    }
}

/**
 * Parser for `shinphony://screen-host/start?v=1&token=<64hex>&nonce=<16hex>` handoff URLs.
 */
object ScreenHostHandoffUrl {
    fun parse(url: String): ScreenHostHandoffTicket? {
        val uri = runCatching { URI(url) }.getOrNull() ?: return null
        if (uri.scheme != "shinphony" || uri.host != "screen-host" || uri.path != "/start") return null
        val query = uri.rawQuery ?: return null
        val pairs = query.split('&')
        if (pairs.size != 3) return null
        val values = HashMap<String, String>(3)
        for (pair in pairs) {
            val eq = pair.indexOf('=')
            if (eq <= 0) return null
            val key = pair.substring(0, eq)
            val value = pair.substring(eq + 1)
            if (values.containsKey(key)) return null
            values[key] = value
        }
        if (values["v"] != "1") return null
        val token = values["token"] ?: return null
        val nonce = values["nonce"] ?: return null
        return ScreenHostHandoffTicket.createOrNull(token, nonce)
    }
}

object ScreenErrorCode {
    private val BOUNDED_IDENTIFIER = Regex("^[a-z0-9_-]{1,64}$")

    fun sanitize(raw: String?): String? {
        if (raw == null) return null
        return if (BOUNDED_IDENTIFIER.matches(raw)) raw else null
    }
}

enum class ScreenForwardErrorKind {
    TCP_FORWARDING_BLOCKED,
    CONNECTION_REFUSED,
    OTHER,
}

object ScreenForwardErrorClassifier {
    /** RFC 4254 §7.1 SSH_OPEN_ADMINISTRATIVELY_PROHIBITED */
    const val SSH_OPEN_ADMINISTRATIVELY_PROHIBITED: Int = 1

    /** RFC 4254 §7.1 SSH_OPEN_CONNECT_FAILED */
    const val SSH_OPEN_CONNECT_FAILED: Int = 2

    fun classify(errorMessage: String?, sshOpenFailureCode: Int? = null): ScreenForwardErrorKind {
        if (sshOpenFailureCode == SSH_OPEN_ADMINISTRATIVELY_PROHIBITED) {
            return ScreenForwardErrorKind.TCP_FORWARDING_BLOCKED
        }
        val lower = errorMessage?.lowercase().orEmpty()
        if (lower.contains("allowtcpforwarding") ||
            lower.contains("administratively prohibited") ||
            lower.contains("port forwarding is disabled") ||
            lower.contains("tcp forwarding disabled") ||
            lower.contains("forwarding refused") ||
            lower.contains("forwarding is disabled") ||
            lower.contains("ssh_open_administratively_prohibited")
        ) {
            return ScreenForwardErrorKind.TCP_FORWARDING_BLOCKED
        }
        if (sshOpenFailureCode == SSH_OPEN_CONNECT_FAILED ||
            lower.contains("connection refused") ||
            lower.contains("econnrefused")
        ) {
            return ScreenForwardErrorKind.CONNECTION_REFUSED
        }
        return ScreenForwardErrorKind.OTHER
    }
}

/**
 * Exact PR #1055/#1068 parity Hook CLI command builders for POSIX and Windows PowerShell.
 */
object ScreenCommandBuilder {
    private const val PS_PREFIX = "powershell.exe -NoLogo -NoProfile -NonInteractive -EncodedCommand "
    private val UNSAFE_STATE_DIR_REGEX = Regex("^unsafe_state_directory(_[a-z]{1,16})?$")

    const val POSIX_DISCOVERY_COMMAND: String =
        """ls -1t "${'$'}HOME/.shinphony-agent" 2>/dev/null""" +
            """ | grep -E "^(shinphony-hook-|agent-)[0-9a-f]{64}(\.exe)?$"""" +
            """ | head -n 1""" +
            """ | sed -e "s/^shinphony-hook-//" -e "s/^agent-//" -e "s/\.exe$//""""

    fun powerShellEncoded(script: String): String {
        val full = """${'$'}env:PSModulePath="${'$'}PSHOME\Modules"; ${'$'}ErrorActionPreference='Stop'; """ +
            """${'$'}ProgressPreference='SilentlyContinue'; """ +
            """[Console]::OutputEncoding=[Text.UTF8Encoding]::new(${'$'}false); """ + script
        val bytes = full.toByteArray(Charsets.UTF_16LE)
        return PS_PREFIX + Base64.getEncoder().encodeToString(bytes)
    }

    fun decodePowerShell(command: String): String {
        val marker = "-EncodedCommand "
        val idx = command.indexOf(marker)
        if (idx < 0) return command
        val encoded = command.substring(idx + marker.length).trim().substringBefore(' ')
        return runCatching {
            String(Base64.getDecoder().decode(encoded), Charsets.UTF_16LE)
        }.getOrDefault(command)
    }

    fun hookCommand(
        args: List<String>,
        windows: Boolean,
        registryBinary: String? = null,
    ): String {
        val hash = registryBinary?.takeIf { ScreenHostHandoffTicket.isLowercaseHex(it, 64) }
        val words = args.filter(::isSafeArgWord).joinToString(" ")

        if (windows) {
            val paired = if (hash != null) {
                """if (-not ${'$'}b) { foreach (${'$'}n in @("shinphony-hook-$hash.exe", "agent-$hash.exe")) { """ +
                    """${'$'}c = [IO.Path]::Combine(${'$'}d, ${'$'}n); if ([IO.File]::Exists(${'$'}c)) { ${'$'}b = ${'$'}c; break } } }; """
            } else {
                ""
            }
            val script = """${'$'}u = ${'$'}env:USERPROFILE; if ([string]::IsNullOrEmpty(${'$'}u)) { ${'$'}u = [Environment]::GetFolderPath('UserProfile') }; """ +
                """if ([string]::IsNullOrEmpty(${'$'}u)) { [Console]::WriteLine('{"hook":"none"}'); exit 0 }; """ +
                """${'$'}env:USERPROFILE = ${'$'}u; """ +
                """${'$'}d = [IO.Path]::Combine(${'$'}u, '.shinphony-agent'); ${'$'}b = ${'$'}null; """ +
                """${'$'}j = [IO.Path]::Combine(${'$'}d, 'cli.json'); """ +
                """if ([IO.File]::Exists(${'$'}j)) { try { """ +
                """${'$'}m = [regex]::Match([IO.File]::ReadAllText(${'$'}j), '"path"\s*:\s*"((?:[^"\\]|\\.)*)"'); """ +
                """if (${'$'}m.Success) { ${'$'}p = [regex]::Unescape(${'$'}m.Groups[1].Value); """ +
                """if (${'$'}p -and [IO.Path]::IsPathRooted(${'$'}p) -and """ +
                """([IO.Path]::GetDirectoryName([IO.Path]::GetFullPath(${'$'}p)) -ieq [IO.Path]::GetFullPath(${'$'}d)) -and """ +
                """[IO.File]::Exists(${'$'}p)) { ${'$'}b = ${'$'}p } } } catch {} }; """ +
                paired +
                """if (-not ${'$'}b -and [IO.Directory]::Exists(${'$'}d)) { try { ${'$'}f = ${'$'}null; """ +
                """foreach (${'$'}c in ([IO.DirectoryInfo]${'$'}d).EnumerateFiles('*.exe')) { """ +
                """if ((${'$'}c.Name -cmatch '^(shinphony-hook-|agent-)[0-9a-f]{64}\.exe$') -and """ +
                """(-not ${'$'}f -or ${'$'}c.LastWriteTimeUtc -gt ${'$'}f.LastWriteTimeUtc)) { ${'$'}f = ${'$'}c } }; """ +
                """if (${'$'}f) { ${'$'}b = ${'$'}f.FullName } } catch {} }; """ +
                """if (-not ${'$'}b) { [Console]::WriteLine('{"hook":"none"}'); exit 0 }; """ +
                """${'$'}ErrorActionPreference='Continue'; & ${'$'}b $words; exit ${'$'}LASTEXITCODE"""
            return powerShellEncoded(script)
        }

        val paired = if (hash != null) {
            """[ -n "${'$'}b" ] || for c in "${'$'}d/shinphony-hook-$hash" "${'$'}d/agent-$hash"; do """ +
                """[ -f "${'$'}c" ] && [ -x "${'$'}c" ] && { b=${'$'}c; break; }; done; """
        } else {
            ""
        }
        return """d="${'$'}HOME/.shinphony-agent"; b=; """ +
            """if [ -f "${'$'}d/cli.json" ]; then """ +
            """p=${'$'}(sed -n 's/.*"path"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "${'$'}d/cli.json" | head -n 1); """ +
            """case "${'$'}p" in "${'$'}d"/*/*|*/..|*/..*) ;; "${'$'}d"/?*) [ -f "${'$'}p" ] && [ -x "${'$'}p" ] && b=${'$'}p ;; esac; fi; """ +
            paired +
            """[ -n "${'$'}b" ] || { n=${'$'}($POSIX_DISCOVERY_COMMAND); """ +
            """for c in "${'$'}d/shinphony-hook-${'$'}n" "${'$'}d/agent-${'$'}n"; do """ +
            """[ -n "${'$'}n" ] && [ -f "${'$'}c" ] && [ -x "${'$'}c" ] && { b=${'$'}c; break; }; done; }; """ +
            """[ -n "${'$'}b" ] || { printf '{"hook":"none"}\n'; exit 0; }; """ +
            """exec "${'$'}b" $words"""
    }

    fun screenStatusCommand(platform: ScreenHostPlatform, registryBinary: String? = null): String =
        hookCommand(listOf("screen", "status", "--json"), platform == ScreenHostPlatform.WINDOWS, registryBinary)

    fun screenArmCommand(platform: ScreenHostPlatform, registryBinary: String? = null): String =
        hookCommand(listOf("screen", "arm", "--json"), platform == ScreenHostPlatform.WINDOWS, registryBinary)

    fun appStatusCommand(platform: ScreenHostPlatform, registryBinary: String? = null): String =
        hookCommand(listOf("app", "status", "--json"), platform == ScreenHostPlatform.WINDOWS, registryBinary)

    fun appCheckCommand(platform: ScreenHostPlatform, registryBinary: String? = null): String =
        hookCommand(listOf("app", "check", "--json"), platform == ScreenHostPlatform.WINDOWS, registryBinary)

    fun appInstallCommand(
        platform: ScreenHostPlatform,
        isUpdate: Boolean = false,
        registryBinary: String? = null,
    ): String = hookCommand(
        listOf("app", if (isUpdate) "update" else "install", "--json"),
        platform == ScreenHostPlatform.WINDOWS,
        registryBinary,
    )

    /**
     * PR #1068 parity: when Hook stdout contains no valid JSON (`OldHook`), check stderr for exact
     * state-directory error tokens and map them to `{"error":"state-dir"}`.
     */
    fun normalizeHookOutput(stdout: String, stderr: String?): String {
        if (HookScreenAnswer.parse(stdout) == HookScreenAnswer.OldHook && stderr != null) {
            val stateDirError = stderr.lineSequence().any { rawLine ->
                val line = rawLine.trim()
                line == "state-dir" || UNSAFE_STATE_DIR_REGEX.matches(line)
            }
            if (stateDirError) return """{"error":"state-dir"}"""
        }
        return stdout
    }

    private fun isSafeArgWord(value: String): Boolean =
        value.isNotEmpty() && value.all { (it in 'a'..'z') || it == '-' }
}

sealed interface HookScreenAnswer {
    data object NoHook : HookScreenAnswer
    data object OldHook : HookScreenAnswer
    data class JsonData(val raw: String, val fields: Map<String, ScreenJsonValue>) : HookScreenAnswer

    companion object {
        fun parse(stdout: String, stderr: String? = null): HookScreenAnswer {
            val effective = if (stderr != null) {
                parseStdoutOnly(stdout).let { first ->
                    if (first == OldHook) {
                        val normalized = ScreenCommandBuilder.normalizeHookOutput(stdout, stderr)
                        if (normalized != stdout) return parseStdoutOnly(normalized)
                    }
                    return first
                }
            } else {
                parseStdoutOnly(stdout)
            }
            return effective
        }

        private fun parseStdoutOnly(stdout: String): HookScreenAnswer {
            val lines = stdout.split('\r', '\n')
            for (i in lines.lastIndex downTo 0) {
                val trimmed = lines[i].trim()
                if (!trimmed.startsWith("{")) continue
                val obj = ScreenJson.parseOrNull(trimmed) as? ScreenJsonValue.Obj ?: continue
                if ((obj.fields["hook"] as? ScreenJsonValue.Str)?.value == "none") {
                    return NoHook
                }
                return JsonData(trimmed, obj.fields)
            }
            return OldHook
        }
    }
}

enum class ScreenSetupRequirement {
    NEEDS_HOOK_INSTALL,
    NEEDS_HOOK_UPDATE,
    NEEDS_APP_INSTALL,
    SWITCHED_OFF,
    NEEDS_PERMISSIONS,
}

data class HookScreenStatus(
    val installed: Boolean,
    val running: Boolean,
    val enabled: Boolean,
    val screenPermission: Boolean,
    val inputPermission: Boolean,
    val desktop: String,
    val ports: List<Int>,
) {
    fun notReadyReasonCode(platform: ScreenHostPlatform): String? {
        if (desktop == "none" && platform == ScreenHostPlatform.LINUX) return "no-desktop"
        if (!installed) return "not-installed"
        if (running && !enabled) return "host-off"
        if (running && !screenPermission && platform != ScreenHostPlatform.WINDOWS) return "permission-missing"
        if (desktop == "none") return "no-desktop"
        return null
    }

    fun setupRequirement(platform: ScreenHostPlatform): ScreenSetupRequirement? {
        if (desktop == "none" && platform == ScreenHostPlatform.LINUX) return null
        if (!installed) return ScreenSetupRequirement.NEEDS_APP_INSTALL
        if (running && !enabled) return ScreenSetupRequirement.SWITCHED_OFF
        if (running && !screenPermission && platform != ScreenHostPlatform.WINDOWS) {
            return ScreenSetupRequirement.NEEDS_PERMISSIONS
        }
        return null
    }

    fun orderedPorts(defaultPorts: List<Int> = ScreenHostHandoffTicket.DEFAULT_LOOPBACK_PORTS): List<Int> {
        val preferred = ports.filter { it in defaultPorts }.distinct()
        val remainder = defaultPorts.filter { it !in preferred }
        return preferred + remainder
    }

    companion object {
        fun parse(stdout: String): HookScreenStatus? {
            val answer = HookScreenAnswer.parse(stdout) as? HookScreenAnswer.JsonData ?: return null
            return parseFields(answer.fields)
        }

        fun parseFields(fields: Map<String, ScreenJsonValue>): HookScreenStatus? {
            if ((fields["v"] as? ScreenJsonValue.IntNum)?.value != 1L) return null
            val perms = (fields["permissions"] as? ScreenJsonValue.Obj)?.fields.orEmpty()
            val rawPorts = (fields["ports"] as? ScreenJsonValue.Arr)?.items.orEmpty()
            val validPorts = rawPorts.mapNotNull { item ->
                val port = (item as? ScreenJsonValue.IntNum)?.value?.toInt()
                if (port != null && port in 1..65535) port else null
            }
            return HookScreenStatus(
                installed = (fields["installed"] as? ScreenJsonValue.Bool)?.value == true,
                running = (fields["running"] as? ScreenJsonValue.Bool)?.value == true,
                enabled = (fields["enabled"] as? ScreenJsonValue.Bool)?.value == true,
                screenPermission = (perms["screen"] as? ScreenJsonValue.Bool)?.value == true,
                inputPermission = (perms["input"] as? ScreenJsonValue.Bool)?.value == true,
                desktop = (fields["desktop"] as? ScreenJsonValue.Str)?.value ?: "none",
                ports = validPorts,
            )
        }
    }
}

enum class HookAppState {
    NO_HOOK,
    HOOK_TOO_OLD,
    NOT_INSTALLED,
    UPDATE_AVAILABLE,
    SWITCHED_OFF,
    NEEDS_GRANTS,
    READY,
    STATE_DIR_ERROR,
    ERROR,
    UNKNOWN,
}

data class HookAppStatus(
    val state: HookAppState,
    val version: String? = null,
    val availableVersion: String? = null,
    val screenStatus: HookScreenStatus? = null,
    val errorCode: String? = null,
) {
    companion object {
        fun parse(
            appStatusStdout: String,
            appStatusStderr: String? = null,
            appCheckStdout: String? = null,
            screenStatusStdout: String? = null,
            platform: ScreenHostPlatform = ScreenHostPlatform.UNKNOWN,
        ): HookAppStatus {
            return when (val answer = HookScreenAnswer.parse(appStatusStdout, appStatusStderr)) {
                HookScreenAnswer.NoHook -> HookAppStatus(state = HookAppState.NO_HOOK)
                HookScreenAnswer.OldHook -> HookAppStatus(state = HookAppState.HOOK_TOO_OLD)
                is HookScreenAnswer.JsonData -> {
                    val fields = answer.fields
                    if (fields.containsKey("error")) {
                        val rawError = (fields["error"] as? ScreenJsonValue.Str)?.value
                            ?: return HookAppStatus(state = HookAppState.HOOK_TOO_OLD)
                        val lower = rawError.lowercase()
                        if (rawError == "hook_too_old" ||
                            lower.contains("unknown") ||
                            lower.contains("usage") ||
                            lower.contains("unsupported")
                        ) {
                            return HookAppStatus(state = HookAppState.HOOK_TOO_OLD)
                        }
                        if (rawError == "state-dir") {
                            return HookAppStatus(state = HookAppState.STATE_DIR_ERROR, errorCode = "state-dir")
                        }
                        return HookAppStatus(
                            state = HookAppState.ERROR,
                            errorCode = ScreenErrorCode.sanitize(rawError),
                        )
                    }
                    if ((fields["installed"] as? ScreenJsonValue.Bool)?.value != true) {
                        return HookAppStatus(state = HookAppState.NOT_INSTALLED)
                    }
                    val version = (fields["version"] as? ScreenJsonValue.Str)?.value
                    if (appCheckStdout != null) {
                        val checkAnswer = HookScreenAnswer.parse(appCheckStdout)
                        if (checkAnswer is HookScreenAnswer.JsonData &&
                            (checkAnswer.fields["updateAvailable"] as? ScreenJsonValue.Bool)?.value == true
                        ) {
                            return HookAppStatus(
                                state = HookAppState.UPDATE_AVAILABLE,
                                version = version,
                                availableVersion = (checkAnswer.fields["availableVersion"] as? ScreenJsonValue.Str)?.value,
                            )
                        }
                    }
                    val screenStatus = screenStatusStdout?.let { HookScreenStatus.parse(it) }
                    if (screenStatus != null && screenStatus.running) {
                        if (!screenStatus.enabled) {
                            return HookAppStatus(state = HookAppState.SWITCHED_OFF, version = version, screenStatus = screenStatus)
                        }
                        if (platform != ScreenHostPlatform.WINDOWS && !screenStatus.screenPermission) {
                            return HookAppStatus(state = HookAppState.NEEDS_GRANTS, version = version, screenStatus = screenStatus)
                        }
                    }
                    HookAppStatus(state = HookAppState.READY, version = version, screenStatus = screenStatus)
                }
            }
        }
    }
}

enum class HookAppInstallResultKind {
    INSTALLED,
    UPDATED,
    UP_TO_DATE,
    FAILED,
}

data class HookAppInstallOutcome(
    val ok: Boolean,
    val kind: HookAppInstallResultKind,
    val version: String? = null,
    val errorCode: String? = null,
) {
    companion object {
        fun parse(stdout: String, stderr: String? = null): HookAppInstallOutcome {
            val answer = HookScreenAnswer.parse(stdout, stderr) as? HookScreenAnswer.JsonData
                ?: return HookAppInstallOutcome(ok = false, kind = HookAppInstallResultKind.FAILED, errorCode = "hook_too_old")
            val fields = answer.fields
            val version = (fields["version"] as? ScreenJsonValue.Str)?.value
            if ((fields["installed"] as? ScreenJsonValue.Bool)?.value == true) {
                return HookAppInstallOutcome(ok = true, kind = HookAppInstallResultKind.INSTALLED, version = version)
            }
            val updated = (fields["updated"] as? ScreenJsonValue.Bool)?.value
            if (updated == true) {
                return HookAppInstallOutcome(ok = true, kind = HookAppInstallResultKind.UPDATED, version = version)
            }
            if (updated == false) {
                return HookAppInstallOutcome(ok = true, kind = HookAppInstallResultKind.UP_TO_DATE, version = version)
            }
            val rawError = (fields["error"] as? ScreenJsonValue.Str)?.value
            return HookAppInstallOutcome(
                ok = false,
                kind = HookAppInstallResultKind.FAILED,
                errorCode = ScreenErrorCode.sanitize(rawError),
            )
        }
    }
}
