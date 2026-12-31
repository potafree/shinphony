import Foundation

/// Dart VM `Random(seed)` bit for bit (`sdk/lib/_internal/vm/lib/math_patch.dart`: Thomas Wang
/// 64-bit seed mix, then multiply-with-carry, base 2^32), so a seed gives the same onboarding
/// sequence here as in `flutter_test/support/onboarding_event_generator.dart`.
struct DartRandom {
    private var state: UInt64

    init(_ seed: Int) {
        var n = UInt64(bitPattern: Int64(seed))
        n = (~n) &+ (n << 21)
        n ^= n >> 24
        n = n &* 265
        n ^= n >> 14
        n = n &* 21
        n ^= n >> 28
        n = n &+ (n << 31)
        if n == 0 { n = 0x5a17 }
        state = n
        for _ in 0..<4 { step() }
    }

    private mutating func step() {
        let lo = state & 0xFFFF_FFFF
        let hi = state >> 32
        state = 0xFFFF_DA61 &* lo &+ hi
    }

    mutating func nextInt(_ max: Int) -> Int {
        precondition(max > 0 && max <= 1 << 32)
        if max & -max == max {
            step()
            return Int(state & 0xFFFF_FFFF & UInt64(max - 1))
        }
        while true {
            step()
            let rnd = Int(state & 0xFFFF_FFFF)
            let result = rnd % max
            if rnd - result + max <= 1 << 32 { return result }
        }
    }

    mutating func nextBool() -> Bool { nextInt(2) == 0 }
}

/// Where an aha came from (ON3). All four count the same.
enum AhaKind: String, CaseIterable {
    case needsYouOpen, notificationTap, liveActivityTap, liveActivityFollow
}

/// The onboarding event alphabet (state invariants ON).
enum OnboardingEvent: Equatable {
    case launch, resume, homeShown
    case aha(AhaKind)
    case pairOpen
    case pairSuccess(hookAskedNotifications: Bool)
    case pairClose, sheetLater, sheetTurnOn
    case cardNotNow, cardStartTrial, cardBuy
    case purchaseOk, purchaseCancel, restoreOk
    /// Half a day passes.
    case trialTick
    case clock(TimeInterval)
    /// The user moves the device time backwards.
    case clockBack(TimeInterval)
    /// Prefs cleared, store kept.
    case reinstall
    case purchasesEnabled(Bool)
    case computerRemovedAll

    /// The same words as the Dart `describe()`.
    var describe: String {
        switch self {
        case .launch: "launch"
        case .resume: "resume"
        case .homeShown: "home_shown"
        case .aha(let kind): "aha(\(kind.rawValue))"
        case .pairOpen: "pair_open"
        case .pairSuccess(let asked): "pair_success(hook_asked_notifications: \(asked))"
        case .pairClose: "pair_close"
        case .sheetLater: "sheet_later"
        case .sheetTurnOn: "sheet_turn_on"
        case .cardNotNow: "card_not_now"
        case .cardStartTrial: "card_start_trial"
        case .cardBuy: "card_buy"
        case .purchaseOk: "purchase_ok"
        case .purchaseCancel: "purchase_cancel"
        case .restoreOk: "restore_ok"
        case .trialTick: "trial_tick"
        case .clock(let d): "clock(+\(span(d)))"
        case .clockBack(let d): "clock_back(\(span(d)))"
        case .reinstall: "reinstall"
        case .purchasesEnabled(let on): "purchases_enabled(\(on))"
        case .computerRemovedAll: "computer_removed_all"
        }
    }
}

private func span(_ d: TimeInterval) -> String {
    let s = Int(d)
    if s / 86400 > 0 && (s / 3600) % 24 == 0 { return "\(s / 86400)d" }
    if s / 3600 > 0 && (s / 60) % 60 == 0 { return "\(s / 3600)h" }
    if s / 60 > 0 && s % 60 == 0 { return "\(s / 60)m" }
    return "\(s)s"
}

let seconds: TimeInterval = 1
let hours: TimeInterval = 3600
let days: TimeInterval = 86400

/// One generated (or hand-written) sequence.
struct OnboardingSequence {
    var seed: Int
    var startAt: Date
    var events: [OnboardingEvent]
    var legacyUser = false
    var purchasesEnabled = true
    /// Computers already paired when the sequence starts (0: a fresh phone).
    var computersAtStart = 1
    /// Set for a kept regression case.
    var name: String?

    func with(_ next: [OnboardingEvent]) -> OnboardingSequence {
        var copy = self
        copy.events = next
        return copy
    }

