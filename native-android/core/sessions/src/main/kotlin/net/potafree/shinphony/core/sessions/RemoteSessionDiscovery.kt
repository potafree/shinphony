package net.potafree.shinphony.core.sessions

import kotlinx.coroutines.CancellationException
import net.potafree.shinphony.core.connect.SshSession
import net.potafree.shinphony.core.models.server.ServerPlatform
import net.potafree.shinphony.core.models.session.SessionProvider
import net.potafree.shinphony.core.models.session.SessionTarget

enum class DiscoveryManager(val rawValue: String, val provider: SessionProvider) {
    HC("hc", SessionProvider.HC),
    TMUX("tmux", SessionProvider.TMUX),
    ZELLIJ("zellij", SessionProvider.SSH),
    SCREEN("screen", SessionProvider.SSH),
    BYOBU("byobu", SessionProvider.TMUX),
    REX("rex", SessionProvider.REX),
    SSH("ssh", SessionProvider.SSH),
    ;

    companion object {
        fun fromProvider(provider: SessionProvider): DiscoveryManager = when (provider) {
            SessionProvider.HC -> HC
            SessionProvider.TMUX -> TMUX
            SessionProvider.REX -> REX
            SessionProvider.SSH -> SSH
        }
    }
}

data class TmuxPaneInfo(
    val sessionName: String,
    val windowIndex: Int,
    val index: Int,
    val command: String? = null,
    val directory: String? = null,
    val active: Boolean = false,
)

data class TmuxWindowInfo(
    val sessionName: String,
    val index: Int,
    val name: String,
    val active: Boolean = false,
    val paneCount: Int = 1,
    val panes: List<TmuxPaneInfo> = emptyList(),
)

data class DiscoveredSession(
    val target: SessionTarget,
    val manager: DiscoveryManager = DiscoveryManager.fromProvider(target.provider),
    val isAttached: Boolean? = null,
    val windowCount: Int? = null,
    val agent: String? = null,
    val activity: String? = null,
    val message: String? = null,
    val observedAtMs: Long? = null,
    val hcParent: String? = null,
    val hcPinned: Boolean = false,
    val hcState: String? = null,
    val hcExitCode: Int? = null,
    val hcReason: String? = null,
    val hcNameKnown: Boolean = false,
    val hcTurn: Int? = null,
    val hcSeenTurn: Int? = null,
    val rexSessionId: String? = null,
    val rexSessionLabel: String? = null,
) {
    val isFinished: Boolean get() = hcState == "finished"
    val isUnread: Boolean get() = hcTurn != null && (hcSeenTurn == null || hcTurn > hcSeenTurn)
}

data class RexPaneDescriptor(
    val block: String,
    val sessionId: String? = null,
    val sessionLabel: String? = null,
    val instanceId: String? = null,
    val socket: String? = null,
    val displayName: String? = null,
    val directory: String? = null,
    val isAttached: Boolean? = null,
    val observedAtMs: Long? = null,
)

data class PosixDiscoveryParseResult(
    val sessions: List<DiscoveredSession>,
    val tmuxWindows: List<TmuxWindowInfo>,
    val availableManagers: Set<DiscoveryManager>,
)

data class RemoteDiscoveryResult(
    val serverId: String,
    val platform: ServerPlatform?,
    val capabilities: RemoteShellCapabilities,
    val targets: List<SessionTarget>,
    val sessions: List<DiscoveredSession> = emptyList(),
    val tmuxWindows: List<TmuxWindowInfo> = emptyList(),
    val availableManagers: Set<DiscoveryManager> = emptySet(),
    val warnings: List<String> = emptyList(),
)

object RexSessionTargetAdapter {
    fun toSessionTarget(pane: RexPaneDescriptor): SessionTarget = SessionTarget(
        provider = SessionProvider.REX,
        identity = "rex:${pane.block}",
        name = pane.block,
        directory = safePath(pane.directory),
    )

    fun toDiscoveredSession(pane: RexPaneDescriptor): DiscoveredSession = DiscoveredSession(
        target = toSessionTarget(pane),
        manager = DiscoveryManager.REX,
        isAttached = pane.isAttached,
        observedAtMs = pane.observedAtMs,
        rexSessionId = safeMetadata(pane.sessionId, 128),
        rexSessionLabel = safeMetadata(pane.sessionLabel, 256),
    )

