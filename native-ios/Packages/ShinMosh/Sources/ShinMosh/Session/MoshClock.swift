import Foundation
import ShinKit

protocol MoshToleranceSleeping: AppClock {
    func sleep(for duration: Duration, tolerance: Duration) async throws
}

public struct MoshSystemClock: AppClock, MoshToleranceSleeping {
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

extension MoshSystemClock {
    func sleep(for duration: Duration, tolerance: Duration) async throws {
        try await Task.sleep(for: duration, tolerance: tolerance, clock: .continuous)
    }
}

extension AppClock {
    var nowMs: Int64 {
        let parts = uptime.components
        return parts.seconds * 1_000 + parts.attoseconds / 1_000_000_000_000_000
    }
}
