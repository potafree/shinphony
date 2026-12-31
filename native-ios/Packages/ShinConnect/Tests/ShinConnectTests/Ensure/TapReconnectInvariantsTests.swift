import Foundation
import ShinConnect
import ShinKit
import XCTest

@MainActor
final class TapReconnectInvariantsTests: XCTestCase {
    override func setUp() {
        super.setUp()
        SerialJobs.install()
    }

    override func tearDown() {
        SerialJobs.uninstall()
        super.tearDown()
    }

    private static let sequences = 300
    private static let floor = 100

    private func doneAfterSuspend(_ pane: String) -> ConnSequence {
        ConnSequence(seed: -1, events: [
            .tap(pane, beforeResume: false), .tick(15), .background, .socketDeath, .network(up: false, after: 0),
            .hostSlow(4), .network(up: true, after: 2), .tap(pane, beforeResume: false), .tick(30), .hostSlow(0),
            .tick(30),
        ])
    }

    private let retryAfterTimeout = ConnSequence(seed: -2, events: [
        .tap("hc:t1", beforeResume: false), .tick(15), .background, .socketDeath, .eof, .network(up: false, after: 0),
        .tap("hc:t1", beforeResume: false), .tick(45), .retry("hc:t1"), .network(up: true, after: 0), .hostSlow(4),
        .retry("hc:t1"), .tick(40), .hostSlow(0), .tick(30),
    ])

    private let frontDeadTab = ConnSequence(seed: -3, events: [
        .tap("hc:t1", beforeResume: false), .tick(15), .background, .socketDeath,
        .tap("hc:t1", beforeResume: false), .tick(40),
    ])

    private func tapBeforeResume(_ pane: String, seed: Int) -> ConnSequence {
        ConnSequence(seed: seed, events: [
            .tap("tmux:work", beforeResume: false), .tick(15), .tap("hc:t1", beforeResume: false), .tick(15),
            .background, .socketDeath, .tap(pane, beforeResume: true), .tick(40),
        ])
    }

    private func play(_ sequence: ConnSequence) async -> ConnectionRun {
        let run = ConnectionRun(sequence)
        var coverage = ConnCoverage()
        let violations = await run.play(coverage: &coverage)
        XCTAssertEqual(violations, [], sequence.describe)
        return run
    }

    private func assertEndsAttached(_ run: ConnectionRun, _ pane: String, file: StaticString = #filePath,
                                    line: UInt = #line) {
        let last = run.outcomes(pane).last { if case .held = $0 { return false } else { return true } }
        XCTAssertEqual(last?.connected?.attach, ConnModel.attach(pane), last?.label ?? "none", file: file, line: line)
    }

    func testHerdrDoneAfterSuspendHc() async {
        assertEndsAttached(await play(doneAfterSuspend("hc:t1")), "hc:t1")
    }

    func testTmuxDoneAfterSuspend() async {
        assertEndsAttached(await play(doneAfterSuspend("tmux:work")), "tmux:work")
    }

    func testRetryAfterTimeout() async {
        let run = await play(retryAfterTimeout)
        assertEndsAttached(run, "hc:t1")
        XCTAssertTrue(run.outcomes("hc:t1").contains { $0.failure?.attach == ConnModel.attach("hc:t1") })
    }

    func testFrontDeadTab() async {
        let run = await play(frontDeadTab)
        assertEndsAttached(run, "hc:t1")
        XCTAssertEqual(run.trace.entries.filter { $0.reason == "connect.probe_failed" }.count, 1)
        XCTAssertEqual(run.outcomes("hc:t1").last?.connected?.reused, false)
    }

    func testTapBeforeResumeTheDeferredConnectRunsOnceOnResume() async {
        let run = await play(tapBeforeResume("tmux:work", seed: -4))
        let deferred = run.trace.entries.filter { $0.reason == "connect.not_front" && $0.data["deferred"] != nil }
        XCTAssertEqual(deferred.count, 1)
        let start = run.trace.entries.firstIndex { $0.reason == "connect.not_front" } ?? 0
        let tapped = run.trace.entries[start...].filter {
            $0.reason == "connect.ensure" && $0.data["trigger"] == .string(EnsureEntry.tap.code)
        }
        XCTAssertEqual(tapped.count, 1, "\(tapped)")
        XCTAssertEqual(tapped.first?.outcome, .ok)
        assertEndsAttached(run, "tmux:work")
    }

    func testTapBeforeResumeOnTheTabTheTapOpens() async {
        assertEndsAttached(await play(tapBeforeResume("hc:t1", seed: -5)), "hc:t1")
    }

    func testD1D7ToD10SeededSequencesFollowTheRules() async {
        var coverage = ConnCoverage()
        for seed in 0..<Self.sequences {
            let sequence = ConnModel.generate(seed)
            let violations = await ConnectionRun(sequence).play(coverage: &coverage)
            guard violations.isEmpty else {
                return XCTFail("\(sequence.describe)\n\(violations.joined(separator: "\n"))")
            }
        }
        print("coverage: \(coverage.report)")
        XCTAssertEqual(coverage.missing(floor: Self.floor), [], coverage.report)
    }

    func testASequenceIsAPureFunctionOfItsSeed() {
        XCTAssertEqual(ConnModel.generate(7).describe, ConnModel.generate(7).describe)
        XCTAssertNotEqual(ConnModel.generate(8).describe, ConnModel.generate(7).describe)
    }

    func testASeedPlaysOutTheSameWayEveryTime() async {
        for seed in [3, 11, 42] {
            let runs = [ConnectionRun(ConnModel.generate(seed)), ConnectionRun(ConnModel.generate(seed))]
            var plays: [String] = []
            for run in runs {
                var coverage = ConnCoverage()
                _ = await run.play(coverage: &coverage)
                plays.append(run.transcript)
            }
            XCTAssertEqual(plays[0], plays[1], "seed \(seed)")
        }
    }
}
