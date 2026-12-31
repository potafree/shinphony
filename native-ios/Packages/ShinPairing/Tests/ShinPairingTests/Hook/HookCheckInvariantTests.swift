import Foundation
import ShinAuth
import XCTest
@testable import ShinPairing

/// hook_check_invariants_test.dart: the real `HookConnectionCheck` over a fake host, one connection per generated
/// event, compared with the rules E1–E5 (state_invariants_20261117 §E) after every connection. Seeds are fixed; a
/// failing seed is shrunk to the shortest sequence that still fails.
final class HookCheckInvariantTests: XCTestCase {
    static let sequences = 300
    static let eventsPerSequence = 30
    static let floor = 200

    enum RegistryShape: String { case usable, stale, absent, windows }

    struct Event: CustomStringConvertible {
        let hostId: String
        let registry: RegistryShape
        let sequence: Int
        let executable: String
        let installed: String?
        let updateFails: Bool
        let statusFails: Bool

        var description: String {
            "hook_check \(hostId) registry=\(registry) seq=\(sequence) exe=\(executable.prefix(4)) installed=\(installed?.prefix(4) ?? "none") "
                + "updateFails=\(updateFails) statusFails=\(statusFails)"
        }
    }

    /// SplitMix64: the same seed gives the same sequence on every machine.
    struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9e37_79b9_7f4a_7c15
            var z = state
            z = (z ^ (z >> 30)) &* 0xbf58_476d_1ce4_e5b9
            z = (z ^ (z >> 27)) &* 0x94d0_49bb_1331_11eb
            return z ^ (z >> 31)
        }
        mutating func int(_ bound: Int) -> Int { Int(next() % UInt64(bound)) }
    }

    static let hashC = hash64("c")

    static func generate(_ seed: Int, length: Int = eventsPerSequence) -> [Event] {
        var random = Seeded(state: UInt64(seed) &* 0x1000_0001 &+ 17)
        var hosts = ["h1", "h2", "h3"]
        var events: [Event] = []
        for _ in 0..<length {
            guard !hosts.isEmpty else { break }
            let host = hosts[random.int(hosts.count)]
            let roll = random.int(100)
            if roll < 85 {
                let registry: RegistryShape = switch random.int(100) {
                case ..<50: .usable
                case ..<65: .stale
                case ..<92: .absent
                default: .windows
                }
                let old = random.int(100) < 55
                let sequence = old ? HookInventory.minimumSequence - 1 - random.int(400) : HookInventory.minimumSequence + random.int(400)
                let executable = [oldHash, newHash, hashC][random.int(3)]
                let installed = [nil, oldHash, newHash, hashC][random.int(4)]
                events.append(Event(hostId: host, registry: registry, sequence: sequence, executable: executable, installed: installed,
                                    updateFails: random.int(7) == 0, statusFails: random.int(10) == 0))
            } else if roll < 90, hosts.count > 1 {
                hosts.removeAll { $0 == host }
            }
        }
        return events
    }

    struct Coverage {
        var e1quiet = 0, e1update = 0, e2running = 0, e3below = 0, e3current = 0, e4status = 0, e4update = 0, e5 = 0
        var discovered = 0, unasked = 0

        var missing: [String] {
            [("E1/quiet", e1quiet), ("E1/update", e1update), ("E2", e2running), ("E3/below", e3below), ("E3/current", e3current),
             ("E4/status", e4status), ("E4/update", e4update), ("E5", e5), ("E2/discovered", discovered), ("E1/unasked", unasked)]
                .filter { $0.1 < HookCheckInvariantTests.floor }.map(\.0)
        }
    }

    /// The model's host: what the rules expect from the facts alone.
    struct Expectation {
        let asked: Bool
        let statusReads: Int
        let updateAttempts: Int
        let binary: String?
        let sequence: Int?
        let updated: Bool
    }

    static func expectation(_ event: Event) -> Expectation {
        let usableRow = event.registry == .usable || event.registry == .stale
        let before = usableRow ? oldHash : event.installed
        if event.registry == .windows || before == nil {
            return Expectation(asked: false, statusReads: 0, updateAttempts: 0, binary: nil, sequence: nil, updated: false)
        }
        if event.statusFails {
            return Expectation(asked: true, statusReads: 1, updateAttempts: 0, binary: nil, sequence: nil, updated: false)
        }
        let old = event.sequence > 0 && event.sequence < HookInventory.minimumSequence
        if !old {
            return Expectation(asked: true, statusReads: 1, updateAttempts: 0, binary: event.executable, sequence: event.sequence, updated: false)
        }
        let applied = !event.updateFails
        return Expectation(asked: true, statusReads: 2, updateAttempts: 1, binary: applied ? newHash : event.executable,
                           sequence: applied ? HookInventory.minimumSequence : event.sequence, updated: applied)
    }

    struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    func hook(_ event: Event) -> FakeHook {
        FakeHook(sequence: event.sequence) { state in
            state.executable = event.executable
            state.installed = event.installed
            state.statusExit = event.statusFails ? 1 : 0
            state.updateExit = event.updateFails ? 1 : 0
        }
    }

    func registry(_ event: Event) -> MemoryHookRegistry {
        switch event.registry {
        case .usable, .stale: return MemoryHookRegistry([event.hostId: HookRegistryRow(binary: oldHash, profile: "profile-1")])
        case .absent: return MemoryHookRegistry()
        case .windows: return MemoryHookRegistry([event.hostId: HookRegistryRow(binary: oldHash, profile: "profile-1", platform: "windows")])
        }
    }

    /// One connection and its rules. Returns the failure text, or nil.
    func connect(_ event: Event, at: String, coverage: inout Coverage) async -> String? {
        let hook = self.hook(event)
        let board = HookUpdateBoard()
        let expected = Self.expectation(event)
        let updating = LockedList()
        let check = HookConnectionCheck(hostId: event.hostId, shell: hook, registry: registry(event), board: board,
                                        onUpdating: { updating.append($0 ? "true" : "false") })
        if expected.updateAttempts == 1 { await hook.holdUpdate() }
        // E5: the real connection path runs the check where a key use may never prompt.
        let running = Task { await UnlockScope.windowOnly { (UnlockScope.run, await check.run()) } }
        if expected.updateAttempts == 1 {
            // The board and the row's callback are set one after the other; wait for both, then compare.
            guard await eventually({ await board.updating.contains(event.hostId) && !updating.items.isEmpty }) else {
                return "\(at) E3: an install is running but nothing says so"
            }
            if updating.items != ["true"] { return "\(at) E3: the row did not start with the install" }
            await hook.releaseUpdate()
        }
        let (flow, state) = await running.value
        if flow != nil { return "\(at) E5: the check started a flow of its own" }
        if await board.updating.contains(event.hostId) { return "\(at) E3: still Updating Hook… after the check" }
        if expected.updateAttempts == 1, updating.items != ["true", "false"] { return "\(at) E3: the row did not stop with the install" }
        if hook.count("status") != expected.statusReads { return "\(at) E1: status reads \(hook.count("status")) != \(expected.statusReads)" }
        if hook.count("check-update --min-sequence") != expected.updateAttempts { return "\(at) E1/E3: update attempts" }
        if (state == nil) != (expected.binary == nil) { return "\(at) E4: the check said something about a host that failed" }
        if (state?.updated ?? false) != expected.updated { return "\(at) E4: updated=\(String(describing: state?.updated))" }
        if let state {
            let host = hook.with { ($0.executable, $0.sequence) }
            if state.binary != host.0 || state.sequence != host.1 { return "\(at) E2: reports a Hook the host does not run" }
            if state.binary != expected.binary { return "\(at) E2: binary" }
            coverage.e2running += 1
            let commands = hook.commands.count
            let again = await check.inspect()
            if again == nil { return "\(at) E1: second read lost the state" }
            if state.updated { _ = await check.updateIfOld(state) }
            if hook.commands.count != commands { return "\(at) E1: a second read went to the host again" }
        }
        if !expected.asked {
            coverage.unasked += 1
            if hook.commands.contains(where: { !$0.contains("ls -1t") }) { return "\(at) E1: a host was asked anyway" }
        } else if event.registry == .absent, event.installed != nil {
            coverage.discovered += 1
        }
        if expected.updateAttempts == 0 {
            coverage.e1quiet += 1
            if expected.asked, expected.binary != nil { coverage.e3current += 1 }
        } else {
            coverage.e1update += 1
            coverage.e3below += 1
        }
        if event.statusFails { coverage.e4status += 1 }
        if event.updateFails { coverage.e4update += 1 }
        coverage.e5 += 1
        return nil
    }

    func failure(of events: [Event], seed: Int, coverage: inout Coverage) async -> String? {
        for (index, event) in events.enumerated() {
            if let failure = await connect(event, at: "seed \(seed) step \(index) (\(event))", coverage: &coverage) { return failure }
        }
        return nil
    }

    func shrink(_ events: [Event], seed: Int) async -> [Event] {
        var best = events
        for length in 1..<max(best.count, 1) {
            var scratch = Coverage()
            if await failure(of: Array(best.prefix(length)), seed: seed, coverage: &scratch) != nil {
                best = Array(best.prefix(length))
                break
            }
        }
        var changed = true
        while changed, best.count > 1 {
            changed = false
            for index in best.indices {
                var candidate = best
                candidate.remove(at: index)
                var scratch = Coverage()
                if await failure(of: candidate, seed: seed, coverage: &scratch) != nil {
                    best = candidate
                    changed = true
                    break
                }
            }
        }
        return best
    }

    func testE1E5SeededConnectionsFollowTheRules() async {
        var coverage = Coverage()
        for seed in 0..<Self.sequences {
            let events = Self.generate(seed)
            if let failure = await failure(of: events, seed: seed, coverage: &coverage) {
                let shrunk = await shrink(events, seed: seed)
                return XCTFail("\(shrunk.map(\.description).joined(separator: "\n"))\n\(failure)")
            }
        }
        XCTAssertTrue(coverage.missing.isEmpty, "rules below \(Self.floor) cases: \(coverage.missing) \(coverage)")
    }

    func testE2E4RegressionAnUpdateReportsTheReleaseTheHostRuns() async {
        for refused in [false, true] {
            let event = Event(hostId: "h1", registry: .stale, sequence: 2_026_111_001, executable: oldHash, installed: oldHash,
                              updateFails: refused, statusFails: false)
            let hook = self.hook(event)
            let state = await HookConnectionCheck(hostId: "h1", shell: hook, registry: registry(event), board: HookUpdateBoard()).run()
            XCTAssertNotNil(state)
            XCTAssertEqual(state?.updated, !refused, "E4")
            XCTAssertEqual(state?.sequence, hook.with { $0.sequence }, "E2")
            XCTAssertEqual(state?.binary, hook.with { $0.executable }, "E2")
        }
    }

    func testAHookSequenceIsAPureFunctionOfItsSeed() {
        XCTAssertEqual(Self.generate(7).map(\.description), Self.generate(7).map(\.description))
        XCTAssertNotEqual(Self.generate(7).map(\.description), Self.generate(8).map(\.description))
    }
}
