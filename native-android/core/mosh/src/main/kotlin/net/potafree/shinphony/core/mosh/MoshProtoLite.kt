package net.potafree.shinphony.core.mosh

import java.io.ByteArrayOutputStream

sealed class ProtoLiteException(message: String) : RuntimeException(message) {
    class Truncated : ProtoLiteException("Protobuf message truncated")
    class MalformedVarint : ProtoLiteException("Malformed protobuf varint")
    class UnsupportedWireType(val wireType: Long) : ProtoLiteException("Unsupported wire type: $wireType")
    class InvalidFieldNumber(val fieldNumber: Long) : ProtoLiteException("Invalid field number: $fieldNumber")
    class InvalidLength(val length: Long) : ProtoLiteException("Invalid length-delimited size: $length")
    class MissingRequiredField(val fieldName: String) : ProtoLiteException("Missing required field: $fieldName")
}

data class TransportInstruction(
    val protocolVersion: Int? = null,
    val oldNum: Long? = null,
    val newNum: Long? = null,
    val ackNum: Long? = null,
    val throwawayNum: Long? = null,
    val diff: ByteArray? = null,
    val chaff: ByteArray? = null,
) {
    fun encoded(): ByteArray {
        val writer = ProtoWriter()
        if (protocolVersion != null) writer.writeVarintField(1L, protocolVersion.toLong() and 0xFFFF_FFFFL)
        if (oldNum != null) writer.writeVarintField(2L, oldNum)
        if (newNum != null) writer.writeVarintField(3L, newNum)
        if (ackNum != null) writer.writeVarintField(4L, ackNum)
        if (throwawayNum != null) writer.writeVarintField(5L, throwawayNum)
        if (diff != null) writer.writeBytesField(6L, diff)
        if (chaff != null) writer.writeBytesField(7L, chaff)
        return writer.toByteArray()
    }

    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is TransportInstruction) return false
        return protocolVersion == other.protocolVersion &&
            oldNum == other.oldNum &&
            newNum == other.newNum &&
            ackNum == other.ackNum &&
            throwawayNum == other.throwawayNum &&
            diff.contentEqualsOrNull(other.diff) &&
            chaff.contentEqualsOrNull(other.chaff)
    }

    override fun hashCode(): Int {
        var result = protocolVersion ?: 0
        result = 31 * result + (oldNum?.hashCode() ?: 0)
        result = 31 * result + (newNum?.hashCode() ?: 0)
        result = 31 * result + (ackNum?.hashCode() ?: 0)
        result = 31 * result + (throwawayNum?.hashCode() ?: 0)
        result = 31 * result + (diff?.contentHashCode() ?: 0)
        result = 31 * result + (chaff?.contentHashCode() ?: 0)
        return result
    }

    companion object {
        fun decode(data: ByteArray): TransportInstruction {
            val reader = ProtoReader(data)
            var protocolVersion: Int? = null
            var oldNum: Long? = null
            var newNum: Long? = null
            var ackNum: Long? = null
            var throwawayNum: Long? = null
            var diff: ByteArray? = null
            var chaff: ByteArray? = null

            while (!reader.isAtEnd) {
                val (field, wireType) = reader.readFieldHeader()
                when {
                    field == 1L && wireType == ProtoWireType.VARINT -> protocolVersion = reader.readVarint().toInt()
                    field == 2L && wireType == ProtoWireType.VARINT -> oldNum = reader.readVarint()
                    field == 3L && wireType == ProtoWireType.VARINT -> newNum = reader.readVarint()
                    field == 4L && wireType == ProtoWireType.VARINT -> ackNum = reader.readVarint()
                    field == 5L && wireType == ProtoWireType.VARINT -> throwawayNum = reader.readVarint()
                    field == 6L && wireType == ProtoWireType.LENGTH_DELIMITED -> diff = reader.readLengthDelimited()
                    field == 7L && wireType == ProtoWireType.LENGTH_DELIMITED -> chaff = reader.readLengthDelimited()
                    else -> reader.skip(wireType)
                }
            }

            return TransportInstruction(
                protocolVersion = protocolVersion,
                oldNum = oldNum,
                newNum = newNum,
                ackNum = ackNum,
                throwawayNum = throwawayNum,
                diff = diff,
                chaff = chaff,
            )
        }
    }
}

