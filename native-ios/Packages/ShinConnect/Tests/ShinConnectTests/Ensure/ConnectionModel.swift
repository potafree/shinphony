import Foundation
import ShinConnect
import ShinConnectTesting
import ShinKit
import ShinModels
import ShinKitTesting

enum ConnEvent: Sendable, Equatable {
    case tap(String, beforeResume: Bool)
    case retry(String)
    case background
    case resume
    case socketDeath
    case eof
    case network(up: Bool, after: Int)
    case hostSlow(Int)
    case paneGone(String)
    case tick(Int)

    var describe: String {
        switch self {
        case .tap(let pane, let before): before ? "tap(\(pane), before resume)" : "tap(\(pane))"
        case .retry(let pane): "retry(\(pane))"
        case .background: "background"
        case .resume: "resume"
        case .socketDeath: "socket death"
        case .eof: "eof"
        case .network(let up, let after): "network \(up ? "up" : "down")\(after > 0 ? " after \(after)s" : "")"
        case .hostSlow(let seconds): "host slow \(seconds)s"
        case .paneGone(let pane): "pane gone \(pane)"
        case .tick(let seconds): "tick \(seconds)s"
        }
    }
}

struct ConnSequence: Sendable {
    let seed: Int
    let events: [ConnEvent]

    var describe: String {
        "seed \(seed): " + events.map(\.describe).joined(separator: ", ")
    }
}

struct SplitMix64 {
    private var state: UInt64

    init(seed: Int) {
        state = UInt64(bitPattern: Int64(seed)) &+ 0x9E37_79B9_7F4A_7C15
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func below(_ bound: Int) -> Int {
        Int(next() % UInt64(bound))
    }
}

enum ConnModel {
    static let panes = ["tmux:work", "hc:t1"]
    static let reconnectBound: Duration = .seconds(30)
    static let settleBound: Duration = .seconds(40)
    static let giveUpSlack: Duration = .seconds(20)

    static func attach(_ pane: String) -> RemoteSessionTarget {
        let parts = pane.split(separator: ":", maxSplits: 1).map(String.init)
        return RemoteSessionTarget(manager: RemoteSessionManager(rawValue: parts[0]) ?? .tmux, name: parts[1])
    }

    static func generate(_ seed: Int, length: Int = 30) -> ConnSequence {
        var random = SplitMix64(seed: seed)
        var events: [ConnEvent] = [.tap(panes[random.below(2)], beforeResume: false), .tick(15)]
        while events.count < length {
            let pane = panes[random.below(2)]
            switch random.below(20) {
            case 0...3: events.append(.tap(pane, beforeResume: random.below(3) == 0))
            case 4: events.append(.retry(pane))
            case 5, 6: events.append(.background)
            case 7: events.append(.resume)
            case 8, 9: events.append(.socketDeath)
            case 10: events.append(.eof)
            case 11, 12: events.append(.network(up: random.below(2) == 0, after: random.below(3) == 0 ? 1 + random.below(20) : 0))
            case 13: events.append(.hostSlow(random.below(6)))
            case 14: if random.below(2) == 0 { events.append(.paneGone(pane)) }
            default: events.append(.tick(1 + random.below(40)))
            }
        }
        return ConnSequence(seed: seed, events: events + [.network(up: true, after: 0), .hostSlow(0), .resume, .tick(120)])
    }
}

final class ModelHost: @unchecked Sendable {
    private let lock = NSLock()
    private var networkUp = true
    private var slowSeconds = 0
    private var present: Set<String> = Set(ConnModel.panes)
    private var sockets: [ModelConnection] = []
    private var gone: [String] = []

    var network: Bool {
        get { lock.withLock { networkUp } }
        set { lock.withLock { networkUp = newValue } }
    }

    var slow: Int {
        get { lock.withLock { slowSeconds } }
        set { lock.withLock { slowSeconds = newValue } }
    }

    var reachable: Bool { lock.withLock { networkUp && slowSeconds <= 5 } }
    var goneAnswers: [String] { lock.withLock { gone } }

    func has(_ pane: String) -> Bool { lock.withLock { present.contains(pane) } }

