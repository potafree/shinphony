import CryptoKit
import Foundation
import Inventory
import ShinRouting
@testable import AppWiring

// Trace bundle loader (fixtures/replay, the Hook's bundles and
// the app's own; and the generated corpora in replay/gen) turned into a pipeline sequence and played through the
// phone. The checked expect keys are `rows`, `kinds`, `taps` and `shown`; every other key is counted as skipped with
// the native piece that owns it (`ReplayBundle.skippedKeys`).

struct ReplayBundle: @unchecked Sendable {
    let json: [String: Any]
    let file: String

    /// Expect keys this harness checks.
    static let checkedKeys: Set<String> = ["rows", "kinds", "taps", "shown"]
    /// Expect keys this harness does not check: the native owner, and the Swift test that covers it ("" = none yet).
    static let skippedKeys: [String: (owner: String, covered: String)] = [
        "liveActivity": ("relay F2 rule (Worker; ShinNotify LiveActivity facts)", ""),
        "retired": ("relay pairing retirement (Worker; Pairing)", ""),
        "resolved": ("Hook reference model's resolved facts (Hook repo)", ""),
        "relay": ("relay delivery model (Worker)", ""),
        "pushes": ("Hook push expectations (Hook repo)", ""),
        "rules": ("bundle metadata (which invariants the Hook checked)", "n/a"),
        "fixed": ("bundle metadata (the fix it pins)", "n/a"),
        "appTrace": ("ShinTrace app records (NR-98)", ""),
        "never": ("ShinTrace app records (NR-98)", ""),
        "tabs": ("Sessions/TabBook (D13 one tab per pane)", "TabReuseTests; the harness checks D13 after every tap"),
    ]
    /// Sub-keys of `expect.taps` not checked here.
    static let skippedTapKeys: [String: (owner: String, covered: String)] = [
        "revoke": ("relay revocation of a host a tap names that the phone does not have (F1a; ShinPairing)",
                   "partly: RelayRevocationTests covers a removed computer, not an unknown-host tap"),
    ]

    /// Dart `traceEventId('activity')`: the trace's id of a Live Activity tap that named no event.
    static let idleActivityEvent: String = {
        let digest = SHA256.hash(data: Data("\u{0}activity".utf8)).map { String(format: "%02x", $0) }.joined()
        return "in-" + digest.prefix(16)
    }()

    var name: String { json["name"] as? String ?? file }
    var isGen: Bool { json["seed"] != nil }
    var expect: [String: Any]? { json["expect"] as? [String: Any] }
    var world: [String: Any]? { json["world"] as? [String: Any] }
    var hook: [[String: Any]] { json["hook"] as? [[String: Any]] ?? [] }
    var appRecords: [[String: Any]] { json["app"] as? [[String: Any]] ?? [] }
    var sealed: Bool { (json["pairing"] as? String ?? "private") != "plain" }
    var appHosts: [String] { (world?["app"] as? [String: Any])?["hosts"] as? [String] ?? [] }
    var pairings: [(host: String, pairing: String)] {
        (world?["pairings"] as? [[String: Any]] ?? []).compactMap { item in
            guard let host = item["host"] as? String else { return nil }
            return (host, item["pairing"] as? String ?? "plain")
        }
    }

    func hostFor(_ hash: String?) -> String {
        guard let hash, !appHosts.isEmpty, !appHosts.contains(hash) else { return pipelineHost }
        return "stale-\(hash)"
    }

    func privateOf(_ hash: String?) -> Bool? {
        guard let hash, !hash.isEmpty, let pairing = pairings.first(where: { $0.host == hash }) else { return nil }
        return pairing.pairing != "plain"
    }

    /// The pushes that reached the phone, in order: one per event (its first accepted delivery).
    let pushes: [(at: Date, push: ReplayPush)]
    let accepted: Set<String>
    /// When each event happened (`data.at` of its delivery).
    let eventTimes: [String: Date]

