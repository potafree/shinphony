import Foundation
import ShinModels

public final class TreeRefreshGate {
    public var interval: TimeInterval
    private var clock: () -> Date
    private var last: Date?
    public private(set) var inFlight = false
    public var visible = false

    public init(interval: TimeInterval = 5, clock: @escaping () -> Date = { Date() }) {
        self.interval = interval
        self.clock = clock
    }

    public var shouldPoll: Bool {
        if !visible || inFlight { return false }
        guard let last else { return true }
        return clock().timeIntervalSince(last) >= interval
    }

    @discardableResult
    public func begin() -> Bool {
        guard shouldPoll else { return false }
        inFlight = true
        last = clock()
        return true
    }

    public func end() {
        inFlight = false
    }

    public func allowNow() {
        last = nil
    }
}

public struct TreeMachineSpec: Sendable {
    public var server: ServerProfile
    public var connected: Bool
    public var serverId: String { server.id }
    public var serverName: String { server.name }
    public var open: [OpenConversation]
    public var stateLabel: String?
    public var agentRows: [AgentConversation]

    public init(
        server: ServerProfile, connected: Bool,
        open: [OpenConversation] = [], stateLabel: String? = nil,
        agentRows: [AgentConversation] = []
    ) {
        self.server = server
        self.connected = connected
        self.open = open
        self.stateLabel = stateLabel
        self.agentRows = agentRows
    }
}

public struct TreeDiscovery: Equatable, Sendable {
    public var targets: [RemoteSessionTarget]
    public var tmuxWindows: [TreeTmuxWindow]
    public var failure: String?

    public init(targets: [RemoteSessionTarget] = [], tmuxWindows: [TreeTmuxWindow] = [], failure: String? = nil) {
        self.targets = targets
        self.tmuxWindows = tmuxWindows
        self.failure = failure
    }
}

public final class ConversationTreePoller {
    private var discoverer: (TreeMachineSpec) async -> TreeDiscovery
    public var gate: TreeRefreshGate
    private var machines: [TreeMachineSpec] = []
    private var activeServerId: String?
    private var snapshots: [String: TreeDiscovery] = [:]
    private var errors: [String: String] = [:]
    private var visibleViews = 0
    private var disposed = false
    private var roundRobinIndex = 0

    public init(
        discoverer: @escaping (TreeMachineSpec) async -> TreeDiscovery,
        gate: TreeRefreshGate? = nil
    ) {
        self.discoverer = discoverer
        self.gate = gate ?? TreeRefreshGate()
    }

    public var visible: Bool { visibleViews > 0 }

    public func error(for serverId: String) -> String? {
        errors[serverId]
    }

    public func snapshot(for serverId: String) -> TreeDiscovery? {
        snapshots[serverId]
    }

    public var tree: ConversationTree {
        ConversationTree.build(machines.map { spec in
            let snapshot = snapshots[spec.serverId]
            return MachineTreeInput(
                server: spec.server,
                connected: spec.connected, open: spec.open,
                discovered: snapshot?.targets ?? [], tmuxWindows: snapshot?.tmuxWindows ?? [],
                stateLabel: spec.stateLabel, error: errors[spec.serverId],
                agentRows: spec.agentRows)
        })
    }

    public func updateMachines(_ machines: [TreeMachineSpec], activeServerId: String? = nil) async {
        if disposed { return }
        self.machines = machines
        self.activeServerId = activeServerId
        let ids = Set(machines.map(\.serverId))
        snapshots = snapshots.filter { ids.contains($0.key) }
        errors = errors.filter { ids.contains($0.key) }
        if gate.visible && gate.shouldPoll {
            await refresh()
        }
    }

    public func show() async {
        if disposed { return }
        visibleViews += 1
        gate.visible = true
        gate.allowNow()
        await refresh()
    }

    public func hide() {
        if visibleViews > 0 { visibleViews -= 1 }
        if visibleViews > 0 { return }
        gate.visible = false
    }

    public func refresh(force: Bool = false) async {
        if disposed || !gate.visible { return }
        if force { gate.allowNow() }
        guard gate.begin() else { return }
        defer { gate.end() }
        let candidates = machines.filter { $0.connected || !$0.open.isEmpty }
        guard !candidates.isEmpty else { return }
        if let activeServerId, let active = candidates.first(where: { $0.serverId == activeServerId }) {
            await poll(active)
            return
        }
        let chosen = candidates[roundRobinIndex % candidates.count]
        roundRobinIndex = (roundRobinIndex + 1) % max(1, candidates.count)
        await poll(chosen)
    }

    private func poll(_ spec: TreeMachineSpec) async {
        let result = await discoverer(spec)
        if disposed { return }
        if let failure = result.failure {
            errors[spec.serverId] = failure
            if !result.targets.isEmpty || !result.tmuxWindows.isEmpty {
                snapshots[spec.serverId] = result
            }
            return
        }
        errors[spec.serverId] = nil
        snapshots[spec.serverId] = result
    }

    public func dispose() {
        disposed = true
        gate.visible = false
    }
}