sealed interface HostInstruction {
    data class HostBytes(val bytes: ByteArray) : HostInstruction {
        override fun equals(other: Any?): Boolean = other is HostBytes && bytes.contentEquals(other.bytes)
        override fun hashCode(): Int = bytes.contentHashCode()
    }

    data class Resize(val width: Int, val height: Int) : HostInstruction

    data class EchoAck(val echoAckNum: Long) : HostInstruction
}

data class HostMessage(
    val instructions: List<HostInstruction> = emptyList(),
) {
    fun encoded(): ByteArray {
        val writer = ProtoWriter()
        for (instruction in instructions) {
            writer.writeBytesField(1L, encodeHostInstruction(instruction))
        }
        return writer.toByteArray()
    }

    companion object {
        fun decode(data: ByteArray): HostMessage {
            val reader = ProtoReader(data)
            val instructions = ArrayList<HostInstruction>()
            while (!reader.isAtEnd) {
                val (field, wireType) = reader.readFieldHeader()
                if (field == 1L && wireType == ProtoWireType.LENGTH_DELIMITED) {
                    instructions.add(decodeHostInstruction(reader.readLengthDelimited()))
                } else {
                    reader.skip(wireType)
                }
            }
            return HostMessage(instructions)
        }

        private fun encodeHostInstruction(instruction: HostInstruction): ByteArray {
            val writer = ProtoWriter()
            when (instruction) {
                is HostInstruction.HostBytes -> {
                    val inner = ProtoWriter().apply { writeBytesField(4L, instruction.bytes) }
                    writer.writeBytesField(2L, inner.toByteArray())
                }
                is HostInstruction.Resize -> {
                    val inner = ProtoWriter().apply {
                        writeVarintField(5L, instruction.width.toLong())
                        writeVarintField(6L, instruction.height.toLong())
                    }
                    writer.writeBytesField(3L, inner.toByteArray())
                }
                is HostInstruction.EchoAck -> {
                    val inner = ProtoWriter().apply { writeVarintField(8L, instruction.echoAckNum) }
                    writer.writeBytesField(7L, inner.toByteArray())
                }
            }
            return writer.toByteArray()
        }

        private fun decodeHostInstruction(data: ByteArray): HostInstruction {
            val reader = ProtoReader(data)
            var result: HostInstruction? = null
            while (!reader.isAtEnd) {
                val (field, wireType) = reader.readFieldHeader()
                when {
                    field == 2L && wireType == ProtoWireType.LENGTH_DELIMITED ->
                        result = decodeHostBytes(reader.readLengthDelimited())
                    field == 3L && wireType == ProtoWireType.LENGTH_DELIMITED ->
                        result = decodeHostResize(reader.readLengthDelimited())
                    field == 7L && wireType == ProtoWireType.LENGTH_DELIMITED ->
                        result = decodeHostEchoAck(reader.readLengthDelimited())
                    else -> reader.skip(wireType)
                }
            }
            return result ?: throw ProtoLiteException.MissingRequiredField("HostInstruction")
        }

        private fun decodeHostBytes(data: ByteArray): HostInstruction.HostBytes {
            val reader = ProtoReader(data)
            var bytes = ByteArray(0)
            while (!reader.isAtEnd) {
                val (field, wireType) = reader.readFieldHeader()
                if (field == 4L && wireType == ProtoWireType.LENGTH_DELIMITED) {
                    bytes = reader.readLengthDelimited()
                } else {
                    reader.skip(wireType)
                }
            }
            return HostInstruction.HostBytes(bytes)
        }

        private fun decodeHostResize(data: ByteArray): HostInstruction.Resize {
            val reader = ProtoReader(data)
            var width = 0
            var height = 0
            while (!reader.isAtEnd) {
                val (field, wireType) = reader.readFieldHeader()
                when {
                    field == 5L && wireType == ProtoWireType.VARINT -> width = reader.readVarint().toInt()
                    field == 6L && wireType == ProtoWireType.VARINT -> height = reader.readVarint().toInt()
                    else -> reader.skip(wireType)
                }
            }
            return HostInstruction.Resize(width = width, height = height)
        }

        private fun decodeHostEchoAck(data: ByteArray): HostInstruction.EchoAck {
            val reader = ProtoReader(data)
            var ack = 0L
            while (!reader.isAtEnd) {
                val (field, wireType) = reader.readFieldHeader()
                if (field == 8L && wireType == ProtoWireType.VARINT) {
                    ack = reader.readVarint()
                } else {
                    reader.skip(wireType)
                }
            }
            return HostInstruction.EchoAck(ack)
        }
    }
}