    init(_ json: [String: Any], file: String) {
        self.json = json
        self.file = file
        var first: [String: [String: Any]] = [:]
        var order: [String] = []
        for record in json["hook"] as? [[String: Any]] ?? [] {
            guard record["layer"] as? String == "hook", record["step"] as? String == "deliver",
                  record["outcome"] as? String != "skip", let data = record["data"] as? [String: Any],
                  let push = data["push"] as? [String: Any] else { continue }
            let event = push["eventId"] as? String ?? ""
            let held = first[event]
            if held == nil { order.append(event) }
            func mine(_ r: [String: Any]) -> Bool { r["outcome"] as? String == "ok" }
            if held == nil || (!mine(held!) && mine(record)) { first[event] = record }
        }
        let gen = json["seed"] != nil
        var out: [(Int, Date, ReplayPush)] = []
        var accepted: Set<String> = []
        var eventTimes: [String: Date] = [:]
        for (index, event) in order.enumerated() {
            let record = first[event]!
            let data = record["data"] as! [String: Any]
            let push = ReplayPush(data["push"] as! [String: Any])
            let stamp = ReplayFixtures.date(record["at"]) ?? pipelineEpoch
            let eventTime = (data["at"] as? Int).map { Date(timeIntervalSince1970: Double($0) / 1000) }
            if let eventTime { eventTimes[push.eventId] = eventTime }
            let ok = record["outcome"] as? String == "ok"
            if !gen && !ok { continue }
            if ok { accepted.insert(push.eventId); out.append((index, stamp, push)) }
            else { out.append((index, eventTime ?? stamp, push)) }
        }
        out.sort { $0.1 != $1.1 ? $0.1 < $1.1 : $0.0 < $1.0 }
        pushes = out.map { ($0.1, $0.2) }
        self.accepted = accepted
        self.eventTimes = eventTimes
    }

    /// A pane a set of pushes names: hc by window, tmux by session.
    static func paneKey(_ pushes: [ReplayPush]) -> String? {
        for push in pushes {
            guard let route = push.route ?? push.liveActivityRoute else { continue }
            switch route["multiplexer"] as? String {
            case "hc": return "hc:\(route["window"] as? String ?? "")"
            case "tmux": return "tmux:\(route["session"] as? String ?? "")"
            default: return nil
            }
        }
        return nil
    }

    var sealedOnly: Bool { pushes.contains { $0.push.rexPaneKey != nil } }

    func scenarioOf(_ push: ReplayPush) -> String { isGen ? "\(name)/\(push.session ?? "")" : name }

    /// One scenario for the bundle, or one per agent session in a generated bundle.
    var scenarios: [String: ReplayScenario] {
        var groups: [String: [(at: Date, push: ReplayPush)]] = [:]
        var names: [String] = []
        for entry in pushes {
            let key = scenarioOf(entry.push)
            if groups[key] == nil { names.append(key) }
            groups[key, default: []].append(entry)
        }
        var out: [String: ReplayScenario] = [:]
        for key in names {
            let entries = groups[key]!
            let pane = Self.paneKey(entries.map(\.push))
            var scenario: [String: Any] = [
                "scenario": key,
                "agent": entries.compactMap { $0.push.details["agent"] as? String }.first ?? "claude",
                "mux": pane.map { String($0.prefix { $0 != ":" }) } ?? "none",
                "steps": entries.map { ["at": ReplayFixtures.iso.string(from: $0.at), "hook": $0.push.category,
                                        "pushes": [$0.push.raw]] as [String: Any] },
            ]
            if let pane { scenario["pane"] = pane }
            out[key] = ReplayScenario(scenario)
        }
        return out
    }

    /// The host's panes: a generated bundle's own hc terminals, else the pipeline world.
    var worldPanes: Set<String> {
        var panes: Set<String> = isGen ? [] : pipelineWorldPanes
        if isGen {
            for terminal in ((world?["hc"] as? [String: Any])?["terminals"] as? [[String: Any]] ?? []) {
                if let address = terminal["address"] as? String { panes.insert("hc:\(address)") }
            }
        }
        for entry in pushes { if let key = entry.push.rexPaneKey { panes.insert(key) } }
        return panes
    }

