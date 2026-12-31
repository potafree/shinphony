import Foundation
import ShinKit
import ShinStore

/// One formatter pair shared by the trace's encode/decode. `instancesCreated` counts
/// `ISO8601DateFormatter` construction so the regression test can prove a record no longer builds its own.
enum TraceDateFormatters {
    private static let lock = NSLock()
    nonisolated(unsafe) private(set) static var instancesCreated = 0

    nonisolated(unsafe) private static let fractional: ISO8601DateFormatter = {
        instancesCreated += 1
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter
    }()

    nonisolated(unsafe) private static let plain: ISO8601DateFormatter = {
        instancesCreated += 1
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter
    }()

    static func date(from string: String) -> Date? {
        lock.withLock {
            if let date = fractional.date(from: string) { return date }
            return plain.date(from: string)
        }
    }

    static func string(from date: Date) -> String {
        lock.withLock { fractional.string(from: date) }
    }
}

func parseTraceDate(_ string: String) -> Date? {
    if let date = TraceDateFormatters.date(from: string) { return date }
    guard let dot = string.firstIndex(of: "."), let end = string.firstIndex(of: "Z") else { return nil }
    let fraction = string[string.index(after: dot)..<end]
    let millis = String((String(fraction) + "000").prefix(3))
    var trimmed = string
    trimmed.replaceSubrange(dot...string.index(before: end), with: "." + millis)
    return TraceDateFormatters.date(from: trimmed)
}

func formatTraceDate(_ date: Date) -> String {
    TraceDateFormatters.string(from: date)
}

public struct TapTraceRecord: Sendable, Hashable {
    public var at: Date
    public var step: TapStep
    public var outcome: TraceOutcome
    public var event: String
    public var session: String?
    public var reason: TapReason?
    public var data: [String: JSONValue]?

    public init(at: Date, step: TapStep, outcome: TraceOutcome = .ok, event: String, session: String? = nil, reason: TapReason? = nil, data: [String: JSONValue]? = nil) {
        self.at = at
        self.step = step
        self.outcome = outcome
        self.event = event
        self.session = session
        self.reason = reason
        self.data = data
    }

    public func jsonObject() -> [String: JSONValue] {
        var object: [String: JSONValue] = [
            "v": .int(1),
            "at": .string(formatTraceDate(at)),
            "layer": .string("app"),
            "event": .string(event),
            "step": .string(step.rawValue),
            "outcome": .string(outcome.rawValue),
        ]
        if let session { object["session"] = .string(session) }
        if let reason { object["reason"] = .string(reason.rawValue) }
        if let data, !data.isEmpty { object["data"] = .object(data) }
        return object
    }

    public init?(json: [String: JSONValue]) {
        guard json["v"]?.intValue == 1, json["layer"]?.stringValue == "app",
              let atString = json["at"]?.stringValue, let at = parseTraceDate(atString),
              let stepString = json["step"]?.stringValue, let step = TapStep(rawValue: stepString),
              let outcomeString = json["outcome"]?.stringValue, let outcome = TraceOutcome(rawValue: outcomeString),
              let event = json["event"]?.stringValue
        else { return nil }
        var reason: TapReason?
        if let reasonValue = json["reason"] {
            guard let code = reasonValue.stringValue, let parsed = TapReason.lookup(code) else { return nil }
            reason = parsed
        }
        self.at = at
        self.step = step
        self.outcome = outcome
        self.event = event
        self.session = json["session"]?.stringValue
        self.reason = reason
        self.data = json["data"]?.objectValue
    }

    public func encodedLine() throws -> String {
        String(decoding: try JSONValue.object(jsonObject()).encodedData(sortedKeys: true), as: UTF8.self)
    }
}

public protocol TapTraceStore: Sendable {
    func load() throws -> [String]
    func save(_ lines: [String]) throws
    func clear() throws
}

