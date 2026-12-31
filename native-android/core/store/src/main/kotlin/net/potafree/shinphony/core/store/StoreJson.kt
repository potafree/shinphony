package net.potafree.shinphony.core.store

/** Pure-Kotlin RFC 8259 JSON AST + parser/encoder (zero external deps, 100% JVM). */
internal sealed interface JsonVal {
    data class Obj(val fields: Map<String, JsonVal>) : JsonVal
    data class Arr(val items: List<JsonVal>) : JsonVal
    data class Str(val value: String) : JsonVal
    data class IntNum(val value: Long) : JsonVal
    data class DoubleNum(val value: Double) : JsonVal
    data class Bool(val value: Boolean) : JsonVal
    data object Null : JsonVal
}

internal object StoreJson {
    fun encode(value: JsonVal): String = buildString {
        writeValue(this, value)
    }

    fun parseOrNull(input: String?): JsonVal? {
        if (input == null) return null
        return runCatching { Parser(input).parse() }.getOrNull()
    }

    private fun writeValue(sb: StringBuilder, value: JsonVal) {
        when (value) {
            JsonVal.Null -> sb.append("null")
            is JsonVal.Bool -> sb.append(if (value.value) "true" else "false")
            is JsonVal.IntNum -> sb.append(value.value)
            is JsonVal.DoubleNum -> {
                if (value.value.isFinite()) sb.append(value.value) else sb.append("null")
            }
            is JsonVal.Str -> writeString(sb, value.value)
            is JsonVal.Arr -> {
                sb.append('[')
                value.items.forEachIndexed { idx, item ->
                    if (idx > 0) sb.append(',')
                    writeValue(sb, item)
                }
                sb.append(']')
            }
            is JsonVal.Obj -> {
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
        }
    }

    private fun writeString(sb: StringBuilder, text: String) {
        sb.append('"')
        for (ch in text) {
            when (ch) {
                '"' -> sb.append("\\\"")
                '\\' -> sb.append("\\\\")
                '\b' -> sb.append("\\b")
                '\u000C' -> sb.append("\\f")
                '\n' -> sb.append("\\n")
                '\r' -> sb.append("\\r")
                '\t' -> sb.append("\\t")
                else -> if (ch.code < 0x20) {
                    sb.append("\\u")
                    sb.append(ch.code.toString(16).padStart(4, '0'))
                } else {
                    sb.append(ch)
                }
            }
        }
        sb.append('"')
    }

    private class Parser(private val src: String) {
        private var pos = 0

        fun parse(): JsonVal {
            skipWs()
            val v = parseValue()
            skipWs()
            if (pos != src.length) throw IllegalArgumentException("Trailing JSON content at $pos")
            return v
        }

        private fun skipWs() {
            while (pos < src.length && src[pos].isWhitespace()) pos++
        }

        private fun parseValue(): JsonVal {
            skipWs()
            if (pos >= src.length) throw IllegalArgumentException("Unexpected end of JSON")
            return when (src[pos]) {
                '{' -> parseObject()
                '[' -> parseArray()
                '"' -> JsonVal.Str(parseString())
                't' -> {
                    expect("true")
                    JsonVal.Bool(true)
                }
                'f' -> {
                    expect("false")
                    JsonVal.Bool(false)
                }
                'n' -> {
                    expect("null")
                    JsonVal.Null
                }
                '-', in '0'..'9' -> parseNumber()
                else -> throw IllegalArgumentException("Unexpected char '${src[pos]}' at $pos")
            }
        }

        private fun parseObject(): JsonVal.Obj {
            pos++ // '{'
            skipWs()
            val map = LinkedHashMap<String, JsonVal>()
            if (pos < src.length && src[pos] == '}') {
                pos++
                return JsonVal.Obj(map)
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
                        return JsonVal.Obj(map)
                    }
                    else -> throw IllegalArgumentException("Expected ',' or '}' at $pos")
                }
            }
        }

        private fun parseArray(): JsonVal.Arr {
            pos++ // '['
            skipWs()
            val items = ArrayList<JsonVal>()
            if (pos < src.length && src[pos] == ']') {
                pos++
                return JsonVal.Arr(items)
            }
            while (true) {
                items.add(parseValue())
                skipWs()
                if (pos >= src.length) throw IllegalArgumentException("Unterminated array")
                when (src[pos]) {
                    ',' -> pos++
                    ']' -> {
                        pos++
                        return JsonVal.Arr(items)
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

        private fun parseNumber(): JsonVal {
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
                JsonVal.DoubleNum(token.toDouble())
            } else {
                token.toLongOrNull()?.let { JsonVal.IntNum(it) } ?: JsonVal.DoubleNum(token.toDouble())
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

internal fun JsonVal.Obj.str(key: String): String? = (fields[key] as? JsonVal.Str)?.value
internal fun JsonVal.Obj.bool(key: String): Boolean? = (fields[key] as? JsonVal.Bool)?.value
internal fun JsonVal.Obj.longVal(key: String): Long? = when (val v = fields[key]) {
    is JsonVal.IntNum -> v.value
    is JsonVal.DoubleNum -> v.value.toLong()
    else -> null
}
internal fun JsonVal.Obj.doubleVal(key: String): Double? = when (val v = fields[key]) {
    is JsonVal.DoubleNum -> v.value
    is JsonVal.IntNum -> v.value.toDouble()
    else -> null
}
internal fun JsonVal.Obj.obj(key: String): JsonVal.Obj? = fields[key] as? JsonVal.Obj
internal fun JsonVal.Obj.arr(key: String): JsonVal.Arr? = fields[key] as? JsonVal.Arr
internal fun optStr(value: String?): JsonVal = value?.let { JsonVal.Str(it) } ?: JsonVal.Null
internal fun optLong(value: Long?): JsonVal = value?.let { JsonVal.IntNum(it) } ?: JsonVal.Null
