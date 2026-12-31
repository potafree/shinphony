package net.potafree.shinphony.core.sessions

/** Pure-Kotlin RFC 8259 JSON parser (zero external dependencies, 100% JVM). */
internal sealed interface SessionJsonVal {
    data class Obj(val fields: Map<String, SessionJsonVal>) : SessionJsonVal
    data class Arr(val items: List<SessionJsonVal>) : SessionJsonVal
    data class Str(val value: String) : SessionJsonVal
    data class IntNum(val value: Long) : SessionJsonVal
    data class DoubleNum(val value: Double) : SessionJsonVal
    data class Bool(val value: Boolean) : SessionJsonVal
    data object Null : SessionJsonVal
}

internal object SessionJson {
    fun parseOrNull(input: String?): SessionJsonVal? {
        if (input == null || input.length > MAX_JSON_CHARS) return null
        return runCatching { Parser(input).parse() }.getOrNull()
    }

    private const val MAX_JSON_CHARS: Int = 2 * 1024 * 1024

    private class Parser(private val src: String) {
        private var pos = 0

        fun parse(): SessionJsonVal {
            skipWs()
            val value = parseValue()
            skipWs()
            if (pos != src.length) throw IllegalArgumentException("Trailing JSON content at $pos")
            return value
        }

        private fun skipWs() {
            while (pos < src.length && src[pos].isWhitespace()) pos++
        }

        private fun parseValue(): SessionJsonVal {
            skipWs()
            if (pos >= src.length) throw IllegalArgumentException("Unexpected end of JSON")
            return when (src[pos]) {
                '{' -> parseObject()
                '[' -> parseArray()
                '"' -> SessionJsonVal.Str(parseString())
                't' -> {
                    expect("true")
                    SessionJsonVal.Bool(true)
                }
                'f' -> {
                    expect("false")
                    SessionJsonVal.Bool(false)
                }
                'n' -> {
                    expect("null")
                    SessionJsonVal.Null
                }
                '-', in '0'..'9' -> parseNumber()
                else -> throw IllegalArgumentException("Unexpected char '${src[pos]}' at $pos")
            }
        }

        private fun parseObject(): SessionJsonVal.Obj {
            pos++ // '{'
            skipWs()
            val map = LinkedHashMap<String, SessionJsonVal>()
            if (pos < src.length && src[pos] == '}') {
                pos++
                return SessionJsonVal.Obj(map)
            }
            while (true) {
                skipWs()
                if (pos >= src.length || src[pos] != '"') {
                    throw IllegalArgumentException("Expected object key at $pos")
                }
                val key = parseString()
                skipWs()
                if (pos >= src.length || src[pos] != ':') {
                    throw IllegalArgumentException("Expected ':' at $pos")
                }
                pos++
                map[key] = parseValue()
                skipWs()
                if (pos >= src.length) throw IllegalArgumentException("Unterminated object")
                when (src[pos]) {
                    ',' -> pos++
                    '}' -> {
                        pos++
                        return SessionJsonVal.Obj(map)
                    }
                    else -> throw IllegalArgumentException("Expected ',' or '}' at $pos")
                }
            }
        }

        private fun parseArray(): SessionJsonVal.Arr {
            pos++ // '['
            skipWs()
            val items = ArrayList<SessionJsonVal>()
            if (pos < src.length && src[pos] == ']') {
                pos++
                return SessionJsonVal.Arr(items)
            }
            while (true) {
                items.add(parseValue())
                skipWs()
                if (pos >= src.length) throw IllegalArgumentException("Unterminated array")
                when (src[pos]) {
                    ',' -> pos++
                    ']' -> {
                        pos++
                        return SessionJsonVal.Arr(items)
                    }
                    else -> throw IllegalArgumentException("Expected ',' or ']' at $pos")
                }
            }
        }

        private fun parseString(): String {
            pos++ // '"'
            val sb = StringBuilder()
            while (pos < src.length) {
                val c = src[pos++]
                if (c == '"') return sb.toString()
                if (c == '\\') {
                    if (pos >= src.length) throw IllegalArgumentException("Unterminated escape")
                    when (val esc = src[pos++]) {
                        '"' -> sb.append('"')
                        '\\' -> sb.append('\\')
                        '/' -> sb.append('/')
                        'b' -> sb.append('\b')
                        'f' -> sb.append('\u000C')
                        'n' -> sb.append('\n')
                        'r' -> sb.append('\r')
                        't' -> sb.append('\t')
                        'u' -> {
                            if (pos + 4 > src.length) throw IllegalArgumentException("Incomplete unicode escape")
                            val code = src.substring(pos, pos + 4).toInt(16)
                            sb.append(code.toChar())
                            pos += 4
                        }
                        else -> throw IllegalArgumentException("Invalid escape '\\$esc'")
                    }
                } else {
                    sb.append(c)
                }
            }
            throw IllegalArgumentException("Unterminated string")
        }

        private fun parseNumber(): SessionJsonVal {
            val start = pos
            if (src[pos] == '-') pos++
            while (pos < src.length && src[pos] in '0'..'9') pos++
            var isFloat = false
            if (pos < src.length && src[pos] == '.') {
                isFloat = true
                pos++
                while (pos < src.length && src[pos] in '0'..'9') pos++
            }
            if (pos < src.length && (src[pos] == 'e' || src[pos] == 'E')) {
                isFloat = true
                pos++
                if (pos < src.length && (src[pos] == '+' || src[pos] == '-')) pos++
                while (pos < src.length && src[pos] in '0'..'9') pos++
            }
            val token = src.substring(start, pos)
            return if (isFloat) {
                SessionJsonVal.DoubleNum(token.toDouble())
            } else {
                token.toLongOrNull()?.let { SessionJsonVal.IntNum(it) }
                    ?: SessionJsonVal.DoubleNum(token.toDouble())
            }
        }

        private fun expect(literal: String) {
            if (!src.startsWith(literal, pos)) {
                throw IllegalArgumentException("Expected '$literal' at $pos")
            }
            pos += literal.length
        }
    }
}

internal fun SessionJsonVal.Obj.str(key: String): String? = (fields[key] as? SessionJsonVal.Str)?.value
internal fun SessionJsonVal.Obj.bool(key: String): Boolean? = (fields[key] as? SessionJsonVal.Bool)?.value
internal fun SessionJsonVal.Obj.longVal(key: String): Long? = when (val v = fields[key]) {
    is SessionJsonVal.IntNum -> v.value
    is SessionJsonVal.DoubleNum -> v.value.toLong()
    else -> null
}
internal fun SessionJsonVal.Obj.intVal(key: String): Int? = longVal(key)?.toInt()
internal fun SessionJsonVal.Obj.obj(key: String): SessionJsonVal.Obj? = fields[key] as? SessionJsonVal.Obj
internal fun SessionJsonVal.Obj.arr(key: String): SessionJsonVal.Arr? = fields[key] as? SessionJsonVal.Arr
