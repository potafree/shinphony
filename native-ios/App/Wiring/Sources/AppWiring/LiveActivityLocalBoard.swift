import Foundation
import Inventory
import ShinShared

/// Pure host-testable projection of a single host's local Live Activity board state,
/// derived from the app's existing `WidgetPulseSnapshot` with zero timers or network polls.
public struct LiveActivityBoardSnapshot: Codable, Equatable, Sendable {
    public struct Counts: Codable, Equatable, Sendable {
        public var working: Int
        public var attention: Int
        public var failed: Int
        public var completed: Int

        public var activeTotal: Int { working + attention + failed }

        public init(working: Int = 0, attention: Int = 0, failed: Int = 0, completed: Int = 0) {
            self.working = max(0, working)
            self.attention = max(0, attention)
            self.failed = max(0, failed)
            self.completed = max(0, completed)
        }
    }

    public struct Item: Codable, Equatable, Sendable, Identifiable {
        public var id: String
        public var status: String
        public var agent: String?
        public var title: String
        public var project: String?
        public var updatedAt: Int

        public init(
            id: String,
            status: String,
            agent: String? = nil,
            title: String,
            project: String? = nil,
            updatedAt: Int
        ) {
            self.id = id
            self.status = status
            self.agent = agent
            self.title = title
            self.project = project
            self.updatedAt = updatedAt
        }
    }

    public var status: String
    public var title: String
    public var agent: String
    public var project: String
    public var updatedAt: Int
    public var counts: Counts
    public var items: [Item]
    public var totalCount: Int
    public var privateMode: Bool

    public init(
        status: String,
        title: String = "",
        agent: String = "",
        project: String = "",
        updatedAt: Int,
        counts: Counts = Counts(),
        items: [Item] = [],
        totalCount: Int = 0,
        privateMode: Bool = false
    ) {
        self.status = status
        self.title = title
        self.agent = agent
        self.project = project
        self.updatedAt = updatedAt
        self.counts = counts
        self.items = items
        self.totalCount = max(0, totalCount)
        self.privateMode = privateMode
    }

    /// True when the board carries any urgent (`attention` or `failed`) state.
    public var hasUrgentTransition: Bool {
        counts.attention > 0 || counts.failed > 0
    }

    /// True when transitioning from `previous` to `self` is urgent and must bypass the 5 s coalesce window.
    public func hasUrgentTransition(from previous: LiveActivityBoardSnapshot) -> Bool {
        counts.attention != previous.counts.attention
            || counts.failed != previous.counts.failed
            || (previous.status == "waiting" && status != "waiting")
            || (previous.totalCount > 0 && totalCount == 0)
            || privateMode != previous.privateMode
    }

    /// Compares all fields except snapshot-level `updatedAt` and per-item `Item.updatedAt`,
    /// so unchanged `hc` discovery ticks that bump `observedAt` do not trigger redundant IPC updates.
    public func isContentEqual(to other: LiveActivityBoardSnapshot) -> Bool {
        var lhs = self
        lhs.updatedAt = 0
        for index in lhs.items.indices {
            lhs.items[index].updatedAt = 0
        }
        var rhs = other
        rhs.updatedAt = 0
        for index in rhs.items.indices {
            rhs.items[index].updatedAt = 0
        }
        return lhs == rhs
    }
}

/// Pure, deterministic projection and coalescing rules for app-local Live Activity updates.
public enum LiveActivityLocalBoard {
    private static let maxItems = 4
    private static let nonUrgentCoalesceSeconds = 5
    private static let identicalForceRefreshSeconds = 60
    private static let activeQuestionPreservationSeconds = 300
    public static let defaultInitialSeedMaxAgeSeconds = 300