    fun parseListJson(raw: String): List<DiscoveredSession> {
        val root = SessionJson.parseOrNull(raw.trim()) ?: return emptyList()
        val rows = when (root) {
            is SessionJsonVal.Arr -> root.items
            is SessionJsonVal.Obj -> root.arr("panes")?.items
                ?: root.arr("targets")?.items
                ?: root.arr("sessions")?.items
                ?: emptyList()
            else -> emptyList()
        }
        val out = mutableListOf<DiscoveredSession>()
        val seen = HashSet<String>()
        for (item in rows) {
            val obj = item as? SessionJsonVal.Obj ?: continue
            val block = safeMetadata(obj.str("block") ?: obj.str("name") ?: obj.str("id"), 128) ?: continue
            val descriptor = RexPaneDescriptor(
                block = block,
                sessionId = obj.str("session_id") ?: obj.str("sessionId"),
                sessionLabel = obj.str("session_label") ?: obj.str("sessionLabel") ?: obj.str("label"),
                instanceId = obj.str("instance_id") ?: obj.str("instanceId"),
                socket = obj.str("socket"),
                displayName = obj.str("display_name") ?: obj.str("displayName"),
                directory = obj.str("cwd") ?: obj.str("directory"),
                isAttached = obj.bool("attached") ?: obj.bool("is_attached"),
                observedAtMs = obj.longVal("observed_ms") ?: obj.longVal("observedAtMs"),
            )
            val discovered = toDiscoveredSession(descriptor)
            if (seen.add(discovered.target.canonicalIdentity)) {
                out += discovered
            }
        }
        return out
    }
}

object RemoteSessionDiscovery {
    const val HOOK_SESSIONS_HEADER: String = "__SHINPHONY_HOOK_SESSIONS_V1__"
    const val AVAILABLE_MARKER: String = "__SHINPHONY_AVAILABLE__"
    const val FIELD_MARKER: String = "__SHINPHONY_FIELD__"
    const val TMUX_MARKER: String = "__SHINPHONY_REMOTE_TMUX__"
    const val TMUX_WINDOWS_MARKER: String = "__SHINPHONY_REMOTE_TMUX_WINDOWS__"
    const val TMUX_PANES_MARKER: String = "__SHINPHONY_PANES_V1__"
    const val ZELLIJ_MARKER: String = "__SHINPHONY_REMOTE_ZELLIJ__"
    const val SCREEN_MARKER: String = "__SHINPHONY_REMOTE_SCREEN__"
    const val BYOBU_MARKER: String = "__SHINPHONY_REMOTE_BYOBU__"

    private const val LOGIN_PATH_PREAMBLE =
        "PATH=\"\${PATH:-/usr/bin:/bin}:/opt/homebrew/bin:/usr/local/bin:/opt/local/bin\"; export PATH; "

    private val VALID_SHA256 = Regex("^[a-f0-9]{64}$")
    private val VALID_TMUX_SESSION_ID = Regex("^\\$[0-9]+$")
    private val VALID_HC_SESSION = Regex("^[A-Za-z0-9_.-]{1,64}$")
    private val VALID_HC_ADDRESS = Regex("^(?:[A-Za-z0-9][A-Za-z0-9._-]{0,63}/)?[A-Za-z0-9][A-Za-z0-9._-]{0,63}$")
    private val SCREEN_LINE_REGEX = Regex("^\\s*\\d+\\.([^\\s(]+)\\s+\\((Attached|Detached)", RegexOption.IGNORE_CASE)
    private val ANSI_REGEX = Regex("\u001B(?:\\[[0-?]*[ -/]*[@-~]|\\][^\u0007]*(?:\u0007|\u001B\\\\))")
    private val VALID_ACTIVITIES = setOf("working", "idle", "blocked", "done", "error")

    private val POSIX_HC_RESOLVE = """
        hc_bin=$(command -v hc 2>/dev/null)
        if [ -z "${'$'}hc_bin" ]; then
          for candidate in "${'$'}HOME/.local/bin/hc" "${'$'}HOME/.cargo/bin/hc"; do
            if [ -x "${'$'}candidate" ]; then hc_bin=${'$'}candidate; break; fi
          done
        fi
    """.trimIndent()

