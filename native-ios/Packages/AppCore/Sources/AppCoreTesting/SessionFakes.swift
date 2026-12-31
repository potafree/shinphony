import AppCore
import Foundation
import ShinConnect
import ShinKit
import ShinModels

/// One call a `ScriptedSessionRegistry` received.
public enum SessionRegistryCall: Sendable, Equatable {
    case open(OpenRequest)
    case prepareOpen(OpenRequest)
    case prepareFocus(String)
    case connectOpened(String, EnsureEntry)
    case focus(String)
    case retry(String)
    case disconnect(String)
    case close(String)
    case rename(String, String)
    case duplicate(String)
    case reorder(Int, Int)
    case move(String, Int)
    case setPinned(String, Bool)
    case setDraft(String, String)
    case switchTarget(String, RemoteSessionTarget)
    case cancelTargetSwitch(String)
    case showHelperChip(String, RemoteSessionTarget)
    case openHelperChip(String)
    case dismissHelperChip(String)
}

/// A `SessionRegistry` that keeps every call and answers from a script. `open` answers the next scripted session,
/// adds it to the snapshot and brings it to the front when the request asks; `focus` moves the front; `close`
/// removes. An exhausted script answers nil. It connects nothing and has no timers.
public actor ScriptedSessionRegistry: SessionRegistry {
    public private(set) var calls: [SessionRegistryCall] = []
    public private(set) var current: RegistrySnapshot
    private var opens: [OpenSession]
    private var switches: [TargetSwitchResult]
    private var terminals: [String: any SessionTerminal]
    private var listeners: [AsyncStream<RegistrySnapshot>.Continuation] = []

    public init(
        snapshot: RegistrySnapshot, opens: [OpenSession] = [], switches: [TargetSwitchResult] = [],
        terminals: [String: any SessionTerminal] = [:]
    ) {
        current = snapshot
        self.opens = opens
        self.switches = switches
        self.terminals = terminals
    }

    /// Replaces the snapshot and tells every `updates()` listener.
    public func set(_ snapshot: RegistrySnapshot) {
        current = snapshot
        listeners.forEach { $0.yield(snapshot) }
    }

    public func snapshot() -> RegistrySnapshot { current }

    public func updates() -> AsyncStream<RegistrySnapshot> {
        let (stream, continuation) = AsyncStream.makeStream(of: RegistrySnapshot.self)
        continuation.yield(current)
        listeners.append(continuation)
        return stream
    }

    public func open(_ request: OpenRequest) -> OpenSession? {
        calls.append(.open(request))
        guard !opens.isEmpty else { return nil }
        let session = opens.removeFirst()
        var next = current
        if next.session(session.id) == nil { next.sessions.append(session) }
        if request.focus { next = front(session.id, in: next) }
        set(next)
        return session
    }

    public func prepareOpen(_ request: OpenRequest) -> OpenSession? {
        calls.append(.prepareOpen(request))
        guard let session = opens.first else { return nil }
        var next = current
        if next.session(session.id) == nil { next.sessions.append(session) }
        if request.focus { next = front(session.id, in: next) }
        set(next)
        return session
    }

    public func prepareFocus(_ id: String, overridesDisconnect: Bool) -> OpenSession? {
        calls.append(.prepareFocus(id))
        guard current.session(id) != nil else { return nil }
        set(front(id, in: current))
        return current.session(id)
    }

    public func connectOpened(_ id: String, entry: EnsureEntry) { calls.append(.connectOpened(id, entry)) }

    public func focus(_ id: String) {
        calls.append(.focus(id))
        guard current.session(id) != nil else { return }
        set(front(id, in: current))
    }

    public func retry(_ id: String) { calls.append(.retry(id)) }

    public func disconnect(_ id: String) { calls.append(.disconnect(id)) }

    public func close(_ id: String) {
        calls.append(.close(id))
        var next = current
        next.sessions.removeAll { $0.id == id }
        if next.activeID == id { next.activeID = next.sessions.first?.id }
        if next.previousID == id { next.previousID = nil }
        set(next)
    }

    public func rename(_ id: String, to title: String) -> Bool {
        calls.append(.rename(id, title))
        guard let index = current.sessions.firstIndex(where: { $0.id == id }) else { return false }
        var next = current
        next.sessions[index].title = title
        set(next)
        return true
    }

    public func duplicate(_ id: String) -> OpenSession? {
        calls.append(.duplicate(id))
        return opens.isEmpty ? nil : opens.removeFirst()
    }

    public func reorder(from source: Int, to destination: Int) { calls.append(.reorder(source, destination)) }

    public func move(_ id: String, by offset: Int) { calls.append(.move(id, offset)) }

    public func setPinnedForBackground(_ id: String, _ pinned: Bool) { calls.append(.setPinned(id, pinned)) }

    public func setDraft(_ id: String, _ text: String) { calls.append(.setDraft(id, text)) }

    public func switchTarget(of id: String, to target: RemoteSessionTarget) -> TargetSwitchResult {
        calls.append(.switchTarget(id, target))
        return switches.isEmpty ? TargetSwitchResult(succeeded: false, sessionID: nil, reused: false) : switches.removeFirst()
    }

    public func cancelTargetSwitch(of id: String) { calls.append(.cancelTargetSwitch(id)) }

    public func showHelperChip(on id: String, helper: RemoteSessionTarget) { calls.append(.showHelperChip(id, helper)) }

    public func openHelperChip(of id: String) -> OpenSession? {
        calls.append(.openHelperChip(id))
        return opens.isEmpty ? nil : opens.removeFirst()
    }

    public func dismissHelperChip(of id: String) { calls.append(.dismissHelperChip(id)) }

    public func terminal(of id: String) -> (any SessionTerminal)? { terminals[id] }

    private func front(_ id: String, in snapshot: RegistrySnapshot) -> RegistrySnapshot {
        var next = snapshot
        if next.activeID != id {
            next.previousID = next.activeID
            next.activeID = id
        }
        return next
    }
}

/// A `SessionTerminal` that keeps what was sent and lets a test push output.
public actor RecordingSessionTerminal: SessionTerminal {
    public private(set) var sent: [String] = []
    public private(set) var controls: [Data] = []
    public private(set) var replies: [Data] = []
    public private(set) var sizes: [TerminalSize] = []
    public private(set) var transformChanges = 0
    private var continuation: AsyncStream<TerminalOutput>.Continuation?

    public init() {}

    public func output() -> AsyncStream<TerminalOutput> {
        continuation?.finish()
        let (stream, next) = AsyncStream.makeStream(of: TerminalOutput.self)
        continuation = next
        return stream
    }

    /// Delivers `output` to the current consumer.
    public func emit(_ output: TerminalOutput) { continuation?.yield(output) }

    public func send(_ text: String) { sent.append(text) }

    public func sendControl(_ data: Data) { controls.append(data) }

    public func sendReply(_ data: Data) { replies.append(data) }

    public func resize(columns: Int, rows: Int) { sizes.append(TerminalSize(columns: columns, rows: rows)) }

    public func setInputTransform(_ transform: (@Sendable (String) -> String)?) { transformChanges += 1 }
}

/// A connect failure at the target by its cause code ("dns", "refused", …), for tests of packages that do not
/// depend on `ShinConnect`.
public func testSessionConnectFailure(_ cause: String) -> ConnectFailure {
    ConnectFailure(hop: .target, stage: .session, cause: ConnectCause(rawValue: cause) ?? .other)
}
