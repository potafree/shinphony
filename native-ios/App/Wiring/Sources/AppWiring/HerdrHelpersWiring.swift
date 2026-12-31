import AppCore
import Foundation
import Sessions
import ShinConnect
import ShinKit
import ShinModels
#if canImport(UIKit)
import TerminalScreen
#endif

// #913 PR 2 wiring: the helpers viewer's RPC over a chain connection, the zero-command badge seed from the attach
// check (OD-2), the off-Home helper tabs (OD-3) with their parent link, and the Needs You peek route (§1.4.3).

/// A JSON object handed across concurrency domains (JSON values are immutable once parsed).
public struct HerdrRPCPayload: @unchecked Sendable {
    public let value: [String: Any]
    public init(_ value: [String: Any]) { self.value = value }
}

private struct Unchecked<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) { self.value = value }
}

/// One persistent `hc connect` stream on the computer's pooled chain connection (#913 PR 3, §3.1): a serial queue
/// owns an `HcMultiplexClient`, so `hello` runs once and every poll and command reuses the stream. Nothing stays
/// open once `close()` ran (the viewer's end) or the stream's owner is released.
public final class HerdrHelpersStream: @unchecked Sendable {
    /// A reply that does not come back in this long drops the stream (the next call opens a new one).
    public static let callTimeout: TimeInterval = 10

    private let queue = DispatchQueue(label: "net.potafree.shinphony.hc-multiplex")
    private let client: HcMultiplexClient
    private let lock = NSLock()
    private var knownMethods: Set<String> = []
    private var knownHello: HerdrRPCPayload?

    public init(
        windows: Bool, session: String = "default", socket: String? = nil,
        connection: @escaping @Sendable () async throws -> any ChainConnection
    ) {
        let queue = queue
        client = HcMultiplexClient { completion in
            // Handed to the stream's own queue once; the client never touches it from anywhere else.
            let completion = Unchecked(completion)
            Task {
                do {
                    let chain = try await connection()
                    let channel = try await chain.exec(
                        try HcProvider.connectCommand(windows: windows, session: session, socket: socket))
                    let transport = ByteChannelTransport(channel: channel, delivery: queue)
                    queue.async { completion.value(.success(transport)) }
                } catch {
                    queue.async { completion.value(.failure(error)) }
                }
            }
        }
    }

    public var methods: Set<String> { lock.withLock { knownMethods } }
    public var helloPayload: HerdrRPCPayload? { lock.withLock { knownHello } }

    public func call(
        _ method: String, params: HerdrRPCPayload, timeout: TimeInterval = HerdrHelpersStream.callTimeout,
        completion: @escaping @Sendable (Result<HerdrRPCPayload, any Error>) -> Void
    ) {
        queue.async { [self] in
            let once = Once(completion)
            client.call(method, params: params.value) { [self] result in
                lock.withLock {
                    knownMethods = client.methods
                    if let hello = client.helloPayload { knownHello = HerdrRPCPayload(hello) }
                }
                once.fire(result.map { HerdrRPCPayload($0) })
            }
            queue.asyncAfter(deadline: .now() + timeout) { [self] in
                guard once.pending else { return }
                client.reset()
                once.fire(.failure(HcMultiplexClient.Failure.truncated))
            }
        }
    }

    public func exchange(
        _ method: String, _ params: HerdrRPCPayload, timeout: TimeInterval = HerdrHelpersStream.callTimeout
    ) async throws -> HerdrRPCPayload {
        try await withCheckedThrowingContinuation { continuation in
            call(method, params: params, timeout: timeout) { continuation.resume(with: $0) }
        }
    }