    private val WINDOWS_HC_RESOLVE = """
        ${'$'}hc = Get-Command hc -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        ${'$'}hcPath = if (${'$'}hc) { ${'$'}hc.Source } else { ${'$'}null }
        if (!${'$'}hcPath) {
          foreach (${'$'}candidate in @("${'$'}env:USERPROFILE\.local\bin\hc.exe", "${'$'}env:USERPROFILE\.cargo\bin\hc.exe")) {
            if (Test-Path -LiteralPath ${'$'}candidate -PathType Leaf) { ${'$'}hcPath = ${'$'}candidate; break }
          }
        }
    """.trimIndent()

    val posixCommand: String = LOGIN_PATH_PREAMBLE + """
        LC_ALL=C; export LC_ALL
        printf '$TMUX_MARKER\n'
        if command -v tmux >/dev/null 2>&1; then
          printf '$AVAILABLE_MARKER\n'
          tmux list-sessions -F '#{session_name}${FIELD_MARKER}#{session_attached}${FIELD_MARKER}#{session_windows}${FIELD_MARKER}#{session_id}${FIELD_MARKER}#{pid}${FIELD_MARKER}#{session_created}${FIELD_MARKER}#{pane_current_path}' 2>/dev/null || true
          printf '$TMUX_WINDOWS_MARKER\n'
          tmux list-windows -a -F '#{session_name}${FIELD_MARKER}#{window_index}${FIELD_MARKER}#{window_name}${FIELD_MARKER}#{window_active}${FIELD_MARKER}#{window_panes}' 2>/dev/null || true
          printf '$TMUX_PANES_MARKER\n'
          tmux list-panes -a -F '#{session_name}${FIELD_MARKER}#{window_index}${FIELD_MARKER}#{pane_index}${FIELD_MARKER}#{pane_current_command}${FIELD_MARKER}#{pane_current_path}${FIELD_MARKER}#{pane_active}${FIELD_MARKER}#{pane_dead}' 2>/dev/null || true
        fi
        printf '$ZELLIJ_MARKER\n'
        if command -v zellij >/dev/null 2>&1; then
          printf '$AVAILABLE_MARKER\n'
          zellij list-sessions 2>/dev/null || true
        fi
        printf '$SCREEN_MARKER\n'
        if command -v screen >/dev/null 2>&1; then
          printf '$AVAILABLE_MARKER\n'
          screen -ls 2>/dev/null || true
        fi
        printf '$BYOBU_MARKER\n'
        if command -v byobu >/dev/null 2>&1; then
          printf '$AVAILABLE_MARKER\n'
          byobu list-sessions -F '#{session_name}${FIELD_MARKER}#{session_attached}${FIELD_MARKER}#{session_windows}${FIELD_MARKER}#{session_id}${FIELD_MARKER}#{pid}${FIELD_MARKER}#{session_created}${FIELD_MARKER}#{pane_current_path}' 2>/dev/null || true
        fi
    """.trimIndent()

    fun hookFirstCommand(hookBinarySha256: String? = null): String {
        val hookProbe = if (hookBinarySha256 != null && VALID_SHA256.matches(hookBinarySha256)) {
            val root = "\$HOME/.shinphony-agent"
            val current = "$root/shinphony-hook-$hookBinarySha256"
            val legacy = "$root/agent-$hookBinarySha256"
            "shinphony_hook_bin=\"\"; " +
                "if [ -x \"$current\" ]; then shinphony_hook_bin=\"$current\"; " +
                "elif [ -x \"$legacy\" ]; then shinphony_hook_bin=\"$legacy\"; " +
                "elif command -v shinphony-hook >/dev/null 2>&1; then shinphony_hook_bin=\"shinphony-hook\"; fi; " +
                "if [ -n \"\$shinphony_hook_bin\" ]; then " +
                "shinphony_sessions=\$(\"\$shinphony_hook_bin\" sessions 2>/dev/null) && " +
                "case \"\$shinphony_sessions\" in $HOOK_SESSIONS_HEADER*) " +
                "printf '%s\\n' \"\$shinphony_sessions\"; exit 0;; esac; fi"
        } else {
            "if command -v shinphony-hook >/dev/null 2>&1; then " +
                "shinphony_sessions=\$(shinphony-hook sessions 2>/dev/null) && " +
                "case \"\$shinphony_sessions\" in $HOOK_SESSIONS_HEADER*) " +
                "printf '%s\\n' \"\$shinphony_sessions\"; exit 0;; esac; fi"
        }
        return "$LOGIN_PATH_PREAMBLE$hookProbe\n$posixCommand"
    }

