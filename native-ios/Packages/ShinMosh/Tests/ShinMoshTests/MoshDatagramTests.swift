import Foundation
import XCTest
@testable import ShinMosh

final class MoshDatagramTests: XCTestCase {
    func testEncryptsAndDecryptsClearMoshPackets() throws {
        let key = try moshHexToData("000102030405060708090A0B0C0D0E0F")
        let codec = try MoshEncryptedDatagramCodec(key: key)
        let packet = MoshPacket(
            sequence: 9,
            direction: .toServer,
            timestamp: 123,
            timestampReply: 456,
            payload: Data([0x10, 0x11])
        )

        let clearBytes = MoshPacketCodec.encode(packet)
        let datagram = try codec.encodeClearPacketBytes(clearBytes)

        XCTAssertFalse(datagram.isEmpty)
        XCTAssertEqual(datagram.count, 8 + 4 + packet.payload.count + 16)
        XCTAssertEqual(Data(datagram.prefix(8)), Data([0, 0, 0, 0, 0, 0, 0, 9]))
        XCTAssertEqual(try codec.decodeClearPacketBytes(datagram), clearBytes)
        XCTAssertEqual(try codec.decodePacket(datagram), packet)
    }

    func testPreservesToClientDirectionBitInEncryptedDatagrams() throws {
        let key = try moshHexToData("000102030405060708090A0B0C0D0E0F")
        let codec = try MoshEncryptedDatagramCodec(key: key)
        let packet = MoshPacket(
            sequence: 123,
            direction: .toClient,
            timestamp: 1,
            timestampReply: 65534,
            payload: Data([0xAA, 0xBB, 0xCC])
        )

        let datagram = try codec.encodePacket(packet)
        XCTAssertEqual(datagram.first, 0x80)

        let decoded = try codec.decodePacket(datagram)
        XCTAssertEqual(decoded.sequence, 123)
        XCTAssertEqual(decoded.direction, .toClient)
        XCTAssertEqual(decoded.timestamp, 1)
        XCTAssertEqual(decoded.timestampReply, 65534)
        XCTAssertEqual(decoded.payload, packet.payload)
    }

    func testRejectsTruncatedDatagramsAndDecryptedShortPlaintext() throws {
        let key = try moshHexToData("000102030405060708090A0B0C0D0E0F")
        let codec = try MoshEncryptedDatagramCodec(key: key)

        XCTAssertThrowsError(try codec.decodeClearPacketBytes(Data([0x00, 0x01]))) { error in
            XCTAssertEqual(error as? MoshWireError, .truncated)
        }

        let directional = MoshWire.directionalSequence(sequence: 123, direction: .toClient)
        let shortSeal = try OCBCipher(key: key).seal(
            plaintext: Data([0x01, 0x02, 0x03]),
            nonce: OCBNonce.from(messageId: 0, sequence: directional)
        )
        var shortPlainDatagram = MoshWire.uint64Bytes(directional)
        shortPlainDatagram.append(shortSeal.ciphertext)
        shortPlainDatagram.append(shortSeal.tag)

        XCTAssertThrowsError(try codec.decodeClearPacketBytes(shortPlainDatagram)) { error in
            XCTAssertEqual(error as? MoshWireError, .truncated)
        }
    }

    func testRejectsTamperedEncryptedDatagrams() throws {
        let key = try moshHexToData("000102030405060708090A0B0C0D0E0F")
        let codec = try MoshEncryptedDatagramCodec(key: key)
        let packet = MoshPacket(
            sequence: 1,
            direction: .toServer,
            timestamp: 2,
            timestampReply: 3,
            payload: Data([0x44])
        )
        var tampered = try codec.encodePacket(packet)
        tampered[tampered.count - 1] ^= 0xFF

        XCTAssertThrowsError(try codec.decodeClearPacketBytes(tampered)) { error in
            XCTAssertEqual(error as? OCBCipherError, .authenticationFailed)
        }
    }
}
