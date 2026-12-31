import Foundation

/// The poller's only notion of time, so tests can drive it with a virtual clock.
public protocol HostMonitorClock: Sendable {
    func sleep(seconds: Double) async throws
}

public struct HostMonitorContinuousClock: HostMonitorClock {
    public init() {}

    public func sleep(seconds: Double) async throws {
        try await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
    }
}

/// §3.4 cadence: Tick 0 at once, Tick 1 one second after Tick 0 returns (the first exact delta), then 3 s after
/// each probe returns. A tick that takes longer than 5 s counts as timed out. 200 ticks (~10 min) without a touch
/// auto-pause.
public struct HostMonitorTiming: Equatable, Sendable {
    public var firstDeltaDelay: Double
    public var interval: Double
    public var tickTimeout: Double
    public var idlePauseTicks: Int

    public init(firstDeltaDelay: Double = 1, interval: Double = 3, tickTimeout: Double = 10, idlePauseTicks: Int = 200) {
        self.firstDeltaDelay = firstDeltaDelay
        self.interval = interval
        self.tickTimeout = tickTimeout
        self.idlePauseTicks = idlePauseTicks
    }

    public static let standard = HostMonitorTiming()
}

public enum HostMonitorPauseReason: Equatable, Sendable {
    /// `idlePauseTicks` ticks passed without `noteInteraction()`; the sheet shows "Paused · Resume".
    case idleTimeout
    /// The app left `.active`; polling resumes by itself when it returns.
    case lifecycle
}

public enum HostMonitorPollerState: Equatable, Sendable {
    case idle
    case running
    case paused(HostMonitorPauseReason)
    case stopped
}

/// Live Host Monitor polling (#884 PR 2A). Exists only while the Host Monitor sheet is on screen: `start()` on
/// appear, `stop()` on disappear. Probes never overlap: the next sleep starts after the previous probe returns, and
/// a timed-out probe is awaited (cancelled) before the next one is sent. `stop()` and any lifecycle phase other than
/// `.active` cancel the loop synchronously, so no further collector call is made.
@MainActor
public final class HostMonitorPoller {
    public let target: ServerInfoTarget
    public private(set) var state: HostMonitorPollerState = .idle
    public private(set) var snapshot: HostMonitorSnapshot?
    public private(set) var lastError: ServerStatusError?
    /// Ticks that finished (successfully or not) since this poller was created.
    public private(set) var completedTicks = 0
    public private(set) var lifecycle: HostMonitorLifecyclePhase = .active

    private let collector: any HostMonitorCollecting
    private let clock: any HostMonitorClock
    private let timing: HostMonitorTiming
    private var engine = HostMonitorDeltaEngine()
    private var generation = 0
    private var ticksSinceInteraction = 0
    /// Ticks since the last `begin`: the first one is followed by the short first-delta delay.
    private var loopTicks = 0
    private var loop: Task<Void, Never>?
    private var inFlight: Task<TickOutcome, Never>?
    private var race: TickRace?
    private var changeObservers: [UUID: () -> Void] = [:]

    public init(
        target: ServerInfoTarget, collector: any HostMonitorCollecting,
        clock: any HostMonitorClock = HostMonitorContinuousClock(), timing: HostMonitorTiming = .standard
    ) {
        self.target = target
        self.collector = collector
        self.clock = clock
        self.timing = timing
    }

    public var isRunning: Bool { state == .running }

    /// Starts polling with Tick 0 now. `allowAuthorization` applies to Tick 0 only (an explicit tap); later ticks
    /// are silent. Outside `.active` this only records that polling is wanted.
    public func start(allowAuthorization: Bool = false) {
        guard lifecycle == .active else {
            state = .paused(.lifecycle)
            notify()
            return
        }
        if state == .running { return }
        begin(allowAuthorization: allowAuthorization)
    }

    /// Ends polling; 0 further collector calls. An in-flight probe is cancelled and its result dropped.
    public func stop() {
        halt()
        state = .stopped
        notify()
    }

    /// "Paused · Resume": the user asked, so Tick 0 may authorize.
    public func resume() {
        guard state != .running else { return }
        start(allowAuthorization: true)
    }

    /// A touch inside the sheet resets the idle auto-pause count.
    public func noteInteraction() {
        ticksSinceInteraction = 0
    }

