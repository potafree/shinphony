import Foundation
import ShinL10n

public func needsYouAgentWord(_ agent: String?) -> String {
    let value = (agent ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if value.isEmpty { return L10n.Inventory.anAgent }
    if value.contains("claude") { return "Claude" }
    if value.contains("codex") { return "Codex" }
    if value == "agy" || value.contains("antigravity") { return "Antigravity" }
    if value == "dsh" || value.hasPrefix("dsh") { return "dsh" }
    if value == "pi" || value.hasPrefix("π") { return "pi" }
    if value == "omp" || value.hasSuffix("omp") { return "omp" }
    return L10n.Inventory.anAgent
}

public func needsYouSubject(_ conversation: AgentConversation) -> String {
    if conversation.agent != "rex" { return needsYouAgentWord(conversation.agent) }
    let program = (conversation.directory ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    return program.isEmpty ? L10n.Inventory.rexProgram : program
}

public struct NeedsYouAnnouncement: Sendable {
    public var pending: [AgentEntry]
    public var debug: Bool

    public init(pending: [AgentEntry], debug: Bool = false) {
        self.pending = pending
        self.debug = debug
    }

    public var newest: AgentEntry { pending[0] }
    public var multiple: Bool { pending.count > 1 }

    public var headline: String {
        multiple ? L10n.Inventory.agentsNeedYou(pending.count) : L10n.Inventory.subjectNeedsYou(needsYouSubject(newest.conversation))
    }

    public var title: String { newest.title }
    public var message: String? { newest.line }
    public var agent: String? { newest.conversation.agent }
    public var opensList: Bool { multiple }

    public var spoken: String {
        let question = message
        if let question, !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return L10n.Inventory.spokenQuestion(headline, question)
        }
        return headline
    }
}

public final class NeedsYouWatcher {
    public static let announcedLimit = 256

    private var announcedOrder: [String] = []
    private var announced: Set<String> = []
    private var waitingById: [String: AgentEntry] = [:]
    private var unseenById: [String: AgentEntry] = [:]
    public private(set) var primed = false

    public init() {}

    public var waiting: [AgentEntry] { Self.ordered(waitingById.values) }
    public var unseen: [AgentEntry] { Self.ordered(unseenById.values) }
    public var hasUnseen: Bool { !unseenById.isEmpty }

    @discardableResult
    public func observe(_ entries: [AgentEntry], foregroundId: String? = nil, debug: Bool = false) -> NeedsYouAnnouncement? {
        var pending: [String: AgentEntry] = [:]
        for entry in entries {
            if !entry.conversation.asksForUser { continue }
            if let foregroundId, entry.id == foregroundId { continue }
            pending[entry.id] = entry
        }
        waitingById = pending
        unseenById = unseenById.filter { pending[$0.key] != nil }
        if !primed {
            primed = true
            for entry in pending.values { remember(entry.id, stamp: Self.stamp(of: entry)) }
            return nil
        }
        let arriving = pending.values.filter { !announced.contains(Self.pair($0.id, Self.stamp(of: $0))) }
        if arriving.isEmpty { return nil }
        for entry in arriving {
            remember(entry.id, stamp: Self.stamp(of: entry))
            unseenById[entry.id] = entry
        }
        return NeedsYouAnnouncement(pending: waiting, debug: debug)
    }

    @discardableResult
    public func markSeen(_ conversationId: String) -> Bool {
        unseenById.removeValue(forKey: conversationId) != nil
    }

    @discardableResult
    public func markAllSeen() -> Bool {
        if unseenById.isEmpty { return false }
        unseenById.removeAll()
        return true
    }

    private func remember(_ id: String, stamp: String) {
        let pair = Self.pair(id, stamp)
        announcedOrder.removeAll { $0 == pair }
        announcedOrder.append(pair)
        announced.insert(pair)
        while announcedOrder.count > Self.announcedLimit {
            announced.remove(announcedOrder.removeFirst())
        }
    }

    private static func pair(_ id: String, _ stamp: String) -> String { "\(id)\u{0}\(stamp)" }

    private static func stamp(of entry: AgentEntry) -> String {
        guard let since = entry.conversation.since else { return "" }
        return String(Int((since.timeIntervalSince1970 * 1000).rounded()))
    }

    private static func ordered(_ entries: some Collection<AgentEntry>) -> [AgentEntry] {
        entries.sorted { a, b in
            let left = a.conversation.since
            let right = b.conversation.since
            if left == nil && right == nil { return a.id < b.id }
            if left == nil { return false }
            if right == nil { return true }
            if left != right { return left! > right! }
            return a.id < b.id
        }
    }
}

public protocol NeedsYouHoldCancellation: AnyObject {
    func cancel()
}

private final class DispatchHold: NeedsYouHoldCancellation {
    private var item: DispatchWorkItem?
    init(item: DispatchWorkItem) { self.item = item }
    func cancel() {
        item?.cancel()
        item = nil
    }
}

public final class NeedsYouPresenter {
    public typealias HoldScheduler = (TimeInterval, @escaping () -> Void) -> NeedsYouHoldCancellation

    public let holdFor: TimeInterval
    public let watcher: NeedsYouWatcher
    private let clock: () -> Date
    private let scheduler: HoldScheduler
    private var hold: NeedsYouHoldCancellation?
    public private(set) var announcement: NeedsYouAnnouncement?
    public var onChange: (() -> Void)?

    public init(
        holdFor: TimeInterval = 4,
        watcher: NeedsYouWatcher = NeedsYouWatcher(),
        clock: @escaping () -> Date = { Date() },
        scheduler: HoldScheduler? = nil
    ) {
        self.holdFor = holdFor
        self.watcher = watcher
        self.clock = clock
        self.scheduler = scheduler ?? { interval, work in
            let item = DispatchWorkItem(block: work)
            DispatchQueue.main.asyncAfter(deadline: .now() + interval, execute: item)
            return DispatchHold(item: item)
        }
    }

    public var capsuleVisible: Bool { announcement != nil }
    public var homeDot: Bool { !capsuleVisible && watcher.hasUnseen }

    @discardableResult
    public func observe(_ entries: [AgentEntry], foregroundId: String? = nil) -> NeedsYouAnnouncement? {
        let dotBefore = homeDot
        let next = watcher.observe(entries, foregroundId: foregroundId)
        guard let next else {
            if dotBefore != homeDot { onChange?() }
            return nil
        }
        announcement = next
        restartHold()
        onChange?()
        return next
    }

    public func hideCapsule() {
        hold?.cancel()
        hold = nil
        guard announcement != nil else { return }
        announcement = nil
        onChange?()
    }

    public func markSeen(_ conversationId: String) {
        if watcher.markSeen(conversationId) { onChange?() }
    }

    public func markAllSeen() {
        if watcher.markAllSeen() { onChange?() }
    }

    public func announceDebug(title: String? = nil, message: String? = nil, agent: String? = nil) {
        let entry = AgentEntry(
            conversation: AgentConversation(
                id: "c_debug_capsule", title: title ?? "fix the tap routing", mux: "hc",
                directory: "/Users/me/repos/Shinphony", agent: agent ?? "claude",
                state: .question, stateSource: .hook, since: clock(),
                message: message ?? "Which branch should I merge into?"
            ),
            hostId: "debug", hostName: "Debug"
        )
        announcement = NeedsYouAnnouncement(pending: [entry], debug: true)
        restartHold()
        onChange?()
    }

    public func dispose() {
        hold?.cancel()
        hold = nil
    }

    private func restartHold() {
        hold?.cancel()
        hold = scheduler(holdFor) { [weak self] in self?.hideCapsule() }
    }
}