sealed interface UserInstruction {
    data class Keystroke(val bytes: ByteArray) : UserInstruction {
        override fun equals(other: Any?): Boolean = other is Keystroke && bytes.contentEquals(other.bytes)
        override fun hashCode(): Int = bytes.contentHashCode()
    }

    data class Resize(val width: Int, val height: Int) : UserInstruction
}

data class UserMessage(
    val instructions: List<UserInstruction> = emptyList(),
) {
    fun encoded(): ByteArray {
        val writer = ProtoWriter()
        for (instruction in instructions) {
            writer.writeBytesField(1L, encodeUserInstruction(instruction))
        }
        return writer.toByteArray()
    }

    companion object {
        fun decode(data: ByteArray): UserMessage {
            val reader = ProtoReader(data)
            val instructions = ArrayList<UserInstruction>()
            while (!reader.isAtEnd) {
                val (field, wireType) = reader.readFieldHeader()
                if (field == 1L && wireType == ProtoWireType.LENGTH_DELIMITED) {
                    instructions.add(decodeUserInstruction(reader.readLengthDelimited()))
                } else {
                    reader.skip(wireType)
                }
            }
            return UserMessage(instructions)
        }

        private fun encodeUserInstruction(instruction: UserInstruction): ByteArray {
            val writer = ProtoWriter()
            when (instruction) {
                is UserInstruction.Keystroke -> {
                    val inner = ProtoWriter().apply { writeBytesField(4L, instruction.bytes) }
                    writer.writeBytesField(2L, inner.toByteArray())
                }
                is UserInstruction.Resize -> {
                    val inner = ProtoWriter().apply {
                        writeVarintField(5L, instruction.width.toLong())
                        writeVarintField(6L, instruction.height.toLong())
                    }
                    writer.writeBytesField(3L, inner.toByteArray())
                }
            }
            return writer.toByteArray()
        }

        private fun decodeUserInstruction(data: ByteArray): UserInstruction {
            val reader = ProtoReader(data)
            var result: UserInstruction? = null
            while (!reader.isAtEnd) {
                val (field, wireType) = reader.readFieldHeader()
                when {
                    field == 2L && wireType == ProtoWireType.LENGTH_DELIMITED ->
                        result = decodeKeystroke(reader.readLengthDelimited())
                    field == 3L && wireType == ProtoWireType.LENGTH_DELIMITED ->
                        result = decodeResize(reader.readLengthDelimited())
                    else -> reader.skip(wireType)
                }
            }
            return result ?: throw ProtoLiteException.MissingRequiredField("UserInstruction")
        }

        private fun decodeKeystroke(data: ByteArray): UserInstruction.Keystroke {
            val reader = ProtoReader(data)
            var bytes = ByteArray(0)
            while (!reader.isAtEnd) {
                val (field, wireType) = reader.readFieldHeader()
                if (field == 4L && wireType == ProtoWireType.LENGTH_DELIMITED) {
                    bytes = reader.readLengthDelimited()
                } else {
                    reader.skip(wireType)
                }
            }
            return UserInstruction.Keystroke(bytes)
        }

        private fun decodeResize(data: ByteArray): UserInstruction.Resize {
            val reader = ProtoReader(data)
            var width = 0
            var height = 0
            while (!reader.isAtEnd) {
                val (field, wireType) = reader.readFieldHeader()
                when {
                    field == 5L && wireType == ProtoWireType.VARINT -> width = reader.readVarint().toInt()
                    field == 6L && wireType == ProtoWireType.VARINT -> height = reader.readVarint().toInt()
                    else -> reader.skip(wireType)
                }
            }
            return UserInstruction.Resize(width = width, height = height)
        }
    }
}