    func close(_ pane: String) {
        lock.withLock { _ = present.remove(pane) }
    }

    func opened(_ connection: ModelConnection) {
        lock.withLock { sockets.append(connection) }
    }

    func killSockets() {
        let all = lock.withLock { () -> [ModelConnection] in
            defer { sockets.removeAll() }
            return sockets
        }
        all.forEach { $0.die() }
    }

    func answeredGone(_ pane: String) {
        lock.withLock { gone.append(pane) }
    }
}

final class ModelConnection: ChainConnection, @unchecked Sendable {
    let plan: ConnectionPlan
    private let lock = NSLock()
    private var dead = false

    init(plan: ConnectionPlan) {
        self.plan = plan
    }

    var alive: Bool { lock.withLock { !dead } }

    func die() {
        lock.withLock { dead = true }
    }

    func openShell(_ request: ShellRequest) async throws -> any ByteChannel { try await answer() }
    func exec(_ command: String) async throws -> any ByteChannel { try await answer() }
    func openTCPStream(host: String, port: Int) async throws -> any ByteChannel { try await answer() }
    func openSFTPStream() async throws -> any ByteChannel { try await answer() }

    func close() async {
        die()
    }

    private func answer() async throws -> any ByteChannel {
        guard alive else { throw ConnectFailure(hop: .target, stage: .channel, cause: .closed) }
        let channel = FakeByteChannel()
        await channel.finish(exitStatus: 0)
        return channel
    }
}

struct ModelConnector: ChainConnector {
    let host: ModelHost
    let clock: ManualClock

    func connect(_ plan: ConnectionPlan, hostKeys: any HopHostKeys, secrets: any HopSecrets) async -> ChainOutcome {
        do {
            try await clock.sleep(for: .seconds(host.network ? max(host.slow, 1) : 1))
        } catch {
            return .cancelled
        }
        guard host.network else { return .failed(ConnectFailure(hop: .target, stage: .session, cause: .unreachable)) }
        let connection = ModelConnection(plan: plan)
        host.opened(connection)
        return .connected(connection)
    }
}

struct ModelCheck: AttachTargetCheck {
    let host: ModelHost
    let clock: ManualClock

    func check(_ target: RemoteSessionTarget, on connection: any ChainConnection, round: Int) async throws -> TargetAnswer {
        try await clock.sleep(for: .seconds(max(host.slow, 1)))
        guard host.network else { throw ConnectFailure(hop: .target, stage: .channel, cause: .reset) }
        let pane = "\(target.manager.rawValue):\(target.name)"
        guard host.has(pane) else {
            host.answeredGone(pane)
            return .gone
        }
        return .present(target)
    }
}

struct ModelCall: Sendable {
    let pane: String
    let entry: EnsureEntry
    let start: Duration
    let hadConnection: Bool
    let aliveBefore: Bool
    let at: String
}

struct ModelResult: Sendable {
    let call: ModelCall
    let outcome: EnsureOutcome
    let end: Duration
}

final class ModelLog: @unchecked Sendable {
    private let lock = NSLock()
    private var finished: [ModelResult] = []
    private var running: [Int: ModelCall] = [:]
    private var next = 0

    func begin(_ call: ModelCall) -> Int {
        lock.withLock {
            next += 1
            running[next] = call
            return next
        }
    }

    func end(_ id: Int, _ result: ModelResult) {
        lock.withLock {
            running[id] = nil
            finished.append(result)
        }
    }

    var open: [ModelCall] { lock.withLock { running.sorted { $0.key < $1.key }.map(\.value) } }
    var results: [ModelResult] { lock.withLock { finished } }
}

struct ConnCoverage {
    var counts: [String: Int] = ["D1": 0, "D7": 0, "D8": 0, "D9": 0, "D10": 0]

    func missing(floor: Int) -> [String] {
        counts.filter { $0.value < floor }.map(\.key).sorted()
    }

