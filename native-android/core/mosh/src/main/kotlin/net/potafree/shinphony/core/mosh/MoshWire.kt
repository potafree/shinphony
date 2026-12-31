package net.potafree.shinphony.core.mosh

import java.io.ByteArrayOutputStream

enum class MoshDirection {
    TO_SERVER,
    TO_CLIENT,
}

sealed class MoshWireException(message: String) : RuntimeException(message) {
    class Truncated : MoshWireException("Mosh wire frame truncated")
    class InvalidMtu(val mtu: Int) : MoshWireException("Invalid MTU: $mtu")
    class FragmentIncomplete : MoshWireException("Fragment assembly incomplete")
    class FragmentHeaderTooSmall : MoshWireException("Fragment header too small")
    class MissingFragment(val index: Int) : MoshWireException("Missing fragment index: $index")
    class TooManyFragments(val count: Int, val maxFragments: Int) :
        MoshWireException("Fragment count $count exceeds max $maxFragments")
    class UnexpectedDirection(val expected: MoshDirection, val actual: MoshDirection) :
        MoshWireException("Unexpected packet direction: expected=$expected actual=$actual")
}

object MoshWire {
    const val PROTOCOL_VERSION: Int = 2
    const val PACKET_HEADER_BYTES: Int = 12
    const val FRAGMENT_HEADER_BYTES: Int = 10
    const val NO_TIMESTAMP_REPLY: Int = 65535
    const val MAX_REASSEMBLY_FRAGMENTS: Int = 2048
    const val MAX_REASSEMBLY_BYTES: Int = 4 * 1024 * 1024

    private const val DIRECTION_BIT: Long = Long.MIN_VALUE // 0x8000_0000_0000_0000
    private const val SEQUENCE_MASK: Long = Long.MAX_VALUE // 0x7FFF_FFFF_FFFF_FFFF

    fun timestamp16(nowMilliseconds: Long): Int {
        val value = (nowMilliseconds and 0xFFFFL).toInt()
        return if (value == NO_TIMESTAMP_REPLY) NO_TIMESTAMP_REPLY - 1 else value
    }

    fun timestampDiff(newer: Int, older: Int): Int = (newer - older) and 0xFFFF

    fun directionalSequence(sequence: Long, direction: MoshDirection): Long {
        val bit = if (direction == MoshDirection.TO_CLIENT) DIRECTION_BIT else 0L
        return (sequence and SEQUENCE_MASK) or bit
    }

    fun splitDirectionalSequence(directionalSequence: Long): Pair<Long, MoshDirection> {
        val direction = if ((directionalSequence and DIRECTION_BIT) != 0L) {
            MoshDirection.TO_CLIENT
        } else {
            MoshDirection.TO_SERVER
        }
        return (directionalSequence and SEQUENCE_MASK) to direction
    }

    fun uint16Bytes(value: Int): ByteArray = byteArrayOf(
        ((value ushr 8) and 0xFF).toByte(),
        (value and 0xFF).toByte(),
    )

    fun uint64Bytes(value: Long): ByteArray = byteArrayOf(
        ((value ushr 56) and 0xFFL).toByte(),
        ((value ushr 48) and 0xFFL).toByte(),
        ((value ushr 40) and 0xFFL).toByte(),
        ((value ushr 32) and 0xFFL).toByte(),
        ((value ushr 24) and 0xFFL).toByte(),
        ((value ushr 16) and 0xFFL).toByte(),
        ((value ushr 8) and 0xFFL).toByte(),
        (value and 0xFFL).toByte(),
    )

    fun readUInt16(data: ByteArray, offset: Int): Int {
        if (offset < 0 || offset + 2 > data.size) {
            throw MoshWireException.Truncated()
        }
        return ((data[offset].toInt() and 0xFF) shl 8) or (data[offset + 1].toInt() and 0xFF)
    }

    fun readUInt64(data: ByteArray, offset: Int): Long {
        if (offset < 0 || offset + 8 > data.size) {
            throw MoshWireException.Truncated()
        }
        var value = 0L
        for (i in 0 until 8) {
            value = (value shl 8) or (data[offset + i].toLong() and 0xFFL)
        }
        return value
    }
}

data class MoshPacket(
    val sequence: Long,
    val direction: MoshDirection,
    val timestamp: Int,
    val timestampReply: Int,
    val payload: ByteArray,
) {
    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is MoshPacket) return false
        return sequence == other.sequence &&
            direction == other.direction &&
            timestamp == other.timestamp &&
            timestampReply == other.timestampReply &&
            payload.contentEquals(other.payload)
    }

    override fun hashCode(): Int {
        var result = sequence.hashCode()
        result = 31 * result + direction.hashCode()
        result = 31 * result + timestamp
        result = 31 * result + timestampReply
        result = 31 * result + payload.contentHashCode()
        return result
    }
}

