import Foundation

public enum AgentRowsSource: Sendable, Equatable {
    case none, live, push, relay
}

public let agentRelayStaleAfter: TimeInterval = 60
public let agentPushNeedsYouTTL: TimeInterval = 2 * 60 * 60
public let agentRelayNotSeenAfter: TimeInterval = 24 * 60 * 60

public struct AgentHostView: Sendable {
    public var conversations: [AgentConversation]
    public var source: AgentRowsSource
    public var asOf: Date?
    public var notSeenRecently: Bool
    public var hasSnapshot: Bool
    public var freshIds: Set<String>

    public init(
        conversations: [AgentConversation], source: AgentRowsSource = .none, asOf: Date? = nil,
        notSeenRecently: Bool = false, hasSnapshot: Bool = false, freshIds: Set<String> = []
    ) {
        self.conversations = conversations
        self.source = source
        self.asOf = asOf
        self.notSeenRecently = notSeenRecently
        self.hasSnapshot = hasSnapshot
        self.freshIds = freshIds
    }

    public func asOfFor(_ conversationId: String) -> Date? {
        guard source == .relay, let asOf else { return nil }
        return freshIds.contains(conversationId) ? nil : asOf
    }
}

private struct RemoteSnapshot: Sendable {
    var inventory: AgentInventory
    var receivedAt: Date
}

public final class AgentInventoryStore: @unchecked Sendable {
    private let clock: () -> Date
    private let lock = NSRecursiveLock()
    private var live: [String: AgentInventory] = [:]
    private var pushes: [String: [AgentConversation]] = [:]
    private var endedAt: [String: [String: Date]] = [:]
    private var newestPushAt: [String: Date] = [:]
    private var remote: [String: RemoteSnapshot] = [:]
    private var privateHosts: Set<String> = []
    private var removed: Set<String> = []
    private var gone: [String: [String: Date]] = [:]
    private var goneOrder: [String: [String]] = [:]

    public var onLearned: (() -> Void)?

    public static let maxPushRows = 32
    public static let maxGonePanes = 64
    public static let endedHorizon: TimeInterval = 24 * 60 * 60
    public static let endedCap = 256

    public init(clock: @escaping () -> Date = { Date() }) {
        self.clock = clock
    }

    public func now() -> Date { clock() }

    public var hostCount: Int {
        lock.lock(); defer { lock.unlock() }
        return Set(live.keys).union(pushes.keys).union(remote.keys).count
    }

    public func setLive(_ hostId: String, _ inventory: AgentInventory) {
        lock.lock(); defer { lock.unlock() }
        if removed.contains(hostId) { return }
        if let previous = live[hostId], inventory.generatedAt < previous.generatedAt { return }
        live[hostId] = inventory
        onLearned?()
    }

    public func setRemote(_ hostId: String, _ inventory: AgentInventory, receivedAt: Date) {
        lock.lock(); defer { lock.unlock() }
        guard privateHosts.contains(hostId), !removed.contains(hostId) else { return }
        if let previous = remote[hostId], inventory.generatedAt < previous.inventory.generatedAt { return }
        remote[hostId] = RemoteSnapshot(inventory: inventory, receivedAt: receivedAt)
        onLearned?()
    }

    public func setPrivateHosts(_ hostIds: Set<String>) {
        lock.lock(); defer { lock.unlock() }
        privateHosts = hostIds
        remote = remote.filter { hostIds.contains($0.key) }
    }

    public func isPrivate(_ hostId: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return privateHosts.contains(hostId)
    }

    public func clearRemote() {
        lock.lock(); defer { lock.unlock() }
        remote.removeAll()
    }

    public func liveFor(_ hostId: String) -> AgentInventory? {
        lock.lock(); defer { lock.unlock() }
        return live[hostId]
    }

    public func remoteFor(_ hostId: String) -> AgentInventory? {
        lock.lock(); defer { lock.unlock() }
        return remote[hostId]?.inventory
    }

    public func remoteReceivedAt(_ hostId: String) -> Date? {
        lock.lock(); defer { lock.unlock() }
        return remote[hostId]?.receivedAt
    }

    public func endedCount(_ hostId: String) -> Int {
        lock.lock(); defer { lock.unlock() }
        return endedAt[hostId]?.count ?? 0
    }

    /// The sessions a session_ended push ended, with when (B10 news).
    public func endedSessions(_ hostId: String) -> [String: Date] {
        lock.lock(); defer { lock.unlock() }
        return endedAt[hostId] ?? [:]
    }

