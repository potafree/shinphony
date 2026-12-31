import XCTest
@testable import Sessions

final class SourceTests: XCTestCase {
    func testEchoSourceEchoesInputWhileRunning() {
        let source = EchoSource()
        var received: [Data] = []
        source.onOutput = { received.append($0) }
        source.start()
        source.send(Data("hi".utf8))
        XCTAssertEqual(received, [Data("hi".utf8)])
        XCTAssertEqual(source.state, .running)
    }

    func testEchoSourceDoesNotEchoAfterStop() {
        let source = EchoSource()
        var received: [Data] = []
        source.onOutput = { received.append($0) }
        source.start()
        source.stop()
        source.send(Data("hi".utf8))
        XCTAssertTrue(received.isEmpty)
        XCTAssertEqual(source.state, .stopped)
    }

    func testEchoSourceDoesNotEchoBeforeStart() {
        let source = EchoSource()
        var received: [Data] = []
        source.onOutput = { received.append($0) }
        source.send(Data("hi".utf8))
        XCTAssertTrue(received.isEmpty)
    }

    private func twoRecordReplay() throws -> Replay {
        try ReplayFile.parse(ReplayFile.serialize(
            id: "R2", name: "htop", description: "x", source: "test",
            columns: 120, rows: 40, mode: .paced,
            records: [
                ReplayRecord(delayMs: 16, data: Data("ab".utf8)),
                ReplayRecord(delayMs: 16, data: Data("c".utf8)),
            ]))
    }

    func testReplaySourceDeliversRecordsInOrder() throws {
        let source = ReplaySource(replay: try twoRecordReplay())
        var received: [Data] = []
        source.onOutput = { received.append($0) }
        XCTAssertTrue(source.deliverNextRecord())
        XCTAssertEqual(received, [Data("ab".utf8)])
        XCTAssertTrue(source.deliverNextRecord())
        XCTAssertEqual(received, [Data("ab".utf8), Data("c".utf8)])
        XCTAssertFalse(source.deliverNextRecord())
        XCTAssertEqual(source.state, .finished)
    }

    func testReplaySourceFloodDeliversAllOnStart() throws {
        let replay = try ReplayFile.parse(ReplayFile.serialize(
            id: "R5", name: "flood", description: "x", source: "test",
            columns: 120, rows: 40, mode: .flood,
            records: [
                ReplayRecord(delayMs: 0, data: Data("a".utf8)),
                ReplayRecord(delayMs: 0, data: Data("b".utf8)),
            ]))
        let source = ReplaySource(replay: replay)
        var received: [Data] = []
        source.onOutput = { received.append($0) }
        source.start()
        XCTAssertEqual(received, [Data("a".utf8), Data("b".utf8)])
        XCTAssertEqual(source.state, .finished)
    }

    func testReplaySourcePacedUsesInjectedScheduler() throws {
        var delays: [Int] = []
        var pending: [() -> Void] = []
        let source = ReplaySource(replay: try twoRecordReplay()) { delay, action in
            delays.append(delay)
            pending.append(action)
        }
        var received: [Data] = []
        source.onOutput = { received.append($0) }
        source.start()
        XCTAssertEqual(delays, [16])
        XCTAssertTrue(received.isEmpty)
        pending.removeFirst()()
        XCTAssertEqual(received, [Data("ab".utf8)])
        XCTAssertEqual(delays, [16, 16])
        pending.removeFirst()()
        XCTAssertEqual(received, [Data("ab".utf8), Data("c".utf8)])
        XCTAssertEqual(source.state, .finished)
    }

    func testReplaySourceCumulativeDelayMatchesDeclared() throws {
        let replay = try twoRecordReplay()
        XCTAssertEqual(replay.totalDelayMs, replay.header.declaredDurationMs)
    }
}
