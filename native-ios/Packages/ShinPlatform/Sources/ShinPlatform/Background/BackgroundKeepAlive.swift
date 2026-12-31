import Foundation

/// Which SSH sessions the app keeps alive while it is in the background (U16
/// `shinphony.backgroundKeepAliveSettings.v1` scope). The App maps the stored
/// Flutter scope onto this value; ShinPlatform keeps no UI or storage.
public enum BackgroundKeepAliveScope: String, Equatable, Sendable, CaseIterable {
    case mostRecent
    case pinned
    case all

    /// The sessions this scope preserves, in the input order.
    public func selected(from sessions: [BackgroundKeepAliveSession]) -> [BackgroundKeepAliveSession] {
        switch self {
        case .mostRecent:
            guard let latest = sessions.max(by: { $0.lastActiveAt < $1.lastActiveAt }) else { return [] }
            return [latest]
        case .pinned:
            return sessions.filter(\.isPinned)
        case .all:
            return sessions
        }
    }
}

/// What the background reader does with output while the app is suspended
/// (U16 `strategy`): buffer it, stop reading, or drain and discard it.
public enum BackgroundKeepAliveOutputPolicy: String, Equatable, Sendable, CaseIterable {
    case buffer
    case pause
    case discard
}

/// The resolved keep-alive settings for one background period.
public struct BackgroundKeepAlivePolicy: Equatable, Sendable {
    public var scope: BackgroundKeepAliveScope
    public var output: BackgroundKeepAliveOutputPolicy
    public var notificationsEnabled: Bool
    /// The registry's one grace deadline, counted from the start of the background period (#979 PW-C2).
    public var graceDuration: TimeInterval
    /// How long before that deadline the local warning is delivered (M9).
    public var warningLeadTime: TimeInterval

    public init(
        scope: BackgroundKeepAliveScope = .mostRecent,
        output: BackgroundKeepAliveOutputPolicy = .buffer,
        notificationsEnabled: Bool = false,
        graceDuration: TimeInterval = 25,
        warningLeadTime: TimeInterval = 10
    ) {
        self.scope = scope
        self.output = output
        self.notificationsEnabled = notificationsEnabled
        self.graceDuration = graceDuration
        self.warningLeadTime = warningLeadTime
    }

    /// When the warning is due after the background period starts: the lead time before the single deadline
    /// (25 s − 10 s = 15 s), never negative. M9: the warning used to land at the deadline itself.
    public var warningDelay: TimeInterval { max(0, graceDuration - warningLeadTime) }
}

/// One candidate SSH session. The App builds these from its live sessions.
public struct BackgroundKeepAliveSession: Equatable, Sendable {
    public let id: String
    public let isPinned: Bool
    public let lastActiveAt: Date

    public init(id: String, isPinned: Bool = false, lastActiveAt: Date) {
        self.id = id
        self.isPinned = isPinned
        self.lastActiveAt = lastActiveAt
    }
}

/// The local expiry-warning notification. The App layer implements this over
/// `UNUserNotificationCenter`; tests use a recorder.
public protocol BackgroundKeepAliveNotifying: Sendable {
    func showBackgroundExpiryWarning(title: String, body: String) async
    func clearBackgroundExpiryWarning() async
}

/// Sleeps for the warning countdown. Injectable so tests fire the warning
/// without waiting.
public protocol BackgroundKeepAliveSleeping: Sendable {
    func sleep(seconds: TimeInterval) async
}

/// The production sleeper.
public struct TaskBackgroundKeepAliveSleeper: BackgroundKeepAliveSleeping {
    public init() {}

    public func sleep(seconds: TimeInterval) async {
        guard seconds > 0 else { return }
        try? await Task.sleep(for: .seconds(seconds))
    }
}

