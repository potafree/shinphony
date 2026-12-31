import Foundation
import XCTest
@testable import ShinMosh

final class MoshCompressionTests: XCTestCase {
    func testFL1InflateCappedAt8MiB() throws {
        let codec = MoshCompressionCodec()
        let limit = 8 * 1024 * 1024

        let tooLargeCompressed = try codec.compress(Data(count: limit + 1))
        XCTAssertThrowsError(try codec.decompress(tooLargeCompressed)) { error in
            XCTAssertEqual(error as? MoshCompressionError, .invalidCompressedData)
        }

        let exactCompressed = try codec.compress(Data(count: limit))
        XCTAssertEqual(try codec.decompress(exactCompressed).count, limit)
    }

    func testRoundTripsZlibPayloadsIncludingLargeMoshMessages() throws {
        let codec = MoshCompressionCodec()
        let payload = Data((0..<(256 * 1024)).map { UInt8($0 & 0xFF) })

        let compressed = try codec.compress(payload)
        XCTAssertFalse(compressed.isEmpty)
        XCTAssertEqual(try codec.decompress(compressed), payload)
        XCTAssertEqual(try codec.uncompress(compressed), payload)
    }

    func testHandlesEmptyInputLikeSwiftMoshCompressionAdapter() throws {
        let codec = MoshCompressionCodec()

        XCTAssertTrue(try codec.compress(Data()).isEmpty)
        XCTAssertTrue(try codec.decompress(Data()).isEmpty)
    }

    func testDecodesLibzCompatibleBytes() throws {
        let codec = MoshCompressionCodec()
        let libzCompressed = Data([
            0x78, 0x9C, 0xCB, 0x48, 0xCD, 0xC9, 0xC9, 0x57,
            0x28, 0xCF, 0x2F, 0xCA, 0x49, 0x01, 0x00, 0x1A,
            0x0B, 0x04, 0x5D,
        ])

        XCTAssertEqual(try codec.decompress(libzCompressed), Data("hello world".utf8))
    }

    func testReportsInvalidCompressedDataAndEmptyDecodedPayload() throws {
        let codec = MoshCompressionCodec()

        XCTAssertThrowsError(try codec.decompress(Data([0xFF, 0xFE, 0xFD, 0xFC]))) { error in
            XCTAssertEqual(error as? MoshCompressionError, .invalidCompressedData)
        }

        let zlibCompressedEmpty = Data([0x78, 0x9C, 0x03, 0x00, 0x00, 0x00, 0x00, 0x01])
        XCTAssertThrowsError(try codec.decompress(zlibCompressedEmpty)) { error in
            XCTAssertEqual(error as? MoshCompressionError, .invalidCompressedData)
        }
    }
}
