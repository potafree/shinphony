import Foundation

public enum TapTraceWindow: CaseIterable {
    case recent
    case day
    case all

    public var label: String {
        switch self {
        case .recent: return "Last 30 min"
        case .day: return "Last 24 h"
        case .all: return "Everything"
        }
    }

    public var since: TimeInterval? {
        switch self {
        case .recent: return 30 * 60
        case .day: return 24 * 3_600
        case .all: return nil
        }
    }

    public func records(in trace: TapTrace) -> [TapTraceRecord] {
        trace.window(since: since)
    }
}

public func tapTraceFileName(at date: Date) -> String {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
    func two(_ value: Int?) -> String { String(format: "%02d", value ?? 0) }
    return "tap-trace-\(parts.year ?? 0)\(two(parts.month))\(two(parts.day))-\(two(parts.hour))\(two(parts.minute))"
}

public struct TraceExportSummary: Sendable {
    public var taps: Int
    public var steps: Int

    public init(records: [TapTraceRecord]) {
        taps = records.count(where: { $0.step == .tap })
        steps = records.count
    }

    public var text: String {
        if steps == 0 { return "Nothing recorded in this window." }
        let tapWord = taps == 1 ? "tap" : "taps"
        let stepWord = steps == 1 ? "step" : "steps"
        return "\(taps) \(tapWord) · \(steps) \(stepWord)"
    }

    public static func text(_ records: [TapTraceRecord]) -> String {
        TraceExportSummary(records: records).text
    }
}

public enum TraceExportError: Error {
    case emptyWindow
}

public enum TraceExporter {
    public static func text(trace: TapTrace, window: TapTraceWindow) throws -> String {
        let records = window.records(in: trace)
        guard !records.isEmpty else { throw TraceExportError.emptyWindow }
        let name = tapTraceFileName(at: trace.now())
        var bundle = trace.bundle(since: window.since, name: name)
        bundle.name = name
        return String(decoding: try JSONValue.object(bundle.jsonObject()).encodedData(sortedKeys: true), as: UTF8.self)
    }

    @discardableResult
    public static func save(trace: TapTrace, window: TapTraceWindow, to url: URL) throws -> String {
        let text = try text(trace: trace, window: window)
        try Data(text.utf8).write(to: url, options: .atomic)
        return tapTraceFileName(at: trace.now()) + ".json" 
    }
}

public func traceExportText(_ bundle: TraceBundle) throws -> String {
    String(decoding: try JSONValue.object(bundle.jsonObject()).encodedData(sortedKeys: true), as: UTF8.self)
}
