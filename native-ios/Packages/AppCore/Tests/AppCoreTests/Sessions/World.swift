@testable import AppCore
import Foundation
import ShinConnect
import ShinConnectTesting
import ShinKit
import ShinKitTesting
import ShinModels
import Sessions
import XCTest

struct SeenEnsure: Sendable, Equatable {
    let id: String
    let attach: RemoteSessionTarget?
    let intent: ConnectIntent
    let entry: EnsureEntry
}

actor WorldEnsurer: ConnectionEnsurer {
    private var scripted: [EnsureOutcome] = []
    private var gated: Set<String> = []
    private var waiting: [(name: String, resume: CheckedContinuation<EnsureOutcome?, Never>)] = []
    private var userDisconnected: Set<String> = []
    private(set) var calls: [SeenEnsure] = []
    private(set) var disconnected: [String] = []
    private(set) var ended: [String] = []
    private(set) var connections: [FakeChainConnection] = []
    private var live: [String: FakeChainConnection] = [:]

    func script(_ outcomes: EnsureOutcome...) { scripted += outcomes }

    func gate(_ name: String) { gated.insert(name) }

    func waitingCount(_ name: String) -> Int { waiting.filter { $0.name == name }.count }

    func release(_ name: String, _ outcome: EnsureOutcome? = nil, newest: Bool = false) {
        let found = newest ? waiting.lastIndex { $0.name == name } : waiting.firstIndex { $0.name == name }
        guard let found else { return }
        waiting.remove(at: found).resume.resume(returning: outcome)
    }

    func attaches(_ name: String) -> Int { calls.filter { $0.attach?.name == name }.count }

    func ungate(_ name: String) { gated.remove(name) }

    func ensureConnected(_ target: EnsureTarget, intent: ConnectIntent, entry: EnsureEntry) async -> EnsureOutcome {
        calls.append(SeenEnsure(id: target.id, attach: target.attach, intent: intent, entry: entry))
        if userDisconnected.contains(target.id) {
            if !entry.overridesDisconnect { return .held(.userDisconnected) }
            userDisconnected.remove(target.id)
        }
        let name = target.attach?.name ?? "shell"
        if gated.contains(name) {
            let answer = await withCheckedContinuation { waiting.append((name, $0)) }
            if let answer { return answer }
            return connected(target)
        }
        if !scripted.isEmpty { return scripted.removeFirst() }
        return connected(target)
    }

    func connected(_ target: EnsureTarget) -> EnsureOutcome {
        if let connection = live[target.id] {
            return .connected(EnsuredConnection(connection: connection, attach: target.attach, reused: true))
        }
        let connection = FakeChainConnection(plan: target.plan)
        connections.append(connection)
        live[target.id] = connection
        return .connected(EnsuredConnection(connection: connection, attach: target.attach, reused: false))
    }

    func drop(_ targetID: String) { live[targetID] = nil }

    func disconnect(_ targetID: String) {
        disconnected.append(targetID)
        userDisconnected.insert(targetID)
        live[targetID] = nil
    }

    func connectionEnded(_ targetID: String) {
        ended.append(targetID)
        live[targetID] = nil
    }

    func closedConnections() async -> Int {
        var count = 0
        for connection in connections where await connection.closed { count += 1 }
        return count
    }
}

final class WorldSources: SessionSourceFactory, @unchecked Sendable {
    struct Refused: Error {}
    private let lock = NSLock()
    private var made: [(session: String, attach: RemoteSessionTarget?, source: FakeSource)] = []
    private var failures = 0
    private var attempts = 0
    private var answering: Set<RemoteSessionManager> = [.rex]

    var count: Int { lock.withLock { made.count } }
    var attemptCount: Int { lock.withLock { attempts } }
    var attached: [RemoteSessionTarget?] { lock.withLock { made.map(\.attach) } }

    func failNext(_ times: Int) { lock.withLock { failures = times } }

    func last(_ session: String) -> FakeSource? { lock.withLock { made.last { $0.session == session }?.source } }

    func all(_ session: String) -> [FakeSource] { lock.withLock { made.filter { $0.session == session }.map(\.source) } }

