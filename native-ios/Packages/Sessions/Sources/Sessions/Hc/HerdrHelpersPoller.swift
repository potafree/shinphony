import Foundation
import ShinModels

/// A cancel handle for a scheduled tick or an in-flight call.
public final class HerdrPollCancel {
    private var onCancel: (() -> Void)?
    public private(set) var isCancelled = false

    public init(_ onCancel: (() -> Void)? = nil) {
        self.onCancel = onCancel
    }

    public func cancel() {
        guard !isCancelled else { return }
        isCancelled = true
        let action = onCancel
        onCancel = nil
        action?()
    }
}

/// Wall clock + one-shot timers for the poller; tests inject a virtual clock.
public protocol HerdrPollClock: AnyObject {
    /// Milliseconds since 1970 (compared with herdr-core's `*_ms` fields).
    var nowMs: Int { get }
    @discardableResult
    func schedule(after seconds: Double, _ work: @escaping () -> Void) -> HerdrPollCancel
}

/// One JSON-RPC call to herdr-core (`terminal.list`, `terminal.read`). Cancelling closes the call; a completion
/// after cancel is ignored by the poller.
public protocol HerdrHelpersRPC: AnyObject {
    func call(
        _ method: String, params: [String: Any], completion: @escaping (Result<[String: Any], Error>) -> Void
    ) -> HerdrPollCancel
}

/// Main-queue clock for the app.
public final class HerdrMainQueueClock: HerdrPollClock {
    public init() {}

    public var nowMs: Int { Int(Date().timeIntervalSince1970 * 1000) }

    @discardableResult
    public func schedule(after seconds: Double, _ work: @escaping () -> Void) -> HerdrPollCancel {
        let item = DispatchWorkItem(block: work)
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, seconds), execute: item)
        return HerdrPollCancel { item.cancel() }
    }
}

/// The app's foreground state as the poller sees it. The app maps its lifecycle source onto this (NR05: the
/// poller never asks `UIApplication`).
public enum HerdrPollerLifecycle: Sendable, Equatable {
    case active, inactive, background
}

public enum HerdrPollerPause: Sendable, Equatable {
    /// The app left `.active`.
    case lifecycle
    /// No touch for `idleTimeout`.
    case idle
    /// Nothing left to watch: the selected helper's transcript is complete and no helper is live.
    case settled
}

/// What the viewer renders after each reply.
public struct HerdrHelpersPollerSnapshot: Equatable, Sendable {
    public var subtree: HerdrHelperSubtree
    public var list: HcListResult
    public var selected: String?
    public var reads: HerdrReadCache
}

/// Adaptive, non-overlapping poll loop for the helper viewer (#913 §3.3). Confined to the thread its clock
/// and RPC callbacks run on (the main queue in the app).
///
/// - 0 calls and 0 timers before `start()` and after `stop()`.
/// - One call at a time; the next tick is scheduled only after the last reply of a tick (post-completion).
/// - Selected `working` / `blocked`: `terminal.read` every 2.0 s, `terminal.list` every 2nd tick.
/// - Selected `done` / `idle` / `error` (or unknown): `terminal.list` every 4.0 s, `terminal.read` only when its
///   turn / status time / state changed, or every tick while it never reported a status.
/// - Selected `finished`: 0 reads once a read came back `complete`; `terminal.list` every 5.0 s only while another
///   helper is live, else no calls at all.
/// - Leaving `.active`, `stop()`, or 10 minutes without a touch cancels the timer and the in-flight call at once.
public final class HerdrHelpersPoller {
    public static let busyInterval = 2.0
    public static let quietInterval = 4.0
    public static let finishedInterval = 5.0
    public static let defaultIdleTimeout = 600.0
    public static let defaultCallTimeout = 5.0

    public let rootAddress: String
    public var onUpdate: ((HerdrHelpersPollerSnapshot) -> Void)?
    public var readLines = HcProvider.defaultPeekLines

    private let rpc: HerdrHelpersRPC
    private let clock: HerdrPollClock
    private let coreId: String
    private let windows: Bool
    private let session: String
    private let socket: String?
    private let idleTimeout: Double
    private let callTimeout: Double

    private var started = false
    private var lifecycle: HerdrPollerLifecycle
    public private(set) var pauseReason: HerdrPollerPause?
    private var lastInteractionMs = 0
    /// Bumped on every stop/pause so late replies of an abandoned tick are dropped.
    private var generation = 0
    private var timer: HerdrPollCancel?
    private var inFlight: HerdrPollCancel?
    private var callTimer: HerdrPollCancel?
    private var restartAfterCall = false
    private var tickIndex = 0

