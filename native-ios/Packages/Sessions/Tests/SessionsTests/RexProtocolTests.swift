import XCTest
@testable import Sessions

/// Port of test/rex_protocol_test.dart (4 cases). The real-snapshot bridge
/// checks live in the RexSnapshot package.
final class RexProtocolTests: XCTestCase {
    static func envelope() -> Data {
        Data("GHOSTSNP".utf8) + Data([1, 0]) + Data([6, 0, 0, 0, 0, 0, 0, 0, 0, 0])
    }

    private final class Collected: @unchecked Sendable {
        private let lock = NSLock()
        private var bytes = Data()
        private var controls: [[String: Any]] = []
        private var errors: [Error] = []
        func add(_ data: Data) { lock.withLock { bytes.append(data) } }
        func control(_ value: [String: Any]) { lock.withLock { controls.append(value) } }
        func error(_ error: Error) { lock.withLock { errors.append(error) } }
        var text: String { lock.withLock { String(decoding: bytes, as: UTF8.self) } }
        var controlTypes: [String] { lock.withLock { controls.compactMap { $0["type"] as? String } } }
        var errorCount: Int { lock.withLock { errors.count } }
    }

    private func drain(_ decoder: RexTerminalDecoder, into collected: Collected) -> Task<Void, Never> {
        Task {
            do {
                for try await chunk in decoder.output { collected.add(chunk) }
            } catch {
                collected.error(error)
            }
        }
    }

    // Dart: fragmented snapshot, queued UTF8, nonce-bound APC and live colors remain ordered
    func testFragmentedSnapshotQueuedUTF8NonceBoundAPCAndLiveColorsRemainOrdered() async throws {
        let conversion = RexPromise<Data>()
        let collected = Collected()
        let decoder = RexTerminalDecoder(onControl: { collected.control($0) },
                                         convert: { _ in try await conversion.value() })
        decoder.nonce = "18446744073709551615"
        let reader = drain(decoder, into: collected)
        for byte in Self.envelope() { decoder.add(Data([byte])) }
        let vt = Data("中文\u{1b}[31mred\u{1b}[0m\u{1b}_rex1;18446744073709551615;{\"type\":\"child_exited\"}\u{1b}\\tail".utf8)
        for byte in vt { decoder.add(Data([byte])) }
        conversion.succeed(Data("RESTORED\r\n".utf8))
        try await decoder.ready()
        let ordered = await eventually { collected.text == "RESTORED\r\n中文\u{1b}[31mred\u{1b}[0mtail" }
        XCTAssertTrue(ordered, collected.text)
        XCTAssertEqual(collected.controlTypes, ["child_exited"])
        decoder.add(Data("\u{1b}_rex1;wrong;{\"type\":\"child_exited\"}\u{1b}\\ok".utf8))
        let appended = await eventually { collected.text.hasSuffix("tailok") }
        XCTAssertTrue(appended)
        XCTAssertEqual(collected.controlTypes.count, 1)
        decoder.close()
        _ = await reader.value
    }

    // Dart: invalid snapshot refuses before conversion
    func testInvalidSnapshotRefusesBeforeConversion() async throws {
        let converted = RexPromise<Void>()
        let collected = Collected()
        let decoder = RexTerminalDecoder(onControl: { _ in }, convert: { _ in
            converted.succeed(())
            throw RexFailure("must_not_call")
        })
        let reader = drain(decoder, into: collected)
        decoder.add(Data(count: 10))
        do {
            try await decoder.ready()
            XCTFail("expected a Rex failure")
        } catch {
            XCTAssertEqual(error as? RexFailure, RexFailure("unsupported_snapshot"))
        }
        _ = await reader.value
        XCTAssertFalse(converted.isResolved)
        XCTAssertEqual(collected.errorCount, 1)
        decoder.close()
    }

    // Dart: snapshot record sizes are bounded
    func testSnapshotRecordSizesAreBounded() async throws {
        let decoder = RexTerminalDecoder(onControl: { _ in }, convert: { _ in Data() })
        let reader = drain(decoder, into: Collected())
        var header = Data([1, 0])
        let size = UInt32(RexTerminalDecoder.maxBytes + 1)
        header += Data([UInt8(size & 0xff), UInt8((size >> 8) & 0xff), UInt8((size >> 16) & 0xff), UInt8(size >> 24), 0, 0, 0, 0])
        decoder.add(Data("GHOSTSNP".utf8) + Data([1, 0]) + header)
        do {
            try await decoder.ready()
            XCTFail("expected a Rex failure")
        } catch {
            XCTAssertEqual(error as? RexFailure, RexFailure("snapshot_limit"))
        }
        _ = await reader.value
        decoder.close()
    }

    // Dart: a snapshot the decoder refuses is a Rex failure with a code
    func testASnapshotTheDecoderRefusesIsARexFailureWithACode() async throws {
        let decoder = RexTerminalDecoder(onControl: { _ in }, convert: { _ in throw CocoaError(.coderReadCorrupt) })
        let reader = drain(decoder, into: Collected())
        decoder.add(Self.envelope())
        do {
            try await decoder.ready()
            XCTFail("expected a Rex failure")
        } catch {
            XCTAssertEqual((error as? RexFailure)?.code, "snapshot_unsupported")
        }
        _ = await reader.value
        decoder.close()
    }
}
