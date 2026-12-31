package net.potafree.shinphony.core.notify

internal sealed interface NotifyJsonVal {
    data class Obj(val fields: Map<String, NotifyJsonVal>) : NotifyJsonVal {
        fun str(key: String): String? = (fields[key] as? Str)?.value
        fun longVal(key: String): Long? = (fields[key] as? Num)?.longValue
        fun obj(key: String): Obj? = fields[key] as? Obj
        fun arr(key: String): Arr? = fields[key] as? Arr
    }

    data class Arr(val items: List<NotifyJsonVal>) : NotifyJsonVal
    data class Str(val value: String) : NotifyJsonVal
    data class Num(val raw: String, val longValue: Long?, val doubleValue: Double) : NotifyJsonVal
    data class Bool(val value: Boolean) : NotifyJsonVal
    data object Null : NotifyJsonVal
}

internal object NotifyJson {
    private const val MAX_DEPTH = 32

    fun parseOrNull(text: String?): NotifyJsonVal? {
        if (text.isNullOrBlank()) return null
        return try {
            val parser = Parser(text)
            val value = parser.parseValue(0)
            parser.skipWhitespace()
            if (!parser.isAtEnd()) null else value
        } catch (_: RuntimeException) {
            null
        }
    }

    fun encode(value: NotifyJsonVal): String {
        val sb = StringBuilder()
        writeValue(sb, value)
        return sb.toString()
    }

    private fun writeValue(sb: StringBuilder, value: NotifyJsonVal) {
        when (value) {
            is NotifyJsonVal.Obj -> {
                sb.append('{')
                var first = true
                for ((k, v) in value.fields) {
                    if (!first) sb.append(',')
                    first = false
                    writeString(sb, k)
                    sb.append(':')
                    writeValue(sb, v)
                }
                sb.append('}')
            }
            is NotifyJsonVal.Arr -> {
                sb.append('[')
                value.items.forEachIndexed { idx, item ->
                    if (idx > 0) sb.append(',')
                    writeValue(sb, item)
                }
                sb.append(']')
            }
            is NotifyJsonVal.Str -> writeString(sb, value.value)
            is NotifyJsonVal.Num -> sb.append(value.raw)
            is NotifyJsonVal.Bool -> sb.append(if (value.value) "true" else "false")
            NotifyJsonVal.Null -> sb.append("null")
        }
    }

    private fun writeString(sb: StringBuilder, raw: String) {
        sb.append('"')
        for (ch in raw) {
            when (ch) {
                '"' -> sb.append("\\\"")
                '\\' -> sb.append("\\\\")
                '\b' -> sb.append("\\b")
                '\u000C' -> sb.append("\\f")
                '\n' -> sb.append("\\n")
                '\r' -> sb.append("\\r")
                '\t' -> sb.append("\\t")
                else -> {
                    if (ch.code < 0x20) {
                        sb.append("\\u")
                        sb.append(ch.code.toString(16).padStart(4, '0'))
                    } else {
                        sb.append(ch)
                    }
                }
            }
        }
        sb.append('"')
    }

    private class Parser(private val src: String) {
        private var pos = 0

        fun isAtEnd(): Boolean = pos >= src.length

        fun skipWhitespace() {
            while (pos < src.length) {
                when (src[pos]) {
                    ' ', '\t', '\r', '\n' -> pos++
                    else -> return
                }
            }
        }

        fun parseValue(depth: Int): NotifyJsonVal {
            if (depth > MAX_DEPTH) throw IllegalArgumentException("JSON nesting too deep")
            skipWhitespace()
            if (isAtEnd()) throw IllegalArgumentException("Unexpected EOF")
            return when (src[pos]) {
                '{' -> parseObject(depth + 1)
                '[' -> parseArray(depth + 1)
                '"' -> NotifyJsonVal.Str(parseString())
                't' -> parseLiteral("true", NotifyJsonVal.Bool(true))
                'f' -> parseLiteral("false", NotifyJsonVal.Bool(false))
                'n' -> parseLiteral("null", NotifyJsonVal.Null)
                '-', in '0'..'9' -> parseNumber()
                else -> throw IllegalArgumentException("Unexpected char")
            }
        }