    fun hcListCommand(
        windows: Boolean = false,
        session: String = "default",
        socket: String? = null,
    ): String {
        val safeSession = session.takeIf { VALID_HC_SESSION.matches(it) && it != "." && it != ".." } ?: "default"
        val safeSocket = socket?.takeIf { it.isNotBlank() && it.length <= 256 && !it.any { ch -> ch.code < 32 } }
        if (windows) {
            val socketPart = if (safeSocket != null) {
                "\$env:HC_SOCKET = ${RemoteShellPlatform.psQuote(safeSocket)}; "
            } else {
                ""
            }
            return RemoteShellPlatform.powerShellCommand(
                "$WINDOWS_HC_RESOLVE\n" +
                    socketPart +
                    "\$env:HC_SESSION = ${RemoteShellPlatform.psQuote(safeSession)}; " +
                    "if (!\$hcPath) { exit 127 }; " +
                    "& \$hcPath ls --json",
            )
        }
        val socketEnv = if (safeSocket != null) "HC_SOCKET=${RemoteShellPlatform.shQuote(safeSocket)} " else ""
        return "$LOGIN_PATH_PREAMBLE$POSIX_HC_RESOLVE\n" +
            "[ -n \"\$hc_bin\" ] || exit 127\n" +
            "HC_SESSION=${RemoteShellPlatform.shQuote(safeSession)} $socketEnv\"\$hc_bin\" ls --json"
    }

    fun rexListCommand(windows: Boolean = false): String {
        if (windows) {
            return RemoteShellPlatform.powerShellCommand(
                "\$rex = Get-Command rex -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1; " +
                    "if (!\$rex) { exit 127 }; & \$rex.Source list --json",
            )
        }
        return "$LOGIN_PATH_PREAMBLE" +
            "rex_bin=\$(command -v rex 2>/dev/null); [ -n \"\$rex_bin\" ] || exit 127; \"\$rex_bin\" list --json"
    }

    fun parsePosixOutput(output: String): PosixDiscoveryParseResult {
        val sessions = mutableListOf<DiscoveredSession>()
        val seenIds = HashSet<String>()
        val availableManagers = LinkedHashSet<DiscoveryManager>()
        val windowBySession = LinkedHashMap<String, LinkedHashMap<Int, TmuxWindowInfo>>()
        val panes = mutableListOf<TmuxPaneInfo>()

        var section = PosixSection.NONE
        for (rawLine in output.replace("\r", "").split('\n')) {
            val line = stripAnsi(rawLine).trim()
            if (line.isEmpty() || line == HOOK_SESSIONS_HEADER) continue
            when (line) {
                TMUX_MARKER -> {
                    section = PosixSection.TMUX
                    continue
                }
                TMUX_WINDOWS_MARKER -> {
                    section = PosixSection.TMUX_WINDOWS
                    continue
                }
                TMUX_PANES_MARKER -> {
                    section = PosixSection.TMUX_PANES
                    continue
                }
                ZELLIJ_MARKER -> {
                    section = PosixSection.ZELLIJ
                    continue
                }
                SCREEN_MARKER -> {
                    section = PosixSection.SCREEN
                    continue
                }
                BYOBU_MARKER -> {
                    section = PosixSection.BYOBU
                    continue
                }
                AVAILABLE_MARKER -> {
                    section.manager?.let { availableManagers.add(it) }
                    continue
                }
            }

            when (section) {
                PosixSection.TMUX -> {
                    val parsed = parseTmuxStyleLine(DiscoveryManager.TMUX, line) ?: continue
                    if (seenIds.add(parsed.target.canonicalIdentity)) sessions += parsed
                }
                PosixSection.TMUX_WINDOWS -> {
                    val window = parseTmuxWindowLine(line) ?: continue
                    val map = windowBySession.getOrPut(window.sessionName) { LinkedHashMap() }
                    map.putIfAbsent(window.index, window)
                }
                PosixSection.TMUX_PANES -> {
                    val pane = parseTmuxPaneLine(line) ?: continue
                    panes += pane
                }
                PosixSection.ZELLIJ -> {
                    val parsed = parseZellijLine(line) ?: continue
                    if (seenIds.add(parsed.target.canonicalIdentity)) sessions += parsed
                }
                PosixSection.SCREEN -> {
                    val parsed = parseScreenLine(line, DiscoveryManager.SCREEN) ?: continue
                    if (seenIds.add(parsed.target.canonicalIdentity)) sessions += parsed
                }
                PosixSection.BYOBU -> {
                    val parsed = parseTmuxStyleLine(DiscoveryManager.BYOBU, line)
                        ?: parseScreenLine(line, DiscoveryManager.BYOBU)
                        ?: continue
                    if (seenIds.add(parsed.target.canonicalIdentity)) sessions += parsed
                }
                PosixSection.NONE -> Unit
            }
        }

        val tmuxWindows = buildList {
            for ((sessionName, windows) in windowBySession) {
                for (window in windows.values) {
                    val windowPanes = panes
                        .filter { it.sessionName == sessionName && it.windowIndex == window.index }
                        .sortedBy { it.index }
                    add(window.copy(panes = windowPanes))
                }
            }
        }.sortedWith(compareBy<TmuxWindowInfo> { it.sessionName }.thenBy { it.index })

        val sortedSessions = sessions.sortedWith(
            compareBy<DiscoveredSession> { it.manager.ordinal }
                .thenBy { it.target.name.lowercase() },
        )

        return PosixDiscoveryParseResult(
            sessions = sortedSessions,
            tmuxWindows = tmuxWindows,
            availableManagers = availableManagers,
        )
    }

