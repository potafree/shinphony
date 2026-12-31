import XCTest
@testable import Sessions

final class ReplayTests: XCTestCase {
    private func sampleData() throws -> Data {
        try ReplayFile.serialize(
            id: "R2", name: "htop", description: "test replay",
            source: "unit-test", columns: 120, rows: 40, mode: .paced,
            records: [
                ReplayRecord(delayMs: 16, data: Data([0x61, 0x62])),
                ReplayRecord(delayMs: 16, data: Data([0x63])),
            ])
    }

    func testRoundTripHeaderAndRecords() throws {
        let replay = try ReplayFile.parse(sampleData())
        XCTAssertEqual(replay.header.schema, "shinphony.term-replay.v1")
        XCTAssertEqual(replay.header.id, "R2")
        XCTAssertEqual(replay.header.columns, 120)
        XCTAssertEqual(replay.header.rows, 40)
        XCTAssertEqual(replay.header.mode, .paced)
        XCTAssertEqual(replay.header.recordCount, 2)
        XCTAssertEqual(replay.header.totalBytes, 3)
        XCTAssertEqual(replay.header.declaredDurationMs, 32)
        XCTAssertEqual(replay.records.map(\.delayMs), [16, 16])
        XCTAssertEqual(replay.records[0].data, Data([0x61, 0x62]))
        XCTAssertEqual(replay.records[1].data, Data([0x63]))
        XCTAssertEqual(replay.totalDelayMs, 32)
    }

    func testTruncatedHeaderReturnsError() {
        XCTAssertThrowsError(try ReplayFile.parse(Data("{\"schema\":partial".utf8))) { error in
            XCTAssertEqual(error as? ReplayError, .truncatedHeader)
        }
        XCTAssertThrowsError(try ReplayFile.parse(Data())) { error in
            XCTAssertEqual(error as? ReplayError, .truncatedHeader)
        }
    }

    func testTruncatedRecordReturnsError() throws {
        var data = try sampleData()
        data.removeLast(1) // cut the last payload byte
        XCTAssertThrowsError(try ReplayFile.parse(data)) { error in
            if case .truncatedPayload = error as? ReplayError {} else {
                XCTFail("expected truncatedPayload, got \(String(describing: error))")
            }
        }
    }

    func testTruncatedRecordHeaderReturnsError() throws {
        var data = try sampleData()
        data.removeLast(4) // cut into the last record's framing
        XCTAssertThrowsError(try ReplayFile.parse(data)) { error in
            if case .truncatedRecord = error as? ReplayError {} else {
                XCTFail("expected truncatedRecord, got \(String(describing: error))")
            }
        }
    }

    func testOversizedRecordReturnsErrorWithoutCrash() throws {
        // Rewrite the first record length to 0x7fffffff: the reader must
        // reject from the declared length, not try to allocate/copy it.
        var data = try sampleData()
        let newline = data.firstIndex(of: 0x0A)!
        let lenOffset = data.index(newline, offsetBy: 1 + 4)
        data[lenOffset] = 0x7F
        data[data.index(lenOffset, offsetBy: 1)] = 0xFF
        data[data.index(lenOffset, offsetBy: 2)] = 0xFF
        data[data.index(lenOffset, offsetBy: 3)] = 0xFF
        XCTAssertThrowsError(try ReplayFile.parse(data)) { error in
            XCTAssertEqual(error as? ReplayError, .recordTooLarge(length: 0x7FFF_FFFF))
        }
    }

    func testUnsupportedSchemaReturnsError() {
        let header = "{\"columns\":120,\"declared_duration_ms\":0,\"description\":\"x\",\"id\":\"R1\",\"mode\":\"flood\",\"name\":\"x\",\"payload_sha256\":\"00\",\"record_count\":0,\"rows\":40,\"schema\":\"shinphony.term-replay.v99\",\"source\":\"x\",\"total_bytes\":0}\n"
        XCTAssertThrowsError(try ReplayFile.parse(Data(header.utf8))) { error in
            XCTAssertEqual(error as? ReplayError, .unsupportedSchema("shinphony.term-replay.v99"))
        }
    }

    func testChecksumMismatchReturnsError() throws {
        var data = try sampleData()
        let newline = data.firstIndex(of: 0x0A)!
        let payloadOffset = data.index(newline, offsetBy: 1 + 8)
        data[payloadOffset] = 0x7A // 'a' -> 'z', framing otherwise intact
        XCTAssertThrowsError(try ReplayFile.parse(data)) { error in
            if case .checksumMismatch = error as? ReplayError {} else {
                XCTFail("expected checksumMismatch, got \(String(describing: error))")
            }
        }
    }

    func testSerializeIsDeterministic() throws {
        XCTAssertEqual(try sampleData(), try sampleData())
    }

    func testGeneratedR2ParsesWithDeclaredDuration() throws {
        // Integration with make_replay.py output when it has been
        // generated (native-ios/tool/make_replay.py); skipped otherwise.
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // SessionsTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // Sessions package
            .appendingPathComponent("../Bench/Fixtures/Replays/R2.term-replay")
            .standardizedFileURL
        guard let data = try? Data(contentsOf: url) else {
            throw XCTSkip("R2.term-replay not generated; run native-ios/tool/make_replay.py")
        }
        let replay = try ReplayFile.parse(data)
        XCTAssertEqual(replay.header.id, "R2")
        XCTAssertEqual(replay.header.mode, .paced)
        XCTAssertEqual(replay.header.declaredDurationMs, 10_000)
        XCTAssertEqual(replay.totalDelayMs, replay.header.declaredDurationMs)
        XCTAssertEqual(replay.payloadBytes, replay.header.totalBytes)
    }

    func testFloodRejectsNonZeroDelay() {
        XCTAssertThrowsError(try ReplayFile.serialize(
            id: "R5", name: "flood", description: "x", source: "x",
            columns: 120, rows: 40, mode: .flood,
            records: [ReplayRecord(delayMs: 5, data: Data([1]))])) { error in
            XCTAssertEqual(error as? ReplayError, .floodDelayNotZero)
        }
    }
}
