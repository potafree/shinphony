package net.potafree.shinphony.core.git

import java.util.Base64

/**
 * POSIX `/bin/sh` and Windows PowerShell quoting & `-EncodedCommand` helpers.
 * Mirrors iOS `GitQuoting` + `PowerShellQuote` (audit #604 F-P0-4: doubles all
 * five single-quote scalars U+0027 and U+2018..U+201B).
 */
object GitQuoting {
    fun posixQuote(value: String): String =
        "'" + value.replace("'", "'\"'\"'") + "'"

    fun isPowerShellSingleQuote(codePoint: Int): Boolean =
        codePoint == '\''.code || codePoint in 0x2018..0x201B

    fun windowsQuote(value: String): String {
        val out = StringBuilder(value.length + 2)
        out.append('\'')
        var i = 0
        while (i < value.length) {
            val cp = value.codePointAt(i)
            val chars = Character.toChars(cp)
            if (isPowerShellSingleQuote(cp)) {
                out.append(chars)
            }
            out.append(chars)
            i += Character.charCount(cp)
        }
        out.append('\'')
        return out.toString()
    }

    fun decodeWindowsQuoted(value: String): String {
        if (value.length < 2 || !value.startsWith("'") || !value.endsWith("'")) return value
        val inner = value.substring(1, value.length - 1)
        val out = StringBuilder(inner.length)
        var i = 0
        while (i < inner.length) {
            val cp = inner.codePointAt(i)
            val step = Character.charCount(cp)
            out.append(Character.toChars(cp))
            if (isPowerShellSingleQuote(cp) && i + step < inner.length) {
                val nextCp = inner.codePointAt(i + step)
                if (isPowerShellSingleQuote(nextCp)) {
                    i += step + Character.charCount(nextCp)
                    continue
                }
            }
            i += step
        }
        return out.toString()
    }

    fun powerShellEncodedCommand(script: String): String {
        val encoded = Base64.getEncoder().encodeToString(script.toByteArray(Charsets.UTF_16LE))
        return "powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand $encoded"
    }

    fun decodePowerShell(command: String): String {
        if (!command.contains("-EncodedCommand ")) return command
        val encoded = command.substringAfterLast(' ').trim()
        if (encoded.isEmpty()) return command
        return try {
            val bytes = Base64.getDecoder().decode(encoded)
            if (bytes.size < 2) command else String(bytes, Charsets.UTF_16LE)
        } catch (_: IllegalArgumentException) {
            command
        }
    }
}
