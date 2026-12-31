package net.potafree.shinphony.core.screenproto

sealed interface ScreenJsonValue {
    data object Null : ScreenJsonValue
    data class Bool(val value: Boolean) : ScreenJsonValue
    data class IntNum(val value: Long) : ScreenJsonValue
    data class DoubleNum(val value: Double) : ScreenJsonValue
    data class Str(val value: String) : ScreenJsonValue
    data class Arr(val items: List<ScreenJsonValue>) : ScreenJsonValue
    data class Obj(val fields: Map<String, ScreenJsonValue>) : ScreenJsonValue
}

object ScreenJson {
    fun parseOrNull(text: String): ScreenJsonValue? =
        runCatching { Parser(text).parse() }.getOrNull()

    private class Parser(private val src: String) {
        private var pos = 0

        fun parse(): ScreenJsonValue {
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

        private fun parseValue(): ScreenJsonValue {
            skipWhitespace()
            if (pos >= src.length) throw IllegalArgumentException("Unexpected end")
            return when (src[pos]) {
                '{' -> parseObject()
                '[' -> parseArray()
                '"' -> ScreenJsonValue.Str(parseString())
                't' -> {
                    expect("true")
                    ScreenJsonValue.Bool(true)
                }
                'f' -> {
                    expect("false")
                    ScreenJsonValue.Bool(false)
                }
                'n' -> {
                    expect("null")
                    ScreenJsonValue.Null
                }
                '-', in '0'..'9' -> parseNumber()
                else -> throw IllegalArgumentException("Unexpected character")
            }
        }

        private fun parseObject(): ScreenJsonValue.Obj {
            pos++
            skipWhitespace()
            val map = LinkedHashMap<String, ScreenJsonValue>()
            if (pos < src.length && src[pos] == '}') {
                pos++
                return ScreenJsonValue.Obj(map)
            }
            while (true) {
                skipWhitespace()
                if (pos >= src.length || src[pos] != '"') throw IllegalArgumentException("Expected key")
                val key = parseString()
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
                        return ScreenJsonValue.Obj(map)
                    }
                    else -> throw IllegalArgumentException("Expected comma or brace")
                }
            }
        }

        private fun parseArray(): ScreenJsonValue.Arr {
            pos++
            skipWhitespace()
            val items = ArrayList<ScreenJsonValue>()
            if (pos < src.length && src[pos] == ']') {
                pos++
                return ScreenJsonValue.Arr(items)
            }
            while (true) {
                items.add(parseValue())
                skipWhitespace()
                if (pos >= src.length) throw IllegalArgumentException("Unterminated array")
                when (src[pos]) {
                    ',' -> pos++
                    ']' -> {
                        pos++
                        return ScreenJsonValue.Arr(items)
                    }
                    else -> throw IllegalArgumentException("Expected comma or bracket")
                }
            }
        }

        private fun parseString(): String {
            pos++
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

        private fun parseNumber(): ScreenJsonValue {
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
                val value = token.toDoubleOrNull() ?: throw IllegalArgumentException("Bad double")
                if (!value.isFinite()) throw IllegalArgumentException("Non-finite double")
                ScreenJsonValue.DoubleNum(value)
            } else {
                ScreenJsonValue.IntNum(token.toLongOrNull() ?: throw IllegalArgumentException("Integer overflow"))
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