    var report: String {
        counts.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
    }
}

@MainActor
final class ConnectionRun {
    let sequence: ConnSequence
    let clock = ManualClock()
    let host = ModelHost()
    let lifecycle = ManualLifecyclePhaseSource(.active)
    let trace = RecordingTraceSink()
    let log = ModelLog()
    let pool: ConnectionPool
    private var foreground = true
    private var awayAt: [Duration] = []
    private var reachability: [(Duration, Bool)] = [(.zero, true)]
    private var status: [String: String] = [:]
    private var connection: [String: ModelConnection] = [:]
    private var processed = 0
    private var violations: [String] = []
    private var at = "start"

    init(_ sequence: ConnSequence) {
        self.sequence = sequence
        let clock = clock
        let secrets = ScriptedHopSecrets(lookups: [
            .storedKey(keyID: "imported-key"): .ready(.deviceKey(keyID: "imported-key")),
        ])
        pool = ConnectionPool(services: EnsureServices(
            connector: ModelConnector(host: host, clock: clock), knownHosts: MemoryKnownHosts(trusted: true),
            hostKeyPrompt: NotedPrompt(.trust), gate: CountingCredentialGate(needsUser: .no, outcome: .unlocked),
            secrets: { _ in secrets }, targetCheck: ModelCheck(host: host, clock: clock), lifecycle: lifecycle,
            clock: clock, userWait: DeadlineUserWaitClock(clock: clock), trace: trace
        ), policy: EnsurePolicy())
    }

    func play(coverage: inout ConnCoverage) async -> [String] {
        for (index, event) in sequence.events.enumerated() {
            at = "seed \(sequence.seed) step \(index) (\(event.describe)) t=\(clock.uptime)"
            await apply(event)
        }
        var drained = 0
        while !log.open.isEmpty, drained < 600 {
            clock.advance(by: .seconds(1))
            await settle()
            drained += 1
        }
        for call in log.open { violations.append("\(call.at): \(call.entry) for \(call.pane) never ended") }
        check(&coverage)
        return violations
    }

    /// Every call with its start, end and outcome in the order the calls ended, then every trace reason.
    var transcript: String {
        let calls = log.results.map { "\($0.call.pane) \($0.call.entry) \($0.call.start)-\($0.end) \($0.outcome.label)" }
        return (calls + trace.entries.compactMap(\.reason)).joined(separator: "\n")
    }

    func outcomes(_ pane: String) -> [EnsureOutcome] {
        log.results.filter { $0.call.pane == pane }.map(\.outcome)
    }

    private func apply(_ event: ConnEvent) async {
        switch event {
        case .tap(let pane, let beforeResume):
            let deferred = beforeResume && !foreground
            if !foreground && !deferred { await setForeground(true) }
            await call(pane, .tap)
            if deferred {
                await advance(seconds: 4)
                await setForeground(true)
            }
        case .retry(let pane):
            if foreground, status[pane] == "failed" { await call(pane, .retry) }
        case .background:
            if foreground { await setForeground(false) }
        case .resume:
            if !foreground { await setForeground(true) }
        case .socketDeath:
            host.killSockets()
        case .eof:
            for pane in ConnModel.panes where connection[pane]?.alive == false {
                connection[pane] = nil
                await pool.connectionEnded(pane)
            }
        case .network(let up, let after):
            if after == 0 {
                host.network = up
            } else {
                let host = host
                let clock = clock
                Task {
                    try? await clock.sleep(for: .seconds(after))
                    host.network = up
                }
            }
        case .hostSlow(let seconds):
            host.slow = seconds
        case .paneGone(let pane):
            host.close(pane)
        case .tick(let seconds):
            await advance(seconds: seconds)
        }
        await settle()
    }

    private func setForeground(_ value: Bool) async {
        foreground = value
        if !value { awayAt.append(clock.uptime) }
        lifecycle.set(value ? .active : .background)
        await settle()
        guard value else { return }
        for pane in ConnModel.panes where status[pane] == "connected" {
            await call(pane, .foreground)
        }
    }