    /// #944: hc targets get the real deferred `HcAttachSource` over an echoing fake PTY, as the app builds them.
    private var realHc = false
    private var ptys: [(session: String, pty: EchoPTY)] = []

    func useRealHcAttach() { lock.withLock { realHc = true } }

    /// The attach PTYs an hc source opened, in order.
    func hcPTYs(_ session: String) -> [EchoPTY] { lock.withLock { ptys.filter { $0.session == session }.map(\.pty) } }

    func makeSource(
        on connection: EnsuredConnection, for session: OpenSession, size: TerminalSize
    ) async throws -> sending SessionSource {
        if lock.withLock({ realHc }), connection.attach?.manager == .hc {
            lock.withLock { attempts += 1 }
            let id = session.id
            let source = HcAttachSource(detachMarker: "\u{1b}]9;shinphony-hc-detached=MARK\u{07}") { [weak self] columns, rows, done in
                let pty = EchoPTY(columns: columns, rows: rows)
                self?.lock.withLock { self?.ptys.append((id, pty)) }
                done(.success(pty))
            }
            return SessionSource(source: source, resize: { source.resize(columns: $0, rows: $1) })
        }
        let source: FakeSource? = lock.withLock {
            attempts += 1
            if failures > 0 {
                failures -= 1
                return nil
            }
            let rex = connection.attach?.manager == .rex
            let source = FakeSource(answersTerminalQueries: rex, ownsScreen: rex)
            made.append((session.id, connection.attach, source))
            return source
        }
        guard let source else { throw Refused() }
        return source.bundle()
    }
}

final class WorldServers: ServerCatalog, @unchecked Sendable {
    private let lock = NSLock()
    private var list: [ServerProfile]?

    init(_ list: [ServerProfile]?) { self.list = list }

    func set(_ next: [ServerProfile]?) { lock.withLock { list = next } }

    func servers() async -> [ServerProfile]? { lock.withLock { list } }

    func hostPins(serverID: String) async -> Set<String>? { nil }
}

actor MemoryWorkspace: WorkspaceStore {
    private(set) var layout: TerminalWorkspaceLayout?
    private(set) var saves = 0

    init(_ layout: TerminalWorkspaceLayout?) { self.layout = layout }

    func loadWorkspace() -> TerminalWorkspaceLayout? { layout }

    func saveWorkspace(_ layout: TerminalWorkspaceLayout) {
        self.layout = layout
        saves += 1
    }
}

final class WorldSettings: BackgroundSettingsSource, @unchecked Sendable {
    private let lock = NSLock()
    private var value = BackgroundKeepAliveSettings()

    func set(_ next: BackgroundKeepAliveSettings) { lock.withLock { value = next } }

    func backgroundSettings() async -> BackgroundKeepAliveSettings { lock.withLock { value } }
}

final class WorldBackground: BackgroundTaskHost, @unchecked Sendable {
    private let lock = NSLock()
    private var expiring: (@Sendable () -> Void)?
    private var begun = 0
    private var finished = 0
    private var grants = true
    private var graceLog: [BackgroundGrace] = []
    private var returnedCount = 0

    var begins: Int { lock.withLock { begun } }
    var ends: Int { lock.withLock { finished } }
    /// #979 PW-C2: every single grace deadline the registry announced, in order.
    var graces: [BackgroundGrace] { lock.withLock { graceLog } }
    var returns: Int { lock.withLock { returnedCount } }

    func refuse() { lock.withLock { grants = false } }

    func expire() { lock.withLock { expiring }?() }

    func begin(onExpiring: @escaping @Sendable () -> Void) async -> Bool {
        lock.withLock {
            begun += 1
            expiring = onExpiring
            return grants
        }
    }

    func end() async {
        lock.withLock {
            finished += 1
            expiring = nil
        }
    }

    func graceBegan(_ grace: BackgroundGrace) async { lock.withLock { graceLog.append(grace) } }

    func returnedToForeground() async { lock.withLock { returnedCount += 1 } }
}

final class WorldAccess: MultiplexerAccess, @unchecked Sendable {
    private let lock = NSLock()
    private var value: Tri
    private var listeners: [AsyncStream<Tri>.Continuation] = []

