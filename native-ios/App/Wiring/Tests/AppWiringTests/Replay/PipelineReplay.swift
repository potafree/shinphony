import Foundation
import Inventory
import ShinModels
import ShinRouting
@testable import AppWiring

// The Hook's scenario fixtures (fixtures/pipeline)
// played through the phone (`ReplayPhone`) on a fake clock, checking D11, D12, B7 and B10
// (docs/design/state_invariants_20261117.md).

enum ReplayFixtures {
    /// The repo root (the directory holding `fixtures`).
    static let root: URL = {
        var url = URL(fileURLWithPath: #filePath)
        while url.path != "/" {
            url.deleteLastPathComponent()
            if FileManager.default.fileExists(atPath: url.appendingPathComponent("fixtures/pipeline").path) {
                return url
            }
        }
        fatalError("fixtures not found above \(#filePath)")
    }()

    static func url(_ relative: String) -> URL { root.appendingPathComponent(relative) }

    static func json(_ url: URL) -> [String: Any] {
        let data = try! Data(contentsOf: url)
        return try! JSONSerialization.jsonObject(with: data) as! [String: Any]
    }

    static func files(_ relative: String) -> [URL] {
        let dir = url(relative)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return names.filter { $0.hasSuffix(".json") }.sorted().map { dir.appendingPathComponent($0) }
    }

    /// The lines of a `.jsonl.gz` corpus (gunzip on the host).
    static func gzipLines(_ relative: String) -> [String] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/gzip")
        process.arguments = ["-dc", url(relative).path]
        let pipe = Pipe()
        process.standardOutput = pipe
        try! process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    nonisolated(unsafe) static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    nonisolated(unsafe) static let isoPlain = ISO8601DateFormatter()

    static func date(_ value: Any?) -> Date? {
        guard let text = value as? String else { return nil }
        return iso.date(from: text) ?? isoPlain.date(from: text)
    }
}

let pipelineHost = "mac-mini"
let pipelineRexBlock = "block:01a21754-37a9-79c4-b09f-30768f8bed90"
/// Dart `pipelineEpoch`: 2026-11-19T05:55:00Z.
let pipelineEpoch = Date(timeIntervalSince1970: 1_795_067_700)
/// Dart `pipelineWorld()`'s panes.
let pipelineWorldPanes: Set<String> = ["hc:t7", "tmux:shinsoku", "rex:\(pipelineRexBlock)", "hc:t2", "tmux:notes"]

struct ReplayStep: @unchecked Sendable {
    let at: Date
    let hook: String
    let pushes: [ReplayPush]
}

/// Port of Dart `PipelineScenario`.
struct ReplayScenario: @unchecked Sendable {
    let name: String
    let agent: String
    let mux: String
    let cwd: String
    let note: String?
    let pane: String?
    let explicitThread: String?
    let steps: [ReplayStep]
    let json: [String: Any]

    init(_ json: [String: Any]) {
        self.json = json
        name = json["scenario"] as? String ?? ""
        agent = json["agent"] as? String ?? "claude"
        mux = json["mux"] as? String ?? "none"
        cwd = json["cwd"] as? String ?? ""
        note = json["note"] as? String
        pane = json["pane"] as? String
        explicitThread = json["thread"] as? String
        steps = (json["steps"] as? [[String: Any]] ?? []).map { step in
            ReplayStep(at: ReplayFixtures.date(step["at"]) ?? pipelineEpoch, hook: step["hook"] as? String ?? "",
                       pushes: (step["pushes"] as? [[String: Any]] ?? []).map(ReplayPush.init))
        }
    }

    var paneKey: String? {
        if let pane { return pane }
        switch mux {
        case "hc": return "hc:t7"
        case "tmux": return "tmux:shinsoku"
        case "rex": return "rex:\(pipelineRexBlock)"
        default: return nil
        }
    }

