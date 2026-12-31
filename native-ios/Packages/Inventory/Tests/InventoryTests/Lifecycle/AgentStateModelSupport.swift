import Foundation
@testable import Inventory

struct AgentPaneInfo: Equatable {
    var hostId: String
    var eventId: String
    var title: String
    var mux: String = "hc"

    var paneKey: String { "\(mux):\(eventId)" }
    var pushId: String { "p_\(hostId)_\(eventId)" }
}

struct AgentBaseRowInfo {
    var id: String
    var pane: AgentPaneInfo?
    var state: AgentState = .idle
    var source: AgentStateSource = .hook
}

enum ModelTapResult {
    case opened, gone, unreachable
}

enum AgentEvent {
    case push(pane: AgentPaneInfo, state: AgentState, since: Date)
    case untargetedPush(hostId: String, eventId: String, state: AgentState, since: Date)
    case liveRead(hostId: String, generatedAt: Date, rows: [AgentBaseRowInfo])
    case relayRead(hostId: String, generatedAt: Date, receivedAt: Date, rows: [AgentBaseRowInfo])
    case liveFail(hostId: String)
    case tap(hostId: String, paneKey: String, result: ModelTapResult)
    case clock(delta: TimeInterval)
    case hostRemoved(hostId: String)
    case foreground(paneKey: String)
    case homeShown
    case workspaceShown
    case fold
}

struct AgentSequenceHost {
    var id: String
    var name: String
}

struct AgentSequence {
    var seed: Int
    var startAt: Date
    var hosts: [AgentSequenceHost]
    var panes: [AgentPaneInfo]
    var events: [AgentEvent]

    func describe() -> String {
        let lines = events.enumerated().map { index, event in
            "\(String(format: "%02d", index)). \(describeAgentEvent(event))"
        }
        return "seed \(seed)\n" + lines.joined(separator: "\n")
    }
}

func describeAgentEvent(_ event: AgentEvent) -> String {
    func seconds(_ date: Date) -> Int { Int(date.timeIntervalSince1970) }
    switch event {
    case .push(let pane, let state, let since):
        return "push \(pane.hostId)/\(pane.eventId) \(state.rawValue) @\(seconds(since))"
    case .untargetedPush(let hostId, let eventId, let state, let since):
        return "push_untargeted \(hostId)/\(eventId) \(state.rawValue) @\(seconds(since))"
    case .liveRead(let hostId, let generatedAt, let rows):
        return "live \(hostId) \(rows.map(\.id).joined(separator: "+")) @\(seconds(generatedAt))"
    case .relayRead(let hostId, let generatedAt, _, let rows):
        return "relay \(hostId) \(rows.map(\.id).joined(separator: "+")) @\(seconds(generatedAt))"
    case .liveFail(let hostId):
        return "live_fail \(hostId)"
    case .tap(let hostId, let paneKey, let result):
        return "tap \(hostId)/\(paneKey.isEmpty ? "-" : paneKey) routed \(result)"
    case .clock(let delta):
        return "clock +\(Int(delta / 60))m"
    case .hostRemoved(let hostId):
        return "host_removed \(hostId)"
    case .foreground(let paneKey):
        return "foreground \(paneKey)"
    case .homeShown:
        return "home_shown"
    case .workspaceShown:
        return "workspace_shown"
    case .fold:
        return "fold"
    }
}

struct ModelRow {
    var id: String
    var paneKey: String
    var state: AgentState
    var source: AgentStateSource
    var mux: String
    var since: Date
    var title: String = ""
    var titleIsHost: Bool = false

    var needsYou: Bool { state == .question || state == .approval }
    var coarse: Bool { source != .hook }
    var asksForUser: Bool {
        needsYou && (source == .hook || (source == .mux && mux == "hc"))
    }

    var describe: String {
        var text = "\(state.rawValue)/\(source.rawValue)/\(mux)/since=\(Int((since.timeIntervalSince1970 * 1000).rounded()))"
        if needsYou { text += "/needsYou" }
        if asksForUser { text += "/asks" }
        if titleIsHost { text += "/hostTitle" }
        return text
    }

    func withId(_ newId: String) -> ModelRow {
        var copy = self
        copy.id = newId
        return copy
    }
}