        private fun parseObject(depth: Int): NotifyJsonVal.Obj {
            pos++ // '{'
            skipWhitespace()
            val map = LinkedHashMap<String, NotifyJsonVal>()
            if (pos < src.length && src[pos] == '}') {
                pos++
                return NotifyJsonVal.Obj(map)
            }
            while (true) {
                skipWhitespace()
                if (isAtEnd() || src[pos] != '"') throw IllegalArgumentException("Expected key")
                val key = parseString()
                skipWhitespace()
                if (isAtEnd() || src[pos] != ':') throw IllegalArgumentException("Expected colon")
                pos++
                map[key] = parseValue(depth)
                skipWhitespace()
                if (isAtEnd()) throw IllegalArgumentException("Unterminated object")
                when (src[pos]) {
                    ',' -> pos++
                    '}' -> {
                        pos++
                        return NotifyJsonVal.Obj(map)
                    }
                    else -> throw IllegalArgumentException("Expected comma or brace")
                }
            }
        }

        private fun parseArray(depth: Int): NotifyJsonVal.Arr {
            pos++ // '['
            skipWhitespace()
            val list = ArrayList<NotifyJsonVal>()
            if (pos < src.length && src[pos] == ']') {
                pos++
                return NotifyJsonVal.Arr(list)
            }
            while (true) {
                list += parseValue(depth)
                skipWhitespace()
                if (isAtEnd()) throw IllegalArgumentException("Unterminated array")
                when (src[pos]) {
                    ',' -> pos++
                    ']' -> {
                        pos++
                        return NotifyJsonVal.Arr(list)
                    }
                    else -> throw IllegalArgumentException("Expected comma or bracket")
                }
            }
        }

        private fun parseString(): String {
            pos++ // '"'
            val sb = StringBuilder()
            while (pos < src.length) {
                val ch = src[pos++]
                if (ch == '"') return sb.toString()
                if (ch == '\\') {
                    if (isAtEnd()) throw IllegalArgumentException("Unterminated escape")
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
                            if (pos + 4 > src.length) throw IllegalArgumentException("Bad unicode escape")
                            val hex = src.substring(pos, pos + 4)
                            sb.append(hex.toInt(16).toChar())
                            pos += 4
                        }
                        else -> throw IllegalArgumentException("Unknown escape: $esc")
                    }
                } else if (ch.code < 0x20) {
                    throw IllegalArgumentException("Unescaped control char")
                } else {
                    sb.append(ch)
                }
            }
            throw IllegalArgumentException("Unterminated string")
        }

        private fun parseLiteral(expected: String, value: NotifyJsonVal): NotifyJsonVal {
            if (!src.startsWith(expected, pos)) throw IllegalArgumentException("Invalid literal")
            pos += expected.length
            return value
        }

        private fun parseNumber(): NotifyJsonVal.Num {
            val start = pos
            if (src[pos] == '-') pos++
            if (isAtEnd()) throw IllegalArgumentException("Incomplete number")
            if (src[pos] == '0') {
                pos++
            } else if (src[pos] in '1'..'9') {
                while (pos < src.length && src[pos] in '0'..'9') pos++
            } else {
                throw IllegalArgumentException("Invalid number")
            }
            var isFloat = false
            if (pos < src.length && src[pos] == '.') {
                isFloat = true
                pos++
                if (isAtEnd() || src[pos] !in '0'..'9') throw IllegalArgumentException("Invalid fraction")
                while (pos < src.length && src[pos] in '0'..'9') pos++
            }
            if (pos < src.length && (src[pos] == 'e' || src[pos] == 'E')) {
                isFloat = true
                pos++
                if (pos < src.length && (src[pos] == '+' || src[pos] == '-')) pos++
                if (isAtEnd() || src[pos] !in '0'..'9') throw IllegalArgumentException("Invalid exponent")
                while (pos < src.length && src[pos] in '0'..'9') pos++
            }
            val raw = src.substring(start, pos)
            val dbl = raw.toDoubleOrNull() ?: throw IllegalArgumentException("Bad number")
            val lng = if (!isFloat) {
                raw.toLongOrNull()
            } else if (dbl.isFinite() && dbl % 1.0 == 0.0 && dbl >= Long.MIN_VALUE.toDouble() && dbl <= Long.MAX_VALUE.toDouble()) {
                dbl.toLong()
            } else {
                null
            }
            return NotifyJsonVal.Num(raw = raw, longValue = lng, doubleValue = dbl)
        }
    }
}