    var epoch: Date {
        let window = json["window"] as? [String: Any]
        var candidates = [ReplayFixtures.date(window?["from"]) ?? pushes.first?.at ?? pipelineEpoch]
        if let first = pushes.first?.at { candidates.append(first) }
        if let app = appRecords.first.flatMap({ ReplayFixtures.date($0["at"]) }) { candidates.append(app) }
        return Date(timeIntervalSince1970: candidates.min()!.timeIntervalSince1970.rounded(.down))
    }

    /// `expect.taps` entries that name a push (a Hook bundle: tapped after the last push).
    var pushTaps: [(push: Int, mux: String?, window: String?)] {
        (expect?["taps"] as? [[String: Any]] ?? []).compactMap { tap in
            guard let push = tap["push"] as? Int else { return nil }
            let pane = tap["pane"] as? [String: Any]
            return (push, pane?["multiplexer"] as? String, pane?["window"] as? String)
        }
    }

    // MARK: the timeline

    func sequence(liveActivity: Bool, sealed: Bool) -> PSequence {
        var timed: [(Date, Int, [PStep])] = []
        var perScenario: [String: Int] = [:]
        for (index, entry) in pushes.enumerated() {
            let name = scenarioOf(entry.push)
            let step = perScenario[name, default: -1] + 1
            perScenario[name] = step
            if !isGen || accepted.contains(entry.push.eventId) {
                timed.append((entry.at, index, [.hook(name, step)]))
            }
        }
        if isGen {
            var byEvent: [String: ReplayPush] = [:]
            for entry in pushes { byEvent[entry.push.eventId] = entry.push }
            var invByTap: [Int: [String: Any]] = [:]
            var tapReadInv: [Int: [String: Any]] = [:]
            var lastInventory: [String: Any]?
            var scheduled = 0
            let steps = json["steps"] as? [[String: Any]] ?? []
            let explicitReads = steps.contains { $0["read"] != nil }
            for st in steps {
                guard let inv = st["inventory"] as? [String: Any] else { continue }
                let read = st["read"] as? String
                let at = ReplayFixtures.date(st["at"]) ?? epoch
                if let tap = st["tap"] as? Int, read == "tap" {
                    tapReadInv[tap] = inv
                } else if let tap = st["tap"] as? Int, !explicitReads || read == "row" {
                    invByTap[tap] = inv
                }
                if read == "scheduled" {
                    timed.append((at, 1 << 19, [.inventory(inv, "scheduled \(scheduled)")]))
                    scheduled += 1
                }
                if !explicitReads { lastInventory = inv }
                if !explicitReads, let input = st["input"] as? Int, st["kinds"] != nil || st["live"] != nil {
                    timed.append((at, 1 << 19, [.inventory(inv, "input \(input)")]))
                }
            }
            for (tapIndex, tap) in (json["taps"] as? [[String: Any]] ?? []).enumerated() {
                let event = tap["event"] as? String ?? ""
                let at = ReplayFixtures.date(tap["at"]) ?? epoch
                let order = (1 << 20) + tapIndex * 4
                let host = tap["host"] as? String
                let hostId = host == nil || host!.isEmpty ? nil : hostFor(host)
                guard let push = byEvent[event] else {
                    timed.append((at, order, [.tapEvent(index: tapIndex, event: event, live: false, hostId: nil, sealed: nil)]))
                    continue
                }
                var steps: [PStep] = []
                switch tap["source"] as? String {
                case "row" where hostFor(host) != pipelineHost:
                    steps = [.noTap(index: tapIndex)]
                case "row":
                    if let inv = invByTap[tapIndex] { steps.append(.inventory(inv, "tap \(tapIndex)")) }
                    else if !explicitReads { steps.append(.read) }
                    steps.append(.tapRowAt(scenarioOf(push), index: tapIndex))
                case "live_activity":
                    steps = [.tapEvent(index: tapIndex, event: event, live: true, hostId: hostId, sealed: privateOf(host))]
                default:
                    steps = [.tapEvent(index: tapIndex, event: event, live: false, hostId: hostId, sealed: privateOf(host))]
                }
                if let inv = tapReadInv[tapIndex] { steps.append(.inventory(inv, "tap \(tapIndex)")) }
                timed.append((at, order, steps))
            }
            timed.sort { ($0.0, $0.1) < ($1.0, $1.1) }
            let end = timed.last?.0 ?? epoch
            var out: [PStep] = []
            for (at, _, steps) in timed { out.append(.advanceTo(at)); out += steps }
            out.append(.advanceTo(end.addingTimeInterval(1)))
            out.append(lastInventory.map { .inventory($0, "last") } ?? .read)
            out.append(.advance(1))
            return PSequence(name: name, steps: out, sealed: sealed)
        }
        if !appRecords.isEmpty {
            for (index, record) in appRecords.enumerated() where record["step"] as? String == "tap"
                || record["step"] as? String == "row" || record["step"] as? String == "connect" {
                let event = record["event"] as? String ?? ""
                let at = ReplayFixtures.date(record["at"]) ?? epoch
                let push = appRecords[(index + 1)...].first {
                    $0["step"] as? String == "push" && $0["event"] as? String == event
                }?["data"] as? [String: Any]
                let (host, sealedTap) = tapSource(push ?? [:])
                switch record["reason"] as? String {
                case "tap.notification":
                    timed.append((at, 1 << 20, [.tapEvent(index: nil, event: event, live: false, hostId: host, sealed: sealedTap)]))
                case "tap.live_activity" where event == Self.idleActivityEvent:
                    timed.append((at, 1 << 20, [.tapEvent(index: nil, event: PushTap.noEventId, live: true, hostId: host,
                                                          sealed: sealedTap)]))
                case "tap.live_activity":
                    timed.append((at, 1 << 20, [.tapEvent(index: nil, event: event, live: true, hostId: host, sealed: sealedTap)]))
                case "tap.row":
                    timed.append((at, 1 << 20, [.tapRow(name)]))
                case "row.read":
                    timed.append((at, 1 << 20, [.read]))
                case "connect.target_dropped":
                    let data = record["data"] as? [String: Any]
                    if data?["mux"] as? String == "hc", let address = data?["address"] as? String {
                        timed.append((at, 1 << 20, [.openPane("hc:\(address)")]))
                    }
                default: break
                }
            }
        } else {
            let last = pushes.last?.at ?? epoch
            for (index, tap) in pushTaps.enumerated() where tap.push < pushes.count {
                timed.append((last.addingTimeInterval(TimeInterval(2 + index)), 1 << 20,
                              [.tapEvent(index: nil, event: pushes[tap.push].push.eventId, live: liveActivity, hostId: nil,
                                         sealed: nil)]))
            }
        }
        timed.sort { ($0.0, $0.1) < ($1.0, $1.1) }
        var out: [PStep] = []
        for (at, _, steps) in timed { out.append(.advanceTo(at)); out += steps }
        out.append(.advance(1))
        return PSequence(name: name, steps: out, sealed: sealed)
    }

