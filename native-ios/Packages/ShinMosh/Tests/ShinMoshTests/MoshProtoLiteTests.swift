import Foundation
import XCTest
@testable import ShinMosh

final class MoshProtoLiteTests: XCTestCase {
    func testFL1Int64MaxLengthTag0x32IsProtoError() {
        let bytes = Data([0x32] + varint(0x7FFF_FFFF_FFFF_FFFF))
        XCTAssertThrowsError(try TransportInstruction.decode(bytes)) { error in
            XCTAssertTrue(error is ProtoLiteError)
        }
    }

    func testFL1Int64MaxLengthTag0x72IsProtoError() {
        let bytes = Data([0x72] + varint(0x7FFF_FFFF_FFFF_FFFF))
        XCTAssertThrowsError(try TransportInstruction.decode(bytes)) { error in
            XCTAssertTrue(error is ProtoLiteError)
        }
    }

    func testRoundTripsTransportInstructionsAndSkipsUnknownFields() throws {
        let original = TransportInstruction(
            protocolVersion: 2,
            oldNum: 10,
            newNum: 11,
            ackNum: 9,
            throwawayNum: 4,
            diff: Data([0xAA, 0xBB]),
            chaff: Data([0xCC])
        )

        XCTAssertEqual(try TransportInstruction.decode(original.encoded()), original)
        XCTAssertEqual(try TransportInstruction.decode(Data()), TransportInstruction())

        let bytes = Data(
            varintField(90, 1)
            + fixed64Field(91, [UInt8](repeating: 0x44, count: 8))
            + lengthDelimitedField(92, [0x01, 0x02, 0x03])
            + fixed32Field(93, [0x0A, 0x0B, 0x0C, 0x0D])
            + varintField(2, 777)
        )
        XCTAssertEqual(try TransportInstruction.decode(bytes).oldNum, 777)
    }

    func testReportsTransportInstructionDecodeErrors() {
        XCTAssertThrowsError(try TransportInstruction.decode(Data([0x00]))) { error in
            XCTAssertEqual(error as? ProtoLiteError, .invalidFieldNumber(0))
        }
        XCTAssertThrowsError(try TransportInstruction.decode(Data([0x0B]))) { error in
            XCTAssertEqual(error as? ProtoLiteError, .unsupportedWireType(3))
        }
        XCTAssertThrowsError(try TransportInstruction.decode(Data([0x08]))) { error in
            XCTAssertEqual(error as? ProtoLiteError, .truncated)
        }
        XCTAssertThrowsError(try TransportInstruction.decode(Data(repeating: 0x80, count: 10))) { error in
            XCTAssertEqual(error as? ProtoLiteError, .malformedVarint)
        }

        let invalidLength = Data(tag(6, 2) + varint(0xFFFF_FFFF_FFFF_FFFF))
        XCTAssertThrowsError(try TransportInstruction.decode(invalidLength)) { error in
            XCTAssertEqual(error as? ProtoLiteError, .invalidLength(0xFFFF_FFFF_FFFF_FFFF))
        }
    }

    func testRoundTripsHostMessagesAndByteLevelDecodeBranches() throws {
        let message = HostMessage(instructions: [
            .hostBytes(Data([0x41, 0x42])),
            .resize(width: -80, height: 24),
            .echoAck(999),
        ])
        XCTAssertEqual(try HostMessage.decode(message.encoded()), message)

        let hostBytesPayload = lengthDelimitedField(4, [0xDE, 0xAD]) + varintField(90, 7)
        let innerHostBytes = lengthDelimitedField(2, hostBytesPayload) + fixed32Field(20, [1, 2, 3, 4])
        let resizePayload = varintField(5, UInt64(bitPattern: Int64(-1)))
            + varintField(6, 200)
            + fixed64Field(21, [UInt8](repeating: 0x55, count: 8))
        let innerResize = lengthDelimitedField(3, resizePayload)
        let echoPayload = varintField(8, 1234) + fixed32Field(22, [9, 9, 9, 9])
        let innerEcho = lengthDelimitedField(7, echoPayload)

        let top = Data(
            varintField(30, 10)
            + fixed64Field(31, [UInt8](repeating: 0xAA, count: 8))
            + lengthDelimitedField(32, [0x01, 0x02])
            + fixed32Field(33, [0x10, 0x20, 0x30, 0x40])
            + lengthDelimitedField(1, innerHostBytes)
            + lengthDelimitedField(1, innerResize)
            + lengthDelimitedField(1, innerEcho)
        )

        let parsed = try HostMessage.decode(top)
        XCTAssertEqual(parsed.instructions.count, 3)
        XCTAssertEqual(parsed.instructions[0], .hostBytes(Data([0xDE, 0xAD])))
        XCTAssertEqual(parsed.instructions[1], .resize(width: -1, height: 200))
        XCTAssertEqual(parsed.instructions[2], .echoAck(1234))
    }

