package net.potafree.shinphony.core.pairing

import java.util.Locale

sealed interface PairJsonValue {
    data object Null : PairJsonValue
    data class Bool(val value: Boolean) : PairJsonValue
    data class IntNum(val value: Long) : PairJsonValue
    data class DoubleNum(val value: Double) : PairJsonValue
    data class Str(val value: String) : PairJsonValue
    data class Arr(val items: List<PairJsonValue>) : PairJsonValue
    data class Obj(val fields: Map<String, PairJsonValue>) : PairJsonValue
}

/**
 * Canonical JSON encoder/parser matching Dart/iOS `PairJSON` byte for byte
 * because pairing HMAC signatures cover the serialized payload text.
 */
object PairJson {
    fun encode(value: PairJsonValue): String = buildString {
        writeValue(this, value)
    }

    fun parseOrNull(text: String): PairJsonValue? =
        runCatching { Parser(text).parse() }.getOrNull()

    private fun writeValue(sb: StringBuilder, value: PairJsonValue) {
        when (value) {
            PairJsonValue.Null -> sb.append("null")
            is PairJsonValue.Bool -> sb.append(if (value.value) "true" else "false")
            is PairJsonValue.IntNum -> sb.append(value.value)
            is PairJsonValue.DoubleNum -> {
                val number = value.value
                when {
                    !number.isFinite() -> sb.append("null")
                    number == Math.rint(number) && kotlin.math.abs(number) < 1e21 -> {
                        sb.append(String.format(Locale.US, "%.1f", number))
                    }
                    else -> sb.append(number.toString())
                }
            }
            is PairJsonValue.Str -> writeQuoted(sb, value.value)
            is PairJsonValue.Arr -> {
                sb.append('[')
                value.items.forEachIndexed { index, item ->
                    if (index > 0) sb.append(',')
                    writeValue(sb, item)
                }
                sb.append(']')
            }
            is PairJsonValue.Obj -> {
                sb.append('{')
                val sortedKeys = value.fields.keys.sorted()
                sortedKeys.forEachIndexed { index, key ->
                    if (index > 0) sb.append(',')
                    writeQuoted(sb, key)
                    sb.append(':')
                    writeValue(sb, value.fields.getValue(key))
                }
                sb.append('}')
            }
        }
    }