private struct ModelBase {
    var generatedAt: Date
    var rows: [ModelRow]
    var relay: Bool
}

final class AgentStateModel {
    let hosts: [AgentSequenceHost]
    var now: Date
    private var live: [String: ModelBase] = [:]
    private var relay: [String: ModelBase] = [:]
    private var pushes: [String: [ModelRow]] = [:]
    private var newestNamed: [String: Date] = [:]
    private var gone: [String: [String: Date]] = [:]
    private var presentHosts: Set<String>

    init(hosts: [AgentSequenceHost], startAt: Date) {
        self.hosts = hosts
        self.now = startAt
        presentHosts = Set(hosts.map(\.id))
    }

    func present(_ hostId: String) -> Bool { presentHosts.contains(hostId) }

    func advance(_ delta: TimeInterval) {
        now = now.addingTimeInterval(delta)
    }

    func removeHost(_ hostId: String) {
        presentHosts.remove(hostId)
        live.removeValue(forKey: hostId)
        relay.removeValue(forKey: hostId)
        pushes.removeValue(forKey: hostId)
        newestNamed.removeValue(forKey: hostId)
        gone.removeValue(forKey: hostId)
    }

    func read(hostId: String, generatedAt: Date, rows: [AgentBaseRowInfo]) {
        if let previous = live[hostId], generatedAt < previous.generatedAt { return }
        live[hostId] = ModelBase(generatedAt: generatedAt, rows: makeRows(rows, generatedAt), relay: false)
    }

    func relayRead(hostId: String, generatedAt: Date, rows: [AgentBaseRowInfo]) {
        if let previous = relay[hostId], generatedAt < previous.generatedAt { return }
        relay[hostId] = ModelBase(generatedAt: generatedAt, rows: makeRows(rows, generatedAt), relay: true)
    }

    func push(pane: AgentPaneInfo, state: AgentState, since: Date) {
        var rows = pushes[pane.hostId] ?? []
        if let seen = newestNamed[pane.hostId] {
            if since > seen { newestNamed[pane.hostId] = since }
        } else {
            newestNamed[pane.hostId] = since
        }
        let row = ModelRow(
            id: pane.pushId, paneKey: pane.paneKey, state: state, source: .hook,
            mux: pane.mux, since: since, title: pane.title)
        replace(row, in: &rows)
        rows.removeAll { $0.needsYou && since.timeIntervalSince($0.since) >= agentPushNeedsYouTTL }
        pushes[pane.hostId] = rows
    }

    func pushUntargeted(hostId: String, eventId: String, state: AgentState, since: Date) {
        var rows = pushes[hostId] ?? []
        replace(ModelRow(
            id: "p_\(hostId)_\(eventId)", paneKey: "id:p_\(hostId)_\(eventId)",
            state: state, source: .hook, mux: "shell", since: since,
            title: eventId, titleIsHost: true), in: &rows)
        rows.removeAll { $0.needsYou && since.timeIntervalSince($0.since) >= agentPushNeedsYouTTL }
        pushes[hostId] = rows
    }

    private func replace(_ row: ModelRow, in rows: inout [ModelRow]) {
        if let index = rows.firstIndex(where: { $0.paneKey == row.paneKey }) {
            if !(row.since < rows[index].since) { rows[index] = row }
            return
        }
        rows.append(row)
    }

    func tapGone(hostId: String, paneKey: String, at: Date) {
        var hostGone = gone[hostId] ?? [:]
        hostGone[paneKey] = at
        gone[hostId] = hostGone
    }

    func baseGeneratedAt(_ hostId: String) -> Date? {
        chosenBase(hostId)?.generatedAt
    }

    func baseIsRelay(_ hostId: String) -> Bool {
        chosenBase(hostId)?.relay ?? false
    }

    private func chosenBase(_ hostId: String) -> ModelBase? {
        let liveBase = live[hostId]
        let relayBase = relay[hostId]
        let useRelay = relayBase != nil && (liveBase == nil || relayBase!.generatedAt > liveBase!.generatedAt)
        return useRelay ? relayBase : liveBase
    }