object MoshPacketCodec {
    fun encode(packet: MoshPacket): ByteArray {
        val out = ByteArray(MoshWire.PACKET_HEADER_BYTES + packet.payload.size)
        val seqBytes = MoshWire.uint64Bytes(MoshWire.directionalSequence(packet.sequence, packet.direction))
        val tsBytes = MoshWire.uint16Bytes(packet.timestamp)
        val tsReplyBytes = MoshWire.uint16Bytes(packet.timestampReply)
        System.arraycopy(seqBytes, 0, out, 0, 8)
        out[8] = tsBytes[0]
        out[9] = tsBytes[1]
        out[10] = tsReplyBytes[0]
        out[11] = tsReplyBytes[1]
        System.arraycopy(packet.payload, 0, out, MoshWire.PACKET_HEADER_BYTES, packet.payload.size)
        return out
    }

    fun decode(data: ByteArray): MoshPacket {
        if (data.size < MoshWire.PACKET_HEADER_BYTES) {
            throw MoshWireException.Truncated()
        }
        val directionalSeq = MoshWire.readUInt64(data, 0)
        val (sequence, direction) = MoshWire.splitDirectionalSequence(directionalSeq)
        val timestamp = MoshWire.readUInt16(data, 8)
        val timestampReply = MoshWire.readUInt16(data, 10)
        val payload = data.copyOfRange(MoshWire.PACKET_HEADER_BYTES, data.size)
        return MoshPacket(
            sequence = sequence,
            direction = direction,
            timestamp = timestamp,
            timestampReply = timestampReply,
            payload = payload,
        )
    }
}

data class MoshFragment(
    val id: Long,
    val fragmentNumber: Int,
    val finalFragment: Boolean,
    val contents: ByteArray,
) {
    fun encoded(): ByteArray {
        val combined = (if (finalFragment) 0x8000 else 0) or (fragmentNumber and 0x7FFF)
        val out = ByteArray(MoshWire.FRAGMENT_HEADER_BYTES + contents.size)
        val idBytes = MoshWire.uint64Bytes(id)
        val combinedBytes = MoshWire.uint16Bytes(combined)
        System.arraycopy(idBytes, 0, out, 0, 8)
        out[8] = combinedBytes[0]
        out[9] = combinedBytes[1]
        System.arraycopy(contents, 0, out, MoshWire.FRAGMENT_HEADER_BYTES, contents.size)
        return out
    }

    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is MoshFragment) return false
        return id == other.id &&
            fragmentNumber == other.fragmentNumber &&
            finalFragment == other.finalFragment &&
            contents.contentEquals(other.contents)
    }

    override fun hashCode(): Int {
        var result = id.hashCode()
        result = 31 * result + fragmentNumber
        result = 31 * result + finalFragment.hashCode()
        result = 31 * result + contents.contentHashCode()
        return result
    }

    companion object {
        fun decode(data: ByteArray): MoshFragment {
            if (data.size < MoshWire.FRAGMENT_HEADER_BYTES) {
                throw MoshWireException.FragmentHeaderTooSmall()
            }
            val id = MoshWire.readUInt64(data, 0)
            val combined = MoshWire.readUInt16(data, 8)
            return MoshFragment(
                id = id,
                fragmentNumber = combined and 0x7FFF,
                finalFragment = (combined and 0x8000) != 0,
                contents = data.copyOfRange(MoshWire.FRAGMENT_HEADER_BYTES, data.size),
            )
        }
    }
}

class MoshFragmenter {
    fun makeFragments(
        messageId: Long,
        encodedInstruction: ByteArray,
        mtu: Int,
    ): List<MoshFragment> {
        if (mtu <= MoshWire.FRAGMENT_HEADER_BYTES) {
            throw MoshWireException.InvalidMtu(mtu)
        }
        val maxFragmentData = mtu - MoshWire.FRAGMENT_HEADER_BYTES
        if (encodedInstruction.isEmpty()) {
            return listOf(
                MoshFragment(
                    id = messageId,
                    fragmentNumber = 0,
                    finalFragment = true,
                    contents = ByteArray(0),
                ),
            )
        }
        val expectedCount = (encodedInstruction.size + maxFragmentData - 1) / maxFragmentData
        if (expectedCount > 0x7FFF) {
            throw MoshWireException.TooManyFragments(expectedCount, 0x7FFF)
        }

        val fragments = ArrayList<MoshFragment>(expectedCount)
        var offset = 0
        var index = 0
        while (offset < encodedInstruction.size) {
            val end = minOf(offset + maxFragmentData, encodedInstruction.size)
            fragments.add(
                MoshFragment(
                    id = messageId,
                    fragmentNumber = index and 0x7FFF,
                    finalFragment = (end == encodedInstruction.size),
                    contents = encodedInstruction.copyOfRange(offset, end),
                ),
            )
            offset = end
            index += 1
        }
        return fragments
    }
}