    /// Port of Dart `tapSource`: the host and pairing kind one app tap came over. An older export says only whether
    /// it was private; a kind the phone's own pairing does not have means another pairing's (unknown) host.
    func tapSource(_ data: [String: Any]) -> (host: String?, sealed: Bool?) {
        let sealed = data["private"] as? Bool
        if let hash = data["host"] as? String { return (hostFor(hash), sealed) }
        guard let own = pairings.first(where: { appHosts.contains($0.host) }), let sealed,
              (own.pairing != "plain") != sealed else { return (nil, sealed) }
        let other = pairings.first { !appHosts.contains($0.host) && ($0.pairing != "plain") == sealed }
        return (other.map { hostFor($0.host) }, sealed)
    }

    // MARK: play and check

    struct Result {
        var failures: [String]
        var checked: [String: Int] = [:]
        var skipped: [String: Int] = [:]
        var run: PipelineRun
    }

    func play(liveActivity: Bool = true, sealed: Bool? = nil, trace: Bool = false) async -> Result {
        let scenarios = self.scenarios
        let run = PipelineRun(sequence(liveActivity: liveActivity, sealed: sealed ?? self.sealed), scenarios)
        run.trace = trace
        run.world = worldPanes
        run.epoch = epoch
        run.eventTimes = eventTimes
        for entry in pushes { run.bundlePushes[entry.push.eventId] = (entry.push, scenarios[scenarioOf(entry.push)]!) }
        let violations = await run.play()
        // A generated bundle holds the Hook to D11 on the Hook side (the Go model), not here.
        var result = Result(failures: violations.filter { !isGen || !$0.contains("D11:") }, run: run)
        for key in (expect ?? [:]).keys.sorted() {
            if Self.checkedKeys.contains(key) { result.checked[key, default: 0] += 1 }
            else { result.skipped[key, default: 0] += 1 }
        }
        for tap in expect?["taps"] as? [[String: Any]] ?? [] {
            for key in tap.keys where Self.skippedTapKeys[key] != nil { result.skipped["taps.\(key)", default: 0] += 1 }
        }
        result.failures += checkRows(run) + checkKinds(run) + checkTaps(run) + checkTapsInOrder(run) + checkShown(run)
        return result
    }