    public func exchangeSnapshot(
        _ method: String, _ params: HerdrRPCPayload, timeout: TimeInterval = HerdrHelpersStream.callTimeout
    ) async throws -> (hello: HerdrRPCPayload, result: HerdrRPCPayload) {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                let once = SnapshotOnce(continuation)
                client.call(method, params: params.value) { [self] result in
                    let hello = client.helloPayload.map(HerdrRPCPayload.init)
                    lock.withLock {
                        knownMethods = client.methods
                        if let hello { knownHello = hello }
                    }
                    switch result {
                    case let .success(value):
                        if let hello {
                            once.fire(.success((hello: hello, result: HerdrRPCPayload(value))))
                        } else {
                            once.fire(.failure(HcMultiplexClient.Failure.invalidResponse))
                        }
                    case let .failure(error):
                        once.fire(.failure(error))
                    }
                }
                queue.asyncAfter(deadline: .now() + timeout) { [self] in
                    guard once.pending else { return }
                    client.reset()
                    once.fire(.failure(HcMultiplexClient.Failure.truncated))
                }
            }
        }
    }

    private final class SnapshotOnce: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<(hello: HerdrRPCPayload, result: HerdrRPCPayload), any Error>?
        init(_ continuation: CheckedContinuation<(hello: HerdrRPCPayload, result: HerdrRPCPayload), any Error>) {
            self.continuation = continuation
        }
        var pending: Bool { lock.withLock { continuation != nil } }
        func fire(_ result: Result<(hello: HerdrRPCPayload, result: HerdrRPCPayload), any Error>) {
            let done = lock.withLock { () -> CheckedContinuation<(hello: HerdrRPCPayload, result: HerdrRPCPayload), any Error>? in
                defer { continuation = nil }
                return continuation
            }
            done?.resume(with: result)
        }
    }

    public func close() {
        queue.async { [client] in client.close() }
    }

    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var completion: (@Sendable (Result<HerdrRPCPayload, any Error>) -> Void)?
        init(_ completion: @escaping @Sendable (Result<HerdrRPCPayload, any Error>) -> Void) {
            self.completion = completion
        }
        var pending: Bool { lock.withLock { completion != nil } }
        func fire(_ result: Result<HerdrRPCPayload, any Error>) {
            let done = lock.withLock { () -> (@Sendable (Result<HerdrRPCPayload, any Error>) -> Void)? in
                defer { completion = nil }
                return completion
            }
            done?(result)
        }
    }
}

/// `HerdrHelpersRPC` for the viewer. With a chain connection it rides one `HerdrHelpersStream` (one `hc connect`
/// for the sheet's lifetime); with a bare `exchange` (tests) each call is its own exchange. Completions arrive on
/// the main queue (the poller is main-confined); a cancelled call never completes. Params pass through untouched:
/// the poller builds them with `HcProvider.readParams`, which never carries `caller` (M-HC-CALLER).
///
/// The commands (`send`, `interrupt`, `kill`, `remove`) build their params with `HcProvider` (address-validated,
/// `wait: false`) and answer with a `HerdrHelperCommandResult` on the main queue. `capabilities` is the stream's
/// `hello.methods`; it stays empty without a stream, so the viewer offers nothing mutating.
public final class HerdrHelpersChainRPC: HerdrHelpersRPC {
    public typealias Exchange = @Sendable (_ method: String, _ params: HerdrRPCPayload) async throws -> HerdrRPCPayload

    private let exchange: Exchange
    private let stream: HerdrHelpersStream?

    public init(exchange: @escaping Exchange) {
        self.exchange = exchange
        stream = nil
    }

    private init(stream: HerdrHelpersStream, exchange: @escaping Exchange) {
        self.stream = stream
        self.exchange = exchange
    }