    func testReportsHostMessageErrorPaths() {
        let missingInstructionPayload = Data(lengthDelimitedField(1, []))
        XCTAssertThrowsError(try HostMessage.decode(missingInstructionPayload)) { error in
            XCTAssertEqual(error as? ProtoLiteError, .missingRequiredField("HostInstruction"))
        }

        XCTAssertThrowsError(try HostMessage.decode(Data([0x0A, 0x02, 0x01]))) { error in
            XCTAssertEqual(error as? ProtoLiteError, .truncated)
        }

        let invalidLengthInSkip = Data(tag(99, 2) + varint(0xFFFF_FFFF_FFFF_FFFF))
        XCTAssertThrowsError(try HostMessage.decode(invalidLengthInSkip)) { error in
            XCTAssertEqual(error as? ProtoLiteError, .invalidLength(0xFFFF_FFFF_FFFF_FFFF))
        }
    }

    func testRoundTripsUserMessagesAndReportsMissingPayload() throws {
        let message = UserMessage(instructions: [
            .keystroke(Data([0x1B, 0x5B, 0x41])),
            .resize(width: 120, height: 50),
        ])
        XCTAssertEqual(try UserMessage.decode(message.encoded()), message)

        let keystrokePayload = lengthDelimitedField(4, [0x41]) + fixed32Field(91, [0x01, 0x02, 0x03, 0x04])
        let innerKey = lengthDelimitedField(2, keystrokePayload) + varintField(40, 1)
        let resizePayload = varintField(5, UInt64(bitPattern: Int64(-32)))
            + varintField(6, UInt64(bitPattern: Int64(-24)))
            + fixed64Field(41, [UInt8](repeating: 0xEE, count: 8))
        let innerResize = lengthDelimitedField(3, resizePayload)

        let top = Data(
            varintField(50, 1)
            + fixed64Field(51, [UInt8](repeating: 0x33, count: 8))
            + fixed32Field(52, [1, 2, 3, 4])
            + lengthDelimitedField(1, innerKey)
            + lengthDelimitedField(1, innerResize)
        )

        let parsed = try UserMessage.decode(top)
        XCTAssertEqual(parsed.instructions.count, 2)
        XCTAssertEqual(parsed.instructions[0], .keystroke(Data([0x41])))
        XCTAssertEqual(parsed.instructions[1], .resize(width: -32, height: -24))

        let missingInstructionPayload = Data(lengthDelimitedField(1, []))
        XCTAssertThrowsError(try UserMessage.decode(missingInstructionPayload)) { error in
            XCTAssertEqual(error as? ProtoLiteError, .missingRequiredField("UserInstruction"))
        }
    }

    private func tag(_ field: UInt64, _ wire: UInt64) -> [UInt8] {
        varint((field << 3) | wire)
    }

    private func varintField(_ number: UInt64, _ value: UInt64) -> [UInt8] {
        tag(number, 0) + varint(value)
    }

    private func lengthDelimitedField(_ number: UInt64, _ payload: [UInt8]) -> [UInt8] {
        tag(number, 2) + varint(UInt64(payload.count)) + payload
    }

    private func fixed64Field(_ number: UInt64, _ bytes: [UInt8]) -> [UInt8] {
        precondition(bytes.count == 8)
        return tag(number, 1) + bytes
    }

    private func fixed32Field(_ number: UInt64, _ bytes: [UInt8]) -> [UInt8] {
        precondition(bytes.count == 4)
        return tag(number, 5) + bytes
    }

    private func varint(_ value: UInt64) -> [UInt8] {
        var remaining = value
        var output: [UInt8] = []
        while remaining >= 0x80 {
            output.append(UInt8((remaining & 0x7F) | 0x80))
            remaining >>= 7
        }
        output.append(UInt8(remaining))
        return output
    }
}
