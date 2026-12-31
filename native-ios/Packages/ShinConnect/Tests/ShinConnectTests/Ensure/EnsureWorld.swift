import Foundation
import ShinConnect
import ShinConnectTesting
import ShinKit
import ShinModels
import ShinKitTesting
import ShinStore
import XCTest

enum Dial: Sendable {
    case connect
    case fail(ConnectCause)
    case hold
}

actor ScriptConnector: ChainConnector {
    static let targetKey = PresentedHostKey(algorithm: "ssh-ed25519", fingerprint: "SHA256:target-key")

    private var script: [Dial]
    private let fallback: Dial
    private(set) var dials = 0
    /// The host-key preference asked for each hop, in dial order (#728).
    private(set) var hostKeyPreferences: [[String]] = []
    private(set) var connections: [FakeChainConnection] = []
    private(set) var cancelledHolds = 0
    private var holds: [CheckedContinuation<Void, Never>] = []
    private var heldCount = 0

    init(_ script: [Dial] = [], then fallback: Dial = .connect) {
        self.script = script
        self.fallback = fallback
    }

    var holding: Int { heldCount }

    func push(_ next: [Dial]) {
        script += next
    }

    func releaseHolds() {
        let waiting = holds
        holds.removeAll()
        waiting.forEach { $0.resume() }
    }

    func connect(_ plan: ConnectionPlan, hostKeys: any HopHostKeys, secrets: any HopSecrets) async -> ChainOutcome {
        dials += 1
        let step = script.isEmpty ? fallback : script.removeFirst()
        switch step {
        case .fail(let cause):
            return .failed(ConnectFailure(hop: .target, stage: .session, cause: cause))
        case .hold:
            heldCount += 1
            await withCheckedContinuation { holds.append($0) }
            heldCount -= 1
            if Task.isCancelled { cancelledHolds += 1 }
            return connected(plan)
        case .connect:
            for hop in plan.hops {
                hostKeyPreferences.append(await hostKeys.hostKeyAlgorithms(for: hop))
                switch await hostKeys.verify(Self.key(for: hop), for: hop) {
                case .trusted: break
                case .needsUser: return .needsUser(hop.scope)
                case .rejected(let cause): return .failed(ConnectFailure(hop: hop.scope, stage: .session, cause: cause))
                }
                switch await secrets.secret(for: hop) {
                case .ready: break
                case .needsUser: return .needsUser(hop.scope)
                case .cancelled: return .cancelled
                case .failed(let cause): return .failed(ConnectFailure(hop: hop.scope, stage: .session, cause: cause))
                case .unusable(let cause, let detail):
                    return .failed(ConnectFailure(hop: hop.scope, stage: .session, cause: cause, detail: detail))
                }
            }
            return connected(plan)
        }
    }

    private func connected(_ plan: ConnectionPlan) -> ChainOutcome {
        let connection = FakeChainConnection(plan: plan)
        connections.append(connection)
        return .connected(connection)
    }

    static func key(for hop: Hop) -> PresentedHostKey {
        hop.scope == .target ? targetKey : PresentedHostKey(algorithm: "ssh-ed25519", fingerprint: "SHA256:jump-key")
    }
}

enum Answer: Sendable {
    case present
    case gone
    case fails
    case hold
}

actor ScriptTargetCheck: AttachTargetCheck {
    private var script: [Answer]
    private let fallback: Answer
    private(set) var checks: [RemoteSessionTarget] = []
    private(set) var rounds: [Int] = []

    init(_ script: [Answer] = [], then fallback: Answer = .present) {
        self.script = script
        self.fallback = fallback
    }

    func push(_ next: [Answer]) {
        script += next
    }

    func check(_ target: RemoteSessionTarget, on connection: any ChainConnection, round: Int) async throws -> TargetAnswer {
        checks.append(target)
        rounds.append(round)
        switch script.isEmpty ? fallback : script.removeFirst() {
        case .present: return .present(target)
        case .gone: return .gone
        case .fails: throw ConnectFailure(hop: .target, stage: .channel, cause: .channelRefused)
        case .hold:
            try await Parking().untilCancelled()
            return .present(target)
        }
    }
}

actor MemoryKnownHosts: KnownHostRecords {
    private(set) var book: KnownHostBook
    private(set) var saves = 0

    init(_ entries: [KnownHostEntry] = []) {
        book = KnownHostBook(entries)
    }

    func load() -> KnownHostsRead { .readable(book) }

    func save(_ next: KnownHostBook) -> KnownHostsWrite {
        saves += 1
        book = next
        return .saved
    }
}

struct EnsureWorld {
    static let targetHop = Hop(scope: .target, host: "target.example", port: 22, username: "example",
                               credential: .storedKey(keyID: "imported-key"))
    static let plan = ConnectionPlan(jumps: [], target: targetHop, route: .directTCPIP)
    static let work = RemoteSessionTarget(manager: .tmux, name: "work")
    static let terminal = RemoteSessionTarget(manager: .hc, name: "t1")