    /// The app's exchange: every call on the computer's one multiplexed hc connect stream.
    public convenience init(
        windows: Bool, session: String = "default", socket: String? = nil, serverID: String? = nil,
        seeds: HerdrHelperSeedStore = .shared,
        connection: @escaping @Sendable () async throws -> any ChainConnection
    ) {
        let route = ViewerRoute()
        let stream = HerdrHelpersStream(windows: windows, session: session, socket: socket) {
            let chain = try await connection()
            route.set(chain.plan)
            return chain
        }
        self.init(stream: stream) { method, params in
            guard method == HcProvider.listMethod else { return try await stream.exchange(method, params) }
            let epoch = seeds.treeStore.beginEpoch()
            do {
                let reply = try await stream.exchangeSnapshot(method, params)
                if let coreID = (reply.hello.value["core"] as? [String: Any])?["id"] as? String,
                   let plan = route.plan {
                    let id = serverID ?? seeds.serverID(for: plan)
                    let target = RemoteSessionTarget(manager: .hc, name: "", hcCoreId: coreID,
                                                     hcSocket: socket, hcSession: session, hcWindows: windows)
                    HerdrTreeList.record(reply.result.value, for: target, serverID: id, source: .helpersViewer,
                                         startedEpoch: epoch, store: seeds.treeStore)
                }
                return reply.result
            } catch {
                if !Task.isCancelled, let id = serverID ?? route.plan.map({ seeds.serverID(for: $0) }) {
                    let coreID = (stream.helloPayload?.value["core"] as? [String: Any])?["id"] as? String
                    let target = RemoteSessionTarget(manager: .hc, name: "", hcCoreId: coreID,
                                                     hcSocket: socket, hcSession: session, hcWindows: windows)
                    seeds.treeStore.markStale(for: target, serverID: id, startedEpoch: epoch)
                }
                throw error
            }
        }
    }

    private final class ViewerRoute: @unchecked Sendable {
        private let lock = NSLock()
        private var value: ConnectionPlan?
        var plan: ConnectionPlan? { lock.withLock { value } }
        func set(_ plan: ConnectionPlan) { lock.withLock { value = plan } }
    }

    deinit { stream?.close() }

    /// Closes the stream (the viewer closed). A later call opens a new one.
    public func close() { stream?.close() }

    /// `hello.methods` once the stream has answered (read it after a poll reply, on any thread).
    public var capabilities: Set<String> { stream?.methods ?? [] }

    public func call(
        _ method: String, params: [String: Any], completion: @escaping (Result<[String: Any], Error>) -> Void
    ) -> HerdrPollCancel {
        let box = CompletionBox(completion)
        let payload = HerdrRPCPayload(params)
        let exchange = exchange
        let task = Task {
            let result: Result<HerdrRPCPayload, Error>
            do {
                result = .success(try await exchange(method, payload))
            } catch {
                result = .failure(error)
            }
            DispatchQueue.main.async { box.fire(result.map(\.value)) }
        }
        return HerdrPollCancel {
            box.cancel()
            task.cancel()
        }
    }

    // MARK: Commands (#913 PR 3)

    public func send(
        address: String, text: String, force: Bool, completion: @escaping (HerdrHelperCommandResult) -> Void
    ) {
        run(HcProvider.sendMethod, { try HcProvider.sendParams(address: address, text: text, force: force) },
            HerdrHelperCommandResult.send, completion)
    }

    public func interrupt(address: String, completion: @escaping (HerdrHelperCommandResult) -> Void) {
        run(HcProvider.interruptMethod, { try HcProvider.interruptParams(address: address) },
            HerdrHelperCommandResult.interrupt, completion)
    }

    public func kill(address: String, completion: @escaping (HerdrHelperCommandResult) -> Void) {
        run(HcProvider.killMethod, { try HcProvider.killParams(address: address) },
            HerdrHelperCommandResult.plain, completion)
    }

    public func remove(address: String, completion: @escaping (HerdrHelperCommandResult) -> Void) {
        run(HcProvider.rmMethod, { try HcProvider.rmParams(address: address) },
            HerdrHelperCommandResult.plain, completion)
    }

    private func run(
        _ method: String, _ params: () throws -> [String: Any],
        _ map: @escaping (Result<[String: Any], Error>) -> HerdrHelperCommandResult,
        _ completion: @escaping (HerdrHelperCommandResult) -> Void
    ) {
        let built: [String: Any]
        do {
            built = try params()
        } catch {
            let answer = Unchecked { completion(map(.failure(error))) }
            DispatchQueue.main.async { answer.value() }
            return
        }
        _ = call(method, params: built) { completion(map($0)) }
    }

    /// Touched only on the main queue (the poller calls and cancels from main; replies hop to main).
    private final class CompletionBox: @unchecked Sendable {
        private var completion: ((Result<[String: Any], Error>) -> Void)?
        init(_ completion: @escaping (Result<[String: Any], Error>) -> Void) { self.completion = completion }
        func fire(_ result: Result<[String: Any], Error>) {
            let done = completion
            completion = nil
            done?(result)
        }
        func cancel() { completion = nil }
    }
}

