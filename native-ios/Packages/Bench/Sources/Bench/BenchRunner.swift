import Foundation
import Sessions

/// Native bench scenario runner (SP-09, spike_plan.md §4.2).
///
/// Tier A scope: the runner measures at the source boundary it owns —
/// L1 is send->echo through EchoSource with an injected clock (the
/// device definition's t1 is the GPU completion callback of the frame
/// containing the glyph, which belongs to the renderer task SP-03;
/// the runner takes that completion as an injectable hook so the
/// device run times the same boundary SP-10 times on Flutter).
/// L4 writes flood bytes at full speed and reports MB/s over the
/// injected clock. L2/L3 statistics live in TermBenchStats.
public struct BenchRunner {
    /// Seconds clock; injectable for deterministic host tests.
    public var clock: () -> Double

    public init(clock: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        self.clock = clock
    }

    /// L1 smoke: for each key, t0 is just before `send`, t1 when the
    /// echo comes back out of EchoSource. Returns samples in ms.
    public func runEchoLatency(keys: [String]) -> [Double] {
        let source = EchoSource()
        var samples: [Double] = []
        var sentAt = 0.0
        source.onOutput = { _ in
            samples.append(TermBenchStats.round2((clock() - sentAt) * 1000))
        }
        source.start()
        for key in keys {
            sentAt = clock()
            source.send(Data(key.utf8))
        }
        source.stop()
        return samples
    }

    public struct FloodResult: Equatable {
        public var seconds: Double
        public var bytes: Int
        public var mbPerSecond: Double?
    }

    /// L4: write `bytes` in 64 KiB chunks at full speed. `clockStep`
    /// is only documentation for test doubles that advance the clock
    /// inside `write`; the runner always reads the injected clock.
    public func runFlood(bytes: Int, clockStep: Double = 0, write: (Data) -> Void) -> FloodResult {
        _ = clockStep
        let chunk = Data(repeating: 0x61, count: 65536)
        let started = clock()
        var written = 0
        while written < bytes {
            let n = min(chunk.count, bytes - written)
            write(n == chunk.count ? chunk : chunk.prefix(n))
            written += n
        }
        let seconds = clock() - started
        return FloodResult(
            seconds: TermBenchStats.round2(seconds), bytes: written,
            mbPerSecond: seconds > 0
                ? TermBenchStats.round2(Double(written) / 1_000_000 / seconds) : nil)
    }

    // MARK: - Scenario builders (metric keys identical to SP-10)

    public static func l1Scenario(samplesMs: [Double], dropped: Int) -> TermBenchReport.Scenario {
        var metrics = TermBenchStats.summarize(samplesMs).metrics
        metrics["dropped"] = Double(dropped)
        return TermBenchReport.Scenario(
            id: "L1", name: "key-to-glyph (in-process echo, scripted 8/s)",
            unit: "ms", sampleCount: samplesMs.count, metrics: metrics,
            samples: samplesMs.map(TermBenchStats.round2), rounds: nil,
            notes: "Host (tier A) boundary: send->echo via EchoSource; device t1 (GPU completion) is wired by the renderer task. Device numbers pending D.")
    }

    public static func l4Scenario(mbPerSecond: Double?, bytes: Int, seconds: Double,
                                  maxHeartbeatLagMs: Double) -> TermBenchReport.Scenario {
        TermBenchReport.Scenario(
            id: "L4", name: "flood throughput", unit: "MB/s",
            sampleCount: mbPerSecond == nil ? 0 : 1,
            metrics: [
                "mb_per_s": mbPerSecond,
                "bytes": Double(bytes),
                "seconds": seconds,
                "max_heartbeat_lag_ms": maxHeartbeatLagMs,
            ],
            samples: mbPerSecond.map { [TermBenchStats.round2($0)] } ?? [],
            rounds: nil,
            notes: "Full-speed flood; heartbeat due every 100 ms.")
    }
}