class MoshFragmentAssembly(
    val maxFragments: Int = MoshWire.MAX_REASSEMBLY_FRAGMENTS,
    val maxAssembledBytes: Int = MoshWire.MAX_REASSEMBLY_BYTES,
) {
    private var currentId: Long? = null
    private val fragments = HashMap<Int, ByteArray>()
    private var totalFragments: Int? = null
    private var accumulatedBytes: Int = 0

    fun reset() {
        currentId = null
        fragments.clear()
        totalFragments = null
        accumulatedBytes = 0
    }

    fun add(fragment: MoshFragment): Boolean {
        val index = fragment.fragmentNumber
        if (index < 0 || index >= maxFragments) {
            return false
        }
        if (currentId != fragment.id) {
            reset()
            currentId = fragment.id
        }

        val knownTotal = totalFragments
        if (knownTotal != null && index >= knownTotal) {
            return false
        }
        if (fragment.finalFragment) {
            val proposedTotal = index + 1
            if (proposedTotal > maxFragments) {
                return false
            }
            if (knownTotal != null && knownTotal != proposedTotal) {
                return false
            }
            totalFragments = proposedTotal
            val iter = fragments.entries.iterator()
            while (iter.hasNext()) {
                val entry = iter.next()
                if (entry.key > index) {
                    accumulatedBytes -= entry.value.size
                    iter.remove()
                }
            }
        }

        val existingSize = fragments[index]?.size ?: 0
        val newTotalBytes = accumulatedBytes - existingSize + fragment.contents.size
        if (newTotalBytes > maxAssembledBytes) {
            return false
        }
        fragments[index] = fragment.contents.copyOf()
        accumulatedBytes = newTotalBytes

        val total = totalFragments ?: return false
        return fragments.size == total
    }

    fun assembled(): ByteArray {
        val total = totalFragments ?: throw MoshWireException.FragmentIncomplete()
        val out = ByteArrayOutputStream(accumulatedBytes)
        for (index in 0 until total) {
            val chunk = fragments[index] ?: throw MoshWireException.MissingFragment(index)
            out.write(chunk)
        }
        reset()
        return out.toByteArray()
    }
}

const val MOSH_SERVER_MISSING_MARKER: String = "__SHINPHONY_MOSH_SERVER_MISSING__"

enum class MoshBootstrapErrorKind {
    MISSING_SERVER,
    INVALID_CONNECT_LINE,
    INVALID_PORT,
    INVALID_KEY,
    PERMISSION_DENIED,
}

class MoshBootstrapException(
    val kind: MoshBootstrapErrorKind,
    val output: String? = null,
) : RuntimeException("Mosh bootstrap failed ($kind)")

data class MoshConnectInfo(
    val port: Int,
    val key: MoshKey,
    val serverPid: Int? = null,
    val rawOutput: String,
) {
    override fun toString(): String = "MoshConnectInfo(port=$port, key=REDACTED, serverPid=$serverPid)"
}

object MoshConnectParser {
    private val pidRegex = Regex("""pid\s*=\s*([0-9]+)""")
    private val whitespaceRegex = Regex("""\s+""")