    public private(set) var list = HcListResult()
    public private(set) var subtree: HerdrHelperSubtree
    public private(set) var selected: String?
    private var explicitSelection: String?
    public private(set) var reads = HerdrReadCache()
    /// What the last read of each helper saw: (turn, status time, state). A change asks for a new read.
    private var readKeys: [String: String] = [:]

    public init(
        rootAddress: String,
        rpc: HerdrHelpersRPC,
        clock: HerdrPollClock,
        coreId: String,
        windows: Bool,
        session: String = "default",
        socket: String? = nil,
        initialSelection: String? = nil,
        lifecycle: HerdrPollerLifecycle = .active,
        idleTimeout: Double = defaultIdleTimeout,
        callTimeout: Double = defaultCallTimeout
    ) {
        self.rootAddress = rootAddress
        self.rpc = rpc
        self.clock = clock
        self.coreId = coreId
        self.windows = windows
        self.session = session
        self.socket = socket
        self.lifecycle = lifecycle
        self.idleTimeout = idleTimeout
        self.callTimeout = callTimeout
        explicitSelection = initialSelection
        selected = initialSelection
        subtree = HerdrHelperSubtree(rootAddress: rootAddress)
    }

    /// Seeds the viewer with an already known tree (frame 0) without a call.
    public func seed(_ terminals: [RemoteSessionTarget]) {
        subtree = HerdrHelperSubtree.build(rootAddress: rootAddress, terminals: terminals, nowMs: clock.nowMs)
        if selected == nil { selected = subtree.initialSelection(explicit: explicitSelection) }
    }

    /// Dropping a running poller closes its in-flight call and timers at once, not after `callTimeout`.
    deinit {
        halt()
    }

    public var isPolling: Bool { started && pauseReason == nil }

    public var snapshot: HerdrHelpersPollerSnapshot {
        HerdrHelpersPollerSnapshot(subtree: subtree, list: list, selected: selected, reads: reads)
    }

    // MARK: control

    public func start() {
        guard !started else { return }
        started = true
        lastInteractionMs = clock.nowMs
        pauseReason = lifecycle == .active ? nil : .lifecycle
        if pauseReason == nil { beginTick() }
    }

    public func stop() {
        started = false
        pauseReason = nil
        halt()
    }

    public func setLifecycle(_ phase: HerdrPollerLifecycle) {
        lifecycle = phase
        guard started else { return }
        if phase == .active {
            if pauseReason == .lifecycle {
                pauseReason = nil
                lastInteractionMs = clock.nowMs
                beginTick()
            }
        } else {
            pauseReason = .lifecycle
            halt()
        }
    }

    /// A touch in the viewer: restarts an idle or settled loop at once.
    public func noteInteraction() {
        lastInteractionMs = clock.nowMs
        guard started, pauseReason == .idle || pauseReason == .settled else { return }
        pauseReason = nil
        beginTick()
    }

    /// The user picked a chip: refresh it now (after the in-flight call, never beside it).
    public func select(_ address: String?) {
        selected = address
        explicitSelection = address
        lastInteractionMs = clock.nowMs
        guard started, lifecycle == .active else { return }
        if pauseReason == .idle || pauseReason == .settled { pauseReason = nil }
        guard pauseReason == nil else { return }
        if inFlight != nil {
            restartAfterCall = true
        } else {
            beginTick()
        }
    }

    // MARK: loop

    private func halt() {
        generation += 1
        timer?.cancel()
        timer = nil
        callTimer?.cancel()
        callTimer = nil
        let call = inFlight
        inFlight = nil
        call?.cancel()
        restartAfterCall = false
    }

    /// A fresh tick: list first (a new selection or a resume must learn current state).
    private func beginTick() {
        halt()
        tickIndex = 0
        runTick()
    }

    private func scheduleNext(after seconds: Double) {
        let gen = generation
        timer = clock.schedule(after: seconds) { [weak self] in
            guard let self, gen == self.generation else { return }
            self.timer = nil
            self.tickIndex += 1
            self.runTick()
        }
    }

