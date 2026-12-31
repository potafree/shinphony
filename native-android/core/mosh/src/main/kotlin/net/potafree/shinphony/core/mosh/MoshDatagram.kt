package net.potafree.shinphony.core.mosh

class MoshDatagramCodec(
    private val cipher: OcbCipher,
) {
    constructor(key: MoshKey) : this(OcbCipher(key))

    constructor(keyBytes: ByteArray) : this(OcbCipher(keyBytes))

    fun encodePacket(packet: MoshPacket): ByteArray {
        val directionalSequence = MoshWire.directionalSequence(packet.sequence, packet.direction)
        val plaintext = ByteArray(4 + packet.payload.size)
        val tsBytes = MoshWire.uint16Bytes(packet.timestamp)
        val tsReplyBytes = MoshWire.uint16Bytes(packet.timestampReply)
        plaintext[0] = tsBytes[0]
        plaintext[1] = tsBytes[1]
        plaintext[2] = tsReplyBytes[0]
        plaintext[3] = tsReplyBytes[1]
        System.arraycopy(packet.payload, 0, plaintext, 4, packet.payload.size)

        val sealed = cipher.seal(
            plaintext = plaintext,
            nonce = OcbNonce.from(messageId = 0, sequence = directionalSequence),
        )

        val datagram = ByteArray(8 + sealed.ciphertext.size + sealed.tag.size)
        val seqBytes = MoshWire.uint64Bytes(directionalSequence)
        System.arraycopy(seqBytes, 0, datagram, 0, 8)
        System.arraycopy(sealed.ciphertext, 0, datagram, 8, sealed.ciphertext.size)
        System.arraycopy(sealed.tag, 0, datagram, 8 + sealed.ciphertext.size, sealed.tag.size)
        return datagram
    }

    fun encodeClearPacketBytes(clearPacketBytes: ByteArray): ByteArray =
        encodePacket(MoshPacketCodec.decode(clearPacketBytes))

    fun decodePacket(
        datagram: ByteArray,
        expectedDirection: MoshDirection? = null,
    ): MoshPacket {
        if (datagram.size < MIN_DATAGRAM_BYTES) {
            throw MoshWireException.Truncated()
        }
        val directionalSequence = MoshWire.readUInt64(datagram, 0)
        val (sequence, direction) = MoshWire.splitDirectionalSequence(directionalSequence)
        if (expectedDirection != null && direction != expectedDirection) {
            throw MoshWireException.UnexpectedDirection(expected = expectedDirection, actual = direction)
        }

        val tagStart = datagram.size - TAG_BYTES
        val ciphertext = datagram.copyOfRange(8, tagStart)
        val tag = datagram.copyOfRange(tagStart, datagram.size)
        val plaintext = cipher.open(
            ciphertext = ciphertext,
            nonce = OcbNonce.from(messageId = 0, sequence = directionalSequence),
            tag = tag,
        )
        if (plaintext.size < 4) {
            throw MoshWireException.Truncated()
        }
        return MoshPacket(
            sequence = sequence,
            direction = direction,
            timestamp = MoshWire.readUInt16(plaintext, 0),
            timestampReply = MoshWire.readUInt16(plaintext, 2),
            payload = plaintext.copyOfRange(4, plaintext.size),
        )
    }

    fun decodeClearPacketBytes(datagram: ByteArray): ByteArray =
        MoshPacketCodec.encode(decodePacket(datagram))

    companion object {
        private const val TAG_BYTES: Int = 16
        private const val MIN_DATAGRAM_BYTES: Int = 8 + TAG_BYTES
    }
}
