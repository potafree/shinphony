package net.potafree.shinphony.core.models.server

import java.util.Base64
import java.util.UUID

data class OpenSshJumpHost(
    val host: String,
    val port: Int = 22,
    val username: String? = null,
) {
    fun normalized(): OpenSshJumpHost = copy(
        host = host.trim(),
        port = port.coerceIn(1, 65535),
        username = username?.trim()?.ifEmpty { null },
    )

    val displayAddress: String
        get() {
            val normalized = normalized()
            val userPrefix = normalized.username?.let { "$it@" }.orEmpty()
            val host = normalized.host
            val formatted = if (':' in host && !host.startsWith("[")) "[$host]" else host
            return if (normalized.port == 22) "$userPrefix$formatted" else "$userPrefix$formatted:${normalized.port}"
        }
}

data class OpenSshParsedHost(
    val name: String,
    val host: String,
    val username: String,
    val port: Int = 22,
    val identityFiles: List<String> = emptyList(),
    val workspacePath: String? = null,
    val jumpChain: List<OpenSshJumpHost> = emptyList(),
    val proxyCommand: String? = null,
) {
    val identityFile: String? get() = identityFiles.firstOrNull()
    val usesIdentityFile: Boolean get() = identityFiles.isNotEmpty()

    /** The importer must link a managed key separately; desktop paths are not Android key IDs. */
    fun toServerProfile(id: String = UUID.randomUUID().toString()): ServerProfile = ServerProfile(
        id = id,
        name = name,
        host = host,
        username = username,
        port = port,
        authMethod = if (usesIdentityFile) SshAuthMethod.PRIVATE_KEY else SshAuthMethod.PASSWORD,
        workspacePath = workspacePath,
        jumpChain = jumpChain.mapIndexed { index, jump ->
            SshJumpHost(id = "$id-jump-$index", host = jump.host, port = jump.port, username = jump.username)
        },
    ).normalized()
}

object OpenSshConfigParser {
    const val MAX_INPUT_BYTES = 256 * 1024

    fun isWithinInputLimit(text: String): Boolean =
        text.length <= MAX_INPUT_BYTES && text.toByteArray(Charsets.UTF_8).size <= MAX_INPUT_BYTES

    fun duplicateAliases(hosts: List<OpenSshParsedHost>, existing: List<ServerProfile>): Set<String> {
        val saved = existing.mapTo(hashSetOf()) { it.name.trim().lowercase() }
        return hosts.mapNotNull { host -> host.name.takeIf { it.trim().lowercase() in saved } }.toSet()
    }
    fun parse(text: String, defaultUsername: String? = null): List<OpenSshParsedHost> {
        if (!isWithinInputLimit(text)) return emptyList()
        val localUser = defaultUsername ?: (System.getenv("USER") ?: System.getenv("USERNAME") ?: "").trim()
        val defaults = Draft()
        val aliases = linkedMapOf<String, Pair<String, Draft>>()
        var current = listOf(defaults)

        for (line in text.lineSequence()) {
            val tokens = parseTokens(line)
            if (tokens.isEmpty()) continue
            val (rawKey, valueTokens) = splitKeywordValue(tokens)
            val key = rawKey.lowercase()
            if (key == "host") {
                current = if (valueTokens == listOf("*")) {
                    listOf(defaults)
                } else {
                    valueTokens.filter { alias ->
                        alias.isNotBlank() && alias.none { it == '*' || it == '?' || it == '!' }
                    }.map { alias -> aliases.getOrPut(alias.lowercase()) { alias to Draft() }.second }.distinct()
                }
                continue
            }
            // Match blocks depend on external context; never apply them to a concrete imported alias.
            if (key == "match") {
                current = emptyList()
                continue
            }
            val value = valueTokens.joinToString(" ").trim()
            for (draft in current) {
                when (key) {
                    "hostname" -> if (draft.host == null) draft.host = value
                    "user" -> if (draft.username == null) draft.username = value
                    "port" -> if (draft.port == null) draft.port = value.toIntOrNull()
                    "identityfile" -> if (value.isNotEmpty() && !value.equals("none", true)) draft.identityFiles.add(value)
                    "proxyjump" -> if (draft.jumpChain == null) draft.jumpChain = parseProxyJump(value)
                    "proxycommand" -> if (draft.proxyCommand == null) {
                        val (_, commandTokens) = splitKeywordValue(parseTokens(line, preserveQuotes = true))
                        draft.proxyCommand = commandTokens.joinToString(" ").trim()
                    }
                    "remotecommand" -> if (draft.workspacePath == null) draft.workspacePath = workspacePathFromRemoteCommand(valueTokens)
                }
            }
        }
        return aliases.values.mapNotNull { (alias, draft) ->
            val host = draft.host ?: defaults.host ?: alias
            val username = draft.username ?: defaults.username ?: localUser
            val port = draft.port ?: defaults.port ?: 22
            if (host.isBlank() || username.isBlank() || port !in 1..65535) return@mapNotNull null
            OpenSshParsedHost(
                name = alias,
                host = host,
                username = username,
                port = port,
                identityFiles = (draft.identityFiles + defaults.identityFiles).distinct(),
                workspacePath = draft.workspacePath ?: defaults.workspacePath,
                jumpChain = (draft.jumpChain ?: defaults.jumpChain.orEmpty()).map { it.normalized() },
                proxyCommand = (draft.proxyCommand ?: defaults.proxyCommand)?.takeUnless { it.isBlank() || it.equals("none", true) },
            )
        }
    }

