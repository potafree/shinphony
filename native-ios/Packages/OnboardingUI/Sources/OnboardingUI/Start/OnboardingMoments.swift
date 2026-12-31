import Foundation

/// The onboarding moments of one process on one install (port of `OnboardingMoments`, Flutter
/// `lib/src/onboarding_moments.dart`): the injected device clock, the latest time seen (ON7), the
/// launch time (ON4), the last aha (ON3) and the open pairing pages (ON4). A new process on the
/// same install is a new instance on the same prefs.
public final class OnboardingMoments {
    public static let connectedSheetKey = "onboarding.connectedSheet.shown"
    /// Round 01: "an aha happened" (bool). Read as an aha of unknown time (the epoch).
    public static let ahaKey = "onboarding.aha"
    /// The last aha, ms since the epoch.
    public static let lastAhaKey = "onboarding.aha.last"
    /// Round 01's permanent Not now; migrated to the cadence.
    public static let trialDismissedKey = "onboarding.trialCard.dismissed"
    /// The latest device time this install has seen (ON7).
    public static let latestSeenKey = "onboarding.clock.latest"

    public let prefs: OnboardingPrefs
    /// The device clock. A seam for tests and the onboarding lab; the app passes `Date.init`.
    public var clock: () -> Date
    /// When this process started, on the device clock (ON4 reads raw elapsed time).
    public private(set) var launchedAt: Date
    /// The most recent moment an agent reached the user on this install.
    public private(set) var lastAha: Date?
    /// Pairing pages open now: no trial card while one is (ON4).
    public var pairingPages = 0

    private var latestSeen: Date?

    public init(prefs: OnboardingPrefs, clock: @escaping () -> Date = Date.init) {
        self.prefs = prefs
        self.clock = clock
        self.launchedAt = clock()
        if let ms = prefs.int(Self.latestSeenKey) { latestSeen = OnboardingMillis.date(ms) }
        // A round-01 aha has no time: it predates any dismissal, so it counts for offer #1 only.
        if let ms = prefs.int(Self.lastAhaKey) {
            lastAha = OnboardingMillis.date(ms)
        } else if prefs.bool(Self.ahaKey) == true {
            lastAha = Date(timeIntervalSince1970: 0)
        }
    }

    /// max(clock, latest seen), remembered in prefs.
    public func effectiveNow() -> Date {
        let now = clock()
        if let latest = latestSeen, now <= latest { return latest }
        latestSeen = now
        let ms = OnboardingMillis.from(now)
        if (prefs.int(Self.latestSeenKey) ?? Int.min) < ms { prefs.set(ms, for: Self.latestSeenKey) }
        return now
    }

    public func markLaunch(_ at: Date? = nil) { launchedAt = at ?? clock() }

    /// Raw time since launch (a clock moved back makes it negative, which is still quiet).
    public var sinceLaunch: TimeInterval { clock().timeIntervalSince(launchedAt) }

    public var isPairing: Bool { pairingPages > 0 }

    /// An agent reached the user now (or at `at`): kept as the latest aha.
    public func markAha(_ at: Date? = nil) {
        let now = at ?? effectiveNow()
        lastAha = now
        prefs.set(true, for: Self.ahaKey)
        prefs.set(OnboardingMillis.from(now), for: Self.lastAhaKey)
    }
}
