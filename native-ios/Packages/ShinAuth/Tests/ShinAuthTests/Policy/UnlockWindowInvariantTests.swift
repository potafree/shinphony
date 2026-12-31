import ShinAuth
import ShinKit
import ShinKitTesting
import XCTest

enum UnlockEvent: Equatable, CustomStringConvertible {
    case tap(String?)
    case background(String)
    case away(minutes: Int)
    case deviceLock
    case windowTimeout(minutes: Int)
    case policy(everyConnection: Bool)
    case alwaysAsk(String, Bool)
    case foregroundTime(minutes: Int)

    var description: String {
        switch self {
        case let .tap(key): "tap(\(key ?? "nil"))"
        case let .background(key): "background(\(key))"
        case let .away(minutes): "away(\(minutes)m)"
        case .deviceLock: "device_lock"
        case let .windowTimeout(minutes): "timeout(\(minutes)m)"
        case let .policy(every): "policy(every=\(every))"
        case let .alwaysAsk(key, value): "always_ask(\(key)=\(value))"
        case let .foregroundTime(minutes): "clock(\(minutes)m)"
        }
    }
}

struct SeededGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed &+ 0x9E37_79B9_7F4A_7C15
    }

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

enum UnlockSequence {
    static let keys = ["k0", "k1", "k2"]

    static func generate(seed: UInt64, length: Int) -> [UnlockEvent] {
        var random = SeededGenerator(seed: seed)
        var events: [UnlockEvent] = []
        for _ in 0..<length {
            let roll = random.int(100)
            switch roll {
            case ..<34: events.append(.tap(random.int(4) == 0 ? nil : keys[random.int(keys.count)]))
            case ..<50: events.append(.background(keys[random.int(keys.count)]))
            case ..<66: events.append(.away(minutes: [1, 5, 15, 60, 2, 240][random.int(6)]))
            case ..<74: events.append(.deviceLock)
            case ..<82: events.append(.windowTimeout(minutes: [1, 5, 15, 60][random.int(4)]))
            case ..<87: events.append(.policy(everyConnection: random.bool()))
            case ..<93: events.append(.alwaysAsk(keys[random.int(keys.count)], random.bool()))
            case ..<98: events.append(.foregroundTime(minutes: 1 + random.int(90)))
            default: events.append(.deviceLock)
            }
        }
        return events
    }
}

struct UnlockCoverage {
    var f1open = 0, f1every = 0, f2lock = 0, f2away = 0, f2short = 0, f2foreground = 0
    var f3closed = 0, f3open = 0, f4ask = 0, f4other = 0

    func missing(floor: Int) -> [String] {
        [("F1/open", f1open), ("F1/every", f1every), ("F2/lock", f2lock), ("F2/away", f2away),
         ("F2/short", f2short), ("F2/foreground", f2foreground), ("F3/closed", f3closed), ("F3/open", f3open),
         ("F4/ask", f4ask), ("F4/other", f4other)].filter { $0.1 < floor }.map(\.0)
    }
}

private struct UnlockModel {
    var open = false
    var everyConnection = false
    var timeoutMinutes = BiometricChoices.defaultWindowMinutes
    var alwaysAsk: Set<String> = []

    func promptsFor(_ key: String?) -> Bool {
        everyConnection || !open || (key.map(alwaysAsk.contains) ?? false)
    }
}

final class UnlockWindowInvariantTests: XCTestCase {
    private let sequences = 400
    private let eventsPerSequence = 40
    private let floor = 200

    func testSeededUnlockSequencesFollowTheRulesF1ToF4() async {
        var coverage = UnlockCoverage()
        for seed in 0..<sequences {
            let events = UnlockSequence.generate(seed: UInt64(seed), length: eventsPerSequence)
            guard let failure = await Self.failure(of: events, coverage: &coverage) else { continue }
            let shrunk = await Self.shrink(events)
            XCTFail("seed \(seed): \(shrunk)\n\(failure)")
            return
        }
        XCTAssertEqual(coverage.missing(floor: floor), [], "\(coverage)")
    }