public struct DisabledTapTraceStore: TapTraceStore {
    public init() {}
    public func load() throws -> [String] { [] }
    public func save(_ lines: [String]) throws {}
    public func clear() throws {}
}

public struct UserDefaultsTapTraceStore: TapTraceStore, @unchecked Sendable {
    public static let key = "tapTrace.v1"
    public static var storedKey: String { DefaultsNamespace.prefix + key }
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    public func load() throws -> [String] { defaults.stringArray(forKey: Self.storedKey) ?? [] }
    public func save(_ lines: [String]) throws { defaults.set(lines, forKey: Self.storedKey) }
    public func clear() throws { defaults.removeObject(forKey: Self.storedKey) }
}

public final class TapTrace: TraceSink, @unchecked Sendable {
    public static let memoryLimit = 500
    public static let keptLimit = 200
    public static let stickyLimit = 150
    public static let tapWindow: TimeInterval = 120
    public static let stickySteps: Set<TapStep> = [.unlock, .app, .device]
    public static let lifecycleReasons: [TapReason] = [.appLaunched, .appBackground, .appForeground, .deviceLocked, .deviceUnlocked]

    private let clock: @Sendable () -> Date
    private let store: any TapTraceStore
    private let lock = NSLock()
    private let saveQueue = DispatchQueue(label: "shinphony.tap-trace.save")
    private var storage: [TapTraceRecord] = []
    private var stickyCount = 0
    private var otherCount = 0
    private var dropSticky = 0
    private var dropOther = 0
    private var failureCount = 0
    private var tapEvent: String?
    private var tapSession: String?
    private var tapAt: Date?
    private var pendingSave: DispatchWorkItem?
    private var dirty = false
    private var fallbackCounter: UInt64 = 0
    private var idScratch: [UInt8] = [105, 110, 45, 48, 48, 48, 48, 48, 48, 48, 48, 48, 48, 48, 48, 48, 48, 48, 48]
    private var launched = false
    private var restoredLast: TapTraceRecord?
    private var restoredLifecycle: TapTraceRecord?

    public init(clock: @escaping @Sendable () -> Date = { Date() }, store: any TapTraceStore = DisabledTapTraceStore()) {
        self.clock = clock
        self.store = store
    }

    public var failures: Int { lock.withLock { failureCount } }

    public func now() -> Date { clock() }

    public var records: [TapTraceRecord] {
        lock.lock()
        defer { lock.unlock() }
        return logicalRecordsLocked()
    }

    private func logicalRecordsLocked() -> [TapTraceRecord] {
        guard dropSticky > 0 || dropOther > 0 else { return storage }
        var dropS = dropSticky
        var dropO = dropOther
        return storage.filter { record in
            if Self.stickySteps.contains(record.step) {
                if dropS > 0 { dropS -= 1; return false }
                return true
            }
            if dropO > 0 { dropO -= 1; return false }
            return true
        }
    }

    private func rebuildLocked() {
        storage = logicalRecordsLocked()
        dropSticky = 0
        dropOther = 0
        stickyCount = storage.count(where: { Self.stickySteps.contains($0.step) })
        otherCount = storage.count - stickyCount
    }

    private func trimLocked() {
        let logicalSticky = stickyCount - dropSticky
        if logicalSticky > Self.stickyLimit { dropSticky += logicalSticky - Self.stickyLimit }
        let logicalOther = otherCount - dropOther
        if logicalOther > Self.memoryLimit { dropOther += logicalOther - Self.memoryLimit }
        if dropSticky + dropOther >= 256 { rebuildLocked() }
    }

    private func currentTapLocked(at: Date) -> (event: String, session: String?)? {
        guard let tapEvent, let tapAt, at.timeIntervalSince(tapAt) <= Self.tapWindow else { return nil }
        return (tapEvent, tapSession)
    }

    public var currentTap: (event: String, session: String?)? {
        lock.lock()
        defer { lock.unlock() }
        return currentTapLocked(at: clock())
    }

