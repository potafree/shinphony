import Darwin
import Foundation
import TerminalCore
import XCTest

/// NR-22, moved from NR-16 (`scrollback memory with libghostty`): eight
/// terminals each holding 10,000 lines of 120 columns grow the process's
/// physical footprint by at most 200 MB. Gated like the other budgets
/// (SHINPHONY_PERF_BUDGET=1, run serially by 60-perf-budgets.sh).
final class ScrollbackMemoryTests: XCTestCase {
    static func physFootprint() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : 0
    }

    func testEightTerminalsWithTenThousandLinesOf120ColumnsStayWithin200MB() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["SHINPHONY_PERF_BUDGET"] == "1" && dlsym(UnsafeMutableRawPointer(bitPattern: -2), "__tsan_init") == nil,
                          "memory budget: set SHINPHONY_PERF_BUDGET=1; runs serially via checks.d/60-perf-budgets.sh (M114)")
        let lines = 10_000, cols = 120, sessions = 8
        let text = "the quick brown fox jumps over the lazy dog 0123456789 ~/src ❯ git status ✓ λ "
        let body = String(repeating: text, count: cols / text.count + 1).prefix(cols - 8)
        let data = (0 ..< lines).map { String(format: "%07d ", $0) + body + "\r\n" }.joined()
        let bytes = Array(data.utf8)
        let before = Self.physFootprint()
        XCTAssertGreaterThan(before, 0)
        var terminals: [Terminal] = []
        for _ in 0 ..< sessions {
            let terminal = try Terminal(cols: cols, rows: 40, scrollbackBytes: 64 << 20, scrollbackLines: lines)
            terminal.write(bytes)
            XCTAssertGreaterThanOrEqual(terminal.scrollbar().total, lines, "all 10,000 lines kept")
            terminals.append(terminal)
        }
        let after = Self.physFootprint()
        let growthMB = Double(Int64(after) - Int64(before)) / 1_048_576
        print(String(format: "PERF_BUDGET nr22-scrollback-8x10k-120 growth=%.1fMB before=%.1fMB after=%.1fMB per_terminal=%.1fMB",
                     growthMB, Double(before) / 1_048_576, Double(after) / 1_048_576, growthMB / Double(sessions)))
        XCTAssertLessThanOrEqual(growthMB, 200)
        XCTAssertEqual(terminals.count, sessions)
    }
}