    @discardableResult
    public func recordPush(_ hostId: String, _ tap: AgentPushInput, planRoute: AgentRouteContext? = nil, now: Date? = nil) -> AgentConversation {
        lock.lock(); defer { lock.unlock() }
        let at = now ?? clock()
        let eventAt = tap.at
        let since = (eventAt != nil && eventAt! < at) ? eventAt! : at
        let conversation = agentConversationFromPush(tap, planRoute: planRoute, now: since)
        if removed.contains(hostId) { return conversation }
        if pushes[hostId] == nil { pushes[hostId] = [] }
        if conversation.route != nil || conversation.agentSession != nil {
            let newest = newestPushAt[hostId]
            if newest == nil || since > newest! { newestPushAt[hostId] = since }
        }
        if tap.category == "session_ended" {
            let session = conversation.agentSession
            if let session {
                pushes[hostId]?.removeAll { row in
                    row.agentSession == session && (row.since == nil || !(row.since! > since))
                }
                var ended = endedAt[hostId] ?? [:]
                if ended[session] == nil || since > ended[session]! {
                    ended[session] = since
                }
                endedAt[hostId] = boundEnded(ended)
            }
            onLearned?()
            return conversation
        }
        var rows = pushes[hostId]!
        let index = rows.firstIndex { $0.id == conversation.id || samePane($0, conversation) }
        if let index {
            let previous = rows[index]
            let blind = conversation.route == nil && conversation.agentSession == nil
            let named = previous.route != nil || previous.agentSession != nil
            if blind && named { return previous }
            if let prevSince = previous.since, let newSince = conversation.since,
               (newSince < prevSince && (eventAt == nil || !sameMoment(newSince, prevSince)))
                || (eventAt != nil && sameMoment(newSince, prevSince) && conversation.needsYou && !previous.needsYou) {
                return previous
            }
            rows[index] = conversation
        } else {
            rows.insert(conversation, at: 0)
        }
        rows.removeAll { expired($0, at: at) }
        if rows.count > Self.maxPushRows {
            rows.removeSubrange(Self.maxPushRows..<rows.count)
        }
        pushes[hostId] = rows
        onLearned?()
        return conversation
    }

    public func markSessionGone(_ hostId: String, _ row: AgentConversation, now: Date? = nil) {
        lock.lock(); defer { lock.unlock() }
        let at = now ?? clock()
        var hostGone = gone[hostId] ?? [:]
        var order = goneOrder[hostId] ?? []
        if hostGone[row.paneKey] == nil { order.append(row.paneKey) }
        hostGone[row.paneKey] = at
        if hostGone.count > Self.maxGonePanes, let first = order.first {
            hostGone.removeValue(forKey: first)
            order.removeFirst()
        }
        gone[hostId] = hostGone
        goneOrder[hostId] = order
        pushes[hostId]?.removeAll { goneBefore($0, at: hostGone[$0.paneKey]) }
    }

    public func conversationsFor(_ hostId: String) -> [AgentConversation] {
        viewFor(hostId).conversations
    }

    public func viewFor(_ hostId: String, now: Date? = nil, keepEnded: Bool = false) -> AgentHostView {
        lock.lock(); defer { lock.unlock() }
        let at = now ?? clock()
        let liveInv = live[hostId]
        let remoteSnap = remote[hostId]
        let relayIsFresher = remoteSnap != nil && (liveInv == nil || remoteSnap!.inventory.generatedAt > liveInv!.generatedAt)
        let base = relayIsFresher ? remoteSnap!.inventory : liveInv
        let believed = believedPushes(hostId, at: at)
        if let base {
            if relayIsFresher && at.timeIntervalSince(base.generatedAt) >= agentRelayNotSeenAfter {
                return AgentHostView(conversations: [], source: .relay, asOf: base.generatedAt, notSeenRecently: true, hasSnapshot: true)
            }
            var overlay: [String: AgentConversation] = [:]
            for push in Self.joinable(believed, base: base.conversations) {
                guard push.since == nil || !(push.since! < base.generatedAt) else { continue }
                if let previous = overlay.values.first(where: { samePane($0, push) }) {
                    if let pushSince = push.since, let prevSince = previous.since, pushSince > prevSince {
                        overlay.removeValue(forKey: previous.id)
                    }
                    continue
                }
                overlay[push.id] = push
            }
            var fresh: Set<String> = Set(overlay.keys)
            var rows: [AgentConversation] = []
            for row in base.conversations {
                let key = overlay[row.id] != nil ? row.id : overlay.first(where: { samePane(row, $0.value) })?.key
                guard let key, let push = overlay[key] else {
                    rows.append(row)
                    continue
                }
                let merged = (push.route == nil && push.agentSession != nil) ? row.withPushState(push) : push.inPlaceOf(row)
                rows.append(merged)
                overlay[key] = merged
                fresh.insert(row.id)
            }
            for candidate in overlay.values where !rows.contains(candidate) {
                rows.append(candidate)
            }
            return AgentHostView(
                conversations: keepEnded ? rows : withoutEnded(hostId, rows),
                source: relayIsFresher ? .relay : .live,
                asOf: relayIsFresher ? base.generatedAt : nil,
                hasSnapshot: true,
                freshIds: fresh
            )
        }
        let joined = Self.joinable(believed, base: [])
        return AgentHostView(
            conversations: keepEnded ? joined : withoutEnded(hostId, joined),
            source: believed.isEmpty ? .none : .push
        )
    }