    var thread: String? {
        if let explicitThread { return explicitThread }
        for push in steps.flatMap(\.pushes) {
            if let thread = (push.route ?? push.liveActivityRoute)?["thread"] as? String { return thread }
        }
        guard let session = steps.flatMap(\.pushes).first?.session else { return nil }
        return Self.pinnedThreads[session]
    }

    static let pinnedThreads: [String: String] = {
        let url = ReplayFixtures.url("fixtures/session_keys.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return [:] }
        let keys = ReplayFixtures.json(url)["keys"] as? [[String: Any]] ?? []
        var out: [String: String] = [:]
        for entry in keys { if let s = entry["session"] as? String, let t = entry["thread"] as? String { out[s] = t } }
        return out
    }()

    static func loadAll() -> [String: ReplayScenario] {
        var out: [String: ReplayScenario] = [:]
        for file in ReplayFixtures.files("fixtures/pipeline") {
            let scenario = ReplayScenario(ReplayFixtures.json(file))
            out[scenario.name] = scenario
        }
        return out
    }

    /// Port of Dart `routedScenario`: the scenario as the fixed Hook sends it.
    func routed() -> ReplayScenario {
        let thread = "thread-\(agent)-\(name)"
        let session = agentSessionKey(agent: agent, thread: thread)
        func routeFor(_ push: ReplayPush) -> [String: Any]? {
            let routedMux = mux == "hc" || (mux == "tmux" && push.category == "question")
            guard routedMux else { return nil }
            let hc = mux == "hc"
            return ["version": 1, "agent": agent, "thread": thread, "title": "\(agent) · Shinsoku", "multiplexer": mux,
                    "session": hc ? "claude-shinsoku" : "shinsoku", "window": hc ? "t7" : "claude",
                    "route": push.eventId, "binary": String(repeating: "d", count: 64)]
        }
        var out: [String: Any] = ["scenario": "\(name)+routed", "agent": agent, "mux": mux, "cwd": cwd, "thread": thread]
        if let note { out["note"] = note }
        if let pane { out["pane"] = pane }
        out["steps"] = steps.map { step -> [String: Any] in
            ["at": ReplayFixtures.isoPlain.string(from: step.at), "hook": step.hook,
             "pushes": step.pushes.map { push -> [String: Any] in
                 var details = push.details
                 details["session"] = session
                 details["project"] = "Shinsoku"
                 let route = routeFor(push)
                 if let route { details["route"] = route }
                 var json: [String: Any] = ["eventId": push.eventId, "status": push.status, "category": push.category,
                                            "silent": push.silent, "details": details]
                 if let la = push.liveActivityRoute ?? route { json["liveActivityRoute"] = la }
                 return json
             }]
        }
        return ReplayScenario(out)
    }
}

enum PStep: CustomStringConvertible {
    case hook(String, Int)
    case advance(Int)
    case tapLiveActivity
    case tapNotification
    case read
    case resume
    case tapRow(String)
    case openPane(String)
    /// Bundle replay: the clock to an absolute time.
    case advanceTo(Date)
    /// Bundle replay: the Hook's own inventory (H1), read now.
    case inventory([String: Any], String)
    /// Bundle replay: tap `index` of the timeline on event `event` (a Live Activity or a banner), over host `hostId`
    /// (nil: the phone's host) and pairing `sealed` (nil: the sequence's).
    case tapEvent(index: Int?, event: String, live: Bool, hostId: String?, sealed: Bool?)
    /// Bundle replay: tap `index` is a row of scenario `name`.
    case tapRowAt(String, index: Int)
    /// Bundle replay: tap `index` names a row the phone does not list (another host's).
    case noTap(index: Int)