    private func runTick() {
        guard started, pauseReason == nil else { return }
        if Double(clock.nowMs - lastInteractionMs) >= idleTimeout * 1000 {
            pauseReason = .idle
            halt()
            return
        }
        let state = selectedState
        let wantsList: Bool
        switch state {
        case .busy: wantsList = tickIndex % 2 == 0
        case .quiet, .unknown, .finished: wantsList = true
        }
        if wantsList {
            perform(HcProvider.listMethod, params: HcProvider.listParams()) { [weak self] result in
                guard let self else { return }
                if case let .success(reply) = result { self.apply(list: reply) }
                self.readStep(after: state, listed: true)
            }
        } else {
            readStep(after: state, listed: false)
        }
    }

    private func readStep(after previous: SelectedState, listed: Bool) {
        let state = selectedState
        guard let address = selected, let params = try? HcProvider.readParams(address: address, lines: readLines),
              needsRead(address, state: state, isFresh: tickIndex == 0)
        else {
            finishTick(state)
            return
        }
        perform(HcProvider.readMethod, params: params) { [weak self] result in
            guard let self else { return }
            if case let .success(reply) = result, let read = HcProvider.parseReadResult(reply) {
                self.reads.put(address, read)
                self.readKeys[address] = self.readKey(address)
                self.publish()
            }
            self.finishTick(self.selectedState)
        }
    }

    private func finishTick(_ state: SelectedState) {
        guard started, pauseReason == nil else { return }
        if restartAfterCall {
            restartAfterCall = false
            beginTick()
            return
        }
        switch state {
        case .busy:
            scheduleNext(after: Self.busyInterval)
        case .quiet, .unknown:
            scheduleNext(after: Self.quietInterval)
        case .finished:
            let othersLive = subtree.allNodes.contains { $0.address != selected && !$0.target.isHcFinished }
            if othersLive || !(selected.flatMap { reads[$0]?.complete } ?? false) {
                scheduleNext(after: Self.finishedInterval)
            } else {
                pauseReason = .settled
                halt()
            }
        }
    }

    private func perform(
        _ method: String, params: [String: Any], then: @escaping (Result<[String: Any], Error>) -> Void
    ) {
        let gen = generation
        var done = false
        let finish: (Result<[String: Any], Error>) -> Void = { [weak self] result in
            guard let self, !done, gen == self.generation else { return }
            done = true
            self.inFlight = nil
            self.callTimer?.cancel()
            self.callTimer = nil
            then(result)
        }
        let call = rpc.call(method, params: params) { finish($0) }
        // A synchronous reply already ran the next step, which owns `inFlight` now.
        guard !done else { return }
        inFlight = call
        callTimer = clock.schedule(after: callTimeout) {
            call.cancel()
            finish(.failure(HcRPCError.truncated))
        }
    }

    private func apply(list reply: [String: Any]) {
        list = HcProvider.parseListResult(reply, coreId: coreId, windows: windows, session: session, socket: socket)
        subtree = HerdrHelperSubtree.build(rootAddress: rootAddress, terminals: list.targets, nowMs: clock.nowMs)
        if let current = selected, subtree.node(current) != nil { return publish() }
        // Nothing selected, or the selected helper left the list (`terminal.rm`, purged): never re-poll a gone
        // address; fall back to the canonical first choice.
        if let explicit = explicitSelection, subtree.node(explicit) == nil { explicitSelection = nil }
        selected = subtree.initialSelection(explicit: explicitSelection, previous: nil)
        publish()
    }

    private func publish() {
        onUpdate?(snapshot)
    }

    // MARK: state

    private enum SelectedState { case busy, quiet, finished, unknown }

    private var selectedState: SelectedState {
        guard let selected, let node = subtree.node(selected) else { return .unknown }
        if node.target.isHcFinished { return .finished }
        switch node.target.activity {
        case "working", "blocked": return .busy
        default: return .quiet
        }
    }

    private func readKey(_ address: String) -> String {
        guard let target = subtree.node(address)?.target else { return "?" }
        return "\(target.hcTurn ?? -1)|\(target.hcStatusMs ?? -1)|\(target.activity ?? "-")|\(target.hcState ?? "-")"
    }

    private func needsRead(_ address: String, state: SelectedState, isFresh: Bool) -> Bool {
        switch state {
        case .busy:
            return true
        case .finished:
            return reads[address]?.complete != true
        case .quiet, .unknown:
            if isFresh || reads[address] == nil { return true }
            if state == .quiet, subtree.node(address)?.target.activity == nil { return true }
            return readKeys[address] != readKey(address)
        }
    }
}

extension HcProvider {
    public static let listMethod = "terminal.list"
}