    fun parseHcListJson(
        raw: String,
        coreId: String? = null,
        session: String = "default",
        socket: String? = null,
    ): List<DiscoveredSession> {
        val trimmed = raw.trim()
        if (trimmed.isEmpty()) return emptyList()
        val parsed = SessionJson.parseOrNull(trimmed) ?: return emptyList()
        val rootObj = parsed as? SessionJsonVal.Obj
        val resolvedCoreId = rootObj?.obj("core")?.str("id")
            ?: rootObj?.str("core_id")
            ?: rootObj?.str("coreId")
            ?: coreId
        val rows = when (parsed) {
            is SessionJsonVal.Arr -> parsed.items
            is SessionJsonVal.Obj -> parsed.arr("terminals")?.items ?: emptyList()
            else -> emptyList()
        }
        if (rows.size > MAX_HC_ROWS) return emptyList()

        val result = mutableListOf<DiscoveredSession>()
        val seen = HashSet<String>()
        for (element in rows) {
            val row = element as? SessionJsonVal.Obj ?: continue
            val discovered = parseHcRow(
                row = row,
                defaultCoreId = resolvedCoreId,
                defaultSession = session,
                defaultSocket = socket,
            ) ?: continue
            if (seen.add(discovered.target.canonicalIdentity)) {
                result += discovered
            }
        }
        return result.sortedBy { it.target.name }
    }