    func describe() -> String {
        let head = name.map { "case \"\($0)\"" } ?? "seed \(seed) (keep as a named case if it fails)"
        var lines = ["\(head): start \(startAt), legacy \(legacyUser), purchases \(purchasesEnabled ? "on" : "off"), computers \(computersAtStart)"]
        for (i, e) in events.enumerated() { lines.append("  \(i + 1). \(e.describe)") }
        return lines.joined(separator: "\n")
    }
}

/// A local wall-clock date (the Dart `DateTime(y, m, d, h)`).
func localDate(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int = 0, _ s: Int = 0) -> Date {
    Calendar.current.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min, second: s))!
}

/// Time steps chosen around every threshold (10 s quiet, 1 day, 2 days left, 7 / 30 day gaps,
/// 7 days after the end, 14-day trial).
private let forward: [TimeInterval] = [
    3, 8, 12, 1 * hours, 6 * hours, 13 * hours, 1 * days, 2 * days, 3 * days, 6 * days + 23 * hours,
    7 * days, 8 * days, 12 * days, 29 * days + 23 * hours, 30 * days, 31 * days
]
private let backward: [TimeInterval] = [1 * hours, 1 * days, 3 * days, 10 * days, 40 * days]

enum OnboardingFocus: CaseIterable { case offers, trial, mixed }

/// Port of `generateOnboardingSequence`: the same seed gives the same events as Dart.
func generateOnboardingSequence(_ seed: Int, length: Int = 60) -> OnboardingSequence {
    var random = DartRandom(seed)
    let mode = OnboardingFocus.allCases[seed % 3]
    let startAt = localDate(2026, 1, 1, 9).addingTimeInterval(TimeInterval(seed * 7) * hours)
    var events: [OnboardingEvent] = [.launch]
    let offers = mode == .offers, trial = mode == .trial
    let weights: [(Int, (inout DartRandom) -> OnboardingEvent)] = [
        (12, { r in .aha(AhaKind.allCases[r.nextInt(AhaKind.allCases.count)]) }),
        (offers ? 18 : 14, { r in .clock(forward[r.nextInt(forward.count)]) }),
        (6, { _ in .homeShown }),
        (4, { _ in .resume }),
        (4, { _ in .launch }),
        (offers ? 14 : 8, { _ in .cardNotNow }),
        (offers ? 0 : trial ? 10 : 4, { _ in .cardStartTrial }),
        (trial ? 12 : 2, { _ in .trialTick }),
        (offers ? 0 : 3, { _ in .cardBuy }),
        (offers ? 0 : trial ? 1 : 2, { _ in .purchaseOk }),
        (offers ? 1 : 2, { _ in .purchaseCancel }),
        (offers ? 0 : 1, { _ in .restoreOk }),
        (2, { r in .clockBack(backward[r.nextInt(backward.count)]) }),
        (trial ? 0 : 1, { _ in .reinstall }),
        (1, { r in .purchasesEnabled(r.nextInt(4) != 0) }),
        (3, { _ in .pairOpen }),
        (3, { r in .pairSuccess(hookAskedNotifications: r.nextBool()) }),
        (3, { _ in .pairClose }),
        (2, { _ in .sheetLater }),
        (1, { _ in .sheetTurnOn }),
        (trial ? 0 : 1, { _ in .computerRemovedAll })
    ]
    let total = weights.reduce(0) { $0 + $1.0 }
    while events.count < length {
        var pick = random.nextInt(total)
        for (weight, make) in weights {
            if pick < weight {
                events.append(make(&random))
                break
            }
            pick -= weight
        }
    }
    return OnboardingSequence(seed: seed, startAt: startAt, events: events,
                              legacyUser: seed % 23 == 5, purchasesEnabled: seed % 17 != 3,
                              computersAtStart: seed % 5 == 0 ? 0 : 1)
}

/// Shrinks `sequence` to the shortest one `fails` still rejects: the shortest failing prefix,
/// then single events dropped while it still fails.
func shrinkOnboardingSequence(_ sequence: OnboardingSequence,
                              _ fails: (OnboardingSequence) -> Bool) -> OnboardingSequence {
    var best = sequence
    for n in 1..<max(best.events.count, 1) {
        let prefix = best.with(Array(best.events.prefix(n)))
        if fails(prefix) {
            best = prefix
            break
        }
    }
    var changed = true
    while changed && best.events.count > 1 {
        changed = false
        for i in 1..<best.events.count {
            var next = best.events
            next.remove(at: i)
            let candidate = best.with(next)
            if fails(candidate) {
                best = candidate
                changed = true
                break
            }
        }
    }
    return best
}

/// FNV-1a 64 over UTF-8 (the golden digest of the Dart sequences).
func fnv1a64(_ text: String) -> UInt64 {
    var h: UInt64 = 0xcbf2_9ce4_8422_2325
    for byte in text.utf8 {
        h ^= UInt64(byte)
        h = h &* 0x100_0000_01b3
    }
    return h
}