    fun parse(output: String): MoshConnectInfo {
        val normalized = output.replace("\r\n", "\n")
        var firstError: MoshBootstrapErrorKind? = null

        for (rawLine in normalized.split('\n')) {
            val markerIdx = rawLine.indexOf("MOSH CONNECT")
            if (markerIdx < 0) continue

            val fields = rawLine.substring(markerIdx).trim().split(whitespaceRegex)
            if (fields.size < 4 || fields[0] != "MOSH" || fields[1] != "CONNECT") {
                if (firstError == null) firstError = MoshBootstrapErrorKind.INVALID_CONNECT_LINE
                continue
            }

            val port = fields[2].toIntOrNull()
            if (port == null || port !in 1..65535) {
                if (firstError == null) firstError = MoshBootstrapErrorKind.INVALID_PORT
                continue
            }

            val parsedKey = try {
                MoshKey.fromPrintable(fields[3])
            } catch (_: MoshCryptoException) {
                if (firstError == null) firstError = MoshBootstrapErrorKind.INVALID_KEY
                continue
            }

            val pid = pidRegex.find(normalized)?.groupValues?.getOrNull(1)?.toIntOrNull()
            val redactedOutput = normalized.replace(fields[3], "<REDACTED>")
            return MoshConnectInfo(
                port = port,
                key = parsedKey,
                serverPid = pid,
                rawOutput = redactedOutput,
            )
        }

        val classified = classifyFailure(normalized)
        throw MoshBootstrapException(classified ?: firstError ?: MoshBootstrapErrorKind.INVALID_CONNECT_LINE, normalized)
    }

    fun classifyFailure(output: String): MoshBootstrapErrorKind? {
        val lower = output.lowercase()
        if (lower.contains("permission denied")) {
            return MoshBootstrapErrorKind.PERMISSION_DENIED
        }
        if (output.contains(MOSH_SERVER_MISSING_MARKER)) {
            return MoshBootstrapErrorKind.MISSING_SERVER
        }
        if (lower.contains("command not found") && lower.contains("mosh-server")) {
            return MoshBootstrapErrorKind.MISSING_SERVER
        }
        if (lower.contains("mosh-server") &&
            (lower.contains("not found") || lower.contains("no such file or directory"))
        ) {
            return MoshBootstrapErrorKind.MISSING_SERVER
        }
        return null
    }
}

object MoshServerCommand {
    const val DEFAULT_SERVER_BINARY: String = "mosh-server"
    const val DEFAULT_LOCALE: String = "en_US.UTF-8"

    fun quotePosixShell(value: String): String {
        if (value.isEmpty()) return "''"
        return "'" + value.replace("'", "'\"'\"'") + "'"
    }

    fun build(
        serverBinary: String = DEFAULT_SERVER_BINARY,
        portRangeStart: Int? = null,
        portRangeEnd: Int? = null,
        locale: String = DEFAULT_LOCALE,
        startupCommand: String? = null,
    ): String {
        val safeLocale = sanitizeLocale(locale)
        val trimmedBinary = serverBinary.trim().ifEmpty { DEFAULT_SERVER_BINARY }
        val binaryToken = if (trimmedBinary == DEFAULT_SERVER_BINARY) {
            DEFAULT_SERVER_BINARY
        } else {
            quotePosixShell(trimmedBinary)
        }

        val invokeCmd = StringBuilder()
        invokeCmd.append(binaryToken)
        invokeCmd.append(" new -s -c 256 -l LANG=").append(safeLocale)

        if (portRangeStart != null || portRangeEnd != null) {
            val rawStart = (portRangeStart ?: portRangeEnd!!).coerceIn(1, 65535)
            val rawEnd = (portRangeEnd ?: portRangeStart!!).coerceIn(1, 65535)
            val lo = minOf(rawStart, rawEnd)
            val hi = maxOf(rawStart, rawEnd)
            invokeCmd.append(" -p ").append(lo).append(':').append(hi)
        }

        if (!startupCommand.isNullOrBlank()) {
            invokeCmd.append(" -- /bin/sh -lc ").append(quotePosixShell(startupCommand))
        }
        invokeCmd.append(" 2>&1")

        val body = buildString {
            append("export PATH=\"\$PATH:/opt/homebrew/bin:/usr/local/bin\"; ")
            append("export LANG=\"\${LANG:-").append(safeLocale).append("}\"; ")
            append("export LC_ALL=\"\${LC_ALL:-").append(safeLocale).append("}\"; ")
            append("if ! command -v ").append(binaryToken)
                .append(" >/dev/null 2>&1; then echo \"")
                .append(MOSH_SERVER_MISSING_MARKER)
                .append("\"; exit 127; fi; ")
            append(invokeCmd)
        }
        return "sh -lc ${quotePosixShell(body)}"
    }

    private fun sanitizeLocale(locale: String): String {
        val trimmed = locale.trim()
        if (trimmed.isEmpty()) return DEFAULT_LOCALE
        val safe = trimmed.all { ch ->
            ch in 'A'..'Z' || ch in 'a'..'z' || ch in '0'..'9' || ch == '-' || ch == '.' || ch == '@' || ch == '_'
        }
        return if (safe) trimmed else DEFAULT_LOCALE
    }
}