    func rowsFor(_ hostId: String) -> [ModelRow] {
        guard presentHosts.contains(hostId) else { return [] }
        let base = chosenBase(hostId)
        let joined = Self.joinable(shownPushes(hostId), base: base?.rows ?? [])
        guard let base else { return joined }
        if base.relay && now.timeIntervalSince(base.generatedAt) >= agentRelayNotSeenAfter {
            return []
        }
        var overlay: [String: ModelRow] = [:]
        for push in joined where !(push.since < base.generatedAt) {
            overlay[push.id] = push
        }
        var rows: [ModelRow] = []
        var consumed: Set<String> = []
        for row in base.rows {
            var key: String?
            if overlay[row.id] != nil {
                key = row.id
            } else {
                key = overlay.first(where: { $0.value.paneKey == row.paneKey })?.key
            }
            if let key {
                rows.append(overlay[key]!.withId(row.id))
                consumed.insert(key)
            } else {
                rows.append(row)
            }
        }
        for (key, row) in overlay where !consumed.contains(key) {
            rows.append(row)
        }
        return rows
    }

    private static func joinable(_ pushes: [ModelRow], base: [ModelRow]) -> [ModelRow] {
        let untargeted = pushes.filter(\.titleIsHost)
        guard !untargeted.isEmpty else { return pushes }
        var newest = untargeted[0]
        for row in untargeted.dropFirst() where !(row.since < newest.since) {
            newest = row
        }
        let others = base + pushes.filter { !$0.titleIsHost }
        let asks = others.contains(where: \.asksForUser)
        return pushes.filter { row in
            !row.titleIsHost || (row.id == newest.id && row.paneKey == newest.paneKey && (others.isEmpty || (row.needsYou && !asks)))
        }
    }

    private func shownPushes(_ hostId: String) -> [ModelRow] {
        guard let all = pushes[hostId] else { return [] }
        let hostGone = gone[hostId]
        let named = newestNamed[hostId]
        return all.filter { row in
            if row.needsYou && now.timeIntervalSince(row.since) >= agentPushNeedsYouTTL { return false }
            if let at = hostGone?[row.paneKey], !(row.since > at) { return false }
            if row.titleIsHost, let named, row.since < named { return false }
            return true
        }
    }

    private func makeRows(_ rows: [AgentBaseRowInfo], _ generatedAt: Date) -> [ModelRow] {
        rows.map { row in
            ModelRow(
                id: row.id, paneKey: row.pane?.paneKey ?? "id:\(row.id)",
                state: row.state, source: row.source, mux: row.pane?.mux ?? "shell",
                since: generatedAt.addingTimeInterval(-10), title: row.id)
        }
    }
}

struct AgentTapOutcome {
    var hostId: String
    var conversationId: String
    var result: ModelTapResult

    var opened: Bool { result == .opened }
}

final class AgentStateMachine {
    let model: AgentStateModel
    let store: AgentInventoryStore

    init(sequence: AgentSequence) {
        model = AgentStateModel(
            hosts: sequence.hosts.map { AgentSequenceHost(id: $0.id, name: $0.name) },
            startAt: sequence.startAt)
        let modelRef = model
        store = AgentInventoryStore(clock: { modelRef.now })
        store.setPrivateHosts(Set(sequence.hosts.map(\.id)))
    }

    func apply(_ event: AgentEvent) -> AgentTapOutcome? {
        switch event {
        case .clock(let delta):
            model.advance(delta)
        case .push(let pane, let state, let since):
            let context = Self.route(pane)
            store.recordPush(
                pane.hostId,
                AgentPushInput(
                    hostId: pane.hostId, eventId: pane.eventId, status: Self.status(state),
                    project: "project",
                    questionText: state == .question ? "Which branch?" : nil,
                    context: context),
                planRoute: context, now: since)
            model.push(pane: pane, state: state, since: since)
        case .untargetedPush(let hostId, let eventId, let state, let since):
            store.recordPush(
                hostId,
                AgentPushInput(
                    hostId: hostId, eventId: eventId, status: Self.status(state),
                    project: "project",
                    questionText: state == .question ? "Which branch?" : nil),
                now: since)
            model.pushUntargeted(hostId: hostId, eventId: eventId, state: state, since: since)
        case .liveRead(let hostId, let generatedAt, let rows):
            store.setLive(hostId, Self.inventory(hostId, generatedAt, rows))
            model.read(hostId: hostId, generatedAt: generatedAt, rows: rows)
        case .relayRead(let hostId, let generatedAt, let receivedAt, let rows):
            store.setRemote(hostId, Self.inventory(hostId, generatedAt, rows), receivedAt: receivedAt)
            model.relayRead(hostId: hostId, generatedAt: generatedAt, rows: rows)
        case .liveFail:
            break
        case .hostRemoved(let hostId):
            model.removeHost(hostId)
            store.retainHosts(Set(model.hosts.map(\.id)).intersection(Set(model.hosts.filter { model.present($0.id) }.map(\.id))))
        case .tap(let hostId, let paneKey, let result):
            return applyTap(hostId: hostId, paneKey: paneKey, result: result)
        case .foreground, .homeShown, .workspaceShown, .fold:
            break
        }
        return nil
    }