    /// The sessions the phone can know at the end: the newest session per pane, and each tapped one with a pane.
    private func visibleSessions(_ run: PipelineRun) -> Set<String> {
        var newest: [String: (Date, String)] = [:]
        let scenarios = self.scenarios
        for entry in pushes {
            guard let pane = entry.push.rexPaneKey ?? scenarios[scenarioOf(entry.push)]?.paneKey,
                  let session = entry.push.session else { continue }
            if let previous = newest[pane], entry.at < previous.0 { continue }
            newest[pane] = (entry.at, session)
        }
        var out = Set(newest.values.map(\.1))
        for landing in run.landings where !landing.eventId.isEmpty && !landing.ignored {
            for entry in pushes where entry.push.eventId == landing.eventId
                && (entry.push.rexPaneKey ?? scenarios[scenarioOf(entry.push)]?.paneKey) != nil {
                if let session = entry.push.session { out.insert(session) }
            }
        }
        return out
    }

    /// `expect.rows`: one row per agent session (B7), with its state and title when named.
    private func checkRows(_ run: PipelineRun) -> [String] {
        guard let rows = expect?["rows"] as? [[String: Any]] else { return [] }
        let visible = visibleSessions(run)
        var out: [String] = []
        for want in rows {
            guard let session = want["session"] as? String else { continue }
            let matching = run.finalRows.filter { $0.agentSession == session }
            if isGen && matching.isEmpty && !visible.contains(session) { continue }
            guard matching.count == 1 else {
                out.append("expect.rows: \(matching.count) rows for session \(session) "
                    + "(\(matching.map { "\($0.id) \($0.state)" }.joined(separator: ", ")))")
                continue
            }
            if let state = want["state"] as? String, matching[0].state.rawValue != state {
                out.append("expect.rows: session \(session) shows \(matching[0].state), expected \(state)")
            }
            if let title = want["title"] as? String, matching[0].title != title {
                out.append("expect.rows: session \(session) is titled \"\(matching[0].title)\", expected \"\(title)\"")
            }
        }
        return out
    }

    /// `expect.kinds`: a pane the Hook names as an agent is never a shell row (F3).
    private func checkKinds(_ run: PipelineRun) -> [String] {
        guard let kinds = expect?["kinds"] as? [[String: Any]] else { return [] }
        var out: [String] = []
        for want in kinds where want["kind"] as? String == "agent" {
            let mux = want["multiplexer"] as? String
            let window = want["window"] as? String
            // Dart's list is the Agents list: a pane no agent has used shows no row there. Home lists every pane, so
            // only a row with agent evidence (its session, a hook state, an agent) counts.
            guard let row = run.finalRows.first(where: {
                $0.mux == mux && $0.window == window && ($0.agentSession != nil || $0.stateSource == .hook || $0.agent != nil)
            }) else { continue }
            if row.isShell { out.append("expect.kinds: \(mux ?? "-"):\(window ?? "-") is an agent, the list shows a shell") }
        }
        return out
    }