/// The helpers slot of a page, as AppWiring decides it (platform-neutral; `barMode` maps it onto the top bar).
// Retain the AppWiring spelling for existing consumers.
public typealias HerdrHelperSlot = AppCore.HerdrHelperSlot

public extension AppCore.HerdrHelperSlot {
    #if canImport(UIKit)
    var barMode: HerdrHelpersBarMode {
        switch self {
        case .none:
            return .none
        case let .helpers(count, blocked, working):
            return .helpers(HerdrHelpersBadge(count: count, blocked: blocked, working: working))
        case let .parentBreadcrumb(title, address, blocked):
            return .parentBreadcrumb(parentTitle: title, parentAddress: address, blockedSiblings: blocked)
        }
    }
    #endif
}

/// The helper badge from what the host already said (OD-2: 0 SSH bytes while the viewer is closed). The attach
/// check's `hc ls --json` is recorded per host; every hc page on that host reads its slot from it.
public enum HerdrHelperSeeds {
    /// One herdr-core session on one computer.
    public static func hostKey(_ target: RemoteSessionTarget) -> String {
        "\(target.hcCoreId ?? "-")|\(target.hcSession)|\(target.hcSocket ?? "")"
    }

    /// The slot for `target`: `[↩ Parent]` for a helper whose parent is listed (or known by `parentTitle`), else
    /// the live descendants (≤ 3 hops, like the subtree) as a badge, `.none` when there are none.
    public static func mode(
        rows: [HcTerminalRow], for target: RemoteSessionTarget, parentTitle: String? = nil
    ) -> HerdrHelperSlot {
        let tree = HerdrTreeStore()
        tree.record(rows: rows, for: target, serverID: "legacy", source: .attachCheck, startedEpoch: tree.beginEpoch())
        return tree.slot(for: target, serverID: "legacy", parentTitle: parentTitle) ?? .none
    }
}

/// Compatibility bridge for current App callers. New consumers pass their saved computer ID.
public final class HerdrHelperSeedStore: @unchecked Sendable {
    public static let shared = HerdrHelperSeedStore(treeStore: .shared)

    private let lock = NSLock()
    private var listener: (@Sendable (String) -> Void)?
    private var routes: [ConnectionPlan: Set<String>] = [:]
    private var provisionalRoutes: [ConnectionPlan: String] = [:]
    private let legacyID = UUID().uuidString
    let treeStore: HerdrTreeStore

    public init(treeStore: HerdrTreeStore = HerdrTreeStore()) {
        self.treeStore = treeStore
        treeStore.onChange = { [weak self] scope in
            let listener = self?.onChange
            listener?("\(scope.coreID ?? "-")|\(scope.session)|\(scope.socket ?? "")")
        }
    }

    public var onChange: (@Sendable (String) -> Void)? {
        get { lock.withLock { listener } }
        set { lock.withLock { listener = newValue } }
    }

    /// The old AttachTargetCheck protocol only supplies a plan. Keep an isolated provisional
    /// scope until Home supplies the registry's saved server ID.
    func serverID(for plan: ConnectionPlan) -> String {
        lock.withLock {
            if let ids = routes[plan], ids.count == 1, let id = ids.first { return id }
            if let id = provisionalRoutes[plan] { return id }
            let id = "provisional:" + UUID().uuidString
            provisionalRoutes[plan] = id
            return id
        }
    }

    func register(serverID: String, plan: ConnectionPlan) {
        let provisional = lock.withLock { () -> String? in
            routes[plan, default: []].insert(serverID)
            guard routes[plan]?.count == 1 else { return nil }
            return provisionalRoutes.removeValue(forKey: plan)
        }
        if let provisional { treeStore.adoptServerID(serverID, replacing: provisional) }
    }

