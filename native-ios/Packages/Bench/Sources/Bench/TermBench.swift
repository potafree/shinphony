import Foundation

/// `shinphony.term-bench.v1` on the native side (SP-09).
///
/// The canonical schema is tool/term-bench.v1.schema.json (drafted by
/// SP-10 for the Flutter harness); this mirrors flutter_test/term_bench.dart:
/// same percentile definition, same rounding (2 dp), missing metrics are
/// null, never a fake 0 — bench_table.py renders null as "—".
public enum TermBenchStats {
    public static func round2(_ v: Double) -> Double { (v * 100).rounded() / 100 }

    public static func percentile(_ samples: [Double], _ q: Double) -> Double? {
        guard !samples.isEmpty else { return nil }
        let sorted = samples.sorted()
        let idx = Int(((Double(sorted.count - 1) * q)).rounded())
        return round2(sorted[idx])
    }

    public struct Summary: Equatable {
        public var count: Int
        public var p50: Double?
        public var p95: Double?
        public var min: Double?
        public var max: Double?
        public var mean: Double?
        public var metrics: [String: Double?] {
            ["p50": p50, "p95": p95, "min": min, "max": max, "mean": mean]
        }
    }

    public static func summarize(_ samples: [Double]) -> Summary {
        guard !samples.isEmpty else {
            return Summary(count: 0, p50: nil, p95: nil, min: nil, max: nil, mean: nil)
        }
        let sorted = samples.sorted()
        return Summary(
            count: samples.count,
            p50: percentile(samples, 0.5), p95: percentile(samples, 0.95),
            min: round2(sorted.first!), max: round2(sorted.last!),
            mean: round2(samples.reduce(0, +) / Double(samples.count)))
    }

    /// L2 hitch (spike_plan §4.2): overrun past one refresh period,
    /// per second of scrolling, in ms/s.
    public static func hitchMsPerSecond(vsyncStartUs: [Int], refreshHz: Double) -> Double {
        guard vsyncStartUs.count >= 2, refreshHz > 0 else { return 0 }
        let periodUs = 1_000_000 / refreshHz
        var excessUs = 0.0
        for i in 1..<vsyncStartUs.count {
            let interval = Double(vsyncStartUs[i] - vsyncStartUs[i - 1])
            if interval > periodUs { excessUs += interval - periodUs }
        }
        let durationS = Double(vsyncStartUs.last! - vsyncStartUs.first!) / 1_000_000
        guard durationS > 0 else { return 0 }
        return round2(excessUs / 1000 / durationS)
    }

    public static func overBudgetFraction(costUs: [Int], budgetUs: Double) -> Double? {
        guard !costUs.isEmpty else { return nil }
        let over = costUs.filter { Double($0) > budgetUs }.count
        return round2(Double(over) / Double(costUs.count) * 100) / 100
    }

    public static func maxHeartbeatLagMs(expectedUs: [Int], actualUs: [Int]) -> Double {
        var worstUs = 0
        for i in 0..<min(expectedUs.count, actualUs.count) {
            worstUs = max(worstUs, actualUs[i] - expectedUs[i])
        }
        return round2(Double(worstUs) / 1000)
    }
}

public enum TermBenchApp: String, Codable {
    case flutter
    case native
}

public struct TermBenchReport: Codable, Equatable {
    public var schema: String
    public var app: TermBenchApp
    public var device: Device
    public var build: Build
    public var generatedAt: String
    public var engine: String?
    public var accessibilityReadyMarker: String?
    public var scenarios: [Scenario]
    public var notes: [String]

    public struct Device: Codable, Equatable {
        public var model: String
        public var os: String
        public var osVersion: String
        public var refreshHz: Double?
        enum CodingKeys: String, CodingKey {
            case model, os
            case osVersion = "os_version"
            case refreshHz = "refresh_hz"
        }
    }

    public struct Build: Codable, Equatable {
        public var version: String?
        public var profile: Bool?
        public var sourceCommit: String?
        enum CodingKeys: String, CodingKey {
            case version, profile
            case sourceCommit = "source_commit"
        }
    }

    public struct Scenario: Codable, Equatable {
        public var id: String
        public var name: String
        public var unit: String
        public var sampleCount: Int
        public var metrics: [String: Double?]
        public var samples: [Double]
        public var rounds: Int?
        public var notes: String?
        enum CodingKeys: String, CodingKey {
            case id, name, unit, metrics, samples, rounds, notes
            case sampleCount = "sample_count"
        }
    }

    enum CodingKeys: String, CodingKey {
        case schema, app, device, build, scenarios, notes, engine
        case generatedAt = "generated_at"
        case accessibilityReadyMarker = "accessibility_ready_marker"
    }

    public static let schemaName = "shinphony.term-bench.v1"
    /// Harness-only marker SP-12 waits for (same string as SP-10).
    public static let readyMarker = "shinphony.term-bench.terminal-ready"

    public static func make(
        app: TermBenchApp, deviceModel: String, os: String, osVersion: String,
        refreshHz: Double?, buildVersion: String?, profile: Bool? = true,
        sourceCommit: String?, engine: String?, readyMarkerSeen: Bool = false,
        generatedAt: String, scenarios: [Scenario], notes: [String] = []
    ) -> TermBenchReport {
        TermBenchReport(
            schema: schemaName, app: app,
            device: Device(model: deviceModel, os: os,
                           osVersion: osVersion, refreshHz: refreshHz),
            build: Build(version: buildVersion, profile: profile,
                         sourceCommit: sourceCommit),
            generatedAt: generatedAt, engine: engine,
            accessibilityReadyMarker: readyMarkerSeen ? readyMarker : nil,
            scenarios: scenarios, notes: notes)
    }

    public static func encode(_ report: TermBenchReport) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(report)
    }
}

/// Essential schema checks, mirroring tool/validate_term_bench.py.
public enum TermBenchValidator {
    public static func validate(_ report: TermBenchReport) -> [String] {
        var errors: [String] = []
        if report.schema != TermBenchReport.schemaName {
            errors.append("schema must be \(TermBenchReport.schemaName), got \(report.schema)")
        }
        if report.device.model.isEmpty { errors.append("device.model must be a non-empty string") }
        if report.device.os.isEmpty { errors.append("device.os must be a non-empty string") }
        var seen = Set<String>()
        for (i, s) in report.scenarios.enumerated() {
            if !["L1", "L2", "L3", "L4", "L5", "L6"].contains(s.id) {
                errors.append("scenarios[\(i)].id must be L1..L6, got \(s.id)")
            } else if !seen.insert(s.id).inserted {
                errors.append("duplicate scenario id: \(s.id)")
            }
            if s.sampleCount != s.samples.count {
                errors.append("scenarios[\(i)].sample_count \(s.sampleCount) != samples length \(s.samples.count)")
            }
        }
        return errors
    }
}
