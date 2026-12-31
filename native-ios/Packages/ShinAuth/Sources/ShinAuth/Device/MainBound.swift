import Dispatch
import Foundation

/// A value from `ShinAuthShared` that is confined to the main thread (the shared coordinators were written for the
/// Flutter plugins and serialise every state change there). Only `run` touches it.
final class MainBound<Value: AnyObject>: @unchecked Sendable {
    private let value: Value

    init(_ value: Value) {
        self.value = value
    }

    /// Runs `body` on the main thread and resumes with what it passes to its reply, exactly once.
    func run<T: Sendable>(_ body: @escaping @Sendable (Value, @escaping @Sendable (T) -> Void) -> Void) async -> T {
        await withCheckedContinuation { (continuation: CheckedContinuation<T, Never>) in
            let once = Once(continuation)
            DispatchQueue.main.async { body(self.value) { once.resume($0) } }
        }
    }

    /// Runs `body` on the main thread without waiting for it.
    func post(_ body: @escaping @Sendable (Value) -> Void) {
        DispatchQueue.main.async { body(self.value) }
    }
}

private final class Once<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Never>?

    init(_ continuation: CheckedContinuation<T, Never>) {
        self.continuation = continuation
    }

    func resume(_ value: T) {
        let pending = lock.withLock { () -> CheckedContinuation<T, Never>? in
            defer { continuation = nil }
            return continuation
        }
        pending?.resume(returning: value)
    }
}

/// The latest lifecycle facts, readable synchronously by the shared coordinators' `state` closure.
final class PhaseBox: @unchecked Sendable {
    private let lock = NSLock()
    private var phase: HardwareSshApplicationStateValue
    private var locked = false

    init(_ phase: HardwareSshApplicationStateValue) {
        self.phase = phase
    }

    func set(_ next: HardwareSshApplicationStateValue) { lock.withLock { phase = next } }
    func setLocked(_ value: Bool) { lock.withLock { locked = value } }

    var current: HardwareSshApplicationStateValue {
        lock.withLock { locked ? .locked : phase }
    }
}

enum HardwareSshApplicationStateValue: Sendable {
    case active, inactive, background, locked
}
