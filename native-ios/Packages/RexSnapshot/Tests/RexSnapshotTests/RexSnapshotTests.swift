import XCTest
import Sessions
@testable import RexSnapshot

/// Port of test/rex_snapshot_native_test.dart, plus byte identity with the
/// Dart bridge output and the decoder fed the real snapshot.
final class RexSnapshotTests: XCTestCase {
    static let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    static let repoRoot = here.deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    static func snapshotFixture() throws -> Data {
        try Data(contentsOf: repoRoot.appendingPathComponent("fixtures/rex/preview25-restored.snapshot"))
    }

    static func dartRestoredVT() throws -> Data {
        try Data(contentsOf: here.appendingPathComponent("Fixtures/preview25-restored.dart.vt"))
    }

    func testRealPreview25SnapshotDecodesByteIdenticalToDart() throws {
        let snapshot = try Self.snapshotFixture()
        let restored = try RexSnapshot.decode(snapshot)
        XCTAssertEqual(restored, try Self.dartRestoredVT())
        XCTAssertEqual(restored.count, 174)
        let text = String(decoding: restored, as: UTF8.self)
        XCTAssertTrue(text.contains("SHINPHONY_REX_RESTORED"))
        XCTAssertFalse(text.contains("GHOSTSNP"))
        for cut in [0, 9, snapshot.count - 1] {
            XCTAssertThrowsError(try RexSnapshot.decode(snapshot.prefix(cut)), "cut at \(cut)") {
                XCTAssertEqual($0 as? RexSnapshotError, .invalid)
            }
        }
        XCTAssertThrowsError(try RexSnapshot.decode(Data(count: RexSnapshot.maxBytes + 1))) {
            XCTAssertEqual($0 as? RexSnapshotError, .limit)
        }
    }

    func testDecoderRestoresTheRealSnapshotThenLiveBytesThroughTheBridge() async throws {
        let collected = Collected()
        let decoder = RexTerminalDecoder(onControl: { _ in }, convert: RexSnapshot.converter)
        let reader = Task {
            do { for try await chunk in decoder.output { collected.add(chunk) } } catch {}
        }
        let live = Data("LIVE\r\n".utf8)
        var stream = try Self.snapshotFixture() + live
        while !stream.isEmpty {
            decoder.add(stream.prefix(7))
            stream = stream.dropFirst(7)
        }
        try await decoder.ready()
        let expected = try Self.dartRestoredVT() + live
        let deadline = Date().addingTimeInterval(2)
        while collected.bytes != expected && Date() < deadline { try await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertEqual(collected.bytes, expected)
        decoder.close()
        _ = await reader.value
    }

    func testABrokenSnapshotIsSnapshotUnsupported() async throws {
        let decoder = RexTerminalDecoder(onControl: { _ in }, convert: RexSnapshot.converter)
        let reader = Task { do { for try await _ in decoder.output {} } catch {} }
        decoder.add(Data("GHOSTSNP".utf8) + Data([1, 0]) + Data([6, 0, 0, 0, 0, 0, 0, 0, 0, 0]))
        do {
            try await decoder.ready()
            XCTFail("expected snapshot_unsupported")
        } catch {
            XCTAssertEqual((error as? RexFailure)?.code, "snapshot_unsupported")
        }
        _ = await reader.value
        decoder.close()
    }
}

final class Collected: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    func add(_ chunk: Data) { lock.withLock { data.append(chunk) } }
    var bytes: Data { lock.withLock { data } }
    var text: String { String(decoding: bytes, as: UTF8.self) }
    var count: Int { bytes.count }
}
