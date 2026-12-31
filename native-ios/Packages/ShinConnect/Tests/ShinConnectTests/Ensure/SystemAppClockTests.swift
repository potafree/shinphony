import Foundation
import ShinConnect
import ShinKit
import XCTest

final class SystemAppClockTests: XCTestCase {
    func testUptimeStartsNearZeroAndASleepMovesItForward() async throws {
        let clock = SystemAppClock()
        let start = clock.uptime
        XCTAssertLessThan(start, .seconds(1))
        try await clock.sleep(for: .milliseconds(20))
        XCTAssertGreaterThanOrEqual(clock.uptime - start, .milliseconds(20))
        XCTAssertLessThan(abs(clock.wallTime.timeIntervalSinceNow), 5)
    }

    func testACancelledSleepThrowsCancellation() async {
        let clock = SystemAppClock()
        let sleeper = Task { try await clock.sleep(for: .seconds(30)) }
        sleeper.cancel()
        do {
            try await sleeper.value
            XCTFail("a cancelled sleep returned")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
    }

    func testAUserWaitBoundOnTheSystemClockRunsOut() async {
        let waits = DeadlineUserWaitClock(clock: SystemAppClock())
        do {
            _ = try await waits.run(within: .milliseconds(30)) {
                try await SystemAppClock().sleep(for: .seconds(30))
            }
            XCTFail("the bound did not run out")
        } catch {
            XCTAssertEqual(error as? DeadlineExceeded, DeadlineExceeded(limit: .milliseconds(30)))
        }
    }
}
