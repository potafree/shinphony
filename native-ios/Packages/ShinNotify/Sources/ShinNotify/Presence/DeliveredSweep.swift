import Foundation
import ShinShared
import UserNotifications

public enum DeliveredSweepTrigger: String, Sendable {
    case launch, resume, learned
}

public enum SweepOutcome: String, Sendable {
    case ok, skip, fail, retry
}

public enum SweepTraceValue: Equatable, Sendable {
    case string(String), int(Int), null
}

public struct SweepTraceRecord: Sendable {
    public var code: String
    public var outcome: SweepOutcome
    public var eventId: String?
    public var session: String?
    public var data: [String: SweepTraceValue]
    public init(code: String, outcome: SweepOutcome = .ok, eventId: String? = nil, session: String? = nil, data: [String: SweepTraceValue] = [:]) {
        self.code = code; self.outcome = outcome; self.eventId = eventId; self.session = session; self.data = data
    }
}

/// Where sweep outcomes go (`notify.*`, rule 9). ShinTrace wiring is NR-98's.
public protocol DeliveredSweepTracing: Sendable {
    func record(_ record: SweepTraceRecord)
}

/// The native side of B10 the sweeper needs. Nil facts = unknown: remove nothing.
public protocol DeliveredNotificationsPort: Sendable {
    func deliveredFacts() async -> [[String: Any]]?
    func removeDelivered(_ ids: [String]) async throws -> Int
    func activityFacts() async -> [LiveActivityFact]
}

/// The system center the production port reads and removes through; tests fake it.
public protocol DeliveredNotificationCentering: Sendable {
    func delivered() async -> [(id: String, date: Date, userInfo: [AnyHashable: Any])]
    func removeDelivered(ids: [String])
}

private final class DeliveredBox: @unchecked Sendable {
    let value: [(id: String, date: Date, userInfo: [AnyHashable: Any])]
    init(_ value: [(id: String, date: Date, userInfo: [AnyHashable: Any])]) { self.value = value }
}

extension UNUserNotificationCenter: DeliveredNotificationCentering {
    public func delivered() async -> [(id: String, date: Date, userInfo: [AnyHashable: Any])] {
        await withCheckedContinuation { (continuation: CheckedContinuation<DeliveredBox, Never>) in
            getDeliveredNotifications { notifications in
                continuation.resume(returning: DeliveredBox(notifications.map {
                    (id: $0.request.identifier, date: $0.date, userInfo: $0.request.content.userInfo)
                }))
            }
        }.value
    }

    public func removeDelivered(ids: [String]) {
        removeDeliveredNotifications(withIdentifiers: ids)
    }
}

/// Production port over `UNUserNotificationCenter`, extraction through
/// ShinShared's `deliveredFacts` (the Dart rule for older builds' pushes).
/// Removal only ever names ids the last `deliveredFacts` read returned.
public final class CenterDeliveredNotificationsPort: DeliveredNotificationsPort, @unchecked Sendable {
    private let center: any DeliveredNotificationCentering
    private let activities: @Sendable () async -> [LiveActivityFact]
    private let lock = NSLock()
    private var sweptIds: Set<String> = []

    public init(
        center: any DeliveredNotificationCentering = UNUserNotificationCenter.current(),
        activities: @escaping @Sendable () async -> [LiveActivityFact] = { [] }
    ) {
        self.center = center
        self.activities = activities
    }

    public func deliveredFacts() async -> [[String: Any]]? {
        var facts: [[String: Any]] = []
        var ids: Set<String> = []
        for entry in await center.delivered() {
            guard var fact = PrivateNotificationShared.deliveredFacts(entry.userInfo) else { continue }
            fact["id"] = entry.id
            fact["date"] = Int(entry.date.timeIntervalSince1970 * 1000)
            ids.insert(entry.id)
            facts.append(fact)
        }
        lock.withLock { sweptIds = ids }
        return facts
    }

    public func removeDelivered(_ ids: [String]) async throws -> Int {
        let kept = lock.withLock { ids.filter { sweptIds.contains($0) } }
        if !kept.isEmpty { center.removeDelivered(ids: kept) }
        return kept.count
    }

    public func activityFacts() async -> [LiveActivityFact] {
        await activities()
    }
}

