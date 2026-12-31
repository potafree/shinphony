import ShinKit

/// The bounds of `ConnectionPool`. Every bound runs under `UserWaitClock`, so time in a prompt is not counted.
public struct EnsurePolicy: Sendable, Hashable {
    /// One dial of the chain, sign-in included.
    public var connectBound: Duration
    /// How long a session with an attach target keeps trying while the host is unreachable (D9).
    public var reconnectBound: Duration
    /// The first pause between rounds; it doubles up to four times this value for a target, without a cap otherwise.
    public var baseDelay: Duration
    /// How long a tapped session's live connection has to answer before it counts as dead (D1).
    public var probeBound: Duration
    /// How long the host has to answer the attach-target check in round 1; rounds 2 and 3 wait twice and three times.
    public var targetCheckBound: Duration
    /// How long a start in `.inactive` waits for `.active` (M99).
    public var inactiveBound: Duration
    /// Rounds for a plain shell; a return to the front gets one, a target gets as many as `reconnectBound` allows.
    public var plainShellRounds: Int
    /// Dials in flight across all sessions. A timed-out or cancelled dial releases its slot at once so a hung
    /// connector cannot exhaust the pool (#896).
    public var maxDialsInFlight: Int

    public init(
        connectBound: Duration = .seconds(20), reconnectBound: Duration = .seconds(30), baseDelay: Duration = .seconds(1),
        probeBound: Duration = .seconds(3), targetCheckBound: Duration = .seconds(5),
        inactiveBound: Duration = .seconds(10), plainShellRounds: Int = 3, maxDialsInFlight: Int = 4
    ) {
        self.connectBound = connectBound
        self.reconnectBound = reconnectBound
        self.baseDelay = baseDelay
        self.probeBound = probeBound
        self.targetCheckBound = targetCheckBound
        self.inactiveBound = inactiveBound
        self.plainShellRounds = plainShellRounds
        self.maxDialsInFlight = maxDialsInFlight
    }

    /// The pause after failed round `round` (1-based).
    public func delay(after round: Int, capped: Bool) -> Duration {
        let step = capped ? min(round - 1, 2) : round - 1
        return baseDelay * (1 << max(0, step))
    }

    /// The bound of the attach-target check in round `round` (1-based).
    public func targetCheck(round: Int) -> Duration {
        targetCheckBound * min(max(round, 1), 3)
    }
}

/// What `ConnectionPool` needs from the rest of the app.
public struct EnsureServices: Sendable {
    public let connector: any ChainConnector
    public let knownHosts: any KnownHostRecords
    public let hostKeyPrompt: any HostKeyTrustPrompt
    public let gate: any CredentialGate
    /// The secrets of one ensure. Only an interactive intent's secrets may call `CredentialGate.unlock`.
    public let secrets: @Sendable (ConnectIntent) -> any HopSecrets
    public let targetCheck: any AttachTargetCheck
    public let lifecycle: any LifecyclePhaseSource
    public let clock: any AppClock
    public let userWait: any UserWaitClock
    public let trace: any TraceSink

    public init(
        connector: any ChainConnector, knownHosts: any KnownHostRecords, hostKeyPrompt: any HostKeyTrustPrompt,
        gate: any CredentialGate, secrets: @escaping @Sendable (ConnectIntent) -> any HopSecrets,
        targetCheck: any AttachTargetCheck, lifecycle: any LifecyclePhaseSource, clock: any AppClock,
        userWait: any UserWaitClock, trace: any TraceSink
    ) {
        self.connector = connector
        self.knownHosts = knownHosts
        self.hostKeyPrompt = hostKeyPrompt
        self.gate = gate
        self.secrets = secrets
        self.targetCheck = targetCheck
        self.lifecycle = lifecycle
        self.clock = clock
        self.userWait = userWait
        self.trace = trace
    }
}