    public func record(_ rows: [HcTerminalRow], for target: RemoteSessionTarget, serverID: String? = nil,
                       startedEpoch: UInt64? = nil) {
        guard let serverID = serverID ?? treeStore.uniqueScope(for: target)?.serverID ??
            (target.hcCoreId == nil ? nil : legacyID) else { return }
        treeStore.record(rows: rows, for: target, serverID: serverID, source: .attachCheck,
                         startedEpoch: startedEpoch ?? treeStore.beginEpoch())
    }

    public func recordViewerRows(_ rows: [HcTerminalRow], for target: RemoteSessionTarget, serverID: String,
                                 startedEpoch: UInt64? = nil, entries: [HcListEntry] = []) {
        treeStore.record(rows: rows, for: target, serverID: serverID, source: .helpersViewer,
                         startedEpoch: startedEpoch ?? treeStore.beginEpoch(), entries: entries)
    }

    public func rows(for target: RemoteSessionTarget, serverID: String? = nil) -> [HcTerminalRow]? {
        guard let id = serverID ?? treeStore.uniqueScope(for: target)?.serverID else { return nil }
        return treeStore.snapshot(for: target, serverID: id)?.rows
    }

    public func mode(for target: RemoteSessionTarget, serverID: String? = nil, parentTitle: String? = nil) -> HerdrHelperSlot? {
        guard let id = serverID ?? treeStore.uniqueScope(for: target)?.serverID else { return nil }
        return treeStore.slot(for: target, serverID: id, parentTitle: parentTitle)
    }
}

/// Normalize existing RPC list rows into the flattened display model plus rich metadata.
/// No additional requests are made; Home's separate filtered projection is untouched.
enum HerdrTreeList {
    static func rows(_ result: [String: Any]) -> [HcTerminalRow]? {
        guard let rawRows = result["terminals"] as? [Any], rawRows.count <= 10_000 else { return nil }
        let flattened = rawRows.compactMap { element -> [String: Any]? in
            guard let row = element as? [String: Any] else { return nil }
            var flat = row.filter { ["address", "name", "where", "agent", "status", "parent", "turn", "state"].contains($0.key) }
            if let status = row["status"] as? [String: Any] {
                flat["status"] = status["state"]
                flat["agent"] = status["app"]
            }
            if let labels = row["labels"] as? [String: Any] { flat["where"] = labels["where"] }
            return flat
        }
        guard flattened.count == rawRows.count,
              let data = try? JSONSerialization.data(withJSONObject: ["terminals": flattened]),
              data.count <= 2 * 1024 * 1024 else { return nil }
        return HcProvider.parseCompleteListJSON(String(decoding: data, as: UTF8.self))
    }

    static func entries(_ result: [String: Any], for target: RemoteSessionTarget) -> [HcListEntry] {
        guard let coreID = target.hcCoreId else { return [] }
        return HcProvider.parseListResult(result, coreId: coreID, windows: target.hcWindows,
                                          session: target.hcSession, socket: target.hcSocket).entries
    }

    static func record(_ result: [String: Any], for target: RemoteSessionTarget, serverID: String,
                       source: HerdrTreeStore.Source, startedEpoch: UInt64, store: HerdrTreeStore) {
        guard let rows = rows(result) else {
            store.markStale(for: target, serverID: serverID, startedEpoch: startedEpoch)
            return
        }
        let metadata = entries(result, for: target)
        guard source == .attachCheck || metadata.count == rows.count else {
            store.markStale(for: target, serverID: serverID, startedEpoch: startedEpoch)
            return
        }
        store.record(rows: rows, for: target, serverID: serverID, source: source, startedEpoch: startedEpoch,
                     entries: metadata)
    }
}

/// Helper tabs opened from the viewer (OD-3): off Home's Continue Working until pinned, with the parent tab
/// `[↩ Parent]` returns to. The registry keeps `showOnHome`; the app applies this overlay to what it shows.
public struct HerdrHelperTabs: Equatable, Sendable {
    private var parents: [String: String] = [:]
    private var offHome: Set<String> = []
    /// Helper targets (identity) being opened from the viewer, before the registry names their tab.
    private struct ExpectedHelper: Hashable {
        let serverID: String
        let targetIdentity: String
    }
    private var expected: Set<ExpectedHelper> = []

