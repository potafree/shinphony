import Foundation
import TerminalCore
import XCTest
@testable import TerminalUI

/// NR-20 perf budget: building the row accessibility elements for a
/// 120x40 grid takes at most 2 ms p95. Gated like the other wall-clock
/// budgets (SHINPHONY_PERF_BUDGET=1, run serially by 60-perf-budgets.sh).
final class TerminalRowAccessibilityPerfTests: XCTestCase {
    private func perfBudgetGate() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["SHINPHONY_PERF_BUDGET"] == "1" && dlsym(UnsafeMutableRawPointer(bitPattern: -2), "__tsan_init") == nil,
                          "wall-clock budget: set SHINPHONY_PERF_BUDGET=1; runs serially via checks.d/60-perf-budgets.sh (M114)")
    }

    func testBuildingRowElements120x40Within2msP95() throws {
        try perfBudgetGate()
        let terminal = try Terminal(cols: 120, rows: 40, cellWidth: 16, cellHeight: 34,
                                    scrollbackLines: 1000)
        let lines = (1 ... 40).map { index -> String in
            index == 7 ? "open https://example.com/some/path here for details and more text padding out to a full terminal row of output" : "line \(index) of ordinary terminal output with some text in it"
        }
        terminal.write(Array(Data(lines.joined(separator: "\r\n").utf8)))
        let cache = TerminalRowAccessibilityCache(terminal: terminal)
        let top = terminal.scrollbar().offset
        let input = TerminalRowAccessibilityInput(
            viewportTopRow: top, visibleRows: 40, cols: 120,
            cellWidth: 8, cellHeight: 17, originX: 8, originY: 8, inRowOffset: 0,
            selection: nil, dirtyBufferRows: Set(top ..< top + 40),
            bufferRowCount: terminal.scrollbackRows + terminal.rows)
        // Warm up (first build fills the caches), then measure all-dirty rebuilds.
        _ = cache.refresh(input)
        var samples: [Double] = []
        for _ in 0 ..< 50 {
            let start = Date()
            _ = cache.refresh(input)
            samples.append(Date().timeIntervalSince(start) * 1000)
        }
        samples.sort()
        let p95 = samples[Int(0.95 * Double(samples.count - 1))]
        print("PERF_BUDGET terminalui-row-accessibility budget=2 p95_ms=\(String(format: "%.3f", p95))")
        XCTAssertLessThanOrEqual(p95, 2.0, "p95 \(p95) ms over 50 all-dirty rebuilds")
        XCTAssertEqual(cache.specs.count, 40)
    }
}