    var description: String {
        switch self {
        case let .hook(name, index): return "Hook(\(name)#\(index))"
        case let .advance(seconds): return "Advance(\(seconds))"
        case .tapLiveActivity: return "TapLiveActivity"
        case .tapNotification: return "TapNotification"
        case .read: return "InventoryRead"
        case .resume: return "Resume"
        case let .tapRow(name): return "TapRow(\(name))"
        case let .openPane(key): return "OpenPane(\(key))"
        case let .advanceTo(date): return "AdvanceTo(\(Int(date.timeIntervalSince1970)))"
        case let .inventory(_, label): return "InventoryFrom(\(label))"
        case let .tapEvent(index, event, live, host, _):
            return "Tap\(index.map { "#\($0)" } ?? "")(\(live ? "LA" : "banner") \(event.prefix(8))\(host.map { " @\($0)" } ?? ""))"
        case let .tapRowAt(name, index): return "TapRow#\(index)(\(name))"
        case let .noTap(index): return "NoTap#\(index)"
        }
    }
}

struct PSequence: CustomStringConvertible {
    var name: String
    var steps: [PStep]
    var sealed: Bool
    var description: String { "\(name) \(sealed ? "private" : "plaintext"): \(steps.map(\.description).joined(separator: ", "))" }
}

/// Seeded generator (SplitMix64). Dart's `Random(seed)` sequence is not reproducible in Swift: the Swift seeds are
/// their own 1500 sequences over the same distribution.
struct SplitMix64 {
    var state: UInt64
    init(_ seed: Int) { state = UInt64(seed) &* 0x9E37_79B9_7F4A_7C15 }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func int(_ bound: Int) -> Int { Int(next() % UInt64(bound)) }
    mutating func bool() -> Bool { int(2) == 0 }
}

/// Port of Dart `generatePipelineSequence` (same step kinds and weights; the socket, network and retry steps are
/// owned by the tab layer and are not modelled here, see STATE-NR-99c).
func generatePipelineSequence(_ seed: Int, _ scenarios: [String: ReplayScenario]) -> PSequence {
    var random = SplitMix64(seed)
    let table = scenarios.values.filter { $0.note == nil && !$0.steps.isEmpty }.sorted { $0.name < $1.name }
    var picked: [ReplayScenario] = []
    let count = 1 + random.int(3)
    var tries = 0
    while picked.count < count && tries < 50 {
        tries += 1
        let candidate = table[random.int(table.count)]
        if picked.contains(where: { $0.agent == candidate.agent || ($0.paneKey != nil && $0.paneKey == candidate.paneKey) }) {
            continue
        }
        picked.append(candidate)
    }
    if random.int(4) == 0 {
        let named = scenarios.values.filter { $0.note != nil }.sorted { $0.name < $1.name }
        if !named.isEmpty {
            let extra = named[random.int(named.count)]
            if !picked.contains(where: { $0.agent == extra.agent || ($0.paneKey != nil && $0.paneKey == extra.paneKey) }) {
                picked.append(extra)
            }
        }
    }
    var cursor: [String: Int] = [:]
    for scenario in picked { cursor[scenario.name] = 0 }
    var steps: [PStep] = []
    if random.int(3) == 0 { steps.append(.openPane(random.bool() ? "hc:t2" : "hc:t7")) }
    func noise() {
        let roll = random.int(100)
        if roll < 22 { steps.append(.tapLiveActivity) }
        else if roll < 36 { steps.append(.tapNotification) }
        else if roll < 52 { steps.append(.read) }
        else if roll < 64 { steps.append(.advance(1 + random.int(90))) }
        else if roll < 70 { steps.append(.advance(5 + random.int(60))) } // Background, then back
        else if roll < 84 { if roll >= 78 { steps.append(.tapRow(picked[random.int(picked.count)].name)) } }
        else if roll < 92 { if roll >= 88 { steps.append(.resume) } }
    }
    while true {
        let open = picked.map(\.name).filter { cursor[$0]! < scenarios[$0]!.steps.count }
        if open.isEmpty { break }
        let name = open[random.int(open.count)]
        steps.append(.hook(name, cursor[name]!))
        cursor[name]! += 1
        for _ in 0..<random.int(3) { noise() }
    }
    if random.bool() { steps.append(.read) }
    steps.append(.tapLiveActivity)
    steps.append(.advance(5))
    if random.bool() { steps.append(.tapNotification) }
    // Every run ends with a return to the app, so the delivered sweep (B10) is exercised on each one.
    steps.append(.resume)
    return PSequence(name: "seed \(seed) [\(picked.map(\.name).joined(separator: ", "))]", steps: steps,
                     sealed: random.int(3) != 0)
}

/// Port of Dart `namedPipelineSequence`.
func namedPipelineSequence(
    _ scenario: ReplayScenario, sealed: Bool, before: [PStep] = [], after: (Int, ReplayStep) -> [PStep]
) -> PSequence {
    var steps = before
    for (index, step) in scenario.steps.enumerated() {
        steps.append(.hook(scenario.name, index))
        steps += after(index, step)
    }
    return PSequence(name: scenario.name, steps: steps, sealed: sealed)
}

final class PipelineCoverage: CustomStringConvertible, @unchecked Sendable {
    var d11 = 0, d12 = 0, d12Inventory = 0, b6 = 0, d13 = 0, b10Removed = 0, b10Checked = 0
    func add(_ other: PipelineCoverage) {
        d11 += other.d11; d12 += other.d12; d12Inventory += other.d12Inventory; b6 += other.b6; d13 += other.d13
        b10Removed += other.b10Removed; b10Checked += other.b10Checked
    }
    var description: String {
        "D11 \(d11), D12 \(d12) (by the inventory \(d12Inventory)), B7 \(b6), D13 \(d13), B10 removed \(b10Removed) checked \(b10Checked)"
    }
}

/// One agent session on the host, as the Hook's steps left it.
struct ReplayAgent {
    var scenario: ReplayScenario
    var session: String
    var state: AgentState
    var at: Date
    var paneKey: String?
}

/// Port of Dart `PipelineRun`: plays a sequence, collects violations.
final class PipelineRun {
    let sequence: PSequence
    let scenarios: [String: ReplayScenario]
    let coverage: PipelineCoverage?
    private(set) var violations: [String] = []
    private(set) var phone: ReplayPhone!
    private var agents: [String: ReplayAgent] = [:]
    private var pushById: [String: (push: ReplayPush, scenario: ReplayScenario)] = [:]
    private var banners: [String] = []
    private var liveActivity: (push: ReplayPush, scenario: ReplayScenario)?
    /// What the app was told per session: the state and the event's time.
    private var known: [String: (state: AgentState, at: Date)] = [:]
    private var askedOnce: Set<String> = []
    private var readSessions: Set<String> = []
    private var rowSession: [String: String] = [:]
    private var stepIndex = 0
    var trace = false
    /// Bundle replay: the host's panes (nil: the pipeline world), the clock's zero, every push of the bundle (a tap
    /// may name one that was never delivered), and where each indexed tap went.
    var world: Set<String>?
    var epoch = pipelineEpoch
    var bundlePushes: [String: (push: ReplayPush, scenario: ReplayScenario)] = [:]
    /// Bundle replay: when each event happened (`data.at`); a push that arrives late with an older event does not
    /// move its agent back (Dart `olderForSession`).
    var eventTimes: [String: Date] = [:]
    private var sessionEventTime: [String: Date] = [:]
    private(set) var tapResults: [Int: ReplayLanding] = [:]
    var landings: [ReplayLanding] { phone.landings }