    public init() {}

    /// Open Terminal was tapped: the tab the registry makes for `target` opens off Home from its first frame.
    public mutating func expect(_ target: RemoteSessionTarget, serverID: String) {
        if Self.opensOffHome(target) {
            expected.insert(ExpectedHelper(serverID: serverID, targetIdentity: target.identity))
        }
    }

    /// An unpinned helper (it has a parent) opens off Home; Pin to Home puts it back.
    public static func opensOffHome(_ target: RemoteSessionTarget) -> Bool {
        target.manager == .hc && target.hcParent != nil && target.hcParent != target.name && target.hcPinned != true
    }

    public mutating func opened(child: String, target: RemoteSessionTarget, parent: String?, serverID: String? = nil) {
        if let serverID { expected.remove(ExpectedHelper(serverID: serverID, targetIdentity: target.identity)) }
        if Self.opensOffHome(target) { offHome.insert(child) }
        if let parent, parent != child { parents[child] = parent }
    }

    public func explicitParent(of child: String) -> String? { parents[child] }

    /// The snapshot with helper tabs off Home (a tab whose helper was pinned since stays on Home).
    public func apply(_ snapshot: RegistrySnapshot) -> RegistrySnapshot {
        guard !offHome.isEmpty || !expected.isEmpty else { return snapshot }
        var shown = snapshot
        for index in shown.sessions.indices {
            guard let target = shown.sessions[index].target else { continue }
            let key = ExpectedHelper(serverID: shown.sessions[index].serverID, targetIdentity: target.identity)
            let tracked = offHome.contains(shown.sessions[index].id) || expected.contains(key)
            if tracked, Self.opensOffHome(target) {
                shown.sessions[index].showOnHome = false
            }
        }
        return shown
    }

    /// The open parent tab of `child`: the one it was opened from, else the open hc tab on the same computer and
    /// herdr-core whose address is the helper's `hcParent`.
    public func parent(of child: String, in snapshot: RegistrySnapshot) -> String? {
        if let explicit = parents[child], snapshot.session(explicit) != nil { return explicit }
        guard let session = snapshot.session(child), let target = session.target, target.manager == .hc,
              let parentAddress = target.hcParent, parentAddress != target.name else { return nil }
        return HerdrHelpersRouting.openParent(
            address: parentAddress, of: target, serverID: session.serverID, snapshot: snapshot)
    }

    /// `[↩ Parent]` for a child tab whose parent tab is open.
    public func breadcrumb(for child: String, in snapshot: RegistrySnapshot, blockedSiblings: Int = 0)
        -> HerdrHelperSlot? {
        guard let parentID = parent(of: child, in: snapshot), let parent = snapshot.session(parentID),
              let address = parent.target?.name else { return nil }
        return .parentBreadcrumb(
            parentTitle: SessionDisplayProjection.title(for: parent, treeStore: .shared).primary,
            parentAddress: address, blockedSiblings: blockedSiblings)
    }

    public mutating func prune(keeping ids: Set<String>) {
        parents = parents.filter { ids.contains($0.key) }
        offHome = offHome.filter { ids.contains($0) }
    }
}

/// Peek at helper `helperAddress` over its open parent tab.
public struct HerdrHelperPeek: Equatable, Sendable {
    public var parentSessionID: String
    public var helperAddress: String

    public init(parentSessionID: String, helperAddress: String) {
        self.parentSessionID = parentSessionID
        self.helperAddress = helperAddress
    }
}

public enum HerdrPushLanding: Equatable, Sendable {
    case direct(RemoteSessionTarget)
    case peek(HerdrHelperPeek)
    case standard
}

