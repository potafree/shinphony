import Foundation
import XCTest
@testable import ShinPlatform

/// NR-29 done criterion 1, exact form: with the default 3 s timeout a fake
/// that never answers must finish within 3 s + 500 ms (timer slack on a loaded host;
/// 100 ms flaked at load 7–12, #524). A wall-clock budget:
/// runs only under SHINPHONY_PERF_BUDGET=1 without TSan, serially via
/// tool/checks.d/60-perf-budgets.sh (M114). The ungated suite carries the
/// short-timeout form instead (ProbeClassificationTests).
final class ProbePerfBudgetTests: XCTestCase {
    func testDefaultProbeTimeoutFinishesWithin3SecondsPlus500ms() async throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["SHINPHONY_PERF_BUDGET"] == "1" && dlsym(UnsafeMutableRawPointer(bitPattern: -2), "__tsan_init") == nil,
                          "wall-clock budget: set SHINPHONY_PERF_BUDGET=1; runs serially via checks.d/60-perf-budgets.sh (M114)")
        let factory = FakeProbeFactory()
        let prober = LocalNetworkProber(sessionFactory: { factory.makeSession() })
        let started = Date()
        let result = await prober.probe()
        let elapsed = Date().timeIntervalSince(started)
        print(String(format: "PERF_BUDGET shinplatformDefaultProbeTimeoutS=%.3f budgetS=3.500 result=%@", elapsed, result.rawValue))
        XCTAssertEqual(result, .unknown)
        XCTAssertLessThanOrEqual(elapsed, 3.5, "elapsed \(elapsed)s")
        XCTAssertGreaterThanOrEqual(elapsed, 2.9, "elapsed \(elapsed)s")
        XCTAssertEqual(factory.sessions.first?.cancelCount, 1)
    }
}