    private fun writeQuoted(sb: StringBuilder, text: String) {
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

        fun parse(): PairJsonValue {
            skipWhitespace()
            val value = parseValue()
            skipWhitespace()
            if (pos != src.length) throw IllegalArgumentException("Trailing content")
            return value
        }

        private fun skipWhitespace() {
            while (pos < src.length && (src[pos] == ' ' || src[pos] == '\t' || src[pos] == '\r' || src[pos] == '\n')) {
                pos++
            }
        }

        private fun parseValue(): PairJsonValue {
            skipWhitespace()
            if (pos >= src.length) throw IllegalArgumentException("Unexpected end")
            return when (src[pos]) {
                '{' -> parseObject()
                '[' -> parseArray()
                '"' -> PairJsonValue.Str(parseString())
                't' -> {
                    expect("true")
                    PairJsonValue.Bool(true)
                }
                'f' -> {
                    expect("false")
                    PairJsonValue.Bool(false)
                }
                'n' -> {
                    expect("null")
                    PairJsonValue.Null
                }
                '-', in '0'..'9' -> parseNumber()
                else -> throw IllegalArgumentException("Unexpected char")
            }
        }

        private fun parseObject(): PairJsonValue.Obj {
            pos++ // '{'
            skipWhitespace()
            val map = LinkedHashMap<String, PairJsonValue>()
            if (pos < src.length && src[pos] == '}') {
                pos++
                return PairJsonValue.Obj(map)
            }
            while (true) {
                skipWhitespace()
                if (pos >= src.length || src[pos] != '"') throw IllegalArgumentException("Expected key")
                val key = parseString()
                if (map.containsKey(key)) throw IllegalArgumentException("Duplicate key")
                skipWhitespace()
                if (pos >= src.length || src[pos] != ':') throw IllegalArgumentException("Expected colon")
                pos++
                map[key] = parseValue()
                skipWhitespace()
                if (pos >= src.length) throw IllegalArgumentException("Unterminated object")
                when (src[pos]) {
                    ',' -> pos++
                    '}' -> {
                        pos++
                        return PairJsonValue.Obj(map)
                    }
                    else -> throw IllegalArgumentException("Expected comma or brace")
                }
            }
        }

        private fun parseArray(): PairJsonValue.Arr {
            pos++ // '['
            skipWhitespace()
            val items = ArrayList<PairJsonValue>()
            if (pos < src.length && src[pos] == ']') {
                pos++
                return PairJsonValue.Arr(items)
            }
            while (true) {
                items.add(parseValue())
                skipWhitespace()
                if (pos >= src.length) throw IllegalArgumentException("Unterminated array")
                when (src[pos]) {
                    ',' -> pos++
                    ']' -> {
                        pos++
                        return PairJsonValue.Arr(items)
                    }
                    else -> throw IllegalArgumentException("Expected comma or bracket")
                }
            }
        }

        private fun parseString(): String {
            pos++ // opening '"'
            val sb = StringBuilder()
            while (pos < src.length) {
                val ch = src[pos++]
                when {
                    ch == '"' -> return sb.toString()
                    ch.code < 0x20 -> throw IllegalArgumentException("Unescaped control char")
                    ch == '\\' -> {
                        if (pos >= src.length) throw IllegalArgumentException("Unterminated escape")
                        when (val esc = src[pos++]) {
                            '"', '\\', '/' -> sb.append(esc)
                            'b' -> sb.append('\b')
                            'f' -> sb.append('\u000C')
                            'n' -> sb.append('\n')
                            'r' -> sb.append('\r')
                            't' -> sb.append('\t')
                            'u' -> {
                                if (pos + 4 > src.length) throw IllegalArgumentException("Short unicode escape")
                                val hex = src.substring(pos, pos + 4)
                                pos += 4
                                val code = hex.toIntOrNull(16) ?: throw IllegalArgumentException("Bad unicode escape")
                                sb.append(code.toChar())
                            }
                            else -> throw IllegalArgumentException("Unknown escape")
                        }
                    }
                    else -> sb.append(ch)
                }
            }
            throw IllegalArgumentException("Unterminated string")
        }

        private fun parseNumber(): PairJsonValue {
            val start = pos
            if (src[pos] == '-') pos++
            if (pos >= src.length || src[pos] !in '0'..'9') throw IllegalArgumentException("Bad number")
            if (src[pos] == '0') {
                pos++
            } else {
                while (pos < src.length && src[pos] in '0'..'9') pos++
            }
            var isFloat = false
            if (pos < src.length && src[pos] == '.') {
                isFloat = true
                pos++
                if (pos >= src.length || src[pos] !in '0'..'9') throw IllegalArgumentException("Bad fraction")
                while (pos < src.length && src[pos] in '0'..'9') pos++
            }
            if (pos < src.length && (src[pos] == 'e' || src[pos] == 'E')) {
                isFloat = true
                pos++
                if (pos < src.length && (src[pos] == '+' || src[pos] == '-')) pos++
                if (pos >= src.length || src[pos] !in '0'..'9') throw IllegalArgumentException("Bad exponent")
                while (pos < src.length && src[pos] in '0'..'9') pos++
            }
            val token = src.substring(start, pos)
            return if (isFloat) {
                val doubleVal = token.toDoubleOrNull() ?: throw IllegalArgumentException("Bad double")
                if (!doubleVal.isFinite()) throw IllegalArgumentException("Non-finite double")
                PairJsonValue.DoubleNum(doubleVal)
            } else {
                PairJsonValue.IntNum(token.toLongOrNull() ?: throw IllegalArgumentException("Integer overflow"))
            }
        }

        private fun expect(literal: String) {
            if (!src.startsWith(literal, startIndex = pos)) {
                throw IllegalArgumentException("Expected literal")
            }
            pos += literal.length
        }
    }
}
