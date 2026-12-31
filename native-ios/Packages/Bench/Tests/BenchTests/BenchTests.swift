import XCTest
@testable import Bench
import Sessions

final class BenchTests: XCTestCase {
    func testPercentileMatchesDartDefinition() {
        // Index ((n-1)*q).round() into the sorted samples (SP-10 term_bench.dart).
        XCTAssertEqual(TermBenchStats.percentile([40, 10, 30, 20], 0.5), 30)
        XCTAssertEqual(TermBenchStats.percentile([40, 10, 30, 20], 0.95), 40)
        XCTAssertNil(TermBenchStats.percentile([], 0.5))
    }

    func testSummarizeEmptyIsNilNotZero() {
        let s = TermBenchStats.summarize([])
        XCTAssertEqual(s.count, 0)
        XCTAssertNil(s.p50)
        XCTAssertNil(s.p95)
        XCTAssertNil(s.mean)
    }

    func testSummarizeValues() {
        let s = TermBenchStats.summarize([10, 20, 30, 40])
        XCTAssertEqual(s.count, 4)
        XCTAssertEqual(s.p50, 30)
        XCTAssertEqual(s.min, 10)
        XCTAssertEqual(s.max, 40)
        XCTAssertEqual(s.mean, 25)
    }

    func testHitch() {
        // 120 Hz: period 8333us. Frames every 8333us except one 16666us gap:
        // excess 8333us over 33332us of scrolling = 250 ms/s.
        let hitch = TermBenchStats.hitchMsPerSecond(
            vsyncStartUs: [0, 8333, 16666, 33332], refreshHz: 120)
        XCTAssertEqual(hitch, 250, accuracy: 0.01)
        XCTAssertEqual(TermBenchStats.hitchMsPerSecond(vsyncStartUs: [0], refreshHz: 120), 0)
    }

    func testOverBudgetFraction() {
        XCTAssertEqual(TermBenchStats.overBudgetFraction(costUs: [100, 9000, 100, 100], budgetUs: 8333) ?? -1, 0.25, accuracy: 0.001)
        XCTAssertNil(TermBenchStats.overBudgetFraction(costUs: [], budgetUs: 8333))
    }

    func testMaxHeartbeatLag() {
        XCTAssertEqual(TermBenchStats.maxHeartbeatLagMs(
            expectedUs: [100000, 200000], actualUs: [100000, 260000]), 60)
    }

    func testEchoLatencyRunnerMeasuresEchoRoundTrip() {
        var clockValues = [0.0, 0.005, 0.010, 0.013]
        let runner = BenchRunner(clock: { clockValues.removeFirst() })
        let samples = runner.runEchoLatency(keys: ["a", "b"])
        XCTAssertEqual(samples.count, 2)
        XCTAssertEqual(samples[0], 5, accuracy: 0.001)
        XCTAssertEqual(samples[1], 3, accuracy: 0.001)
    }

    func testFloodRunnerComputesThroughput() {
        var now = 0.0
        var written = 0
        let runner = BenchRunner(clock: { now })
        let result = runner.runFlood(bytes: 2_000_000, clockStep: 0.5) { data in
            written += data.count
            now += Double(data.count) / 1_000_000 * 0.5
        }
        XCTAssertEqual(written, 2_000_000)
        XCTAssertEqual(result.seconds, 1.0, accuracy: 0.001)
        XCTAssertEqual(result.mbPerSecond ?? -1, 2.0, accuracy: 0.001)
    }

    func testReportEncodesSchemaKeysAndValidates() throws {
        let report = TermBenchReport.make(
            app: .native, deviceModel: "Mac (host smoke)", os: "macOS",
            osVersion: "test", refreshHz: 120, buildVersion: "spike",
            sourceCommit: "abc1234", engine: "ghostty",
            generatedAt: "2026-12-10T00:00:00Z",
            scenarios: [
                BenchRunner.l1Scenario(samplesMs: [4, 5, 6], dropped: 0),
                BenchRunner.l4Scenario(mbPerSecond: 12.5, bytes: 20_000_000,
                                       seconds: 1.6, maxHeartbeatLagMs: 3),
            ])
        XCTAssertEqual(TermBenchValidator.validate(report), [])
        let data = try TermBenchReport.encode(report)
        let raw = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(raw.contains("\"schema\":\"shinphony.term-bench.v1\""))
        XCTAssertTrue(raw.contains("\"app\":\"native\""))
        XCTAssertTrue(raw.contains("\"sample_count\":3"))
        XCTAssertTrue(raw.contains("\"id\":\"L1\""))
    }

    func testValidatorRejectsDuplicateScenarioAndBadCount() {
        var report = TermBenchReport.make(
            app: .native, deviceModel: "x", os: "y", osVersion: "1",
            refreshHz: nil, buildVersion: nil, sourceCommit: nil,
            engine: nil, generatedAt: "2026-12-10T00:00:00Z",
            scenarios: [BenchRunner.l1Scenario(samplesMs: [1], dropped: 0)])
        report.scenarios.append(BenchRunner.l1Scenario(samplesMs: [1], dropped: 0))
        report.scenarios[0].sampleCount = 99
        let errors = TermBenchValidator.validate(report)
        XCTAssertTrue(errors.contains { $0.contains("duplicate") })
        XCTAssertTrue(errors.contains { $0.contains("sample_count") })
    }

    func testExportSampleReportWhenRequested() throws {
        // Host-smoke export: with TERM_BENCH_EXPORT_PATH set, write a
        // sample native report there so tool/validate_term_bench.py
        // and tool/bench_table.py can check the Swift encoder.
        guard let path = ProcessInfo.processInfo.environment["TERM_BENCH_EXPORT_PATH"] else { return }
        let runner = BenchRunner()
        let l1 = runner.runEchoLatency(keys: Array(repeating: "a", count: 8))
        let report = TermBenchReport.make(
            app: .native, deviceModel: "Mac (host smoke)", os: "macOS",
            osVersion: "test", refreshHz: 120, buildVersion: "spike-host-smoke",
            sourceCommit: nil, engine: "ghostty", generatedAt: "2026-12-10T00:00:00Z",
            scenarios: [BenchRunner.l1Scenario(samplesMs: l1, dropped: 0)])
        try TermBenchReport.encode(report).write(to: URL(fileURLWithPath: path))
    }

    func testMissingMetricEncodesNullNotZero() throws {
        let empty = BenchRunner.l1Scenario(samplesMs: [], dropped: 2)
        XCTAssertNil(empty.metrics["p50"] ?? nil)
        let data = try TermBenchReport.encode(TermBenchReport.make(
            app: .native, deviceModel: "x", os: "y", osVersion: "1",
            refreshHz: nil, buildVersion: nil, sourceCommit: nil, engine: nil,
            generatedAt: "2026-12-10T00:00:00Z", scenarios: [empty]))
        let raw = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(raw.contains("\"p50\":null"))
    }
}