    init(_ value: Tri) { self.value = value }

    func set(_ next: Tri) {
        lock.withLock {
            value = next
            listeners.forEach { $0.yield(next) }
        }
    }

    func current() async -> Tri { lock.withLock { value } }

    func changes() async -> AsyncStream<Tri> {
        let (stream, continuation) = AsyncStream.makeStream(of: Tri.self)
        lock.withLock {
            continuation.yield(value)
            listeners.append(continuation)
        }
        return stream
    }
}

final class CountingTraceLifecycle: TraceLifecycle, @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [String] = []

    var events: [String] { lock.withLock { seen } }
    var loads: Int { events.filter { $0 == "load" }.count }
    var launches: Int { events.filter { $0 == "launch" }.count }
    var flushes: Int { events.filter { $0 == "flush" }.count }

    func load() async { lock.withLock { seen.append("load") } }
    func recordLaunch() { lock.withLock { seen.append("launch") } }
    func flush() async { lock.withLock { seen.append("flush") } }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    func next() -> Int {
        lock.withLock {
            value += 1
            return value
        }
    }
}

struct World: Sendable {
    static let prod = ServerProfile(id: "production", name: "Production", host: "prod.example", port: 22, username: "deploy")
    static let staging = ServerProfile(id: "staging", name: "Staging", host: "staging.example", port: 22, username: "deploy")

    let clock = ManualClock(wallTime: Date(timeIntervalSince1970: 1_800_000_000))
    let ensurer = WorldEnsurer()
    let sources = WorldSources()
    let servers: WorldServers
    let workspace: MemoryWorkspace
    let settings = WorldSettings()
    let background = WorldBackground()
    let access: WorldAccess
    let traceLifecycle = CountingTraceLifecycle()
    let trace = RecordingTraceSink()
    let registry: OpenSessionRegistry

    init(
        servers: [ServerProfile]? = [World.prod, World.staging], layout: TerminalWorkspaceLayout? = nil,
        access: Tri = .yes, policy: SessionPolicy = SessionPolicy()
    ) {
        self.servers = WorldServers(servers)
        workspace = MemoryWorkspace(layout)
        self.access = WorldAccess(access)
        let ids = Counter()
        registry = OpenSessionRegistry(
            services: SessionServices(
                ensurer: ensurer, sources: sources, servers: self.servers, workspace: workspace, settings: settings,
                background: background, access: self.access, traceLifecycle: traceLifecycle, trace: trace, clock: clock,
                newSessionID: { "s\(ids.next())" }),
            policy: policy)
    }

    func open(
        _ server: ServerProfile, _ target: RemoteSessionTarget? = nil, entry: EnsureEntry = .tap, focus: Bool = true,
        file: StaticString = #filePath, line: UInt = #line
    ) async -> OpenSession {
        let request = OpenRequest(serverID: server.id, target: target, entry: entry, focus: focus)
        guard let session = await registry.open(request) else {
            XCTFail("open answered nil", file: file, line: line)
            return OpenSession(id: "", serverID: "", title: "")
        }
        return session
    }

    func session(_ id: String) async -> OpenSession {
        await registry.snapshot().session(id) ?? OpenSession(id: "", serverID: "", title: "<gone>")
    }

    func titles() async -> [String] { await registry.snapshot().sessions.map(\.title) }

    func traced(_ reason: String) -> [TraceEntry] { trace.entries.filter { $0.reason == reason } }
}

func tmux(_ name: String) -> RemoteSessionTarget { RemoteSessionTarget(manager: .tmux, name: name) }

func hc(
    _ address: String = "t1zp", created: Int = 1_794_925_179_070, pid: Int? = nil, displayName: String? = nil,
    session: String = "default", event: String? = nil
) -> RemoteSessionTarget {
    RemoteSessionTarget(
        manager: .hc, name: address, notificationEvent: event,
        notificationBinary: event == nil ? nil : String(repeating: "a", count: 64),
        hcCoreId: "core-1", hcCreatedMs: created, hcPid: pid, hcSession: session, displayName: displayName)
}