    suspend fun discoverServer(
        session: SshSession,
        serverId: String,
        knownPlatform: ServerPlatform? = null,
        hookBinarySha256: String? = null,
        hcSession: String = "default",
        hcSocket: String? = null,
    ): RemoteDiscoveryResult {
        val warnings = mutableListOf<String>()
        val detection = RemoteShellPlatform.detect(session, knownPlatform = knownPlatform)
        val caps = detection.capabilities

        val allSessions = mutableListOf<DiscoveredSession>()
        val seenIds = HashSet<String>()
        val availableManagers = LinkedHashSet<DiscoveryManager>()
        var tmuxWindows: List<TmuxWindowInfo> = emptyList()

        suspend fun safeExec(label: String, command: String): String? = try {
            val exec = session.exec(command)
            if (exec.exitCode == 0) {
                exec.stdoutText
            } else {
                null
            }
        } catch (e: CancellationException) {
            throw e
        } catch (t: Throwable) {
            warnings += "$label discovery failed: ${t.message ?: t::class.simpleName}"
            null
        }

        if (caps.supportsPosix && !caps.usesPowerShell) {
            val posixOut = safeExec("posix", hookFirstCommand(hookBinarySha256))
            if (posixOut != null) {
                val parsedPosix = parsePosixOutput(posixOut)
                availableManagers.addAll(parsedPosix.availableManagers)
                tmuxWindows = parsedPosix.tmuxWindows
                for (item in parsedPosix.sessions) {
                    if (seenIds.add(item.target.canonicalIdentity)) allSessions += item
                }
            }
            val hcOut = safeExec("hc", hcListCommand(windows = false, session = hcSession, socket = hcSocket))
            if (hcOut != null) {
                val hcSessions = parseHcListJson(hcOut, session = hcSession, socket = hcSocket)
                availableManagers.add(DiscoveryManager.HC)
                for (item in hcSessions) {
                    if (seenIds.add(item.target.canonicalIdentity)) allSessions += item
                }
            }
            val rexOut = safeExec("rex", rexListCommand(windows = false))
            if (rexOut != null) {
                val rexSessions = RexSessionTargetAdapter.parseListJson(rexOut)
                if (rexSessions.isNotEmpty()) {
                    availableManagers.add(DiscoveryManager.REX)
                    for (item in rexSessions) {
                        if (seenIds.add(item.target.canonicalIdentity)) allSessions += item
                    }
                }
            }
        } else if (caps.usesPowerShell) {
            val hcOut = safeExec("hc-windows", hcListCommand(windows = true, session = hcSession, socket = hcSocket))
            if (hcOut != null) {
                val hcSessions = parseHcListJson(hcOut, session = hcSession, socket = hcSocket)
                availableManagers.add(DiscoveryManager.HC)
                for (item in hcSessions) {
                    if (seenIds.add(item.target.canonicalIdentity)) allSessions += item
                }
            }
            val rexOut = safeExec("rex-windows", rexListCommand(windows = true))
            if (rexOut != null) {
                val rexSessions = RexSessionTargetAdapter.parseListJson(rexOut)
                if (rexSessions.isNotEmpty()) {
                    availableManagers.add(DiscoveryManager.REX)
                    for (item in rexSessions) {
                        if (seenIds.add(item.target.canonicalIdentity)) allSessions += item
                    }
                }
            }
        }

        return RemoteDiscoveryResult(
            serverId = serverId,
            platform = caps.platform,
            capabilities = caps,
            targets = allSessions.map { it.target },
            sessions = allSessions,
            tmuxWindows = tmuxWindows,
            availableManagers = availableManagers,
            warnings = warnings,
        )
    }