    /// The app's lifecycle (mapped from `LifecyclePhase` by the app; NR05). Leaving `.active` stops at once;
    /// returning resumes a lifecycle pause silently.
    public func setLifecycle(_ phase: HostMonitorLifecyclePhase) {
        let previous = lifecycle
        lifecycle = phase
        if phase != .active {
            guard state == .running else { return }
            halt()
            state = .paused(.lifecycle)
            notify()
        } else if previous != .active, state == .paused(.lifecycle) {
            begin(allowAuthorization: false)
        }
    }

    public func addChangeObserver(_ observer: @escaping () -> Void) -> UUID {
        let token = UUID()
        changeObservers[token] = observer
        return token
    }

    public func removeChangeObserver(_ token: UUID) {
        changeObservers[token] = nil
    }

    // MARK: Loop

    private func begin(allowAuthorization: Bool) {
        halt()
        engine.reset()
        ticksSinceInteraction = 0
        loopTicks = 0
        state = .running
        let current = generation
        let clock = self.clock
        loop = Task { @MainActor [weak self] in
            var allow = allowAuthorization
            while !Task.isCancelled {
                guard let delay = await self?.tick(generation: current, allowAuthorization: allow) else { return }
                allow = false
                do { try await clock.sleep(seconds: delay) } catch { return }
            }
        }
        notify()
    }

    /// Cancels the loop, the in-flight probe and its timeout; bumps the generation so late results are ignored.
    private func halt() {
        generation += 1
        loop?.cancel()
        loop = nil
        race?.finish(.cancelled)
        race = nil
        inFlight?.cancel()
    }

    /// Runs one probe; returns the delay before the next tick, or `nil` when the loop must end.
    private func tick(generation current: Int, allowAuthorization: Bool) async -> Double? {
        guard current == generation, state == .running else { return nil }
        // A timed-out probe was cancelled; wait until it has really ended so probes never overlap.
        if let previous = inFlight {
            _ = await previous.value
            guard current == generation, state == .running else { return nil }
        }
        let outcome = await collect(allowAuthorization: allowAuthorization)
        guard current == generation, state == .running, !Task.isCancelled else { return nil }

        switch outcome {
        case let .sample(sample):
            snapshot = engine.ingest(sample)
            lastError = nil
        case let .failure(error):
            lastError = error
        case .cancelled:
            return nil
        }
        completedTicks += 1
        ticksSinceInteraction += 1
        loopTicks += 1
        if ticksSinceInteraction >= timing.idlePauseTicks {
            halt()
            state = .paused(.idleTimeout)
            notify()
            return nil
        }
        notify()
        return loopTicks == 1 ? timing.firstDeltaDelay : timing.interval
    }

    /// Races the collector against the per-tick timeout. All parts run on the main actor.
    private func collect(allowAuthorization: Bool) async -> TickOutcome {
        let collector = self.collector
        let target = self.target
        let clock = self.clock
        let timeout = timing.tickTimeout
        let race = TickRace()
        self.race = race
        let work = Task { @MainActor () -> TickOutcome in
            do {
                return .sample(try await collector.collectSample(for: target, allowAuthorization: allowAuthorization))
            } catch is CancellationError {
                return .cancelled
            } catch {
                return .failure(error as? ServerStatusError ?? .network)
            }
        }
        inFlight = work
        let timer = Task { @MainActor in
            do { try await clock.sleep(seconds: timeout) } catch { return }
            race.finish(.failure(.timeout))
            work.cancel()
        }
        let outcome = await withCheckedContinuation { (continuation: CheckedContinuation<TickOutcome, Never>) in
            race.install(continuation)
            Task { @MainActor [weak self] in
                let result = await work.value
                timer.cancel()
                if self?.inFlight == work { self?.inFlight = nil }
                race.finish(result)
            }
        }
        if self.race === race { self.race = nil }
        return outcome
    }

    private func notify() {
        for observer in changeObservers.values { observer() }
    }
}

private enum TickOutcome: Sendable {
    case sample(HostMonitorRawSample)
    case failure(ServerStatusError)
    case cancelled
}

/// Resumes its continuation once: whichever of probe, timeout or stop finishes first wins.
@MainActor
private final class TickRace {
    private var continuation: CheckedContinuation<TickOutcome, Never>?
    private var early: TickOutcome?
    private var done = false

    func install(_ continuation: CheckedContinuation<TickOutcome, Never>) {
        if let early {
            continuation.resume(returning: early)
            done = true
            return
        }
        self.continuation = continuation
    }

    func finish(_ outcome: TickOutcome) {
        guard !done else { return }
        guard let continuation else {
            if early == nil { early = outcome }
            return
        }
        done = true
        self.continuation = nil
        continuation.resume(returning: outcome)
    }
}
