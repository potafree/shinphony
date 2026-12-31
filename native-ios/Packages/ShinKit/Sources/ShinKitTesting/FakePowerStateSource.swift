import Foundation
import ShinKit

/// A `PowerStateSource` whose state changes only when a test calls `set(_:)`.
public final class FakePowerStateSource: PowerStateSource, @unchecked Sendable {
    private let lock = NSLock()
    private var snapshot: PowerStateSnapshot
    private var handlers: [Int: @Sendable (PowerStateSnapshot) -> Void] = [:]
    private var nextID = 0

    public init(_ snapshot: PowerStateSnapshot = .nominal) {
        self.snapshot = snapshot
    }

    public var current: PowerStateSnapshot { lock.withLock { snapshot } }
    public var observerCount: Int { lock.withLock { handlers.count } }

    public func observe(_ handler: @escaping @Sendable (PowerStateSnapshot) -> Void) -> @Sendable () -> Void {
        let id = lock.withLock { () -> Int in
            nextID += 1
            handlers[nextID] = handler
            return nextID
        }
        return { [weak self] in
            self?.lock.withLock { _ = self?.handlers.removeValue(forKey: id) }
        }
    }

    /// Replaces the state and tells every observer, even when the new state equals the old one.
    public func set(_ new: PowerStateSnapshot) {
        let targets = lock.withLock { () -> [@Sendable (PowerStateSnapshot) -> Void] in
            snapshot = new
            return Array(handlers.values)
        }
        targets.forEach { $0(new) }
    }

    public func update(_ change: (inout PowerStateSnapshot) -> Void) {
        var copy = current
        change(&copy)
        set(copy)
    }
}
