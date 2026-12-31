import Foundation
import Inventory
import ShinModels
import XCTest
@testable import ShinRouting

/// Seeded random snapshot + tap sequences (NR-40 done criterion 3; port of tap_routing_invariants_test D1-D6).
/// Asserts after every step: never two tabs for one pane (D13); every delivered tap is applied at most once, and
/// every kept tap exactly once when the app becomes ready; every destination is reachable in the snapshot or is a
/// typed fallback; only a host answer of "gone" adds the note (D4); an ignored tap moves nothing (D6); a tap on the
/// front tab changes no terminal (D2); a decision is a pure function of its inputs (D5).
final class RoutingPropertyTests: XCTestCase {
    static let sequences = 10_000
    static let steps = 40
    static let floor = 200

    func testTenThousandSeededSequencesKeepTheRoutingInvariants() {
        var coverage = Coverage()
        for seed in 0..<UInt64(Self.sequences) {
            var run = RoutingRun(seed: seed)
            if let failure = run.play(steps: Self.steps, coverage: &coverage) {
                XCTFail("seed \(seed): \(failure)\nreplay: RoutingRun(seed: \(seed)).play(steps: \(Self.steps))")
                return
            }
        }
        XCTAssertTrue(coverage.missing(floor: Self.floor).isEmpty, coverage.report)
        print("ROUTING_PROPERTY sequences=\(Self.sequences) \(coverage.report)")
    }

    func testATapSequenceIsAPureFunctionOfItsSeed() {
        var a = RoutingRun(seed: 7)
        var b = RoutingRun(seed: 7)
        var c = RoutingRun(seed: 8)
        var ignore = Coverage()
        _ = a.play(steps: Self.steps, coverage: &ignore)
        _ = b.play(steps: Self.steps, coverage: &ignore)
        _ = c.play(steps: Self.steps, coverage: &ignore)
        XCTAssertEqual(a.log, b.log)
        XCTAssertNotEqual(a.log, c.log)
    }

    func testListPickOfATmuxSessionReusesTheNotificationTabOnIt() throws {
        var book = TabBook()
        let routed = RemoteSessionTarget(manager: .tmux, name: "s0", notificationEvent: "e1",
                                         notificationBinary: TapFixtures.binaryA)
        let tab = try book.openTmux(host: "h", target: routed)
        let pick = decideListPick(hostId: "h", target: RemoteSessionTarget(manager: .tmux, name: "s0"),
                                  tabs: book.routeTabs)
        XCTAssertEqual(pick.tabId, tab)
        let other = RemoteSessionTarget(manager: .hc, name: "t1", hcCoreId: "c", hcCreatedMs: 1, hcPid: 9)
        let replaced = RemoteSessionTarget(manager: .hc, name: "t1", hcCoreId: "c", hcCreatedMs: 2, hcPid: 9)
        let first = try book.openRemote(host: "h", target: other)
        XCTAssertEqual(decideListPick(hostId: "h", target: other, tabs: book.routeTabs).tabId, first)
        XCTAssertEqual(decideListPick(hostId: "h", target: replaced, tabs: book.routeTabs).kind, .attach,
                       "a replaced terminal on the same address is another pane")
    }
}

struct Coverage {
    var reuse = 0, attach = 0, gone = 0, unreachable = 0, ignored = 0, front = 0, kept = 0, duplicate = 0
    var superseded = 0, opened = 0, reusedOnOpen = 0, pick = 0, noRoute = 0

    func missing(floor: Int) -> [String] {
        [("reuse", reuse), ("attach", attach), ("gone", gone), ("unreachable", unreachable), ("ignored", ignored),
         ("front", front), ("kept", kept), ("duplicate", duplicate), ("superseded", superseded),
         ("reusedOnOpen", reusedOnOpen), ("pick", pick), ("noRoute", noRoute)]
            .filter { $0.1 < floor }.map(\.0)
    }

    var report: String {
        "reuse=\(reuse) attach=\(attach) gone=\(gone) unreachable=\(unreachable) ignored=\(ignored) "
            + "front=\(front) kept=\(kept) duplicate=\(duplicate) superseded=\(superseded) opened=\(opened) "
            + "reusedOnOpen=\(reusedOnOpen) pick=\(pick) noRoute=\(noRoute)"
    }
}

