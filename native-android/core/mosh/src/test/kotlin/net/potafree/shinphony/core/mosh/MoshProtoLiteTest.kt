package net.potafree.shinphony.core.mosh

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Test

class MoshProtoLiteTest {

    @Test
    fun roundTripsTransportInstructionsAndSkipsUnknownFields() {
        val original = TransportInstruction(
            protocolVersion = 2,
            oldNum = 10L,
            newNum = 11L,
            ackNum = 9L,
            throwawayNum = 4L,
            diff = byteArrayOf(0xAA.toByte(), 0xBB.toByte()),
            chaff = byteArrayOf(0xCC.toByte()),
        )
        assertEquals(original, TransportInstruction.decode(original.encoded()))
        assertEquals(TransportInstruction(), TransportInstruction.decode(ByteArray(0)))

        val bytes = varintField(90, 1) +
            fixed64Field(91, ByteArray(8) { 0x44 }) +
            lengthDelimitedField(92, byteArrayOf(0x01, 0x02, 0x03)) +
            fixed32Field(93, byteArrayOf(0x0A, 0x0B, 0x0C, 0x0D)) +
            varintField(2, 777)
        assertEquals(777L, TransportInstruction.decode(bytes).oldNum)
    }

    @Test
    fun rejectsMalformedVarintsAndOversizedLengthsWithoutOom() {
        // Int64.MAX length on field 6 (tag 0x32) and unknown field 14 (tag 0x72)
        assertThrows(ProtoLiteException::class.java) {
            TransportInstruction.decode(byteArrayOf(0x32) + varint(Long.MAX_VALUE))
        }
        assertThrows(ProtoLiteException::class.java) {
            TransportInstruction.decode(byteArrayOf(0x72) + varint(Long.MAX_VALUE))
        }

        // Field number 0
        assertThrows(ProtoLiteException.InvalidFieldNumber::class.java) {
            TransportInstruction.decode(byteArrayOf(0x00))
        }
        // Unsupported wire type 3
        assertThrows(ProtoLiteException.UnsupportedWireType::class.java) {
            TransportInstruction.decode(byteArrayOf(0x0B))
        }
        // Truncated varint value
        assertThrows(ProtoLiteException.Truncated::class.java) {
            TransportInstruction.decode(byteArrayOf(0x08))
        }
        // 10 continuation bytes -> MalformedVarint
        assertThrows(ProtoLiteException.MalformedVarint::class.java) {
            TransportInstruction.decode(ByteArray(10) { 0x80.toByte() })
        }
        // Unsigned max 64-bit length (-1L bit pattern) -> InvalidLength
        assertThrows(ProtoLiteException.InvalidLength::class.java) {
            TransportInstruction.decode(tag(6, 2) + varint(-1L))
        }
    }