    /// `expect.taps` with `push`: the last tap on that push opened the pane.
    private func checkTaps(_ run: PipelineRun) -> [String] {
        guard !isGen else { return [] }
        var out: [String] = []
        for tap in pushTaps {
            guard tap.push < pushes.count else { out.append("expect.taps: push \(tap.push) is not in the bundle"); continue }
            let push = pushes[tap.push].push
            guard let landing = run.landings.last(where: { $0.eventId == push.eventId }) else {
                out.append("expect.taps: push \(tap.push) (\(push.category)) was never tapped")
                continue
            }
            let route = push.route ?? push.liveActivityRoute
            let wanted = tap.mux == "tmux" ? "tmux:\(route?["session"] as? String ?? tap.window ?? "")"
                : "\(tap.mux ?? ""):\(tap.window ?? "")"
            if landing.pane != wanted {
                out.append("expect.taps: the tap on push \(tap.push) (\(push.category)) should open \(wanted); it "
                    + (landing.listed ? "showed the session list" : "opened \(landing.pane ?? "nothing")"))
            }
        }
        return out
    }

    /// `expect.taps` with `tap`: the j-th tap of the timeline opened `pane`, showed `shown`, or was `ignored`.
    private func checkTapsInOrder(_ run: PipelineRun) -> [String] {
        let wants = (expect?["taps"] as? [[String: Any]] ?? []).filter { $0["tap"] is Int }
        guard !wants.isEmpty else { return [] }
        let tapList = json["taps"] as? [[String: Any]]
        var out: [String] = []
        let routeless: Set<String> = ["list", "tab_focused", "workspace", "auto_pick", "picker_choice"]
        for want in wants {
            let index = want["tap"] as! Int
            let landing: ReplayLanding? = isGen ? run.tapResults[index]
                : (index < run.landings.count ? run.landings[index] : nil)
            let isRowTap = isGen && index < (tapList?.count ?? 0) && tapList?[index]["source"] as? String == "row"
            if isRowTap && landing == nil && want["ignored"] as? Bool == true { continue }
            // A row tap on a host the phone does not list taps nothing.
            if isGen, index < (tapList?.count ?? 0), tapList?[index]["source"] as? String == "row",
               hostFor(tapList?[index]["host"] as? String) != pipelineHost, want["ignored"] as? Bool == true { continue }
            guard let landing else {
                out.append("expect.taps: tap \(index) never happened")
                continue
            }
            if let pane = want["pane"] as? [String: Any] {
                let key = "\(pane["multiplexer"] as? String ?? ""):\(pane["window"] as? String ?? "")"
                if landing.pane != key {
                    out.append("expect.taps: tap \(index) should open \(key); it "
                        + (landing.listed ? "showed the session list" : "opened \(landing.pane ?? "nothing")"))
                }
            }
            if let shown = want["shown"] as? String {
                let ok = shown == "list" && !isRowTap ? landing.shown.contains(where: routeless.contains)
                    : landing.shown.contains(shown)
                if !ok { out.append("expect.taps: tap \(index) showed \(landing.shown), expected \(shown)") }
            }
            // `row: false`: the tap names no event (a Live Activity the relay has not updated yet), so it makes
            // no Agents row (R4, TF 177).
            if want["row"] as? Bool == false, !isGen, landing.recorded {
                out.append("expect.taps: tap \(index) names no event; it recorded a row")
            }
            if want["ignored"] as? Bool == true, !landing.ignored {
                out.append("expect.taps: tap \(index) should be dropped; it opened \(landing.pane ?? "the list")")
            }
        }
        return out
    }

    /// `expect.shown` (an app bundle): what tap j showed.
    private func checkShown(_ run: PipelineRun) -> [String] {
        guard let shown = expect?["shown"] as? [[String: Any]] else { return [] }
        var out: [String] = []
        for want in shown {
            guard let index = want["tap"] as? Int, let code = want["shown"] as? String else { continue }
            guard index < run.landings.count else { out.append("expect.shown: tap \(index) never happened"); continue }
            if !run.landings[index].shown.contains(code) {
                out.append("expect.shown: tap \(index) showed \(run.landings[index].shown), expected \(code)")
            }
        }
        return out
    }
}
