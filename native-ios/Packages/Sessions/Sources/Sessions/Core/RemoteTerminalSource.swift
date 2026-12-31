import Foundation

/// A byte source feeding one terminal (spike_plan.md §4.2 sources).
///
/// SP-09 defines the protocol with the replay and echo implementations;
/// SP-07 (PTY/hc) and SP-08 (Rex) add theirs. Callbacks are plain
/// closures so host tests drive everything synchronously; sources do
/// not write into a terminal directly — the caller wires onOutput to
/// the terminal core (still the SP-02 placeholder) or a bench runner.
public enum SourceState: Equatable {
    case idle
    case running
    case finished
    case stopped
    /// hc attach ended but the underlying shell/transport is still alive
    /// (detach marker seen). Distinct from `.disconnected` (SP-07).
    case detached
    /// The transport ended without a detach (SP-07 PTY/hc sources).
    case disconnected
}

public protocol RemoteTerminalSource: AnyObject {
    var onOutput: ((Data) -> Void)? { get set }
    var onStateChange: ((SourceState) -> Void)? { get set }
    var state: SourceState { get }
    func start()
    /// Bytes the user typed. Sources that cannot accept input (replay)
    /// ignore them.
    func send(_ data: Data)
    func stop()
    /// The remote runs its own terminal emulator and answers CPR/DA/DSR
    /// queries itself; a second answer from the app would arrive as typed
    /// keys (M96).
    var answersTerminalQueries: Bool { get }
    /// The remote keeps the screen and cursor; the app writes no local
    /// text (banners, reconnect lines) into the terminal (M97).
    var ownsScreen: Bool { get }
    /// Tells the source whether its terminal is currently visible in the foreground (PW-D5, #979).
    func setForegroundVisible(_ visible: Bool)
}

extension RemoteTerminalSource {
    public var answersTerminalQueries: Bool { false }
    public var ownsScreen: Bool { false }
    public func setForegroundVisible(_ visible: Bool) {}
}

/// In-process echo (L1, spike_plan.md §4.2): whatever is sent comes
/// straight back out. No network, no terminal involved.
public final class EchoSource: RemoteTerminalSource {
    public var onOutput: ((Data) -> Void)?
    public var onStateChange: ((SourceState) -> Void)?
    public private(set) var state: SourceState = .idle {
        didSet { onStateChange?(state) }
    }

    public init() {}

    public func start() {
        if state != .running { state = .running }
    }

    public func send(_ data: Data) {
        guard state == .running else { return }
        onOutput?(data)
    }

    public func stop() {
        if state != .stopped { state = .stopped }
    }
}

/// Plays a `shinphony.term-replay.v1` file.
///
/// Flood mode delivers every record synchronously on `start()`.
/// Paced mode schedules each record with the injected scheduler
/// (default: `DispatchQueue.main.asyncAfter`); tests inject a manual
/// scheduler or step with `deliverNextRecord()`.
public final class ReplaySource: RemoteTerminalSource {
    public typealias Scheduler = (_ delayMs: Int, _ action: @escaping () -> Void) -> Void

    public var onOutput: ((Data) -> Void)?
    public var onStateChange: ((SourceState) -> Void)?
    public private(set) var state: SourceState = .idle {
        didSet { onStateChange?(state) }
    }

    public let replay: Replay
    private let scheduler: Scheduler
    private var nextIndex = 0
    private var generation = 0

    public init(replay: Replay, scheduler: Scheduler? = nil) {
        self.replay = replay
        self.scheduler = scheduler ?? { delayMs, action in
            let queue = DispatchQueue.main
            if delayMs <= 0 {
                queue.async(execute: action)
            } else {
                queue.asyncAfter(deadline: .now() + .milliseconds(delayMs), execute: action)
            }
        }
    }

    public func start() {
        switch state {
        case .running, .finished, .detached, .disconnected:
            return
        case .idle, .stopped:
            state = .running
        }
        if replay.header.mode == .flood {
            while deliverNextRecord() {}
            return
        }
        scheduleNext()
    }

    private func scheduleNext() {
        guard state == .running, nextIndex < replay.records.count else {
            if state == .running, nextIndex >= replay.records.count {
                state = .finished
            }
            return
        }
        let gen = generation
        let delay = replay.records[nextIndex].delayMs
        scheduler(delay) { [weak self] in
            guard let self, self.generation == gen, self.state == .running else { return }
            _ = self.deliverNextRecord()
            self.scheduleNext()
        }
    }

    /// Deliver the next record now, ignoring its delay. Returns false
    /// when the replay is exhausted (state becomes .finished).
    @discardableResult
    public func deliverNextRecord() -> Bool {
        guard nextIndex < replay.records.count else {
            if state == .running { state = .finished }
            return false
        }
        if state == .idle { state = .running }
        let record = replay.records[nextIndex]
        nextIndex += 1
        onOutput?(record.data)
        if nextIndex >= replay.records.count, state == .running {
            state = .finished
        }
        return true
    }

    public func send(_ data: Data) {
        // Replay sources are read-only.
    }

    public func stop() {
        generation += 1
        if state != .stopped { state = .stopped }
    }
}