/// Tracks one background period: the sessions the configured scope keeps, the output policy and the one-shot
/// expiry warning, scheduled from the registry's single grace deadline and cleared when the app returns.
///
/// It owns no background task: `OpenSessionRegistry` is the app's only `beginBackgroundTask` caller (#979 PW-C2,
/// P1-1). The notification and the countdown are injectable so the whole lifecycle is testable on the host.
public actor BackgroundKeepAliveCoordinator {
    public private(set) var isBackgrounded = false
    public private(set) var selectedSessionIDs: [String] = []
    public private(set) var warningDelivered = false
    public private(set) var outputPolicy: BackgroundKeepAliveOutputPolicy = .buffer

    private let notifier: any BackgroundKeepAliveNotifying
    private let sleeper: any BackgroundKeepAliveSleeping
    private var policy = BackgroundKeepAlivePolicy()
    private var graceOpen = false
    private var period = 0
    private var warningTask: Task<Void, Never>?

    public init(
        notifier: any BackgroundKeepAliveNotifying,
        sleeper: any BackgroundKeepAliveSleeping = TaskBackgroundKeepAliveSleeper()
    ) {
        self.notifier = notifier
        self.sleeper = sleeper
    }

    /// Begins a background period for the sessions the policy's scope selects. An empty selection starts nothing.
    /// Returns the selected session ids.
    @discardableResult
    public func enterBackground(
        sessions: [BackgroundKeepAliveSession],
        policy: BackgroundKeepAlivePolicy
    ) async -> [String] {
        await beginGrace(keptSessionIDs: policy.scope.selected(from: sessions).map(\.id), policy: policy)
    }

    /// Begins a background period for sessions already selected by the registry, whose grace deadline is
    /// `policy.graceDuration` from now; the warning is due `policy.warningDelay` from now.
    @discardableResult
    public func beginGrace(keptSessionIDs: [String], policy: BackgroundKeepAlivePolicy) async -> [String] {
        if isBackgrounded { await endResources() }
        self.policy = policy
        outputPolicy = policy.output
        selectedSessionIDs = keptSessionIDs
        warningDelivered = false
        guard !keptSessionIDs.isEmpty else {
            isBackgrounded = false
            graceOpen = false
            return []
        }
        isBackgrounded = true
        graceOpen = true
        period += 1
        if policy.notificationsEnabled {
            let delay = policy.warningDelay
            let sleeper = self.sleeper
            let period = self.period
            warningTask = Task.detached { [weak self] in
                await sleeper.sleep(seconds: delay)
                guard !Task.isCancelled else { return }
                await self?.warningBecameDue(period)
            }
        }
        return selectedSessionIDs
    }

    /// Delivers the one-shot warning if the grace is still running. Returns `true` only for the first call in a
    /// background period.
    @discardableResult
    public func expiryWarningBecameDue() async -> Bool {
        guard isBackgrounded, graceOpen, policy.notificationsEnabled, !warningDelivered else { return false }
        warningDelivered = true
        await notifier.showBackgroundExpiryWarning(
            title: "Shinphony will stop in the background",
            body: "Reopen Shinphony to keep your SSH sessions alive.")
        return true
    }

    /// The registry's grace ended (its deadline, the OS expiry, or nothing left to keep): a warning that is not
    /// out yet is cancelled. A delivered one stays until the app returns.
    public func graceEnded() async {
        graceOpen = false
        warningTask?.cancel()
        warningTask = nil
    }

    /// Ends the background period: cancels the countdown and clears the warning notification.
    public func leaveBackground() async {
        await endResources()
    }

    /// Awaits the pending warning countdown. Only useful when the injected sleeper does not block (tests).
    public func waitForPendingWarning() async {
        await warningTask?.value
    }

    private func warningBecameDue(_ period: Int) async {
        guard period == self.period else { return }
        await expiryWarningBecameDue()
    }

    private func endResources() async {
        warningTask?.cancel()
        warningTask = nil
        await notifier.clearBackgroundExpiryWarning()
        isBackgrounded = false
        graceOpen = false
        warningDelivered = false
    }
}