    public func record(_ reason: TapReason?, step: TapStep? = nil, outcome: TraceOutcome = .ok, event: String? = nil, session: String? = nil, data: [String: JSONValue]? = nil) {
        lock.lock()
        let at = clock()
        let resolvedStep = step ?? reason?.tapStep ?? .tap
        let tap: (event: String, session: String?)? = {
            guard let tapEvent, let tapAt, at.timeIntervalSince(tapAt) <= Self.tapWindow else { return nil }
            return (tapEvent, tapSession)
        }()
        let id = event.map { traceEventID($0) } ?? tap?.event ?? fallbackID(at)
        let key = session ?? (event == nil ? tap?.session : nil)
        let record = TapTraceRecord(
            at: at, step: resolvedStep, outcome: outcome, event: id,
            session: key.flatMap { isSessionID($0) ? $0 : nil },
            reason: reason, data: data)
        if resolvedStep == .tap {
            tapEvent = record.event
            tapSession = record.session
            tapAt = at
        }
        storage.append(record)
        if Self.stickySteps.contains(resolvedStep) { stickyCount += 1 } else { otherCount += 1 }
        let logicalSticky = stickyCount - dropSticky
        if logicalSticky > Self.stickyLimit { dropSticky += logicalSticky - Self.stickyLimit }
        let logicalOther = otherCount - dropOther
        if logicalOther > Self.memoryLimit { dropOther += logicalOther - Self.memoryLimit }
        if dropSticky + dropOther >= 256 { rebuildLocked() }
        dirty = true
        if pendingSave == nil {
            let item = DispatchWorkItem { [weak self] in self?.drainSave() }
            pendingSave = item
            saveQueue.asyncAfter(deadline: .now() + 0.25, execute: item)
        }
        lock.unlock()
    }

    public func record(stop: TraceStop, reason: TapReason, event: String? = nil, session: String? = nil, data: [String: JSONValue]? = nil) {
        record(reason, outcome: stop.outcome, event: event, session: session, data: data)
    }

    public func record(passed reason: TapReason, event: String? = nil, session: String? = nil, data: [String: JSONValue]? = nil) {
        record(reason, event: event, session: session, data: data)
    }

    public func record(_ entry: TraceEntry) {
        guard let step = TapStep(rawValue: entry.step.rawValue) else { return }
        let reason = entry.reason.flatMap(TapReason.lookup)
        let data = entry.data.isEmpty ? nil : entry.data.mapValues { value -> JSONValue in
            switch value {
            case .string(let string): return .string(string)
            case .int(let int): return .int(int)
            case .bool(let bool): return .bool(bool)
            }
        }
        record(reason, step: step, outcome: entry.outcome, event: entry.event, session: entry.session, data: data)
    }

    private func fallbackID(_ at: Date) -> String {
        fallbackCounter &+= 1
        var value = UInt64(bitPattern: Int64(at.timeIntervalSince1970 * 1_000_000)) ^ (fallbackCounter &* 0x9E37_79B9_7F4A_7C15)
        value ^= value >> 30
        value &*= 0xBF58_476D_1CE4_E5B9
        value ^= value >> 27
        value &*= 0x94D0_49BB_1331_11EB
        value ^= value >> 31
        var remaining = value
        for index in stride(from: 18, through: 3, by: -1) {
            let nibble = remaining & 0xF
            idScratch[index] = nibble < 10 ? 48 + UInt8(nibble) : 87 + UInt8(nibble)
            remaining >>= 4
        }
        return String(decoding: idScratch, as: UTF8.self)
    }

    private func scheduleSaveLocked() {
        guard pendingSave == nil else { return }
        let item = DispatchWorkItem { [weak self] in self?.drainSave() }
        pendingSave = item
        saveQueue.asyncAfter(deadline: .now() + 0.25, execute: item)
    }

