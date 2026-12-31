import Foundation

public struct MoshEncryptedDatagramCodec: Sendable {
    private let cipher: OCBCipher

    public init(key: Data) throws {
        self.cipher = try OCBCipher(key: key)
    }

    public func encodePacket(_ packet: MoshPacket) throws -> Data {
        let directionalSequence = MoshWire.directionalSequence(
            sequence: packet.sequence,
            direction: packet.direction
        )
        var plaintext = Data()
        plaintext.reserveCapacity(4 + packet.payload.count)
        plaintext.append(MoshWire.uint16Bytes(packet.timestamp))
        plaintext.append(MoshWire.uint16Bytes(packet.timestampReply))
        plaintext.append(packet.payload)

        let sealed = try cipher.seal(
            plaintext: plaintext,
            nonce: OCBNonce.from(messageId: 0, sequence: directionalSequence)
        )

        var datagram = Data()
        datagram.reserveCapacity(8 + sealed.ciphertext.count + sealed.tag.count)
        datagram.append(MoshWire.uint64Bytes(directionalSequence))
        datagram.append(sealed.ciphertext)
        datagram.append(sealed.tag)
        return datagram
    }

    public func encodeClearPacketBytes(_ clearPacketBytes: Data) throws -> Data {
        try encodePacket(try MoshPacketCodec.decode(clearPacketBytes))
    }

    public func decodePacket(_ datagram: Data) throws -> MoshPacket {
        let clearBytes = try decodeClearPacketBytes(datagram)
        return try MoshPacketCodec.decode(clearBytes)
    }

    public func decodeClearPacketBytes(_ datagram: Data) throws -> Data {
        guard datagram.count >= 24 else {
            throw MoshWireError.truncated
        }

        let directionalSequence = try MoshWire.readUInt64(datagram, at: 0)
        let bodyStart = datagram.startIndex + 8
        let tagStart = datagram.endIndex - 16
        let ciphertext = Data(datagram[bodyStart..<tagStart])
        let tag = Data(datagram[tagStart..<datagram.endIndex])
        let plaintext = try cipher.open(
            ciphertext: ciphertext,
            nonce: OCBNonce.from(messageId: 0, sequence: directionalSequence),
            tag: tag
        )

        guard plaintext.count >= 4 else {
            throw MoshWireError.truncated
        }

        let split = MoshWire.splitDirectionalSequence(directionalSequence)
        let payloadStart = plaintext.startIndex + 4
        let packet = MoshPacket(
            sequence: split.sequence,
            direction: split.direction,
            timestamp: try MoshWire.readUInt16(plaintext, at: 0),
            timestampReply: try MoshWire.readUInt16(plaintext, at: 2),
            payload: Data(plaintext[payloadStart..<plaintext.endIndex])
        )
        return MoshPacketCodec.encode(packet)
    }
}