    /// Builds one un-starved `WidgetPulseSnapshot` per valid host in `tree` so global
    /// WidgetKit caps (`.prefix(3)` hosts / `.prefix(4)` items across all hosts) never
    /// starve a followed Live Activity's items, completed counts, or 4th+ host presence.
    public static func buildPulsesByHost(
        tree: ConversationTree,
        needsYou: [AgentEntry],
        privateMode: Bool,
        now: Date
    ) -> [String: WidgetPulseSnapshot] {
        var pulsesByHost: [String: WidgetPulseSnapshot] = [:]
        for machine in tree.machines where PrivateNotificationShared.identifier(machine.serverId) {
            let hostNeedsYou = needsYou.filter { $0.hostId == machine.serverId }
            pulsesByHost[machine.serverId] = WidgetPulseProjection.build(
                tree: ConversationTree(machines: [machine]),
                needsYou: hostNeedsYou,
                privateMode: privateMode,
                now: now
            )
        }
        return pulsesByHost
    }

    public static func build(
        forHostId hostId: String,
        from pulse: WidgetPulseSnapshot,
        previousItemIDs: [String] = []
    ) -> LiveActivityBoardSnapshot {
        guard let host = pulse.hosts.first(where: { $0.hostId == hostId }) else {
            return LiveActivityBoardSnapshot(
                status: "waiting",
                updatedAt: pulse.updatedAt,
                counts: .init(),
                items: [],
                totalCount: 0,
                privateMode: pulse.privateMode
            )
        }

        let hostItems = pulse.items.filter { $0.hostId == hostId }
        let completedFromItems = hostItems.filter { $0.status == "completed" }.count
        let completed = pulse.hosts.count == 1
            ? max(completedFromItems, max(0, pulse.totalCompleted))
            : completedFromItems
        let counts = LiveActivityBoardSnapshot.Counts(
            working: host.working,
            attention: host.needsYou,
            failed: host.failed,
            completed: completed
        )
        let totalCount = counts.working + counts.attention + counts.failed + counts.completed
        let status = dominantStatus(for: counts)

        if pulse.privateMode {
            return LiveActivityBoardSnapshot(
                status: status,
                title: "",
                agent: "",
                project: "",
                updatedAt: pulse.updatedAt,
                counts: counts,
                items: [],
                totalCount: totalCount,
                privateMode: true
            )
        }

        let mappedItems = hostItems.map {
            LiveActivityBoardSnapshot.Item(
                id: $0.id,
                status: $0.status,
                agent: $0.agent,
                title: $0.title,
                project: $0.project,
                updatedAt: $0.updatedAt
            )
        }
        let orderedItems = stabilizeOrder(previousItemIDs: previousItemIDs, incoming: mappedItems, maxCount: maxItems)

        let title: String
        let agent: String
        let project: String
        if orderedItems.count == 1, let single = orderedItems.first, counts.activeTotal <= 1 {
            title = single.title
            agent = single.agent ?? ""
            project = single.project ?? ""
        } else {
            title = ""
            agent = ""
            project = ""
        }

        return LiveActivityBoardSnapshot(
            status: status,
            title: title,
            agent: agent,
            project: project,
            updatedAt: pulse.updatedAt,
            counts: counts,
            items: orderedItems,
            totalCount: totalCount,
            privateMode: false
        )
    }

    public static func shouldApplyUpdate(
        previous: LiveActivityBoardSnapshot?,
        next: LiveActivityBoardSnapshot,
        lastAppliedAt: Int?,
        now: Int,
        force: Bool
    ) -> Bool {
        guard let previous else {
            return !(next.status == "waiting" && next.totalCount == 0)
        }
        if previous.isContentEqual(to: next) {
            return force && (now - (lastAppliedAt ?? 0)) >= identicalForceRefreshSeconds
        }
        if next.hasUrgentTransition(from: previous) {
            return true
        }
        if force {
            return true
        }
        guard let lastAppliedAt else {
            return true
        }
        return (now - lastAppliedAt) >= nonUrgentCoalesceSeconds
    }

    public static func shouldPreserveExistingRemotePrompt(
        existingCategory: String?,
        existingUpdatedAt: Int,
        localUpdatedAt: Int
    ) -> Bool {
        existingCategory == "question" && existingUpdatedAt >= localUpdatedAt - activeQuestionPreservationSeconds
    }

