package net.potafree.shinphony.core.models.session

enum class SessionProvider(val rawValue: String) {
    HC("hc"),
    TMUX("tmux"),
    REX("rex"),
    SSH("ssh"),
    ;

    companion object {
        fun byName(raw: String?): SessionProvider? =
            raw?.trim()?.let { value -> entries.firstOrNull { it.rawValue.equals(value, ignoreCase = true) } }
    }
}

data class SessionTarget(
    val provider: SessionProvider,
    val identity: String,
    val name: String,
    val directory: String? = null,
    val hcName: String? = null,
    val hcSpace: String? = null,
    val hcSocket: String? = null,
    val hcCoreId: String? = null,
    val hcCreatedMs: Long? = null,
    val hcTitle: String? = null,
    val hcSession: String = "default",
    val tmuxServerPid: Int? = null,
    val tmuxSessionId: String? = null,
    val tmuxSessionCreated: Long? = null,
) {
    val canonicalIdentity: String
        get() {
            if (identity.isNotBlank()) return identity
            return when (provider) {
                SessionProvider.HC -> hcIdentity(
                    hcSession = hcSession,
                    hcSocket = hcSocket,
                    hcCoreId = hcCoreId,
                    name = name,
                    hcCreatedMs = hcCreatedMs,
                )
                SessionProvider.TMUX -> {
                    if (tmuxServerPid != null && tmuxSessionId != null) {
                        tmuxIdentity(tmuxServerPid, tmuxSessionId, tmuxSessionCreated)
                    } else {
                        "tmux:$name"
                    }
                }
                SessionProvider.REX -> "rex:$name"
                SessionProvider.SSH -> "ssh:$name"
            }
        }

    companion object {
        fun hcIdentity(
            hcSession: String = "default",
            hcSocket: String? = null,
            hcCoreId: String? = null,
            name: String,
            hcCreatedMs: Long? = null,
        ): String = buildString {
            append("hc:[")
            append(encodeJsonString(hcSession))
            append(',')
            append(hcSocket?.let(::encodeJsonString) ?: "null")
            append(',')
            append(hcCoreId?.let(::encodeJsonString) ?: "null")
            append(',')
            append(encodeJsonString(name))
            append(',')
            append(hcCreatedMs?.toString() ?: "null")
            append(']')
        }

        fun tmuxIdentity(
            serverPid: Int,
            sessionId: String,
            sessionCreated: Long? = null,
        ): String = buildString {
            append("tmux:[")
            append(serverPid)
            append(',')
            append(encodeJsonString(sessionId))
            append(',')
            append(sessionCreated?.toString() ?: "null")
            append(']')
        }
    }
}

data class OpenSessionRecord(
    val id: String,
    val serverId: String,
    val title: String,
    val target: SessionTarget? = null,
    val hasCustomTitle: Boolean = false,
    val lastOpenedAtIso: String? = null,
    val showOnHome: Boolean = true,
)

enum class HomePinSource(val rawValue: String) {
    HOST_HC("hostHC"),
    LOCAL("local"),
    ;

    companion object {
        fun byName(raw: String?): HomePinSource =
            raw?.trim()?.let { value -> entries.firstOrNull { it.rawValue == value } } ?: LOCAL
    }
}

data class HomePinRecord(
    val serverId: String,
    val targetIdentity: String,
    val source: HomePinSource = HomePinSource.LOCAL,
    val rank: Int = 0,
    val shortTitle: String = "",
    val lastConfirmedAtIso: String? = null,
) {
    val canonicalKey: String
        get() = "target:$serverId/$targetIdentity"
}

data class SessionCustomTitleRecord(
    val serverId: String,
    val targetKey: String,
    val title: String,
)

object SessionTitleSanitizer {
    const val MAX_LENGTH: Int = 120

    fun sanitize(raw: String?): String? {
        if (raw == null) return null
        val sb = StringBuilder(raw.length)
        var i = 0
        while (i < raw.length) {
            val cp = raw.codePointAt(i)
            val charCount = Character.charCount(cp)
            val isDisallowed = cp < 32 ||
                cp == 127 ||
                cp in 0x202A..0x202E ||
                cp in 0x2066..0x2069
            if (!isDisallowed) {
                sb.appendCodePoint(cp)
            }
            i += charCount
        }
        val trimmed = sb.toString().trim()
        if (trimmed.isEmpty()) return null
        val bounded = trimmed.take(MAX_LENGTH).trim()
        return bounded.ifEmpty { null }
    }

    fun targetKey(target: SessionTarget): String = target.canonicalIdentity

    fun customTitle(target: SessionTarget, serverMap: Map<String, String>): String? {
        val exact = targetKey(target)
        serverMap[exact]?.let { return it }
        val fallbackKey = matchingPartialKeys(target, serverMap.keys).sorted().firstOrNull() ?: return null
        return serverMap[fallbackKey]
    }

    fun matchingPartialKeys(target: SessionTarget, keys: Iterable<String>): List<String> {
        val exact = targetKey(target)
        return keys.filter { it != exact && matchesPartialKey(it, target) }
    }