    func testTripExactlyAsLongAsTheTimeoutClosesTheWindow() async {
        let rig = await GateRig().enabled()
        _ = await rig.gate.unlockForKey("k0")
        await rig.gate.leftForeground()
        rig.clock.advance(by: .seconds(15 * 60 - 1))
        await rig.gate.returnedToForeground()
        var open = await rig.gate.hasOpenWindow()
        XCTAssertTrue(open)
        await rig.gate.leftForeground()
        rig.clock.advance(by: .seconds(15 * 60))
        await rig.gate.returnedToForeground()
        open = await rig.gate.hasOpenWindow()
        XCTAssertFalse(open)
    }

    func testUnlockSequenceIsAPureFunctionOfItsSeed() {
        let a = UnlockSequence.generate(seed: 5, length: eventsPerSequence)
        let b = UnlockSequence.generate(seed: 5, length: eventsPerSequence)
        XCTAssertEqual(a, b)
        XCTAssertNotEqual(a, UnlockSequence.generate(seed: 6, length: eventsPerSequence))
    }

    private static func failure(of events: [UnlockEvent], coverage: inout UnlockCoverage) async -> String? {
        let rig = await GateRig().enabled()
        var model = UnlockModel()
        for (index, event) in events.enumerated() {
            let at = "step \(index + 1) (\(event))"
            switch event {
            case let .tap(key):
                let before = await rig.prompts()
                let expected = model.promptsFor(key)
                let wasOpen = model.open && !model.everyConnection
                _ = await rig.gate.unlockForKey(key)
                let asked = await rig.prompts() - before
                if asked != (expected ? 1 : 0) { return "\(at): a tap asked \(asked), expected \(expected ? 1 : 0)" }
                if wasOpen && !expected {
                    coverage.f1open += 1
                    if !model.alwaysAsk.isEmpty { coverage.f4other += 1 }
                }
                if model.open && model.everyConnection { coverage.f1every += 1 }
                if wasOpen && expected, let key, model.alwaysAsk.contains(key) { coverage.f4ask += 1 }
                model.open = true
            case let .background(key):
                let before = await rig.prompts()
                let allowed = !model.promptsFor(key)
                let result = await UnlockScope.windowOnly { await rig.gate.unlockForKey(key) }
                if await rig.prompts() != before { return "\(at): F3 a background use asked the user" }
                if result.allowed != allowed { return "\(at): F3 background use \(result), expected allowed=\(allowed)" }
                if !allowed && result != .refused { return "\(at): F3 refusal was \(result)" }
                if allowed { coverage.f3open += 1 } else { coverage.f3closed += 1 }
            case let .away(minutes):
                await rig.gate.leftForeground()
                rig.advance(minutes: minutes)
                await rig.gate.returnedToForeground()
                if model.open {
                    if minutes >= model.timeoutMinutes {
                        model.open = false
                        if !model.everyConnection { coverage.f2away += 1 }
                    } else if !model.everyConnection {
                        coverage.f2short += 1
                    }
                }
            case .deviceLock:
                await rig.gate.deviceLocked()
                if model.open && !model.everyConnection { coverage.f2lock += 1 }
                model.open = false
            case let .foregroundTime(minutes):
                rig.advance(minutes: minutes)
                if model.open && !model.everyConnection { coverage.f2foreground += 1 }
            case let .windowTimeout(minutes):
                _ = await rig.gate.setWindowMinutes(minutes)
                model.timeoutMinutes = minutes
            case let .policy(every):
                _ = await rig.gate.setPolicy(every ? .everyConnection : .oncePerUnlock)
                model.everyConnection = every
                model.open = false
            case let .alwaysAsk(key, value):
                _ = await rig.gate.setAlwaysAsk(key, value)
                if value { model.alwaysAsk.insert(key) } else { model.alwaysAsk.remove(key) }
            }
            let open = await rig.gate.hasOpenWindow()
            if open != (model.open && !model.everyConnection) {
                return "\(at): F1/F2 the gate says the window is \(open ? "open" : "closed")"
            }
        }
        return nil
    }

    private static func shrink(_ events: [UnlockEvent]) async -> [UnlockEvent] {
        var scratch = UnlockCoverage()
        var best = events
        for length in 1..<best.count {
            let prefix = Array(best.prefix(length))
            if await failure(of: prefix, coverage: &scratch) != nil {
                best = prefix
                break
            }
        }
        var changed = true
        while changed && best.count > 1 {
            changed = false
            for index in best.indices {
                var candidate = best
                candidate.remove(at: index)
                if await failure(of: candidate, coverage: &scratch) != nil {
                    best = candidate
                    changed = true
                    break
                }
            }
        }
        return best
    }
}
