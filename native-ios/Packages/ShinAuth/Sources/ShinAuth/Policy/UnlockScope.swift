import Foundation

/// One run of a user flow. Inside a run, one confirmation covers every key read (a passphrase check and the
/// connection that follows ask once).
public final class UnlockRun: @unchecked Sendable {
    public let flow: UnlockFlow
    private let lock = NSLock()
    private var confirmed = false

    public init(flow: UnlockFlow) {
        self.flow = flow
    }

    public var isConfirmed: Bool { lock.withLock { confirmed } }

    public func markConfirmed() {
        lock.withLock { confirmed = true }
    }
}

/// Task-scoped context the gate reads: the current flow run, and whether prompting is forbidden.
public enum UnlockScope {
    @TaskLocal public static var run: UnlockRun?
    @TaskLocal public static var isWindowOnly = false

    /// Runs `body` as one run of `flow`. A nested call keeps the outer run.
    public static func flow<T>(_ flow: UnlockFlow, _ body: () async throws -> T) async rethrows -> T {
        if run != nil { return try await body() }
        return try await $run.withValue(UnlockRun(flow: flow)) { try await body() }
    }

    /// Runs `body` where key use may read the window but never prompt: background reconnects, status polls, Hook
    /// checks.
    public static func windowOnly<T>(_ body: () async throws -> T) async rethrows -> T {
        try await $isWindowOnly.withValue(true) { try await body() }
    }
}