    public func retainHosts(_ hostIds: Set<String>) {
        lock.lock(); defer { lock.unlock() }
        removed.subtract(hostIds)
        live = live.filter { hostIds.contains($0.key) }
        pushes = pushes.filter { hostIds.contains($0.key) }
        endedAt = endedAt.filter { hostIds.contains($0.key) }
        newestPushAt = newestPushAt.filter { hostIds.contains($0.key) }
        remote = remote.filter { hostIds.contains($0.key) }
        privateHosts = privateHosts.intersection(hostIds)
        gone = gone.filter { hostIds.contains($0.key) }
        goneOrder = goneOrder.filter { hostIds.contains($0.key) }
    }

    public func removeHost(_ hostId: String) {
        lock.lock(); defer { lock.unlock() }
        clearHostLocked(hostId)
        removed.insert(hostId)
    }

    public func clearHost(_ hostId: String) {
        lock.lock(); defer { lock.unlock() }
        clearHostLocked(hostId)
    }

    public func clear() {
        lock.lock(); defer { lock.unlock() }
        live.removeAll()
        pushes.removeAll()
        endedAt.removeAll()
        newestPushAt.removeAll()
        remote.removeAll()
        privateHosts.removeAll()
        gone.removeAll()
        goneOrder.removeAll()
    }

    private func clearHostLocked(_ hostId: String) {
        live.removeValue(forKey: hostId)
        pushes.removeValue(forKey: hostId)
        endedAt.removeValue(forKey: hostId)
        newestPushAt.removeValue(forKey: hostId)
        remote.removeValue(forKey: hostId)
        privateHosts.remove(hostId)
        gone.removeValue(forKey: hostId)
        goneOrder.removeValue(forKey: hostId)
    }

    private func boundEnded(_ ended: [String: Date]) -> [String: Date] {
        var ended = ended
        if ended.count <= 1 { return ended }
        let newest = ended.values.max()!
        ended = ended.filter { newest.timeIntervalSince($0.value) <= Self.endedHorizon }
        if ended.count <= Self.endedCap { return ended }
        let byAge = ended.sorted { $0.value < $1.value }
        for entry in byAge.prefix(ended.count - Self.endedCap) {
            ended.removeValue(forKey: entry.key)
        }
        return ended
    }

    private func withoutEnded(_ hostId: String, _ rows: [AgentConversation]) -> [AgentConversation] {
        guard let ended = endedAt[hostId], !ended.isEmpty else { return rows }
        return rows.filter { row in
            guard let session = row.agentSession, let end = ended[session] else { return true }
            return row.since != nil && row.since! > end
        }
    }

    private func believedPushes(_ hostId: String, at: Date) -> [AgentConversation] {
        guard let rows = pushes[hostId], !rows.isEmpty else { return [] }
        let hostGone = gone[hostId]
        let newest = newestPushAt[hostId]
        return rows.filter { row in
            if expired(row, at: at) { return false }
            if goneBefore(row, at: hostGone?[row.paneKey]) { return false }
            if row.route == nil && row.agentSession == nil, let newest, let since = row.since, since < newest { return false }
            return true
        }
    }

    private static func joinable(_ pushes: [AgentConversation], base: [AgentConversation]) -> [AgentConversation] {
        func blind(_ row: AgentConversation) -> Bool { row.route == nil && row.agentSession == nil }
        var newestBlindIndex: Int?
        for (index, push) in pushes.enumerated() where blind(push) {
            guard let current = newestBlindIndex else {
                newestBlindIndex = index
                continue
            }
            let best = pushes[current].since
            if let since = push.since, best == nil || since > best! {
                newestBlindIndex = index
            }
        }
        let known = base + pushes.filter { !blind($0) }
        let asks = known.contains { $0.asksForUser }
        return pushes.enumerated().filter { index, push in
            if !blind(push) { return true }
            return index == newestBlindIndex && (known.isEmpty || (push.needsYou && !asks))
        }.map(\.element)
    }

    private func expired(_ row: AgentConversation, at: Date) -> Bool {
        guard row.needsYou, let since = row.since else { return false }
        return at.timeIntervalSince(since) >= agentPushNeedsYouTTL
    }

    private func goneBefore(_ row: AgentConversation, at: Date?) -> Bool {
        guard let at else { return false }
        guard let since = row.since else { return true }
        return !(since > at)
    }

    private func sameMoment(_ a: Date, _ b: Date) -> Bool {
        abs(a.timeIntervalSince(b)) <= 1
    }

    private func samePane(_ a: AgentConversation, _ b: AgentConversation) -> Bool {
        a.paneKey == b.paneKey
    }
}

