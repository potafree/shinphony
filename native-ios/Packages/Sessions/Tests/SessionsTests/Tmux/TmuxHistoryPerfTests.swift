import Foundation
import XCTest
@testable import Sessions

/// NR-35 perf row: a 100,000-line history sync (gzip+base64 on the wire, the
/// real answer format) parses and merges in <= 2 s. Wall-clock budget: gates
/// on SHINPHONY_PERF_BUDGET=1 and runs serially via checks.d (M114).
final class TmuxHistoryPerfTests: XCTestCase {
    func testParsingAndMerging100000LineHistoryWithin2s() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["SHINPHONY_PERF_BUDGET"] == "1",
            "wall-clock budget: set SHINPHONY_PERF_BUDGET=1; runs serially via checks.d (M114)")
        let lineCount = 100_000
        var text = "\(TmuxHistory.infoMarker) 1 0 0 \(lineCount) 24\n"
        text += "\(TmuxHistory.rowsMarker) \(lineCount) full\n"
        text.reserveCapacity(lineCount * 24)
        for index in 0..<lineCount {
            text += "row \(index) \u{1b}[32mok\u{1b}[0m a line of history\n"
        }
        text += TmuxHistory.screenMarker + "\n"
        for index in 0..<24 { text += "screen-\(index)\n" }
        let wire = HistoryFixture.gzipAnswer(text)
        XCTAssertGreaterThan(wire.utf8.count, 0)

        var samples: [Double] = []
        var lines = 0
        for _ in 0..<5 {
            let clock = Date()
            let sync = try XCTUnwrap(TmuxHistory.parseSync(wire))
            let merged = try XCTUnwrap(TmuxHistory.merge(previous: nil, sync: sync))
            lines = merged.snapshot.history.count
            samples.append(Date().timeIntervalSince(clock) * 1000)
        }
        XCTAssertEqual(lines, lineCount)
        samples.sort()
        let p95 = samples[max(0, Int(Double(samples.count) * 0.95) - 1)]
        print(String(
            format: "PERF_BUDGET name=tmux-history-sync-100000 p95_ms=%.3f budget_ms=2000 history_lines=%d",
            p95, lineCount))
        XCTAssertLessThanOrEqual(p95, 2000)
    }
}