/// Runs B10: gathers what the app knows, asks the pure plan, removes what it
/// says and traces every outcome. One sweep at a time; a request during a
/// sweep runs once after it. `learned` requests coalesce: a burst is one
/// sweep, at most one per window. Nothing runs before `ready` (P3): such a
/// request is traced `notify.held` and dropped (launch sweeps once ready).
public actor DeliveredSweeper {
    private let port: any DeliveredNotificationsPort
    private let ready: @Sendable () -> Bool
    private let newsProvider: @Sendable () -> [SessionNews]
    private let activitySession: @Sendable (LiveActivityFact) async -> String?
    private let trace: any DeliveredSweepTracing
    private let coalesce: TimeInterval
    private let clock: @Sendable () -> Date

    private var learnedQueued = false
    private var lastLearned: Date?
    private var running = false
    private var again: DeliveredSweepTrigger?
    private var disposed = false
    private var current: Task<Void, Never>?

    public init(
        port: any DeliveredNotificationsPort,
        ready: @escaping @Sendable () -> Bool,
        news: @escaping @Sendable () -> [SessionNews],
        activitySession: @escaping @Sendable (LiveActivityFact) async -> String?,
        trace: any DeliveredSweepTracing,
        coalesce: TimeInterval = 2,
        clock: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.port = port; self.ready = ready; self.newsProvider = news
        self.activitySession = activitySession; self.trace = trace
        self.coalesce = coalesce; self.clock = clock
    }

    public func request(_ trigger: DeliveredSweepTrigger) {
        if disposed { return }
        if trigger == .learned {
            if let last = lastLearned, clock().timeIntervalSince(last) < coalesce { return }
            if learnedQueued { return }
            learnedQueued = true
            Task { [self] in
                await Task.yield()
                await self.runLearned()
            }
            return
        }
        start(trigger)
    }

    private func runLearned() {
        learnedQueued = false
        lastLearned = clock()
        start(.learned)
    }

    /// Completes when the running sweep (and a queued one) is done.
    public func idle() async {
        while current != nil || learnedQueued {
            if let current {
                await current.value
            } else {
                try? await Task.sleep(nanoseconds: 1_000_000)
            }
        }
    }

    public func dispose() {
        disposed = true
    }

    private func start(_ trigger: DeliveredSweepTrigger) {
        if disposed { return }
        if running {
            again = trigger
            return
        }
        if !ready() {
            trace.record(SweepTraceRecord(code: "notify.held", outcome: .skip, data: ["trigger": .string(trigger.rawValue)]))
            return
        }
        running = true
        current = Task { [self] in
            await self.perform(trigger)
        }
    }

    private func perform(_ trigger: DeliveredSweepTrigger) async {
        do {
            try await sweep(trigger)
        } catch {
            trace.record(SweepTraceRecord(code: "notify.sweep", outcome: .fail, data: ["trigger": .string(trigger.rawValue)]))
        }
        running = false
        current = nil
        let next = again
        again = nil
        if let next { start(next) }
    }

    private func sweep(_ trigger: DeliveredSweepTrigger) async throws {
        let raw = await port.deliveredFacts()
        let learned = trigger == .learned
        guard let raw else {
            if !learned {
                trace.record(SweepTraceRecord(
                    code: "notify.sweep", outcome: .skip,
                    data: ["trigger": .string(trigger.rawValue), "delivered": .null]
                ))
            }
            return
        }
        let delivered = raw.compactMap(DeliveredNotice.parse)
        var news = newsProvider()
        if delivered.contains(where: { $0.needsYou && $0.session != nil }) {
            for activity in await port.activityFacts() {
                let session: String?
                do {
                    session = await activitySession(activity)
                } catch {
                    session = nil
                }
                if let item = newsFromActivity(activity, session: session) {
                    news.append(item)
                }
            }
        }
        let plan = planDeliveredClear(delivered: delivered, latest: latestBySession(news))
        for (notice, verdict) in plan.verdicts {
            let code: String?
            switch verdict {
            case .cleared: code = "notify.cleared"
            case .keptNewer: code = "notify.kept_newer"
            case .keptStillAsks: code = "notify.kept_still_asks"
            default: code = nil
            }
            guard let code else { continue }
            trace.record(SweepTraceRecord(
                code: code, outcome: verdict == .cleared ? .ok : .skip,
                eventId: notice.eventId, session: notice.session,
                data: ["trigger": .string(trigger.rawValue)]
            ))
        }
        var removed = 0
        let ids = plan.remove.map(\.id)
        if !ids.isEmpty {
            do {
                removed = try await port.removeDelivered(ids)
            } catch {
                trace.record(SweepTraceRecord(
                    code: "notify.remove_failed", outcome: .fail,
                    data: ["trigger": .string(trigger.rawValue), "ids": .int(ids.count)]
                ))
            }
        }
        if learned, ids.isEmpty { return }
        trace.record(SweepTraceRecord(code: "notify.sweep", data: [
            "trigger": .string(trigger.rawValue),
            "delivered": .int(delivered.count),
            "removed": .int(removed),
            "keptNewer": .int(plan.count(.keptNewer)),
            "keptStillAsks": .int(plan.count(.keptStillAsks)),
            "keptUnknown": .int(plan.count(.keptUnknown)),
            "keptNoSession": .int(plan.count(.keptNoSession)),
            "keptNotNeedsYou": .int(plan.count(.keptNotNeedsYou)),
        ]))
    }
}
