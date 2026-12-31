import Foundation
import Sessions
import ShinConnect
import ShinKit
import ShinModels
import ShinTrace

/// The saved servers as the registry reads them.
public protocol ServerCatalog: Sendable {
    /// Nil while the saved servers have not loaded. The registry restores, drops and connects nothing on nil (M91).
    func servers() async -> [ServerProfile]?

    /// Fingerprints a paired server must present; nil when it has none.
    func hostPins(serverID: String) async -> Set<String>?
}

/// Where the open sessions are kept between launches (U4).
public protocol WorkspaceStore: Sendable {
    /// Nil when nothing readable is stored. An unreadable layout is never overwritten by the store.
    func loadWorkspace() async -> TerminalWorkspaceLayout?
    func saveWorkspace(_ layout: TerminalWorkspaceLayout) async
}

/// Where the background settings are read (U16).
public protocol BackgroundSettingsSource: Sendable {
    func backgroundSettings() async -> BackgroundKeepAliveSettings
}

/// Background time from the system. The app target implements it with a background task. The registry is its only
/// caller and the app's only owner of background time (#979 PW-C2): one `begin` per background cycle, ended at the
/// grace deadline, when nothing in scope is left, or on the return to the front.
public protocol BackgroundTaskHost: Sendable {
    /// Asks for background time. False when the system gave none. `onExpiring` runs once, shortly before the system
    /// takes the time back; it is not called after `end`.
    func begin(onExpiring: @escaping @Sendable () -> Void) async -> Bool
    func end() async
    /// The cycle's single grace deadline, announced once right after `begin` was granted. The expiry warning is
    /// scheduled from it (M9).
    func graceBegan(_ grace: BackgroundGrace) async
    /// The app came back to the front after a background cycle (with or without a grace).
    func returnedToForeground() async
}

extension BackgroundTaskHost {
    public func graceBegan(_ grace: BackgroundGrace) async {}
    public func returnedToForeground() async {}
}

/// One background cycle's grace: the sessions kept connected and the single deadline, counted from its start.
public struct BackgroundGrace: Sendable, Hashable {
    public var keptSessionIDs: [String]
    public var duration: Duration
    public var notificationsEnabled: Bool

    public init(keptSessionIDs: [String], duration: Duration, notificationsEnabled: Bool) {
        self.keptSessionIDs = keptSessionIDs
        self.duration = duration
        self.notificationsEnabled = notificationsEnabled
    }

    /// When a warning `leadTime` before the deadline is due, counted from the start of the grace; never negative.
    public func warningDelay(leadTime: Duration) -> Duration {
        max(.zero, duration - leadTime)
    }
}

/// The part of the tap trace the registry drives: it loads the kept trace and records the launch once per process,
/// and writes pending records to the store before the app is suspended.
public protocol TraceLifecycle: Sendable {
    func load() async
    func recordLaunch()
    func flush() async
}

extension TapTrace: TraceLifecycle {}

/// Whether the person may attach remote sessions (multiplexers). The answer arrives asynchronously (M91).
public protocol MultiplexerAccess: Sendable {
    func current() async -> Tri
    /// The current answer first, then every change.
    func changes() async -> AsyncStream<Tri>
}

/// The terminal's size in cells.
public struct TerminalSize: Sendable, Hashable {
    public var columns: Int
    public var rows: Int

    public init(columns: Int = 80, rows: Int = 24) {
        self.columns = columns
        self.rows = rows
    }
}

/// A terminal source that is not started yet, with its resize call. The session that receives it is its only
/// caller from then on.
public struct SessionSource {
    public let source: any RemoteTerminalSource
    public let resize: (_ columns: Int, _ rows: Int) -> Void

    public init(source: any RemoteTerminalSource, resize: @escaping (_ columns: Int, _ rows: Int) -> Void) {
        self.source = source
        self.resize = resize
    }
}

/// Builds the terminal source of a session on a signed-in connection (a shell, an hc attach, a Rex block). The app
/// target implements it; it is the only place that knows the transports.
public protocol SessionSourceFactory: Sendable {
    /// The source delivers `onOutput` and `onStateChange` in order from one queue. Throws when the stream cannot be
    /// opened; the registry then shows the session as failed and keeps its target.
    func makeSource(
        on connection: EnsuredConnection, for session: OpenSession, size: TerminalSize
    ) async throws -> sending SessionSource
}

/// The bounds of the registry. Time comes from the injected `AppClock`.
public struct SessionPolicy: Sendable, Hashable {
    /// Bytes of output one session keeps while the app is in the background; older output is dropped first.
    public var backgroundBufferLimit: Int
    /// How long the sessions in scope stay connected in the background when the system does not end it sooner.
    public var backgroundGrace: Duration
    /// After a return to the front, how long a connection loss of the session in front still reconnects by itself.
    public var returnWindow: Duration
    /// How long a connect with an attach target waits for the entitlement to be known (M91).
    public var entitlementWait: Duration
    /// How long a helper chip stays.
    public var helperChipLifetime: Duration
    public var inputFlushDelay: Duration
    public var inputRetryDelay: Duration
    public var inputRetries: Int
    /// Brief grace while a `.connected` session probes on foreground return before showing `.reconnecting` (#896).
    public var foregroundProbeGrace: Duration

    public init(
        backgroundBufferLimit: Int = 512 * 1024, backgroundGrace: Duration = .seconds(25),
        returnWindow: Duration = .seconds(3), entitlementWait: Duration = .seconds(10),
        helperChipLifetime: Duration = .seconds(8), inputFlushDelay: Duration = .milliseconds(8),
        inputRetryDelay: Duration = .milliseconds(16), inputRetries: Int = 2,
        foregroundProbeGrace: Duration = .milliseconds(500)
    ) {
        self.backgroundBufferLimit = backgroundBufferLimit
        self.backgroundGrace = backgroundGrace
        self.returnWindow = returnWindow
        self.entitlementWait = entitlementWait
        self.helperChipLifetime = helperChipLifetime
        self.inputFlushDelay = inputFlushDelay
        self.inputRetryDelay = inputRetryDelay
        self.inputRetries = inputRetries
        self.foregroundProbeGrace = foregroundProbeGrace
    }
}

/// What the registry needs from the rest of the app.
public struct SessionServices: Sendable {
    public let ensurer: any ConnectionEnsurer
    public let sources: any SessionSourceFactory
    public let servers: any ServerCatalog
    public let workspace: any WorkspaceStore
    public let settings: any BackgroundSettingsSource
    public let background: any BackgroundTaskHost
    public let access: any MultiplexerAccess
    public let traceLifecycle: any TraceLifecycle
    public let trace: any TraceSink
    public let clock: any AppClock
    public let newSessionID: @Sendable () -> String

    public init(
        ensurer: any ConnectionEnsurer, sources: any SessionSourceFactory, servers: any ServerCatalog,
        workspace: any WorkspaceStore, settings: any BackgroundSettingsSource, background: any BackgroundTaskHost,
        access: any MultiplexerAccess, traceLifecycle: any TraceLifecycle, trace: any TraceSink, clock: any AppClock,
        newSessionID: @escaping @Sendable () -> String = { UUID().uuidString }
    ) {
        self.ensurer = ensurer
        self.sources = sources
        self.servers = servers
        self.workspace = workspace
        self.settings = settings
        self.background = background
        self.access = access
        self.traceLifecycle = traceLifecycle
        self.trace = trace
        self.clock = clock
        self.newSessionID = newSessionID
    }
}
