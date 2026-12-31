import ShinConnect
import ShinKit
import XCTest

/// PR-A2 (#939) L1-7: a plan with jump hosts never takes the UDP fast path
/// (`getpeername` would name the bastion, not the target).
final class ProxyJumpEligibilityTests: XCTestCase {
    private func hop(_ scope: HopScope, _ host: String) -> Hop {
        Hop(scope: scope, host: host, port: 22, username: "example", credential: .storedKey(keyID: "k"))
    }

    func testDirectPlanHasNoProxyJumps() {
        let plan = ConnectionPlan(jumps: [], target: hop(.target, "192.0.2.25"), route: .directTCPIP)
        XCTAssertFalse(plan.hasProxyJumps)
        XCTAssertTrue(plan.allowsDirectUDP)
    }

    func testEveryJumpRouteHasProxyJumps() {
        for route in [LastHopRoute.directTCPIP, .jumpHostSSH] {
            let plan = ConnectionPlan(jumps: [hop(.jump(index: 0), "gateway.example")], target: hop(.target, "192.0.2.5"),
                                      route: route)
            XCTAssertTrue(plan.hasProxyJumps, "\(route)")
            XCTAssertFalse(plan.allowsDirectUDP, "\(route)")
        }
    }
}
