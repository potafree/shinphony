import Foundation
import ShinKit

/// The user flow a key read belongs to (`data.flow`). A read outside any flow is `other`.
public enum UnlockFlow: String, Sendable, Hashable, CaseIterable {
    case connect
    case discovery
    case setup
    case update
    case check
    case keyInstall = "key_install"
    case settings
}

/// Why a prompt comes now (`data.why`).
public enum UnlockWhy: String, Sendable, Hashable, CaseIterable {
    case coldStart = "cold_start"
    case expired
    case closedLock = "closed_lock"
    case closedAway = "closed_away"
    case closedSettings = "closed_settings"
    case policyEvery = "policy_every"
    case alwaysAskKey = "always_ask_key"
    case perReadPassword = "per_read_password"
    case deviceKey = "device_key"
    case nativeCacheEmpty = "native_cache_empty"
}

/// The `unlock` step's reasons. Every early return of the gate records one of these.
public enum UnlockTraceReason: String, TraceReason, CaseIterable {
    case prompted
    case reused
    case refused
    case cancelled
    case systemPrompted = "system_prompted"

    public var step: TraceStep { TraceStep(rawValue: "unlock") }
    public var code: String { rawValue }
}

/// The lifecycle changes the gate records (`app.*`, `device.*`).
public enum LifecycleTraceReason: String, TraceReason, CaseIterable {
    case appBackground = "app.background"
    case appForeground = "app.foreground"
    case deviceLocked = "device.locked"
    case deviceUnlocked = "device.unlocked"

    public var step: TraceStep { TraceStep(rawValue: String(rawValue.prefix { $0 != "." })) }
    public var code: String { String(rawValue.drop { $0 != "." }.dropFirst()) }
}

/// The signer failure reasons an unlock record may carry as `data.fail`.
public enum UnlockFailCode {
    public static let codes: [String] = [
        "request_background", "request_locked", "request_not_active", "inactive_wait_timeout", "inactive_timeout",
        "background", "device_locked", "lock_now", "not_foreground", "released", "epoch_changed", "expired_reply",
        "expired_handoff", "invalid_handoff", "operation_not_active", "concurrent_request", "user_cancelled",
        "system_cancelled", "context_cancelled", "locked_out", "unavailable", "authentication_failed", "other",
    ]

    /// A listed reason, or `other`.
    public static func code(_ reason: String) -> String { codes.contains(reason) ? reason : "other" }
}

/// The schema's second buckets: a value is recorded as the lower bound of its bucket.
public enum TraceSeconds {
    public static let buckets = [0, 10, 60, 300, 600, 900, 1800, 3600, 14400, 28800, 86400]

    public static func bucket(_ duration: Duration) -> Int {
        bucket(seconds: Double(duration.components.seconds))
    }

    public static func bucket(seconds: Double) -> Int {
        let whole = Int(seconds.rounded(.towardZero))
        return buckets.last { $0 <= whole } ?? 0
    }
}