    private func applyTap(hostId: String, paneKey: String, result: ModelTapResult) -> AgentTapOutcome? {
        guard let tapped = model.rowsFor(hostId).first(where: { $0.paneKey == paneKey }) else { return nil }
        let outcome = AgentTapOutcome(hostId: hostId, conversationId: tapped.id, result: result)
        guard result == .gone else { return outcome }
        let shown = store.viewFor(hostId).conversations.first { $0.paneKey == paneKey }
        store.markSessionGone(hostId, shown ?? Self.syntheticRow(tapped), now: model.now)
        model.tapGone(hostId: hostId, paneKey: paneKey, at: model.now)
        return outcome
    }

    private static func syntheticRow(_ row: ModelRow) -> AgentConversation {
        AgentConversation(
            id: row.id, title: row.title, titleIsHost: row.titleIsHost, mux: row.mux,
            state: row.state, stateSource: row.source, since: row.since)
    }

    private static func route(_ pane: AgentPaneInfo) -> AgentRouteContext {
        AgentRouteContext(
            title: pane.title, session: pane.eventId, thread: pane.eventId,
            route: pane.eventId, multiplexer: pane.mux)
    }

    private static func status(_ state: AgentState) -> String {
        switch state {
        case .done: return "completed"
        case .failed: return "failed"
        default: return "attention"
        }
    }

    private static func inventory(_ hostId: String, _ generatedAt: Date, _ rows: [AgentBaseRowInfo]) -> AgentInventory {
        AgentInventory(hostId: hostId, generatedAt: generatedAt, conversations: rows.map { base in
            AgentConversation(
                id: base.id, title: base.id, mux: base.pane?.mux ?? "shell", agent: "claude",
                state: base.state, stateSource: base.source,
                since: generatedAt.addingTimeInterval(-10),
                route: base.pane.map(route),
                session: base.pane?.eventId)
        })
    }
}

private struct SeededRandom {
    var state: UInt64

    init(seed: Int) {
        state = UInt64(bitPattern: Int64(seed)) &+ 0x9E37_79B9_7F4A_7C15
        state = state &* 0xBF58_476D_1CE4_E5B9
    }

    mutating func nextInt(_ bound: Int) -> Int {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return Int(z % UInt64(bound))
    }

    mutating func nextBool() -> Bool { nextInt(2) == 0 }
}

private let allStates: [AgentState] = [.idle, .working, .done, .failed, .question, .approval]
private let pushStates: [AgentState] = [.question, .approval, .done, .failed]
private let coarseStates: [AgentState] = [.idle, .working, .done, .failed]

