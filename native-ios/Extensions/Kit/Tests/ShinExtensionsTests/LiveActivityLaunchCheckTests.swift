import Foundation
import XCTest
@testable import ShinExtensions

/// Port of app_controller_test's launch check (moved here from NR-41 via NR-65): a Live Activity left for a host this
/// phone no longer knows is ended, and that host's notifications are revoked at the relay.
final class LiveActivityLaunchCheckTests: XCTestCase {
    func testTheLaunchCheckEndsALiveActivityWhoseHostIsUnknown() async {
        let native = FakeNative(build: "166", phase: "ready", hostId: "stale", activityId: "a1")
        let revoked = Locked<[String]>([])
        let ended = await LiveActivityLaunchCheck(bridge: native, revoke: { host in revoked.mutate { $0.append(host) } })
            .run(knownHosts: ["live"])
        XCTAssertEqual(ended, "a1")
        XCTAssertEqual(native.stops, 1)
        XCTAssertEqual(revoked.value, ["stale"])
    }

    func testAKnownHostOrNoActivityIsLeftAlone() async {
        let native = FakeNative(build: "166", phase: "ready", hostId: "live", activityId: "a1")
        let revoked = Locked<[String]>([])
        let check = LiveActivityLaunchCheck(bridge: native, revoke: { host in revoked.mutate { $0.append(host) } })
        let kept = await check.run(knownHosts: ["live"])
        XCTAssertNil(kept)
        native.state.mutate { $0.phase = "off"; $0.hostId = "stale" }
        let none = await check.run(knownHosts: ["live"])
        XCTAssertNil(none)
        XCTAssertEqual(native.stops, 0)
        XCTAssertTrue(revoked.value.isEmpty)
    }
}