/// SplitMix64: deterministic across machines.
struct SeededRandom {
    var state: UInt64
    init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }
    mutating func next() -> UInt64 {
        state = state &+ 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func int(_ bound: Int) -> Int { Int(next() % UInt64(bound)) }
    mutating func pick<T>(_ values: [T]) -> T { values[int(values.count)] }
    mutating func chance(_ percent: Int) -> Bool { int(100) < percent }
}

/// One seeded sequence over two hosts (a third is never paired), tmux sessions, hc terminals and a Rex block.
struct RoutingRun {
    static let hosts = ["h0", "h1"]
    static let tmux = ["s0", "s1"]
    static let hc = ["t1", "t2"]
    static let rexBlock = "block:01a21754-37a9-79c4-b09f-30768f8bed90"

    enum Lane: CaseIterable { case routedPush, liveActivityRouted, liveActivityUnrouted, privateUnrouted, plaintext, row }
    enum Answer: CaseIterable { case alive, gone, unreachable }

    var random: SeededRandom
    var servers: Set<String> = Set(hosts)
    var book = TabBook()
    var gate = PendingTapGate()
    var phase: AppPhase = .ready
    var binary = String(repeating: "a", count: 64)
    var event = 0
    var tokens = 0
    /// Token -> what the sequence knows about it.
    var received: [String: Lane] = [:]
    var applied: [String: Int] = [:]
    /// Host answers decided when a tap is delivered (the host's state at that moment).
    var answers: [String: Answer] = [:]
    var routes: [String: AgentRouteContext] = [:]
    var log: [String] = []

    init(seed: UInt64) { random = SeededRandom(seed: seed) }

    mutating func play(steps: Int, coverage: inout Coverage) -> String? {
        for index in 0..<steps {
            if let failure = step(&coverage) { return "step \(index): \(failure)\nlog: \(log.suffix(8))" }
        }
        phase = .ready
        if let item = gate.phaseChanged(.ready), let failure = apply(item, &coverage) { return "flush: \(failure)" }
        for (token, count) in applied where count > 1 { return "token \(token) applied \(count) times" }
        let superseded = Set(gate.superseded)
        for token in received.keys where applied[token] == nil && !superseded.contains(token) {
            return "token \(token) was never applied nor superseded"
        }
        for token in superseded where applied[token] != nil { return "superseded token \(token) was applied" }
        coverage.superseded += superseded.count
        return nil
    }

    private mutating func step(_ coverage: inout Coverage) -> String? {
        switch random.int(20) {
        case 0...9: return deliver(&coverage)
        case 10, 11:
            phase = random.pick(AppPhase.allCases)
            log.append("phase \(phase)")
            if let item = gate.phaseChanged(phase) { return apply(item, &coverage) }
        case 12, 13:
            guard let tab = book.tabs.randomElement(using: &random) else { return nil }
            book.markConnected(tab.id)
            log.append("connect \(tab.id)")
        case 14, 15:
            guard let tab = book.tabs.randomElement(using: &random) else { return nil }
            book.markDropped(tab.id)
            log.append("drop \(tab.id)")
        case 16:
            binary = String(repeating: random.pick(["a", "b", "c"]), count: 64)
            log.append("hook update")
        case 17:
            let host = random.pick(Self.hosts)
            if servers.contains(host) { servers.remove(host) } else { servers.insert(host) }
            log.append("toggle host \(host)")
        default:
            return listPick(&coverage)
        }
        return checkD13()
    }

    private func checkD13() -> String? {
        let several = book.panesWithSeveralTabs
        return several.isEmpty ? nil : "D13: several tabs on \(several)"
    }

    private mutating func deliver(_ coverage: inout Coverage) -> String? {
        let token: String
        if random.chance(10), let again = received.keys.sorted().randomElement(using: &random) {
            token = again
            coverage.duplicate += 1
        } else {
            tokens += 1
            token = "d\(tokens)"
        }
        let lane = received[token] ?? random.pick(Lane.allCases)
        let host = random.chance(8) ? "h9" : random.pick(Self.hosts)
        if received[token] == nil {
            received[token] = lane
            answers[token] = random.pick(Answer.allCases)
            event += 1
            routes[token] = makeRoute()
        }
        let tap = makeTap(lane: lane, host: host, token: token)
        log.append("tap \(token) \(lane) \(host) \(phase)")
        if let item = gate.receive(token: token, tap: tap, phase: phase) { return apply(item, &coverage) }
        if phase != .ready, applied[token] == nil { coverage.kept += 1 }
        return nil
    }