private enum class ProtoWireType(val raw: Long) {
    VARINT(0L),
    FIXED64(1L),
    LENGTH_DELIMITED(2L),
    FIXED32(5L),
    ;

    companion object {
        fun fromRaw(raw: Long): ProtoWireType = when (raw) {
            0L -> VARINT
            1L -> FIXED64
            2L -> LENGTH_DELIMITED
            5L -> FIXED32
            else -> throw ProtoLiteException.UnsupportedWireType(raw)
        }
    }
}

private class ProtoWriter {
    private val out = ByteArrayOutputStream(64)

    fun writeVarintField(fieldNumber: Long, value: Long) {
        writeVarint((fieldNumber shl 3) or ProtoWireType.VARINT.raw)
        writeVarint(value)
    }

    fun writeBytesField(fieldNumber: Long, bytes: ByteArray) {
        writeVarint((fieldNumber shl 3) or ProtoWireType.LENGTH_DELIMITED.raw)
        writeVarint(bytes.size.toLong())
        out.write(bytes)
    }

    private fun writeVarint(value: Long) {
        var remaining = value
        while ((remaining and 0x7FL.inv()) != 0L) {
            out.write(((remaining and 0x7FL) or 0x80L).toInt())
            remaining = remaining ushr 7
        }
        out.write((remaining and 0x7FL).toInt())
    }

    fun toByteArray(): ByteArray = out.toByteArray()
}

private class ProtoReader(private val bytes: ByteArray) {
    private var offset = 0

    val isAtEnd: Boolean
        get() = offset >= bytes.size

    fun readFieldHeader(): Pair<Long, ProtoWireType> {
        val key = readVarint()
        val fieldNumber = key ushr 3
        if (fieldNumber <= 0L) {
            throw ProtoLiteException.InvalidFieldNumber(fieldNumber)
        }
        val wireType = ProtoWireType.fromRaw(key and 0x07L)
        return fieldNumber to wireType
    }

    fun readVarint(): Long {
        var result = 0L
        var shift = 0
        while (shift < 64) {
            if (offset >= bytes.size) {
                throw ProtoLiteException.Truncated()
            }
            val b = bytes[offset++].toInt() and 0xFF
            result = result or ((b.toLong() and 0x7FL) shl shift)
            if ((b and 0x80) == 0) {
                return result
            }
            shift += 7
        }
        throw ProtoLiteException.MalformedVarint()
    }

    fun readLengthDelimited(): ByteArray {
        val length = safeLength(readVarint())
        if (length > bytes.size - offset) {
            throw ProtoLiteException.Truncated()
        }
        val start = offset
        offset += length
        return bytes.copyOfRange(start, offset)
    }

    fun skip(wireType: ProtoWireType) {
        when (wireType) {
            ProtoWireType.VARINT -> readVarint()
            ProtoWireType.FIXED64 -> skipBytes(8)
            ProtoWireType.LENGTH_DELIMITED -> skipBytes(safeLength(readVarint()))
            ProtoWireType.FIXED32 -> skipBytes(4)
        }
    }

    private fun skipBytes(count: Int) {
        if (count < 0) {
            throw ProtoLiteException.InvalidLength(count.toLong())
        }
        if (count > bytes.size - offset) {
            throw ProtoLiteException.Truncated()
        }
        offset += count
    }

    private fun safeLength(rawLength: Long): Int {
        if (rawLength < 0L || rawLength > Int.MAX_VALUE.toLong()) {
            throw ProtoLiteException.InvalidLength(rawLength)
        }
        return rawLength.toInt()
    }
}

private fun ByteArray?.contentEqualsOrNull(other: ByteArray?): Boolean =
    if (this == null) other == null else other != null && this.contentEquals(other)