    init(_ sequence: PSequence, _ scenarios: [String: ReplayScenario], coverage: PipelineCoverage? = nil) {
        self.sequence = sequence
        self.scenarios = scenarios
        self.coverage = coverage
    }

    private var at: String { "step \(stepIndex) t=\(Int(phone.now.timeIntervalSince(epoch)))s" }

    private func violation(_ text: String) { violations.append("\(at) \(text)") }

    @discardableResult
    func play() async -> [String] {
        var panes = world ?? pipelineWorldPanes
        for scenario in scenarios.values { if let key = scenario.paneKey { panes.insert(key) } }
        phone = await ReplayPhone(host: pipelineHost, start: epoch, panes: panes, sweepOnLearn: world == nil)
        for (index, step) in sequence.steps.enumerated() {
            stepIndex = index
            await run(step)
            if trace {
                let gen = phone.status.store.liveFor(phone.host).map { "\(Int($0.generatedAt.timeIntervalSince(epoch)))" } ?? "-"
                print("\(at) \(step) [live \(gen)]: " + phone.rows.map { "\($0.id) \($0.state) s=\($0.agentSession?.prefix(6) ?? "-") r=\($0.route?.multiplexer ?? "-") @\($0.since.map { String(format: "%.1f", $0.timeIntervalSince(epoch)) } ?? "-")" }.joined(separator: "; "))
            }
            // Moving the clock alone adds no row and no fact (a Needs you only expires): B7 is checked after
            // every step that does something.
            if case .advanceTo = step { continue }
            checkB7()
        }
        return violations
    }