func generateAgentSequence(_ seed: Int, length: Int = 30) -> AgentSequence {
    var random = SeededRandom(seed: seed)
    let startAt = Date(timeIntervalSince1970: 1763200000)
    let hosts = [
        AgentSequenceHost(id: "h0", name: "Host 0"),
        AgentSequenceHost(id: "h1", name: "Host 1"),
    ]
    let panes = (0..<4).map { i in
        AgentPaneInfo(
            hostId: hosts[i % hosts.count].id, eventId: "e\(i)",
            title: "conversation \(i)", mux: i.isMultiple(of: 2) ? "hc" : "tmux")
    }
    var clock = startAt
    var removed: Set<String> = []
    var liveAt: [String: Date] = [:]
    var events: [AgentEvent] = []

    func paneFor(_ hostId: String) -> AgentPaneInfo {
        let candidates = panes.filter { $0.hostId == hostId }
        return candidates[random.nextInt(candidates.count)]
    }

    func uiEvent() -> AgentEvent {
        switch random.nextInt(4) {
        case 0: return .homeShown
        case 1: return .workspaceShown
        case 2: return .foreground(paneKey: panes[random.nextInt(panes.count)].paneKey)
        default: return .fold
        }
    }

    func rowsFor(_ host: String) -> [AgentBaseRowInfo] {
        var rows: [AgentBaseRowInfo] = []
        var used: Set<String> = []
        let count = 1 + random.nextInt(3)
        for _ in 0..<count {
            let pane = panes[random.nextInt(panes.count)]
            if pane.hostId != host || !used.insert(pane.eventId).inserted { continue }
            let source: AgentStateSource = random.nextInt(4) == 0 ? .mux : .hook
            let state: AgentState = source == .mux && pane.mux != "hc"
                ? coarseStates[random.nextInt(coarseStates.count)]
                : allStates[random.nextInt(allStates.count)]
            rows.append(AgentBaseRowInfo(id: "c_\(pane.eventId)", pane: pane, state: state, source: source))
        }
        if rows.isEmpty {
            rows.append(AgentBaseRowInfo(id: "c_\(host)_shell", pane: nil, state: .idle, source: .mux))
        }
        return rows
    }

    for _ in 0..<length {
        let active = hosts.map(\.id).filter { !removed.contains($0) }
        let hostId: String? = active.isEmpty ? nil : active[random.nextInt(active.count)]
        let roll = random.nextInt(100)
        guard let hostId else {
            if roll < 50 {
                let delta = TimeInterval((1 + random.nextInt(90)) * 60)
                clock = clock.addingTimeInterval(delta)
                events.append(.clock(delta: delta))
            } else {
                events.append(uiEvent())
            }
            continue
        }
        let generatedAt = clock.addingTimeInterval(TimeInterval(-random.nextInt(3)))
        if roll < 34 {
            let since = random.nextInt(6) == 0
                ? clock.addingTimeInterval(TimeInterval(-(5 + random.nextInt(120))))
                : clock.addingTimeInterval(TimeInterval(-random.nextInt(5)))
            events.append(.push(
                pane: paneFor(hostId),
                state: pushStates[random.nextInt(pushStates.count)], since: since))
        } else if roll < 44 {
            events.append(.untargetedPush(
                hostId: hostId, eventId: "u\(random.nextInt(2))",
                state: pushStates[random.nextInt(pushStates.count)],
                since: clock.addingTimeInterval(TimeInterval(-random.nextInt(5)))))
        } else if roll < 64 {
            liveAt[hostId] = generatedAt
            events.append(.liveRead(hostId: hostId, generatedAt: generatedAt, rows: rowsFor(hostId)))
        } else if roll < 72 {
            let relayAt = random.nextBool() && liveAt[hostId] != nil ? liveAt[hostId]! : generatedAt
            events.append(.relayRead(hostId: hostId, generatedAt: relayAt, receivedAt: clock, rows: rowsFor(hostId)))
        } else if roll < 77 {
            events.append(.liveFail(hostId: hostId))
        } else if roll < 89 {
            let paneKey: String
            if random.nextInt(4) == 0 {
                paneKey = "id:p_\(hostId)_u\(random.nextInt(2))"
            } else {
                paneKey = paneFor(hostId).paneKey
            }
            let pick = random.nextInt(10)
            let result: ModelTapResult = pick < 4 ? .opened : (pick < 8 ? .gone : .unreachable)
            events.append(.tap(hostId: hostId, paneKey: paneKey, result: result))
        } else if roll < 94 {
            let delta: TimeInterval = random.nextInt(8) == 0
                ? 25 * 3600
                : TimeInterval((1 + random.nextInt(90)) * 60)
            clock = clock.addingTimeInterval(delta)
            events.append(.clock(delta: delta))
        } else if roll < 96 {
            removed.insert(hostId)
            events.append(.hostRemoved(hostId: hostId))
        } else {
            events.append(uiEvent())
        }
    }

    return AgentSequence(seed: seed, startAt: startAt, hosts: hosts, panes: panes, events: events)
}
