import Foundation
import ShinStore

public struct PowerDailySummary: Codable, Equatable, Sendable {
    public var day: String
    public var cpuSeconds: Double
    public var gpuSeconds: Double
    public var foregroundSeconds: Double
    public var backgroundSeconds: Double
    public var cellularBytes: Int64
    public var wifiBytes: Int64
    public var logicalWriteBytes: Int64
    public var payloadCount: Int

    public init(
        day: String, cpuSeconds: Double = 0, gpuSeconds: Double = 0, foregroundSeconds: Double = 0,
        backgroundSeconds: Double = 0, cellularBytes: Int64 = 0, wifiBytes: Int64 = 0,
        logicalWriteBytes: Int64 = 0, payloadCount: Int = 1
    ) {
        self.day = day
        self.cpuSeconds = cpuSeconds
        self.gpuSeconds = gpuSeconds
        self.foregroundSeconds = foregroundSeconds
        self.backgroundSeconds = backgroundSeconds
        self.cellularBytes = cellularBytes
        self.wifiBytes = wifiBytes
        self.logicalWriteBytes = logicalWriteBytes
        self.payloadCount = payloadCount
    }
}

public enum PowerSummaryLedger {
    public static let keepDays = 14

    /// Adds `adding` into the entry of the same day (or inserts it), keeps days ascending and drops all but the
    /// newest `keepDays`.
    public static func merge(_ existing: [PowerDailySummary], adding: PowerDailySummary) -> [PowerDailySummary] {
        var days = existing
        if let index = days.firstIndex(where: { $0.day == adding.day }) {
            var sum = days[index]
            sum.cpuSeconds += adding.cpuSeconds
            sum.gpuSeconds += adding.gpuSeconds
            sum.foregroundSeconds += adding.foregroundSeconds
            sum.backgroundSeconds += adding.backgroundSeconds
            sum.cellularBytes += adding.cellularBytes
            sum.wifiBytes += adding.wifiBytes
            sum.logicalWriteBytes += adding.logicalWriteBytes
            sum.payloadCount += adding.payloadCount
            days[index] = sum
        } else {
            days.append(adding)
        }
        days.sort { $0.day < $1.day }
        return Array(days.suffix(keepDays))
    }

    /// `yyyy-MM-dd` in the given calendar's time zone.
    public static func dayString(_ date: Date, calendar: Calendar = Calendar(identifier: .gregorian)) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

/// The last two weeks of MetricKit daily summaries, kept under `shinphony.power.dailySummaries.v1` in the defaults
/// store (M123: the shared defaults namespace only). A missing or unreadable value reads as empty.
public actor PowerSummaryStore {
    public static let key = DefaultsKey<String>("shinphony.power.dailySummaries.v1", .u13, .string)

    private let store: DefaultsStore

    public init(store: DefaultsStore) {
        self.store = store
    }

    public func load() async -> [PowerDailySummary] {
        guard case let .ok(text) = await store.read(Self.key),
              let days = try? JSONDecoder().decode([PowerDailySummary].self, from: Data(text.utf8))
        else { return [] }
        return days
    }

    public func record(_ summary: PowerDailySummary) async {
        let merged = PowerSummaryLedger.merge(await load(), adding: summary)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(merged), let text = String(data: data, encoding: .utf8) else { return }
        let receipt = await store.migrationRead().receipt
        try? await store.write(text, to: Self.key, receipt: receipt)
    }
}

#if canImport(MetricKit) && !os(macOS)
import MetricKit

/// Subscribes to MetricKit's daily payloads and keeps a small power summary per day (CPU, GPU, foreground and
/// background time, network and disk volume). Start it once after launch; MetricKit delivers at most one payload a day.
public final class PowerMetricKitCollector: NSObject, MXMetricManagerSubscriber, @unchecked Sendable {
    private let store: PowerSummaryStore

    public init(store: PowerSummaryStore) {
        self.store = store
        super.init()
    }

    public func start() {
        MXMetricManager.shared.add(self)
    }

    public func stop() {
        MXMetricManager.shared.remove(self)
    }

    public func didReceive(_ payloads: [MXMetricPayload]) {
        let summaries = payloads.map(Self.summary(from:))
        let store = self.store
        Task {
            for summary in summaries { await store.record(summary) }
        }
    }

    static func summary(from payload: MXMetricPayload) -> PowerDailySummary {
        let seconds: (Measurement<UnitDuration>?) -> Double = { $0?.converted(to: .seconds).value ?? 0 }
        let bytes: (Measurement<UnitInformationStorage>?) -> Int64 = {
            Int64($0?.converted(to: .bytes).value ?? 0)
        }
        let network = payload.networkTransferMetrics
        return PowerDailySummary(
            day: PowerSummaryLedger.dayString(payload.timeStampEnd),
            cpuSeconds: seconds(payload.cpuMetrics?.cumulativeCPUTime),
            gpuSeconds: seconds(payload.gpuMetrics?.cumulativeGPUTime),
            foregroundSeconds: seconds(payload.applicationTimeMetrics?.cumulativeForegroundTime),
            backgroundSeconds: seconds(payload.applicationTimeMetrics?.cumulativeBackgroundTime),
            cellularBytes: bytes(network?.cumulativeCellularUpload) + bytes(network?.cumulativeCellularDownload),
            wifiBytes: bytes(network?.cumulativeWifiUpload) + bytes(network?.cumulativeWifiDownload),
            logicalWriteBytes: bytes(payload.diskIOMetrics?.cumulativeLogicalWrites))
    }
}
#endif