    private mutating func makeRoute() -> AgentRouteContext {
        let ev = "e\(event)"
        switch random.int(5) {
        case 0, 1: return AgentRouteContext(session: random.pick(Self.tmux), thread: ev, route: ev, binary: binary,
                                            multiplexer: "tmux")
        case 2, 3: return AgentRouteContext(session: "default", thread: ev, route: ev, binary: binary,
                                            multiplexer: "hc", window: random.pick(Self.hc))
        default: return AgentRouteContext(session: "demo", thread: ev, route: ev, binary: binary, multiplexer: "rex",
                                          window: Self.rexBlock)
        }
    }

    private func makeTap(lane: Lane, host: String, token: String) -> PushTap {
        let route = routes[token]!
        switch lane {
        case .routedPush, .row:
            return PushTap(hostId: host, eventId: route.route, status: "attention", context: route)
        case .liveActivityRouted:
            return PushTap(hostId: host, eventId: route.route, status: "attention", liveActivity: true,
                           route: RouteEnvelope(epk: TapFixtures.epk, n: TapFixtures.nonce, ct: TapFixtures.ct),
                           hostRef: TapFixtures.hostRef)
        case .liveActivityUnrouted:
            return PushTap(hostId: host, eventId: PushTap.noEventId, status: "attention", liveActivity: true)
        case .privateUnrouted:
            return PushTap(hostId: host, eventId: route.route, status: "attention", hostRef: TapFixtures.hostRef)
        case .plaintext:
            return PushTap(hostId: host, eventId: route.route, status: "completed", project: "Shinphony")
        }
    }

    private func snapshot() -> RoutingSnapshot {
        RoutingSnapshot(servers: servers, tabs: book.routeTabs, frontTabId: book.activeTabId)
    }

    private mutating func apply(_ item: PendingTap, _ coverage: inout Coverage) -> String? {
        applied[item.token, default: 0] += 1
        if applied[item.token]! > 1 { return "token \(item.token) applied twice" }
        if phase != .ready { return "token \(item.token) applied while \(gate.phase)" }
        let tap = item.tap
        let lane = received[item.token]!
        let plan: TapPlan? = lane == .liveActivityRouted ? .open(routes[item.token]!)
            : (tap.isPrivate ? .list() : nil)
        let snap = snapshot()
        let decided = decide(tap, plan: plan, in: snap)
        if decided != decide(tap, plan: plan, in: snap) { return "D5: the decision is not a pure function" }
        let before = book
        if let failure = reachable(decided, tap: tap, snapshot: snap) { return failure }
        let frontBefore = book.activeTabId
        switch decided {
        case let .home(reason):
            if reason == .hostRemoved {
                coverage.ignored += 1
                if book != before { return "D6: an ignored tap moved" }
            } else {
                coverage.noRoute += 1
            }
        case let .reuseTab(_, id, _):
            coverage.reuse += 1
            if id == frontBefore { coverage.front += 1 }
            let targets = book.tabs.map(\.remoteTarget)
            book.focus(id)
            if book.tabs.map(\.remoteTarget) != targets { return "D2: bringing a tab forward changed a terminal" }
        case .serverList:
            if decided.note != nil { return "D4: a list nobody asked claims the session is gone" }
        case let .attach(spec):
            coverage.attach += 1
            if let failure = open(spec, token: item.token, tap: tap, plan: plan, coverage: &coverage) { return failure }
        }
        return checkD13()
    }