    private func call(_ pane: String, _ entry: EnsureEntry) async {
        let record = ModelCall(pane: pane, entry: entry, start: clock.uptime, hadConnection: connection[pane] != nil,
                               aliveBefore: connection[pane]?.alive == true, at: at)
        let id = log.begin(record)
        status[pane] = "pending"
        let pool = pool
        let target = EnsureTarget(id: pane, plan: EnsureWorld.plan, attach: ConnModel.attach(pane))
        let intent: ConnectIntent = entry == .foreground ? .silent : .interactive
        let log = log
        let clock = clock
        Task {
            let outcome = await pool.ensureConnected(target, intent: intent, entry: entry)
            log.end(id, ModelResult(call: record, outcome: outcome, end: clock.uptime))
        }
        await settle()
    }

    private func advance(seconds: Int) async {
        for _ in 0..<(seconds * 2) {
            clock.advance(by: .milliseconds(500))
            await settle()
        }
    }

    private func settle() async {
        if !(await SerialJobs.quiet()) { violations.append("\(at): the jobs never went quiet") }
        if reachability.last?.1 != host.reachable { reachability.append((clock.uptime, host.reachable)) }
        let results = log.results
        while processed < results.count {
            let result = results[processed]
            processed += 1
            status[result.call.pane] = result.outcome.label
            if let ensured = result.outcome.connected { connection[result.call.pane] = ensured.connection as? ModelConnection }
        }
    }

    private func reachableThroughout(from start: Duration, to end: Duration) -> Bool {
        var state = true
        for (time, reachable) in reachability where time <= start { state = reachable }
        guard state else { return false }
        return !reachability.contains { $0.0 > start && $0.0 <= end && !$0.1 }
    }

    private func check(_ coverage: inout ConnCoverage) {
        for result in log.results {
            let call = result.call
            let wanted = ConnModel.attach(call.pane)
            let elapsed = result.end - call.start
            let interrupted = awayAt.contains { $0 >= call.start && $0 <= result.end }
            switch result.outcome {
            case .connected(let ensured):
                if ensured.attach != wanted {
                    violations.append("\(call.at) D7: \(call.pane) ended on \(String(describing: ensured.attach))")
                }
                coverage.counts["D7", default: 0] += 1
                // #860: both a tap and a return to the front probe a held connection, so neither may keep a dead one.
                if (call.entry == .tap || call.entry == .foreground), call.hadConnection {
                    if !call.aliveBefore && ensured.reused {
                        violations.append("\(call.at) D1: a dead connection was kept for \(call.pane)")
                    }
                    coverage.counts["D1", default: 0] += 1
                }
                if elapsed > ConnModel.reconnectBound / 2 { coverage.counts["D9", default: 0] += 1 }
            case .targetGone(let attach):
                if host.has(call.pane) || !host.goneAnswers.contains(call.pane) || attach != wanted {
                    violations.append("\(call.at) D8: gone for \(call.pane) without the host saying so")
                }
                coverage.counts["D8", default: 0] += 1
            case .failed(let failure):
                if failure.attach != wanted {
                    violations.append("\(call.at) D10: \(call.pane) lost its target")
                }
                coverage.counts["D10", default: 0] += 1
                if case .targetUnconfirmed = failure.cause { coverage.counts["D8", default: 0] += 1 }
                guard call.entry != .foreground, !interrupted else { break }
                if elapsed < ConnModel.reconnectBound {
                    violations.append("\(call.at) D9: Retry after \(elapsed), inside the bound: \(failure)")
                }
                if elapsed > ConnModel.reconnectBound + ConnModel.settleBound + ConnModel.giveUpSlack {
                    violations.append("\(call.at) D9: still trying after \(elapsed)")
                }
                let lateStart = call.start + ConnModel.reconnectBound - .seconds(10)
                if reachableThroughout(from: lateStart, to: result.end) {
                    violations.append("\(call.at) D9: reachable from \(lateStart) and it still failed")
                }
                coverage.counts["D9", default: 0] += 1
            case .needsUser, .cancelled:
                violations.append("\(call.at): unexpected \(result.outcome.label)")
            case .held:
                if !interrupted && call.entry != .foreground && call.entry != .tap {
                    violations.append("\(call.at): held while in front")
                }
            }
        }
    }
}
