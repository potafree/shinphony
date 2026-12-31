import XCTest
@testable import ShinPlatform

final class RealNWProbeTests: XCTestCase {
    func testRealNWProbeFinishesWithinTimeoutWhenEnabled() async throws {
        guard ProcessInfo.processInfo.environment["SHINPHONY_REAL_NW_PROBE"] == "1" else {
            throw XCTSkip("set SHINPHONY_REAL_NW_PROBE=1 to run the real NWBrowser probe (device tier D)")
        }
        let prober = LocalNetworkProber(timeout: .milliseconds(500))
        let started = Date()
        let result = await prober.probe()
        let elapsed = Date().timeIntervalSince(started)
        XCTAssertLessThanOrEqual(elapsed, 0.6, "elapsed \(elapsed)s")
        XCTAssertNotEqual(result, .notDetermined)
    }
}