    /// Runs only on `saveQueue` (serial), so drains never overlap and never
    /// re-enter. A record that lands during `store.save` sees
    /// `pendingSave == nil` and schedules its own drain, so nothing is lost
    /// (TT-1, #607: the old synchronous `perform()` re-entered a held
    /// non-recursive lock and deadlocked the queue).
    private func drainSave() {
        dispatchPrecondition(condition: .onQueue(saveQueue))
        lock.lock()
        pendingSave = nil
        guard dirty else {
            lock.unlock()
            return
        }
        dirty = false
        let snapshot = Self.newest(logicalRecordsLocked(), general: Self.keptLimit)
        lock.unlock()
        do {
            let lines = try snapshot.map { try $0.encodedLine() }
            try store.save(lines)
        } catch {
            lock.withLock { failureCount += 1 }
        }
    }

    /// Saves everything recorded so far. Waits on `saveQueue` without
    /// blocking the calling (cooperative) thread.
    public func flush() async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            saveQueue.async { [self] in
                lock.withLock { pendingSave }?.cancel()
                drainSave()
                cont.resume()
            }
        }
    }

    public func load() async {
        do {
            let lines = try store.load()
            var restored: [TapTraceRecord] = []
            for line in lines {
                if let json = try? JSONValue.parse(Data(line.utf8)), let object = json.objectValue, let record = TapTraceRecord(json: object) {
                    restored.append(record)
                }
            }
            lock.withLock {
                restoredLast = restored.last
                restoredLifecycle = restored.last { record in record.reason.map { Self.lifecycleReasons.contains($0) } ?? false }
                let current = logicalRecordsLocked()
                storage = Self.newest(restored + current, general: Self.memoryLimit)
                dropSticky = 0
                dropOther = 0
                stickyCount = storage.count(where: { Self.stickySteps.contains($0.step) })
                otherCount = storage.count - stickyCount
            }
        } catch {
            lock.withLock { failureCount += 1 }
        }
    }

    public func recordLaunch() {
        lock.lock()
        if launched {
            lock.unlock()
            return
        }
        launched = true
        let last = restoredLast
        let prev = restoredLifecycle?.reason
        lock.unlock()
        var data: [String: JSONValue] = [
            "prev": .string(prev?.rawValue ?? "none"),
            "clean": .bool(prev == .appBackground || prev == .deviceLocked),
        ]
        if let last {
            data["since_last_record_s"] = .int(traceSeconds(clock().timeIntervalSince(last.at)))
        }
        record(.appLaunched, data: data)
    }

    public func clear() async {
        lock.withLock {
            storage = []
            stickyCount = 0
            otherCount = 0
            dropSticky = 0
            dropOther = 0
            tapEvent = nil
            tapSession = nil
            tapAt = nil
        }
        do {
            try store.clear()
        } catch {
            lock.withLock { failureCount += 1 }
        }
    }

    public func window(since: TimeInterval?) -> [TapTraceRecord] {
        let all = records
        guard let since else { return all }
        let from = clock().addingTimeInterval(-since)
        return all.filter { $0.at >= from }
    }

    public func bundle(since: TimeInterval? = nil, name: String? = nil) -> TraceBundle {
        let records = window(since: since)
        let now = clock()
        return TraceBundle(
            version: 1, name: name, note: nil, created: now,
            windowFrom: records.first?.at ?? now, windowTo: records.last?.at ?? now,
            pairing: nil, hook: [], app: records, expect: nil, seed: nil)
    }

    static func newest(_ records: [TapTraceRecord], general: Int) -> [TapTraceRecord] {
        var sticky = 0
        var other = 0
        for record in records {
            if stickySteps.contains(record.step) { sticky += 1 } else { other += 1 }
        }
        var dropS = sticky - stickyLimit
        var dropO = other - general
        guard dropS > 0 || dropO > 0 else { return records }
        return records.filter { record in
            if stickySteps.contains(record.step) {
                if dropS > 0 { dropS -= 1; return false }
                return true
            }
            if dropO > 0 { dropO -= 1; return false }
            return true
        }
    }
}