    private fun parseHcRow(
        row: SessionJsonVal.Obj,
        defaultCoreId: String?,
        defaultSession: String,
        defaultSocket: String?,
    ): DiscoveredSession? {
        val address = row.str("address")?.trim()?.takeIf { VALID_HC_ADDRESS.matches(it) } ?: return null
        val rowState = safeMetadata(row.str("state"), 32) ?: "live"
        if (rowState != "live" && rowState != "finished") return null

        val labels = row.obj("labels")
        val foreground = row.obj("foreground")
        val statusObj = row.obj("status")
        val statusStr = row.str("status")?.trim()

        val hcNameKnown = row.fields.containsKey("name")
        val hcName = safeMetadata(row.str("name"), 256)
        val whereRaw = safeMetadata(row.str("where") ?: labels?.str("where"), 256)
        val hcSpace = safeMetadata(row.str("space"), 256) ?: parseWhereSpace(whereRaw)
        val hcSocket = safeMetadata(row.str("socket"), 256) ?: defaultSocket
        val hcCoreId = safeMetadata(row.str("core_id") ?: row.str("coreId"), 128) ?: defaultCoreId
        val createdMs = row.longVal("created_ms") ?: row.longVal("createdMs")
        val directory = safePath(foreground?.str("cwd")) ?: safePath(row.str("cwd"))

        // Keep auto-generated window/status title strictly in hcTitle (NEVER in hcName).
        val statusTitle = cleanedLine(statusObj?.str("title"), 256)
        val rowTitle = cleanedLine(row.str("title"), 256)
        val hcTitle = statusTitle ?: rowTitle

        val rawActivity = when {
            rowState == "finished" -> null
            statusObj != null -> statusObj.str("state")?.trim()
            else -> statusStr
        }
        val activity = rawActivity?.takeIf { it in VALID_ACTIVITIES }

        val agent = normalizeAppLabel(statusObj?.str("app") ?: row.str("agent") ?: foreground?.str("name"))
        val message = cleanedLine(statusObj?.str("msg"), 256)

        val rawParent = safeMetadata(row.str("parent"), 128)
        val parent = rawParent?.takeIf { VALID_HC_ADDRESS.matches(it) }

        val pinnedVal = labels?.fields?.get("herdr.pinned")
        val hcPinned = (pinnedVal as? SessionJsonVal.Str)?.value == "1" ||
            (pinnedVal as? SessionJsonVal.IntNum)?.value == 1L ||
            row.bool("pinned") == true

        val statusMs = row.longVal("status_ms")
        val finishedMs = row.longVal("finished_ms")
        val observedAtMs = if (rowState == "finished") {
            finishedMs ?: statusMs ?: createdMs
        } else {
            statusMs ?: createdMs
        }

        val turn = row.intVal("turn")
        val seenTurn = labels?.intVal("herdr.seen") ?: labels?.str("herdr.seen")?.trim()?.toIntOrNull()
        val exitCode = row.intVal("exit_code")
        val reason = if (rowState == "finished") safeMetadata(row.str("reason"), 64) else null

        val identity = if (hcSocket != null || hcCoreId != null || createdMs != null) {
            SessionTarget.hcIdentity(
                hcSession = defaultSession,
                hcSocket = hcSocket,
                hcCoreId = hcCoreId,
                name = address,
                hcCreatedMs = createdMs,
            )
        } else {
            "hc:$address"
        }

        val target = SessionTarget(
            provider = SessionProvider.HC,
            identity = identity,
            name = address,
            directory = directory,
            hcName = hcName,
            hcSpace = hcSpace,
            hcSocket = hcSocket,
            hcCoreId = hcCoreId,
            hcCreatedMs = createdMs,
            hcTitle = hcTitle,
            hcSession = defaultSession,
        )

        return DiscoveredSession(
            target = target,
            manager = DiscoveryManager.HC,
            agent = agent,
            activity = activity,
            message = message,
            observedAtMs = observedAtMs,
            hcParent = parent,
            hcPinned = hcPinned,
            hcState = rowState,
            hcExitCode = exitCode,
            hcReason = reason,
            hcNameKnown = hcNameKnown,
            hcTurn = turn,
            hcSeenTurn = seenTurn,
        )
    }

    private fun parseTmuxStyleLine(manager: DiscoveryManager, line: String): DiscoveredSession? {
        val fields = line.split(FIELD_MARKER)
        if (fields.size != 3 && fields.size < 6) return null
        val name = fields[0].trim()
        if (name.isEmpty()) return null
        val attached = (fields[1].trim().toIntOrNull() ?: 0) > 0
        val windowCount = fields[2].trim().toIntOrNull()
        val sessionId = fields.getOrNull(3)?.trim()?.takeIf { VALID_TMUX_SESSION_ID.matches(it) }
        val serverPid = fields.getOrNull(4)?.trim()?.toIntOrNull()
        val sessionCreated = fields.getOrNull(5)?.trim()?.toLongOrNull()
        val directory = if (fields.size >= 7) {
            safePath(fields.subList(6, fields.size).joinToString(FIELD_MARKER))
        } else {
            null
        }
        val identity = if (manager == DiscoveryManager.TMUX && serverPid != null && sessionId != null) {
            SessionTarget.tmuxIdentity(serverPid, sessionId, sessionCreated)
        } else {
            "${manager.rawValue}:$name"
        }
        val target = SessionTarget(
            provider = manager.provider,
            identity = identity,
            name = name,
            directory = directory,
            tmuxServerPid = serverPid,
            tmuxSessionId = sessionId,
            tmuxSessionCreated = sessionCreated,
        )
        return DiscoveredSession(
            target = target,
            manager = manager,
            isAttached = attached,
            windowCount = windowCount,
        )
    }

    private fun parseTmuxWindowLine(line: String): TmuxWindowInfo? {
        val fields = line.split(FIELD_MARKER)
        if (fields.size < 5) return null
        val sessionName = fields[0].trim()
        val index = fields[1].trim().toIntOrNull() ?: return null
        if (sessionName.isEmpty()) return null
        val name = fields[2].trim()
        val active = fields[3].trim() == "1"
        val paneCount = fields[4].trim().toIntOrNull() ?: 1
        return TmuxWindowInfo(
            sessionName = sessionName,
            index = index,
            name = name,
            active = active,
            paneCount = paneCount,
        )
    }