    var finalRows: [AgentConversation] { phone.rows }

    private func run(_ step: PStep) async {
        switch step {
        case let .hook(name, index):
            // A generated sequence spaces its Hook steps a second apart; a bundle's pushes arrive at their own time.
            if world == nil { phone.advance(1) }
            guard let scenario = scenarios[name], index < scenario.steps.count else { return }
            for push in scenario.steps[index].pushes { hook(push, scenario) }
        case let .advance(seconds):
            phone.advance(TimeInterval(seconds))
        case .tapLiveActivity:
            guard let (push, scenario) = liveActivity else { return }
            let landing = await phone.tap(push, liveActivity: true, private: sequence.sealed)
            // The app learns the session only from a route it can read (sealed, or a plaintext route that is not Rex).
            if let route = push.liveActivityRoute, sequence.sealed || route["multiplexer"] as? String != "rex",
               let session = push.session { told(session, push) }
            checkLanding(push, scenario, landing, liveActivity: true)
        case .tapNotification:
            guard let id = banners.popLast(), let (push, scenario) = pushById[id] else { return }
            let landing = await phone.tap(push, liveActivity: false, private: sequence.sealed)
            if let session = push.session { told(session, push) }
            checkLanding(push, scenario, landing, liveActivity: false)
        case .read:
            read()
        case .resume:
            let removed = await phone.resume()
            for id in removed { checkRemoval(id) }
            banners.removeAll { removed.contains($0) }
        case let .tapRow(name):
            guard let scenario = scenarios[name],
                  let session = agents.values.first(where: { $0.scenario.name == name })?.session else { return }
            let row = phone.rows.first { ($0.agentSession ?? rowSession[$0.id]) == session }
                ?? phone.rows.first { scenario.paneKey != nil && tapPane(of: $0)?.key == scenario.paneKey }
            if let row { phone.tapRow(row) }
        case let .openPane(key):
            phone.openPane(key)
        case let .advanceTo(date):
            phone.advance(to: date)
        case let .inventory(json, _):
            readFrom(json)
        case let .tapEvent(index, event, live, hostId, sealed):
            if event == PushTap.noEventId {
                let landing = await phone.tapIdleActivity(hostId: hostId)
                if let index { tapResults[index] = landing }
                return
            }
            guard let (push, scenario) = pushById[event] ?? bundlePushes[event] else {
                if let index { tapResults[index] = ReplayLanding(eventId: event, ignored: true) }
                return
            }
            let sealed = sealed ?? sequence.sealed
            let landing = await phone.tap(push, liveActivity: live, hostId: hostId, private: sealed)
            if let index { tapResults[index] = landing }
            if !live { banners.removeAll { $0 == event } }
            guard hostId == nil || hostId == pipelineHost else { return }
            if let session = push.session {
                if !live { told(session, push) }
                else if let route = push.liveActivityRoute, sealed || route["multiplexer"] as? String != "rex" {
                    told(session, push)
                }
            }
            checkLanding(push, scenario, landing, liveActivity: live, sealed: sealed)
        case let .tapRowAt(name, index):
            guard let scenario = scenarios[name],
                  let session = scenario.steps.flatMap(\.pushes).compactMap(\.session).first else { return }
            let row = phone.rows.first { ($0.agentSession ?? rowSession[$0.id]) == session }
                ?? phone.rows.first { scenario.paneKey != nil && tapPane(of: $0)?.key == scenario.paneKey }
            if let row { tapResults[index] = phone.tapRow(row) }
        case let .noTap(index):
            _ = index
        }
        coverage?.d13 += phone.tabPanes.count
        if Set(phone.tabPanes).count != phone.tabPanes.count {
            violation("D13: two tabs on one pane (\(phone.tabPanes))")
        }
    }