    fun matchesPartialKey(key: String, target: SessionTarget): Boolean = when (target.provider) {
        SessionProvider.TMUX -> matchesTmuxPartialKey(key, target)
        SessionProvider.HC -> matchesHcPartialKey(key, target)
        else -> false
    }

    private fun matchesTmuxPartialKey(key: String, target: SessionTarget): Boolean {
        if (key == "tmux:${target.name}") return true
        val sid = target.tmuxSessionId ?: return false
        val pid = target.tmuxServerPid ?: return false
        if (!key.startsWith("tmux:[")) return false
        val array = parseFlatJsonArray(key.removePrefix("tmux:")) ?: return false
        if (array.size != 3) return false
        val storedPid = (array[0] as? Long)?.toInt() ?: return false
        val storedSid = array[1] as? String ?: return false
        if (storedPid != pid || storedSid != sid) return false
        val storedCreated = array[2] as? Long
        val targetCreated = target.tmuxSessionCreated
        return if (storedCreated != null && targetCreated != null) {
            storedCreated == targetCreated
        } else {
            storedCreated == null || targetCreated == null
        }
    }

    private fun matchesHcPartialKey(key: String, target: SessionTarget): Boolean {
        if (key == "hc:${target.name}") return true
        if (!key.startsWith("hc:[")) return false
        val array = parseFlatJsonArray(key.removePrefix("hc:")) ?: return false
        if (array.size != 5) return false
        val storedSession = array[0] as? String ?: return false
        val storedName = array[3] as? String ?: return false
        if (storedSession != target.hcSession || storedName != target.name) return false
        val storedSocket = array[1] as? String
        val storedCore = array[2] as? String
        val storedCreated = array[4] as? Long
        if (storedSocket != null && target.hcSocket != null && storedSocket != target.hcSocket) return false
        if (storedCore != null && target.hcCoreId != null && storedCore != target.hcCoreId) return false
        if (storedCreated != null && target.hcCreatedMs != null && storedCreated != target.hcCreatedMs) return false
        val storedPartial = storedSocket == null || storedCore == null || storedCreated == null
        val targetPartial = target.hcSocket == null || target.hcCoreId == null || target.hcCreatedMs == null
        return storedPartial || targetPartial
    }
}

private fun encodeJsonString(value: String): String = buildString(value.length + 2) {
    append('"')
    for (ch in value) {
        when (ch) {
            '"' -> append("\\\"")
            '\\' -> append("\\\\")
            '\b' -> append("\\b")
            '\u000C' -> append("\\f")
            '\n' -> append("\\n")
            '\r' -> append("\\r")
            '\t' -> append("\\t")
            else -> if (ch.code < 0x20) {
                append("\\u")
                append(ch.code.toString(16).padStart(4, '0'))
            } else {
                append(ch)
            }
        }
    }
    append('"')
}

/** Parses a flat JSON array containing strings, integers, or nulls (used by hc/tmux identity keys). */
private fun parseFlatJsonArray(json: String): List<Any?>? {
    val s = json.trim()
    if (s.length < 2 || s[0] != '[' || s[s.length - 1] != ']') return null
    val result = mutableListOf<Any?>()
    var i = 1
    val end = s.length - 1

    fun skipWs() {
        while (i < end && s[i].isWhitespace()) i++
    }

    skipWs()
    if (i == end) return result
    while (i < end) {
        skipWs()
        if (i >= end) return null
        when (s[i]) {
            '"' -> {
                i++
                val sb = StringBuilder()
                var closed = false
                while (i < end) {
                    val c = s[i++]
                    if (c == '"') {
                        closed = true
                        break
                    }
                    if (c == '\\') {
                        if (i >= end) return null
                        when (val esc = s[i++]) {
                            '"' -> sb.append('"')
                            '\\' -> sb.append('\\')
                            '/' -> sb.append('/')
                            'b' -> sb.append('\b')
                            'f' -> sb.append('\u000C')
                            'n' -> sb.append('\n')
                            'r' -> sb.append('\r')
                            't' -> sb.append('\t')
                            'u' -> {
                                if (i + 4 > end) return null
                                val code = s.substring(i, i + 4).toIntOrNull(16) ?: return null
                                sb.append(code.toChar())
                                i += 4
                            }
                            else -> return null
                        }
                    } else {
                        sb.append(c)
                    }
                }
                if (!closed) return null
                result.add(sb.toString())
            }
            'n' -> {
                if (!s.startsWith("null", i)) return null
                i += 4
                result.add(null)
            }
            '-', in '0'..'9' -> {
                val start = i
                if (s[i] == '-') i++
                while (i < end && s[i] in '0'..'9') i++
                val num = s.substring(start, i).toLongOrNull() ?: return null
                result.add(num)
            }
            else -> return null
        }
        skipWs()
        if (i < end) {
            if (s[i] != ',') return null
            i++
        }
    }
    return result
}