    let clock: ManualClock
    let waits: DeadlineUserWaitClock
    let connector: ScriptConnector
    let check: ScriptTargetCheck
    let knownHosts: MemoryKnownHosts
    let gate: CountingCredentialGate
    let prompt: NotedPrompt
    let lifecycle: ManualLifecyclePhaseSource
    let trace = RecordingTraceSink()
    let pool: ConnectionPool

    init(
        connector: ScriptConnector = ScriptConnector(), check: ScriptTargetCheck = ScriptTargetCheck(),
        knownHosts: MemoryKnownHosts = MemoryKnownHosts(trusted: true),
        gate: CountingCredentialGate = CountingCredentialGate(needsUser: .no, outcome: .unlocked),
        prompt: NotedPrompt = NotedPrompt(.trust), phase: LifecyclePhase = .active,
        policy: EnsurePolicy = EnsurePolicy(), clock: ManualClock = ManualClock(),
        secrets: (@Sendable (ConnectIntent) -> any HopSecrets)? = nil, power: (any PowerStateSource)? = nil
    ) {
        self.clock = clock
        waits = DeadlineUserWaitClock(clock: clock)
        self.connector = connector
        self.check = check
        self.knownHosts = knownHosts
        self.gate = gate
        self.prompt = prompt
        lifecycle = ManualLifecyclePhaseSource(phase)
        let stored = ScriptedHopSecrets(lookups: [
            .storedKey(keyID: "imported-key"): .ready(.deviceKey(keyID: "imported-key")),
        ])
        pool = ConnectionPool(services: EnsureServices(
            connector: connector, knownHosts: knownHosts, hostKeyPrompt: prompt, gate: gate,
            secrets: secrets ?? { _ in stored }, targetCheck: check, lifecycle: lifecycle, clock: clock, userWait: waits,
            trace: trace
        ), policy: policy, power: power)
    }

    static func target(_ id: String = "session-1", attach: RemoteSessionTarget? = nil, pins: Set<String>? = nil) -> EnsureTarget {
        EnsureTarget(id: id, plan: plan, attach: attach, hostPins: pins)
    }

    func ensure(
        _ target: EnsureTarget, _ intent: ConnectIntent = .interactive, _ entry: EnsureEntry
    ) -> Task<EnsureOutcome, Never> {
        let pool = pool
        return Task { await pool.ensureConnected(target, intent: intent, entry: entry) }
    }

    func drive(
        _ task: Task<EnsureOutcome, Never>, step: Duration = .milliseconds(250), limit: Duration = .seconds(300)
    ) async -> EnsureOutcome {
        let done = Done()
        Task {
            _ = await task.value
            done.set()
        }
        var passed: Duration = .zero
        while !done.isSet, passed < limit {
            for _ in 0..<40 { await Task.yield() }
            if done.isSet { break }
            clock.advance(by: step)
            passed += step
        }
        return await task.value
    }

    var reasons: [String] { trace.entries.compactMap(\.reason) }

    func entries(_ reason: String) -> [TraceEntry] {
        trace.entries.filter { $0.reason == reason }
    }
}

extension MemoryKnownHosts {
    static func entry(_ fingerprint: String = ScriptConnector.targetKey.fingerprint) -> KnownHostEntry {
        KnownHostEntry(host: "target.example", port: 22, keyType: "ssh-ed25519", fingerprint: fingerprint,
                       trustedAt: "2026-11-20T00:00:00.000Z")
    }

    static let trustedBook = KnownHostBook([entry()])

    init(trusted: Bool, fingerprint: String = ScriptConnector.targetKey.fingerprint) {
        self.init(trusted ? [Self.entry(fingerprint)] : [])
    }
}

final class Parking: @unchecked Sendable {
    private let lock = NSLock()
    private var parked: CheckedContinuation<Void, any Error>?
    private var cancelled = false

    func untilCancelled() async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                let now = lock.withLock { () -> Bool in
                    if cancelled { return true }
                    parked = continuation
                    return false
                }
                if now { continuation.resume(throwing: CancellationError()) }
            }
        } onCancel: {
            let waiting = lock.withLock { () -> CheckedContinuation<Void, any Error>? in
                cancelled = true
                defer { parked = nil }
                return parked
            }
            waiting?.resume(throwing: CancellationError())
        }
    }
}

final class Done: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
}

extension EnsureOutcome {
    var connected: EnsuredConnection? {
        if case .connected(let ensured) = self { return ensured }
        return nil
    }

    var failure: EnsureFailure? {
        if case .failed(let failure) = self { return failure }
        return nil
    }

    var label: String {
        switch self {
        case .connected: "connected"
        case .needsUser: "needsUser"
        case .cancelled: "cancelled"
        case .held(let hold): "held:\(hold.rawValue)"
        case .targetGone: "targetGone"
        case .failed: "failed"
        }
    }
}

func XCTUnwrapAsync<T>(_ value: T?, file: StaticString = #filePath, line: UInt = #line) async throws -> T {
    try XCTUnwrap(value, file: file, line: line)
}