    private func hook(_ push: ReplayPush, _ scenario: ReplayScenario) {
        checkD11(scenario, push)
        let paneKey = push.rexPaneKey ?? scenario.paneKey
        if let session = push.session {
            let eventAt = eventTimes[push.eventId]
            let older = eventAt != nil && (sessionEventTime[session].map { $0 > eventAt! } ?? false)
            if !older || agents[session] == nil {
                agents[session] = ReplayAgent(scenario: scenario, session: session, state: push.state, at: phone.now,
                                              paneKey: paneKey)
                if let eventAt { sessionEventTime[session] = eventAt }
            }
        }
        if let paneKey { phone.events[push.eventId] = paneKey }
        pushById[push.eventId] = (push, scenario)
        phone.deliver(push, private: sequence.sealed)
        if !push.silent { banners.removeAll { $0 == push.eventId }; banners.append(push.eventId) }
        // F2: a silent lifecycle event never takes the Live Activity over.
        if !["session_started", "session_ended"].contains(push.category) { liveActivity = (push, scenario) }
    }

    private func told(_ session: String, _ push: ReplayPush) {
        let at = phone.deliveredAt[push.eventId] ?? phone.now
        know(session, push.state, at)
    }

    private func know(_ session: String, _ state: AgentState, _ at: Date) {
        if let previous = known[session], previous.at > at { return }
        known[session] = (state, at)
        if state == .question || state == .approval { askedOnce.insert(session) }
    }

    /// Port of Dart `_read`: the host's inventory from the world's panes and the agents on them.
    private func read() {
        var rows: [AgentConversation] = []
        readSessions = []
        let now = phone.now
        for pane in phone.panes.sorted() {
            let agent = agents.values.filter { $0.paneKey == pane }.max { $0.at < $1.at }
            let colon = pane.firstIndex(of: ":")!
            let mux = String(pane[..<colon])
            let name = String(pane[pane.index(after: colon)...])
            let hc = mux == "hc", rex = mux == "rex"
            let thread = agent?.scenario.thread
            let route = AgentRouteContext(
                title: agent == nil ? name : "Agent in \(name)", session: hc ? "claude-shinsoku" : rex ? "shinsoku" : name,
                thread: thread ?? "", multiplexer: mux, window: hc || rex ? name : "claude",
                agentSession: thread == nil ? nil : agent?.session)
            let id = "c_\(mux)_\(name)"
            let since = Date(timeIntervalSince1970: (agent?.at ?? now).timeIntervalSince1970.rounded(.down))
            rows.append(AgentConversation(
                id: id, title: route.title, mux: mux, directory: "/Users/dev/\(name)", agent: agent?.scenario.agent,
                kind: agent == nil ? "shell" : "agent", state: agent?.state ?? .unknown,
                stateSource: agent == nil ? .mux : .hook, since: since, message: "", route: route,
                session: route.session, window: route.window, agentSession: route.agentSession))
            if let agent {
                rowSession[id] = agent.session
                if thread != nil { readSessions.insert(agent.session) }
                know(agent.session, agent.state, agent.at)
            }
        }
        phone.read(AgentInventory(hostId: pipelineHost, generatedAt: now, conversations: rows))
    }