    private class Draft {
        var host: String? = null
        var username: String? = null
        var port: Int? = null
        val identityFiles = linkedSetOf<String>()
        var workspacePath: String? = null
        var jumpChain: List<OpenSshJumpHost>? = null
        var proxyCommand: String? = null
    }

    fun parseProxyJump(value: String): List<OpenSshJumpHost> {
        if (value.isBlank() || value.trim().equals("none", true)) return emptyList()
        return value.split(',').mapNotNull { parseJump(it) }
    }

    fun formatProxyJump(jumpChain: List<OpenSshJumpHost>): String =
        jumpChain.joinToString(", ") { it.displayAddress }

    private fun parseJump(value: String): OpenSshJumpHost? {
        val trimmed = value.trim()
        val separator = trimmed.lastIndexOf('@')
        val username = if (separator > 0) trimmed.substring(0, separator).trim().ifEmpty { null } else null
        val hostPort = if (separator > 0) trimmed.substring(separator + 1) else trimmed
        val (host, port) = parseJumpHostPort(hostPort)
        if (host.isBlank()) return null
        return OpenSshJumpHost(host, port, username)
    }

    private fun parseJumpHostPort(value: String): Pair<String, Int> {
        val trimmed = value.trim()
        if (trimmed.startsWith("[")) {
            val closing = trimmed.indexOf(']')
            if (closing > 0) {
                val suffix = trimmed.substring(closing + 1)
                val port = if (suffix.startsWith(":")) suffix.drop(1).toIntOrNull() ?: 22 else 22
                return trimmed.substring(1, closing) to port
            }
        }
        if (trimmed.count { it == ':' } == 1) {
            val port = trimmed.substringAfterLast(':').toIntOrNull()
            if (port != null) return trimmed.substringBeforeLast(':') to port
        }
        return trimmed to 22
    }

    internal fun parseTokens(rawLine: String, preserveQuotes: Boolean = false): List<String> {
        val line = rawLine.trim()
        val tokens = mutableListOf<String>()
        val buffer = StringBuilder()
        var tokenStarted = false
        var quote: Char? = null
        var index = 0
        fun flush() {
            if (!tokenStarted) return
            tokens.add(buffer.toString())
            buffer.clear()
            tokenStarted = false
        }
        while (index < line.length) {
            val char = line[index++]
            if (quote != null) {
                if (char == quote) {
                    if (preserveQuotes) buffer.append(char)
                    quote = null
                } else if (quote == '"' && char == '\\' && index < line.length &&
                    line[index] in listOf('"', '\\', '$', '`')
                ) {
                    if (preserveQuotes) buffer.append(char)
                    buffer.append(line[index++])
                } else {
                    buffer.append(char)
                }
                continue
            }
            when {
                char == '#' && !tokenStarted -> break
                char.isWhitespace() -> flush()
                char == '"' || char == '\'' -> {
                    quote = char
                    if (preserveQuotes) buffer.append(char)
                    tokenStarted = true
                }
                else -> {
                    buffer.append(char)
                    tokenStarted = true
                }
            }
        }
        flush()
        return tokens
    }

    private fun splitKeywordValue(tokens: List<String>): Pair<String, List<String>> {
        val first = tokens.first()
        val equals = first.indexOf('=')
        val rest = tokens.drop(1)
        if (equals > 0) {
            val value = first.substring(equals + 1)
            return first.substring(0, equals) to (listOf(value).filter { it.isNotEmpty() } + rest)
        }
        if (rest.firstOrNull()?.startsWith("=") == true) {
            val value = rest.first().drop(1)
            return first to (listOf(value).filter { it.isNotEmpty() } + rest.drop(1))
        }
        return first to rest
    }

