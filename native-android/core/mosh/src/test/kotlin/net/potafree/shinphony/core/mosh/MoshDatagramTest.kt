package net.potafree.shinphony.core.mosh

import org.junit.jupiter.api.Assertions.assertArrayEquals
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Test

class MoshDatagramTest {

    @Test
    fun encryptsAndDecryptsToServerDatagrams() {
        val key = MoshCrypto.hexToBytes("000102030405060708090A0B0C0D0E0F")
        val codec = MoshDatagramCodec(key)
        val packet = MoshPacket(
            sequence = 9L,
            direction = MoshDirection.TO_SERVER,
            timestamp = 123,
            timestampReply = 456,
            payload = byteArrayOf(0x10, 0x11),
        )

        val clearBytes = MoshPacketCodec.encode(packet)
        val datagram = codec.encodeClearPacketBytes(clearBytes)

        assertEquals(8 + 4 + packet.payload.size + 16, datagram.size)
        assertArrayEquals(byteArrayOf(0, 0, 0, 0, 0, 0, 0, 9), datagram.copyOf(8))
        assertArrayEquals(clearBytes, codec.decodeClearPacketBytes(datagram))
        assertEquals(packet, codec.decodePacket(datagram, expectedDirection = MoshDirection.TO_SERVER))
    }

    @Test
    fun preservesToClientDirectionBitAndRejectsWrongDirection() {
        val key = MoshCrypto.hexToBytes("000102030405060708090A0B0C0D0E0F")
        val codec = MoshDatagramCodec(key)
        val packet = MoshPacket(
            sequence = 123L,
            direction = MoshDirection.TO_CLIENT,
            timestamp = 1,
            timestampReply = 65534,
            payload = byteArrayOf(0xAA.toByte(), 0xBB.toByte(), 0xCC.toByte()),
        )

        val datagram = codec.encodePacket(packet)
        assertEquals(0x80.toByte(), datagram[0])

        val decoded = codec.decodePacket(datagram, expectedDirection = MoshDirection.TO_CLIENT)
        assertEquals(packet, decoded)

        assertThrows(MoshWireException.UnexpectedDirection::class.java) {
            codec.decodePacket(datagram, expectedDirection = MoshDirection.TO_SERVER)
        }
    }

    @Test
    fun timestamp16Avoids65535AndComputesWraparoundDifference() {
        assertEquals(0, MoshWire.timestamp16(0L))
        assertEquals(65534, MoshWire.timestamp16(65535L))
        assertEquals(65534, MoshWire.timestamp16(65534L))
        assertEquals(0, MoshWire.timestamp16(65536L))
        assertEquals(5, MoshWire.timestamp16(65541L))

        assertEquals(15, MoshWire.timestampDiff(newer = 10, older = 65531))
        assertEquals(100, MoshWire.timestampDiff(newer = 200, older = 100))
    }

    @Test
    fun rejectsTruncatedShortPlaintextAndTamperedDatagrams() {
        val key = MoshCrypto.hexToBytes("000102030405060708090A0B0C0D0E0F")
        val codec = MoshDatagramCodec(key)

        assertThrows(MoshWireException.Truncated::class.java) {
            codec.decodeClearPacketBytes(byteArrayOf(0x00, 0x01))
        }

        // Valid OCB3 tag over 3-byte plaintext (< 4-byte timestamp header) -> Truncated.
        val directional = MoshWire.directionalSequence(123L, MoshDirection.TO_CLIENT)
        val shortSeal = OcbCipher(key).seal(
            plaintext = byteArrayOf(0x01, 0x02, 0x03),
            nonce = OcbNonce.from(0, directional),
        )
        val shortPlainDatagram = MoshWire.uint64Bytes(directional) + shortSeal.ciphertext + shortSeal.tag
        assertThrows(MoshWireException.Truncated::class.java) {
            codec.decodeClearPacketBytes(shortPlainDatagram)
        }

        // Tampered tag -> AuthenticationFailed.
        val valid = codec.encodePacket(
            MoshPacket(
                sequence = 1L,
                direction = MoshDirection.TO_SERVER,
                timestamp = 2,
                timestampReply = 3,
                payload = byteArrayOf(0x44),
            ),
        )
        val tampered = valid.copyOf().apply { this[lastIndex] = (this[lastIndex].toInt() xor 0xFF).toByte() }
        assertThrows(MoshCryptoException.AuthenticationFailed::class.java) {
            codec.decodePacket(tampered)
        }
    }
}
