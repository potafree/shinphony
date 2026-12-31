import Foundation
import ShinKit

/// The process's one clock for delayed liveness work (PW-D2, D1): idle closes of shared transports and the bound of a
/// resuming computer. A wake asked for after `delay` may come up to `leeway` × `delay` late, and one sleep fires
/// every wake that is due by then, so wakes in the same window share one CPU wake instead of one each.
/// There is no polling: the clock sleeps only while a wake is scheduled, once, until the earliest latest-deadline.
public actor CoalescedWakeClock {
    public typealias Token = Int

    private struct Wake {
        let earliest: Duration
        let latest: Duration
        let action: @Sendable () async -> Void
    }

    private let clock: any AppClock
    private let leeway: Double
    private var wakes: [Token: Wake] = [:]
    private var nextToken = 0
    private var driver: Task<Void, Never>?
    private var driverDeadline: Duration?

    public init(clock: any AppClock, leeway: Double = 0.1) {
        self.clock = clock
        self.leeway = max(0, leeway)
    }

    /// Wakes scheduled and not yet fired or cancelled (diagnostics and tests).
    public var pending: Int { wakes.count }

    @discardableResult
    public func schedule(after delay: Duration, _ action: @escaping @Sendable () async -> Void) -> Token {
        nextToken += 1
        let now = clock.uptime
        let delay = max(.zero, delay)
        wakes[nextToken] = Wake(earliest: now + delay, latest: now + delay + delay * leeway, action: action)
        arm()
        return nextToken
    }

    public func cancel(_ token: Token) {
        guard wakes.removeValue(forKey: token) != nil else { return }
        if wakes.isEmpty {
            driver?.cancel()
            driver = nil
            driverDeadline = nil
        }
    }

    private func arm() {
        guard let deadline = wakes.values.map(\.latest).min() else { return }
        if driver != nil, let driverDeadline, driverDeadline <= deadline { return }
        driver?.cancel()
        driverDeadline = deadline
        let delay = deadline - clock.uptime
        let clock = clock
        driver = Task { [weak self] in
            do {
                try await clock.sleep(for: max(.zero, delay))
            } catch {
                return
            }
            await self?.fire(deadline)
        }
    }

    private func fire(_ deadline: Duration) async {
        guard driverDeadline == deadline else { return }
        driver = nil
        driverDeadline = nil
        let now = clock.uptime
        let due = wakes.filter { $0.value.earliest <= now }.sorted { $0.value.earliest < $1.value.earliest }
        for (token, _) in due { wakes[token] = nil }
        arm()
        for (_, wake) in due { await wake.action() }
    }
}