    /// Computes counts and totalCount when preserving an active remote prompt (such as
    /// `category == "question"`). Clamps `attention >= 1` when `preservedStatus == "attention"`
    /// so Dynamic Island stays amber (`relevanceScore == 100`) instead of dropping to green (`working`, `60`).
    public static func preservedRemotePromptCounts(
        preservedStatus: String,
        board: LiveActivityBoardSnapshot
    ) -> (counts: LiveActivityBoardSnapshot.Counts, totalCount: Int) {
        var counts = board.counts
        if preservedStatus == "attention" {
            counts.attention = max(1, counts.attention)
        }
        let totalCount = max(
            board.totalCount,
            counts.working + counts.attention + counts.failed + counts.completed
        )
        return (counts, totalCount)
    }

    /// Returns true only when a cached snapshot is fresh enough (<= `maxAgeSeconds`, default 300 s)
    /// to seed a newly started Live Activity instead of falling back to `"waiting"`.
    public static func isFreshForInitialSeed(
        snapshotUpdatedAt: Int,
        now: Int,
        maxAgeSeconds: Int = defaultInitialSeedMaxAgeSeconds
    ) -> Bool {
        guard snapshotUpdatedAt > 0, maxAgeSeconds >= 0 else { return false }
        return (now - snapshotUpdatedAt) <= maxAgeSeconds
    }

    public static func shouldSkipRegressionToWaiting(
        existingStatus: String,
        existingUpdatedAt: Int,
        local: LiveActivityBoardSnapshot
    ) -> Bool {
        guard local.status == "waiting", local.totalCount == 0 else { return false }
        guard existingStatus != "waiting", existingStatus != "ended" else { return false }
        return existingUpdatedAt > local.updatedAt
    }

    private static func dominantStatus(for counts: LiveActivityBoardSnapshot.Counts) -> String {
        if counts.attention > 0 { return "attention" }
        if counts.failed > 0 { return "failed" }
        if counts.working > 0 { return "working" }
        if counts.completed > 0 { return "completed" }
        return "waiting"
    }

    private static func priorityBand(for status: String) -> Int {
        switch status {
        case "attention": return 0
        case "failed": return 1
        case "working": return 2
        case "completed": return 3
        default: return 4
        }
    }

    private static func stabilizeOrder(
        previousItemIDs: [String],
        incoming: [LiveActivityBoardSnapshot.Item],
        maxCount: Int
    ) -> [LiveActivityBoardSnapshot.Item] {
        guard maxCount > 0, !incoming.isEmpty else { return [] }

        var dedupedById: [String: LiveActivityBoardSnapshot.Item] = [:]
        for item in incoming {
            if let existing = dedupedById[item.id] {
                let newBand = priorityBand(for: item.status)
                let oldBand = priorityBand(for: existing.status)
                if newBand < oldBand || (newBand == oldBand && item.updatedAt > existing.updatedAt) {
                    dedupedById[item.id] = item
                }
            } else {
                dedupedById[item.id] = item
            }
        }

        var previousSlots: [String: Int] = [:]
        for (index, id) in previousItemIDs.enumerated() where previousSlots[id] == nil {
            previousSlots[id] = index
        }

        let ordered = dedupedById.values.sorted { lhs, rhs in
            let lBand = priorityBand(for: lhs.status)
            let rBand = priorityBand(for: rhs.status)
            if lBand != rBand { return lBand < rBand }

            let lPrev = previousSlots[lhs.id]
            let rPrev = previousSlots[rhs.id]
            switch (lPrev, rPrev) {
            case let (lIndex?, rIndex?):
                return lIndex < rIndex
            case (.some, .none):
                return true
            case (.none, .some):
                return false
            case (.none, .none):
                if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
                return lhs.id < rhs.id
            }
        }
        return Array(ordered.prefix(maxCount))
    }
}
