import Foundation

/// Pure configuration + statistics for the SP-12 external measurement
/// harness (spike_plan §4.2, L6). Kept free of XCTest/UIKit so the host
/// test (`tool/test_bench_logic.sh`) can compile and exercise it without
/// a simulator.
struct BenchConfig {
    /// Bundle id of the app under measurement. Any app installed on the
    /// destination; `XCUIApplication(bundleId:)` launches it by id.
    let bundleId: String
    /// Accessibility identifier of the "terminal ready" marker the app
    /// under test exposes (spike_plan L6: same name in both apps; for
    /// the Flutter bench build it exists only in the harness).
    let readyId: String
    /// Cold starts per run (spike_plan L6: 10, drop highest/lowest).
    let iterations: Int
    /// Seconds to wait between cold starts (spike_plan L6: 20).
    let intervalS: Double
    /// Seconds to wait for the ready marker before failing a run.
    let readyTimeoutS: Double
    /// Optionally type a probe character once ready and time until an
    /// element bearing it appears (echo check; best-effort for apps
    /// that do not surface typed text as an element label).
    let probeEcho: Bool
    let probeChar: String

    enum ConfigError: Error, CustomStringConvertible {
        case invalidBundleId(String)
        case invalidValue(key: String, value: String)

        var description: String {
            switch self {
            case .invalidBundleId(let value):
                return "BENCH_APP_BUNDLE_ID '\(value)' is not a dotted bundle id"
            case .invalidValue(let key, let value):
                return "\(key) '\(value)' is not a valid value"
            }
        }
    }

    init(environment: [String: String]) throws {
        let bundle = environment["BENCH_APP_BUNDLE_ID"] ?? "net.potafree.shinphony"
        guard Self.isBundleId(bundle) else { throw ConfigError.invalidBundleId(bundle) }
        self.bundleId = bundle

        let ready = (environment["BENCH_READY_ID"] ?? "terminal-ready")
            .trimmingCharacters(in: .whitespaces)
        guard !ready.isEmpty else {
            throw ConfigError.invalidValue(key: "BENCH_READY_ID", value: environment["BENCH_READY_ID"] ?? "")
        }
        self.readyId = ready

        self.iterations = try Self.intValue(environment, "BENCH_ITERATIONS", default: 10, min: 1, max: 100)
        self.intervalS = try Self.doubleValue(environment, "BENCH_INTERVAL_S", default: 20, min: 0, max: 3600)
        self.readyTimeoutS = try Self.doubleValue(environment, "BENCH_READY_TIMEOUT_S", default: 30, min: 0.1, max: 600)

        let probe = (environment["BENCH_PROBE_ECHO"] ?? "0").trimmingCharacters(in: .whitespaces)
        self.probeEcho = (probe == "1" || probe.lowercased() == "true")
        let probeChar = environment["BENCH_PROBE_CHAR"] ?? "x"
        guard probeChar.count == 1 else {
            throw ConfigError.invalidValue(key: "BENCH_PROBE_CHAR", value: probeChar)
        }
        self.probeChar = probeChar
    }

    private static func isBundleId(_ value: String) -> Bool {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2 else { return false }
        return parts.allSatisfy { part in
            !part.isEmpty && part.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
        }
    }

    private static func intValue(_ env: [String: String], _ key: String, default fallback: Int, min: Int, max: Int) throws -> Int {
        guard let raw = env[key] else { return fallback }
        guard let value = Int(raw), (min...max).contains(value) else {
            throw ConfigError.invalidValue(key: key, value: raw)
        }
        return value
    }

    private static func doubleValue(_ env: [String: String], _ key: String, default fallback: Double, min: Double, max: Double) throws -> Double {
        guard let raw = env[key] else { return fallback }
        guard let value = Double(raw), value.isFinite, (min...max).contains(value) else {
            throw ConfigError.invalidValue(key: key, value: raw)
        }
        return value
    }

    // MARK: - JSON (one BENCH_JSON line per run + one summary line)

    func runJSON(index: Int, launchedMs: Double, readyMs: Double, echoMs: Double?) -> String {
        """
        {"schema":"shinphony.cold-start.v1","kind":"run","index":\(index),\
        "bundle_id":"\(Self.escape(bundleId))","ready_id":"\(Self.escape(readyId))",\
        "launched_ms":\(Self.number(launchedMs)),"ready_ms":\(Self.number(readyMs)),\
        "echo_ms":\(echoMs.map(Self.number) ?? "null")}
        """
    }

    func summaryJSON(samplesMs: [Double]) -> String {
        let sorted = samplesMs.sorted()
        let minMax: (Double, Double) = sorted.isEmpty ? (0, 0) : (sorted[0], sorted[sorted.count - 1])
        return """
        {"schema":"shinphony.cold-start.v1","kind":"summary",\
        "bundle_id":"\(Self.escape(bundleId))","ready_id":"\(Self.escape(readyId))",\
        "n":\(samplesMs.count),"trimmed_mean_ms":\(Self.number(BenchStats.trimmedMean(samplesMs))),\
        "median_ms":\(Self.number(BenchStats.median(samplesMs))),\
        "min_ms":\(Self.number(minMax.0)),"max_ms":\(Self.number(minMax.1))}
        """
    }

    static func number(_ value: Double) -> String {
        // Milliseconds to 3 decimals, trailing zeros trimmed for stable output.
        var text = String(format: "%.3f", value)
        while text.contains(".") && text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text == "-0" ? "0" : text
    }

    static func escape(_ value: String) -> String {
        var out = ""
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if scalar.value < 0x20 {
                    out += String(format: "\\u%04x", scalar.value)
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        return out
    }
}

enum BenchStats {
    /// spike_plan L6: drop the highest and lowest sample, mean the rest
    /// (plain mean below 3 samples).
    static func trimmedMean(_ samples: [Double]) -> Double {
        guard samples.count >= 3 else { return samples.isEmpty ? 0 : samples.reduce(0, +) / Double(samples.count) }
        let sorted = samples.sorted()
        let rest = sorted[1..<(sorted.count - 1)]
        return rest.reduce(0, +) / Double(rest.count)
    }

    static func median(_ samples: [Double]) -> Double {
        guard !samples.isEmpty else { return 0 }
        let sorted = samples.sorted()
        let mid = sorted.count / 2
        if sorted.count.isMultiple(of: 2) {
            return (sorted[mid - 1] + sorted[mid]) / 2
        }
        return sorted[mid]
    }
}