public enum HerdrHelpersRouting {
    /// A push hint alone cannot verify blocked. Require the recorded list metadata and a live matching row.
    public static func pushLanding(helper: RemoteSessionTarget?, serverID: String, status: String,
                                   store: HerdrTreeStore, snapshot: RegistrySnapshot,
                                   eventAt: Date? = nil) -> HerdrPushLanding {
        guard let helper, helper.manager == .hc else { return .standard }
        var resolved = helper
        if let tree = store.snapshot(for: helper, serverID: serverID),
           let entry = tree.entries[helper.name],
           (helper.hcCreatedMs == nil || helper.hcCreatedMs == entry.target.hcCreatedMs),
           (helper.hcCoreId == nil || helper.hcCoreId == entry.target.hcCoreId) {
            resolved = entry.target
            if status == "attention", !tree.isStale, let parent = resolved.hcParent,
               parent != resolved.name, eventAt.map({ tree.updatedAt >= $0 }) ?? true,
               entry.status?.state == "blocked",
               tree.rows.contains(where: { $0.address == helper.name && $0.isLive && $0.activity == "blocked" }) {
                return .direct(resolved)
            }
        }
        return peek(helper: resolved, serverID: serverID, snapshot: snapshot).map(HerdrPushLanding.peek) ?? .standard
    }

    /// §1.4.3: a Needs You (or notification) tap on helper H whose parent P is an open tab on the same computer
    /// shows P with the viewer pre-selected to H. nil keeps the usual route (H not a helper, P not open, or H has
    /// its own tab, which is then focused).
    public static func peek(helper: RemoteSessionTarget?, serverID: String?, snapshot: RegistrySnapshot)
        -> HerdrHelperPeek? {
        guard let helper, helper.manager == .hc, RemoteSessionTarget.isValidHcAddress(helper.name),
              let parentAddress = helper.hcParent, parentAddress != helper.name else { return nil }
        let ownTab = snapshot.sessions.contains { session in
            (serverID == nil || session.serverID == serverID) && session.target?.manager == .hc
                && session.target?.name == helper.name && sameCore(session.target, helper)
        }
        guard !ownTab,
              let parent = openParent(address: parentAddress, of: helper, serverID: serverID, snapshot: snapshot)
        else { return nil }
        return HerdrHelperPeek(parentSessionID: parent, helperAddress: helper.name)
    }

    public static func parentTab(helper: RemoteSessionTarget, serverID: String, snapshot: RegistrySnapshot) -> String? {
        guard helper.manager == .hc, let address = helper.hcParent, address != helper.name else { return nil }
        return openParent(address: address, of: helper, serverID: serverID, snapshot: snapshot)
    }

    /// The open hc tab at `address` on the helper's computer and herdr-core (the active one first).
    static func openParent(
        address: String, of helper: RemoteSessionTarget, serverID: String?, snapshot: RegistrySnapshot
    ) -> String? {
        let matches = snapshot.sessions.filter { session in
            guard let target = session.target, target.manager == .hc, target.name == address else { return false }
            if let serverID, session.serverID != serverID { return false }
            return sameCore(target, helper)
        }
        return (matches.first { $0.id == snapshot.activeID } ?? matches.first)?.id
    }

    private static func sameCore(_ lhs: RemoteSessionTarget?, _ rhs: RemoteSessionTarget) -> Bool {
        guard let lhs, lhs.hcSession == rhs.hcSession, lhs.hcSocket == rhs.hcSocket else { return false }
        guard let left = lhs.hcCoreId, let right = rhs.hcCoreId else { return true }
        return left == right
    }
}

/// Maps the app lifecycle onto the helpers poller (NR05: the app's `LifecyclePhaseSource`, never
/// `UIApplication.applicationState`).
public enum HerdrHelpersLifecycle {
    public static func phase(_ phase: LifecyclePhase) -> HerdrPollerLifecycle {
        switch phase {
        case .active: return .active
        case .inactive: return .inactive
        case .background: return .background
        }
    }

    /// Feeds every lifecycle change to the poller until the task is cancelled (the viewer's lifetime). The poller
    /// is held weakly.
    @MainActor public static func bind(
        _ poller: HerdrHelpersPoller, source: any LifecyclePhaseSource
    ) -> Task<Void, Never> {
        Task { @MainActor [weak poller] in
            for await phase in source.phases() {
                guard let poller, !Task.isCancelled else { return }
                poller.setLifecycle(Self.phase(phase))
            }
        }
    }
}