    /// The inventory as the Hook served it (the bundle's own), set live now.
    private func readFrom(_ json: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: json),
              let parsed = AgentInventory.parse(data, hostId: pipelineHost) else {
            return violation("the bundle's inventory does not parse")
        }
        readSessions = []
        for row in parsed.conversations {
            guard let session = row.agentSession else { rowSession.removeValue(forKey: row.id); continue }
            rowSession[row.id] = session
            readSessions.insert(session)
            if row.stateSource == .hook, let since = row.since { know(session, row.state, since) }
        }
        phone.read(parsed)
    }

    private func checkD11(_ scenario: ReplayScenario, _ push: ReplayPush) {
        let mux = scenario.mux
        let routed = mux == "hc" || mux == "rex" || (mux == "tmux" && push.category == "question")
        if !routed || (push.silent && push.category != "task_complete") { return }
        coverage?.d11 += 1
        if push.route == nil || push.liveActivityRoute == nil {
            violation("D11: \(scenario.agent) in \(mux) (\(scenario.cwd)) sent \(push.category) without a pane route")
        }
    }

    /// Port of Dart `_checkLanding` (D12).
    private func checkLanding(
        _ push: ReplayPush, _ scenario: ReplayScenario, _ landing: ReplayLanding, liveActivity: Bool, sealed: Bool? = nil
    ) {
        let sealed = sealed ?? sequence.sealed
        guard let session = push.session, let agent = agents[session], let paneKey = agent.paneKey,
              phone.panes.contains(paneKey) else { return }
        let route = liveActivity ? push.liveActivityRoute : push.route
        let routed = route != nil && (sealed || route?["multiplexer"] as? String != "rex")
        let viaInventory = !routed && !liveActivity && readSessions.contains(session)
        coverage?.d12 += 1
        if !routed && !viaInventory { return }
        if viaInventory { coverage?.d12Inventory += 1 }
        if landing.pane == paneKey { return }
        violation("D12: the \(liveActivity ? "Live Activity" : "notification") tap for \(scenario.agent) "
            + "(\(push.category)) should land in \(paneKey) (\(routed ? "the push named it" : "the inventory named it")); "
            + "it \(landing.listed ? "showed the session list" : "landed in \(landing.pane ?? "nothing")")")
    }

    /// B10: a banner the sweep removed asked for the person, and the app had since been told about its session.
    private func checkRemoval(_ id: String) {
        coverage?.b10Removed += 1
        coverage?.b10Checked += 1
        guard let (push, _) = pushById[id] else { return violation("B10: removed an unknown banner \(id)") }
        guard push.state == .question || push.state == .approval else {
            return violation("B10: removed \(push.category) banner \(id), which never asked")
        }
        guard let session = push.session, let fact = known[session],
              let sent = phone.deliveredAt[id], fact.at >= sent else {
            return violation("B10: removed \(push.category) banner \(id) with no newer fact about its session")
        }
    }

    /// Port of Dart `_checkB7`.
    private func checkB7() {
        var seen: [String: AgentConversation] = [:]
        for row in phone.rows {
            guard let session = row.agentSession ?? rowSession[row.id] else { continue }
            func blindAsk(_ r: AgentConversation) -> Bool { r.route == nil && r.agentSession == nil && r.needsYou }
            if let previous = seen[session], blindAsk(previous) || blindAsk(row) {
                seen[session] = blindAsk(row) ? previous : row
                continue
            }
            if let previous = seen[session] {
                violation("B7: two rows for one agent session (\(previous.id) \(previous.state), \(row.id) \(row.state))")
            }
            seen[session] = row
            guard let fact = known[session], askedOnce.contains(session) else { continue }
            guard fact.state != .question, fact.state != .approval else { continue }
            coverage?.b6 += 1
            let toldSecond = Date(timeIntervalSince1970: fact.at.timeIntervalSince1970.rounded(.down))
            if row.needsYou, row.since == nil || !(toldSecond < row.since!) {
                violation("B7: the row still says \(row.state) after the app was told \(fact.state) "
                    + "(row \(row.id), since \(row.since.map { "\(Int($0.timeIntervalSince(epoch)))s" } ?? "-"))")
            }
        }
    }
}