    private fun parseTmuxPaneLine(line: String): TmuxPaneInfo? {
        val fields = line.split(FIELD_MARKER)
        if (fields.size < 6) return null
        val sessionName = fields[0].trim()
        val windowIndex = fields[1].trim().toIntOrNull() ?: return null
        val index = fields[2].trim().toIntOrNull() ?: return null
        if (sessionName.isEmpty()) return null
        val command = fields[3].trim().takeIf { it.isNotEmpty() }
        val directory = safePath(fields[4])
        val active = fields[5].trim() == "1"
        return TmuxPaneInfo(
            sessionName = sessionName,
            windowIndex = windowIndex,
            index = index,
            command = command,
            directory = directory,
            active = active,
        )
    }

    private fun parseZellijLine(line: String): DiscoveredSession? {
        val upper = line.uppercase()
        if (upper.contains("EXITED") || upper.startsWith("NO ACTIVE") || upper.startsWith("NO SESSION")) {
            return null
        }
        val name = line.split(Regex("\\s+")).firstOrNull()?.trim().orEmpty()
        if (name.isEmpty()) return null
        val attached = if (upper.contains("CURRENT") || upper.contains("ATTACHED")) true else null
        val target = SessionTarget(
            provider = SessionProvider.SSH,
            identity = "zellij:$name",
            name = name,
        )
        return DiscoveredSession(
            target = target,
            manager = DiscoveryManager.ZELLIJ,
            isAttached = attached,
        )
    }

    private fun parseScreenLine(line: String, manager: DiscoveryManager): DiscoveredSession? {
        val match = SCREEN_LINE_REGEX.find(line) ?: return null
        val name = match.groupValues[1].trim()
        if (name.isEmpty()) return null
        val attached = match.groupValues[2].equals("attached", ignoreCase = true)
        val target = SessionTarget(
            provider = manager.provider,
            identity = "${manager.rawValue}:$name",
            name = name,
        )
        return DiscoveredSession(
            target = target,
            manager = manager,
            isAttached = attached,
        )
    }

    private fun stripAnsi(value: String): String = ANSI_REGEX.replace(value, "")

    private fun parseWhereSpace(whereValue: String?): String? {
        if (whereValue.isNullOrBlank()) return null
        val sep = whereValue.lastIndexOf(" / ")
        return if (sep > 0) {
            safeMetadata(whereValue.substring(0, sep), 256)
        } else {
            safeMetadata(whereValue, 256)
        }
    }

    private fun normalizeAppLabel(raw: String?): String? {
        val cleaned = safeMetadata(raw, 128) ?: return null
        return when (cleaned.lowercase()) {
            "claude-code", "claude" -> "Claude Code"
            else -> cleaned
        }
    }

    private enum class PosixSection(val manager: DiscoveryManager?) {
        NONE(null),
        TMUX(DiscoveryManager.TMUX),
        TMUX_WINDOWS(DiscoveryManager.TMUX),
        TMUX_PANES(DiscoveryManager.TMUX),
        ZELLIJ(DiscoveryManager.ZELLIJ),
        SCREEN(DiscoveryManager.SCREEN),
        BYOBU(DiscoveryManager.BYOBU),
    }

    private const val MAX_HC_ROWS: Int = 10_000
}

internal fun safeMetadata(raw: String?, max: Int = 256): String? {
    if (raw == null) return null
    val trimmed = raw.trim()
    if (trimmed.isEmpty() || trimmed.length > max) return null
    for (ch in trimmed) {
        if (ch.code < 32 || ch.code == 127) return null
    }
    return trimmed
}

internal fun cleanedLine(raw: String?, max: Int = 256): String? {
    if (raw == null) return null
    val sb = StringBuilder(raw.length)
    for (ch in raw) {
        sb.append(if (ch.code < 32 || ch.code == 127) ' ' else ch)
    }
    val trimmed = sb.toString().trim()
    if (trimmed.isEmpty()) return null
    return trimmed.take(max).trim().ifEmpty { null }
}

internal fun safePath(raw: String?): String? = safeMetadata(raw, max = 1024)