    @Test
    fun roundTripsHostMessagesAndHandlesUnknownFieldsAndErrors() {
        val message = HostMessage(
            instructions = listOf(
                HostInstruction.HostBytes(byteArrayOf(0x41, 0x42)),
                HostInstruction.Resize(width = -80, height = 24),
                HostInstruction.EchoAck(999L),
            ),
        )
        assertEquals(message, HostMessage.decode(message.encoded()))

        val hostBytesPayload = lengthDelimitedField(4, byteArrayOf(0xDE.toByte(), 0xAD.toByte())) + varintField(90, 7)
        val innerHostBytes = lengthDelimitedField(2, hostBytesPayload) + fixed32Field(20, byteArrayOf(1, 2, 3, 4))
        val resizePayload = varintField(5, -1L) + varintField(6, 200L) + fixed64Field(21, ByteArray(8) { 0x55 })
        val innerResize = lengthDelimitedField(3, resizePayload)
        val echoPayload = varintField(8, 1234L) + fixed32Field(22, byteArrayOf(9, 9, 9, 9))
        val innerEcho = lengthDelimitedField(7, echoPayload)

        val top = varintField(30, 10) +
            fixed64Field(31, ByteArray(8) { 0xAA.toByte() }) +
            lengthDelimitedField(32, byteArrayOf(0x01, 0x02)) +
            fixed32Field(33, byteArrayOf(0x10, 0x20, 0x30, 0x40)) +
            lengthDelimitedField(1, innerHostBytes) +
            lengthDelimitedField(1, innerResize) +
            lengthDelimitedField(1, innerEcho)

        val parsed = HostMessage.decode(top)
        assertEquals(3, parsed.instructions.size)
        assertEquals(HostInstruction.HostBytes(byteArrayOf(0xDE.toByte(), 0xAD.toByte())), parsed.instructions[0])
        assertEquals(HostInstruction.Resize(width = -1, height = 200), parsed.instructions[1])
        assertEquals(HostInstruction.EchoAck(1234L), parsed.instructions[2])

        assertThrows(ProtoLiteException.MissingRequiredField::class.java) {
            HostMessage.decode(lengthDelimitedField(1, ByteArray(0)))
        }
        assertThrows(ProtoLiteException.Truncated::class.java) {
            HostMessage.decode(byteArrayOf(0x0A, 0x02, 0x01))
        }
        assertThrows(ProtoLiteException.InvalidLength::class.java) {
            HostMessage.decode(tag(99, 2) + varint(-1L))
        }
    }

    @Test
    fun roundTripsUserMessagesAndReportsMissingPayload() {
        val message = UserMessage(
            instructions = listOf(
                UserInstruction.Keystroke(byteArrayOf(0x1B, 0x5B, 0x41)),
                UserInstruction.Resize(width = 120, height = 50),
            ),
        )
        assertEquals(message, UserMessage.decode(message.encoded()))

        val keystrokePayload = lengthDelimitedField(4, byteArrayOf(0x41)) + fixed32Field(91, byteArrayOf(1, 2, 3, 4))
        val innerKey = lengthDelimitedField(2, keystrokePayload) + varintField(40, 1)
        val resizePayload = varintField(5, -32L) + varintField(6, -24L) + fixed64Field(41, ByteArray(8) { 0xEE.toByte() })
        val innerResize = lengthDelimitedField(3, resizePayload)

        val top = varintField(50, 1) +
            fixed64Field(51, ByteArray(8) { 0x33 }) +
            fixed32Field(52, byteArrayOf(1, 2, 3, 4)) +
            lengthDelimitedField(1, innerKey) +
            lengthDelimitedField(1, innerResize)

        val parsed = UserMessage.decode(top)
        assertEquals(2, parsed.instructions.size)
        assertEquals(UserInstruction.Keystroke(byteArrayOf(0x41)), parsed.instructions[0])
        assertEquals(UserInstruction.Resize(width = -32, height = -24), parsed.instructions[1])

        assertThrows(ProtoLiteException.MissingRequiredField::class.java) {
            UserMessage.decode(lengthDelimitedField(1, ByteArray(0)))
        }
    }

    private fun tag(field: Long, wire: Long): ByteArray = varint((field shl 3) or wire)

    private fun varintField(number: Long, value: Long): ByteArray = tag(number, 0) + varint(value)

    private fun lengthDelimitedField(number: Long, payload: ByteArray): ByteArray =
        tag(number, 2) + varint(payload.size.toLong()) + payload

    private fun fixed64Field(number: Long, bytes: ByteArray): ByteArray = tag(number, 1) + bytes

    private fun fixed32Field(number: Long, bytes: ByteArray): ByteArray = tag(number, 5) + bytes

    private fun varint(value: Long): ByteArray {
        var remaining = value
        val out = ArrayList<Byte>(10)
        while ((remaining and 0x7FL.inv()) != 0L) {
            out.add(((remaining and 0x7FL) or 0x80L).toByte())
            remaining = remaining ushr 7
        }
        out.add((remaining and 0x7FL).toByte())
        return out.toByteArray()
    }
}
