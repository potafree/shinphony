import Foundation
import XCTest
@testable import Sessions

final class SidebandPerfBudgetTests: XCTestCase {
    private func requireBudget() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["SHINPHONY_PERF_BUDGET"] == "1"
                && dlsym(UnsafeMutableRawPointer(bitPattern: -2), "__tsan_init") == nil,
            "wall-clock budget: set SHINPHONY_PERF_BUDGET=1; runs serially via checks.d (M114)")
    }

    func testRoundTripOnFakeChannelP95Within1ms() async throws {
        try requireBudget()
        let factory = FakeShellFactory()
        let runner = factory.makeRunner(defaultTimeout: 5)
        _ = try await runner.run("OK") // warmup
        var samples: [Double] = []
        for _ in 0..<100 {
            let start = Date()
            _ = try await runner.run("OK")
            samples.append(Date().timeIntervalSince(start) * 1000)
        }
        samples.sort()
        let p95 = samples[Int(Double(samples.count) * 0.95) - 1]
        print(String(format: "PERF_BUDGET name=sideband-roundtrip p95_ms=%.3f min_ms=%.3f median_ms=%.3f budget_ms=1", p95, samples.first ?? 0, samples[samples.count / 2]))
        XCTAssertLessThanOrEqual(p95, 1)
        XCTAssertEqual(factory.opens, 1)
        await runner.close()
    }

    func testParsing1MiBOutputWithin10ms() throws {
        try requireBudget()
        let token = "PERFTOKEN"
        var bytes = [UInt8](repeating: UInt8(ascii: "x"), count: 1024 * 1024)
        bytes.append(contentsOf: [UInt8(ascii: "\n"), 0x1e])
        bytes.append(contentsOf: token.utf8)
        bytes.append(contentsOf: ":0".utf8)
        bytes.append(0x1f)
        bytes.append(UInt8(ascii: "\n"))
        XCTAssertNotNil(SidebandMarker.parse(bytes: bytes, token: token, from: 0))
        var samples: [Double] = []
        for _ in 0..<20 {
            let start = Date()
            _ = SidebandMarker.parse(bytes: bytes, token: token, from: 0)
            samples.append(Date().timeIntervalSince(start) * 1000)
        }
        samples.sort()
        let p95 = samples[Int(Double(samples.count) * 0.95) - 1]
        print(String(format: "PERF_BUDGET name=sideband-parse-1mib p95_ms=%.3f min_ms=%.3f median_ms=%.3f budget_ms=10", p95, samples.first ?? 0, samples[samples.count / 2]))
        XCTAssertLessThanOrEqual(p95, 10)
    }
}