    private fun workspacePathFromRemoteCommand(tokens: List<String>): String? {
        if (tokens.firstOrNull()?.equals("cd", true) == true) {
            val path = tokens.drop(1).dropWhile { it == "--" || it.equals("/d", true) }
            return takeCommandPath(path)
        }
        val executable = tokens.firstOrNull()?.lowercase()
        if (executable in setOf("powershell", "powershell.exe", "pwsh", "pwsh.exe")) {
            val encodedIndex = tokens.indexOfFirst { it.lowercase() in setOf("-encodedcommand", "-enc", "-e") }
            if (encodedIndex >= 0) {
                val encoded = tokens.getOrNull(encodedIndex + 1)
                val decoded = encoded?.let {
                    runCatching { String(Base64.getDecoder().decode(it), Charsets.UTF_16LE) }.getOrNull()
                }
                decoded?.let { workspacePathFromPowerShell(parseTokens(it)) }?.let { return it }
            }
            val commandIndex = tokens.indexOfFirst { it.lowercase() in setOf("-command", "-c") }
            if (commandIndex < 0) return null
            return workspacePathFromPowerShell(parseTokens(tokens.drop(commandIndex + 1).joinToString(" ")))
        }
        return workspacePathFromPowerShell(tokens)
    }

    private fun workspacePathFromPowerShell(tokens: List<String>): String? {
        if (tokens.firstOrNull()?.lowercase() !in setOf("set-location", "sl")) return null
        return takeCommandPath(tokens.drop(1).dropWhile { it.startsWith("-") })
    }

    private fun takeCommandPath(tokens: List<String>): String? {
        val selected = mutableListOf<String>()
        for (token in tokens) {
            if (token in setOf("&&", "||", ";")) break
            if (token.endsWith(";")) {
                selected.add(token.dropLast(1))
                break
            }
            selected.add(token)
        }
        return selected.joinToString(" ").trim().ifEmpty { null }
    }

    fun resolveLocalIdentityFilePath(
        path: String,
        environment: Map<String, String>,
        isWindows: Boolean,
        host: String? = null,
        port: Int? = null,
        username: String? = null,
        hostAlias: String? = null,
    ): String {
        val trimmed = path.trim().let {
            if (it.length >= 2 && it.first() == it.last() && it.first() in listOf('"', '\'')) it.drop(1).dropLast(1) else it
        }
        val home = homeDirectory(environment, isWindows)
        val localUser = (environment["USER"] ?: environment["USERNAME"])?.trim()?.ifEmpty { null }
        val replacements = mapOf('%' to "%", 'h' to host, 'n' to (hostAlias ?: host), 'p' to port?.toString(),
            'r' to username, 'u' to localUser, 'd' to home)
        val expanded = buildString {
            var index = 0
            while (index < trimmed.length) {
                val char = trimmed[index++]
                if (char == '%' && index < trimmed.length) {
                    val token = trimmed[index++]
                    append(replacements[token] ?: "%$token")
                } else {
                    append(char)
                }
            }
        }
        if (home == null) return expanded
        if (expanded == "~") return home
        for (prefix in listOf("~", "${'$'}{HOME}", "${'$'}HOME")) {
            if (expanded.startsWith("$prefix/") || expanded.startsWith("$prefix\\")) {
                return joinHome(home, expanded.drop(prefix.length + 1), isWindows)
            }
        }
        if (isWindows) {
            val profile = environment["USERPROFILE"]?.trim()?.ifEmpty { null }
            val prefix = "%USERPROFILE%"
            if (profile != null && expanded.startsWith(prefix, true)) {
                val rest = expanded.drop(prefix.length)
                if (rest.isEmpty()) return profile
                if (rest.startsWith("/") || rest.startsWith("\\")) return joinHome(profile, rest.drop(1), true)
            }
        }
        return expanded
    }

    private fun homeDirectory(environment: Map<String, String>, isWindows: Boolean): String? {
        if (isWindows) {
            environment["USERPROFILE"]?.trim()?.ifEmpty { null }?.let { return it }
            val drive = environment["HOMEDRIVE"]?.trim().orEmpty()
            val path = environment["HOMEPATH"]?.trim().orEmpty()
            if (drive.isNotEmpty() && path.isNotEmpty()) return drive + path
        }
        return environment["HOME"]?.trim()?.ifEmpty { null }
    }

    private fun joinHome(home: String, relative: String, isWindows: Boolean): String {
        if (relative.isEmpty()) return home
        return home.trimEnd('/', '\\') + (if (isWindows) "\\" else "/") + relative
    }
}
