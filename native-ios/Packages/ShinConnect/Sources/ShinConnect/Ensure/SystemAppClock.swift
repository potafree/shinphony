import Foundation
import ShinKit

/// The app's `AppClock`. Uptime and sleeps use `ContinuousClock`, which keeps counting while the device sleeps, so a
/// bound set before a suspend has run out after it; wall time is `Date()`.
public struct SystemAppClock: AppClock {
    private let origin: ContinuousClock.Instant

    public init() {
        origin = .now
    }

    public var uptime: Duration { ContinuousClock.now - origin }

    public var wallTime: Date { Date() }

    public func sleep(for duration: Duration) async throws {
        try await Task.sleep(for: duration, clock: .continuous)
    }
}
