import Foundation

/// A host whose Live Activity may be followed.
public struct LiveActivityHost: Equatable, Sendable {
    public var id: String
    public var name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

/// What native says about Live Activities right now (the Flutter build's `TaskLiveActivityStatus`).
public struct LiveActivityStatus: Equatable, Sendable {
    public var supported: Bool
    public var enabled: Bool
    public var activityId: String?
    public var hostId: String?
    /// `off`, `starting`, `ready` or `failed`.
    public var phase: String
    /// iOS 17.2+: the relay can start the activity when a task starts.
    public var pushToStart: Bool
    public var startToken: String?
    /// The app build this process runs (`CFBundleVersion`). An update ends the Live Activities, so a changed build
    /// is how the next launch notices it. Empty when native does not say, and then nothing is restored on it.
    public var build: String

    public init(supported: Bool = false, enabled: Bool = true, activityId: String? = nil, hostId: String? = nil,
                phase: String = "off", pushToStart: Bool = false, startToken: String? = nil, build: String = "") {
        self.supported = supported
        self.enabled = enabled
        self.activityId = activityId
        self.hostId = hostId
        self.phase = phase
        self.pushToStart = pushToStart
        self.startToken = startToken
        self.build = build
    }
}

/// The ActivityKit side, implemented by the app (NR-99) over `Activity<TaskActivityAttributes>`.
public protocol LiveActivityBridge: Sendable {
    func status() async throws -> LiveActivityStatus
    /// Starts the local "Following" activity for a host; returns its id. Throws in the background.
    func start(hostId: String, name: String) async throws -> String
    /// Hands the relay's one-time ticket and the lane prefix to the activity so it registers its update token.
    func bind(activityId: String, ticket: String, prefix: String) async throws
    func stop(activityId: String) async throws
}

/// What one launch or resume found about the Live Activity (iter-20261117-2330, LA5). Outcome codes only: no host,
/// token or build.
public enum LiveActivityDiagnostic: String, CaseIterable, Sendable {
    case restoreNoRecord = "restore-no-record"
    case restoreHostGone = "restore-host-gone"
    case restoreStatusFailed = "restore-status-failed"
    case restoreUnavailable = "restore-unavailable"
    case restoreShowing = "restore-showing"
    case restoreSameBuild = "restore-same-build"
    case restored = "restored"
    case restoreFailed = "restore-failed"
    case relayCleared = "relay-cleared"
    case relayClearFailed = "relay-clear-failed"
}

/// The support summary's Live Activity line: the last 12 outcome codes, memory only.
public final class LiveActivityDiagnosticLog: @unchecked Sendable {
    public static let limit = 12
    private let lock = NSLock()
    private var entries: [LiveActivityDiagnostic] = []

    public init() {}

    public func record(_ diagnostic: LiveActivityDiagnostic) {
        lock.withLock {
            entries.append(diagnostic)
            if entries.count > Self.limit { entries.removeFirst(entries.count - Self.limit) }
        }
    }

    public func clear() { lock.withLock { entries.removeAll() } }

    public var codes: [String] { lock.withLock { entries.map(\.rawValue) } }
}