    private mutating func open(_ spec: AttachSpec, token: String, tap: PushTap, plan: TapPlan?,
                               coverage: inout Coverage) -> String? {
        switch answers[token]! {
        case .gone:
            let gone = decide(tap, plan: plan, in: snapshot(), sessionAlive: false)
            coverage.gone += 1
            if gone.note != taskSessionGone || gone.unreachable { return "D4: a host answer of gone needs the line" }
        case .unreachable:
            let away = decide(tap, plan: plan, in: snapshot(), sessionAlive: false, unreachable: true)
            coverage.unreachable += 1
            if away.note != nil || !away.unreachable { return "D4: an unreachable host claims nothing" }
        case .alive:
            let tabsBefore = book.tabs.count
            do {
                let target = spec.target
                let id: String
                switch target.manager {
                case .tmux: id = try book.openTmux(host: spec.hostId, target: target)
                case .hc:
                    let resolved = random.chance(60) ? identity(target.name, hint: target) : nil
                    id = try book.openHc(host: spec.hostId, hint: target, resolved: resolved)
                default: id = try book.openRemote(host: spec.hostId, target: target)
                }
                coverage.opened += 1
                if book.tabs.count == tabsBefore { coverage.reusedOnOpen += 1 }
                if random.chance(50) { book.markConnected(id) }
            } catch {
                return "open threw \(error) for \(spec.target)"
            }
        }
        return nil
    }

    /// The hc terminal's own identity: fixed per address, so one address is one pane.
    private func identity(_ address: String, hint: RemoteSessionTarget) -> RemoteSessionTarget {
        RemoteSessionTarget(manager: .hc, name: address, notificationEvent: hint.notificationEvent,
                            notificationBinary: hint.notificationBinary, hcCoreId: "core-\(address)",
                            hcCreatedMs: 100, hcPid: 42)
    }

    private mutating func listPick(_ coverage: inout Coverage) -> String? {
        let host = random.pick(Self.hosts)
        guard servers.contains(host) else { return nil }
        let target: RemoteSessionTarget
        switch random.int(3) {
        case 0: target = RemoteSessionTarget(manager: .tmux, name: random.pick(Self.tmux))
        case 1:
            let address = random.pick(Self.hc)
            target = RemoteSessionTarget(manager: .hc, name: address, hcCoreId: "core-\(address)", hcCreatedMs: 100,
                                         hcPid: 42)
        default:
            target = RemoteSessionTarget(manager: .rex, name: Self.rexBlock,
                                         rexInstanceId: "c3eb79e4-a357-407e-8d31-522a272eb27e",
                                         rexSessionId: "session:01a21754-37a7-754f-8ab2-7e336da4a309",
                                         rexSocket: "/tmp/rex.sock")
        }
        coverage.pick += 1
        let decided = decideListPick(hostId: host, target: target, tabs: book.routeTabs)
        log.append("pick \(host) \(target.name) -> \(decided.kind)")
        switch decided {
        case let .reuseTab(_, id, _):
            guard book.tab(id) != nil else { return "pick reused a tab that does not exist" }
            book.focus(id)
        case let .attach(spec):
            do { _ = try book.openRemote(host: host, target: spec.target) } catch { return "pick threw \(error)" }
        default: return "a pick decided \(decided)"
        }
        return checkD13()
    }

    /// Every destination is reachable in the snapshot or is a typed fallback.
    private func reachable(_ destination: RouteDestination, tap: PushTap, snapshot: RoutingSnapshot) -> String? {
        let known = snapshot.servers.contains(tap.hostId)
        switch destination {
        case let .reuseTab(host, id, _):
            guard let tab = snapshot.tabs.first(where: { $0.id == id }), tab.hostId == host, tab.connected, known else {
                return "reuseTab \(id) is not a connected tab of \(host)"
            }
        case let .attach(spec):
            guard known, spec.hostId == tap.hostId, spec.target.isValid else { return "attach to \(spec) unreachable" }
        case let .serverList(list):
            guard known, list.hostId == tap.hostId else { return "a list for an unknown host" }
        case let .home(reason):
            switch reason {
            case .hostRemoved: if known { return "a known host was ignored" }
            case .noRoute: if !known || tap.liveActivity || tap.isPrivate || tap.context != nil {
                return "home(noRoute) for a tap that names a way"
            }
            default: return "unexpected home reason \(reason)"
            }
        }
        return nil
    }
}

extension Array {
    func randomElement(using random: inout SeededRandom) -> Element? {
        isEmpty ? nil : self[random.int(count)]
    }
}
