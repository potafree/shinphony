import ShinConnect
import ShinConnectSSH
import ShinKit
import ShinSSH
import XCTest

/// PW-D2 (#979, D1): the one liveness table. Every transport class gets its SSH keepalive and kernel drop time from
/// `LivenessGovernor`; the SSH layer receives it as an `SSHLivenessPolicy`.
final class LivenessGovernorTests: XCTestCase {
    private let tab = EnsureRole.interactive(sessionID: "tab-1")
    private let other = EnsureRole.interactive(sessionID: "tab-2")

    private func policy(_ governor: LivenessGovernor, _ role: EnsureRole) -> SSHLivenessPolicy {
        SSHLivenessPolicy(governor.liveness(for: role))
    }

    func testVisibleTabOnWiFiIs30sKeepaliveAnd20sDrop() {
        let governor = LivenessGovernor(phase: .active, visibleSessionID: "tab-1", power: .nominal)
        XCTAssertEqual(policy(governor, tab), SSHLivenessPolicy(keepaliveSeconds: 30, tcpDropSeconds: 20))
        XCTAssertEqual(policy(governor, tab).effectiveTCPKeepaliveIdleSeconds, 60)
    }

    func testVisibleTabOnCellularLowDataOrLowPowerIs60sKeepaliveAnd20sDrop() {
        let expected = SSHLivenessPolicy(keepaliveSeconds: 60, tcpDropSeconds: 20)
        for power in [
            PowerStateSnapshot(isExpensiveNetwork: true),
            PowerStateSnapshot(isConstrainedNetwork: true),
            PowerStateSnapshot(isLowPowerMode: true),
        ] {
            let governor = LivenessGovernor(phase: .active, visibleSessionID: "tab-1", power: power)
            XCTAssertEqual(policy(governor, tab), expected, "\(power)")
        }
    }

    func testNonVisibleTabIs120sKeepaliveAnd45sDrop() {
        let expected = SSHLivenessPolicy(keepaliveSeconds: 120, tcpDropSeconds: 45)
        let governor = LivenessGovernor(phase: .active, visibleSessionID: "tab-1", power: .nominal)
        XCTAssertEqual(policy(governor, other), expected)
        // A target switch prepares `<owner>~<n>` beside the session: it belongs to the visible tab.
        XCTAssertEqual(policy(governor, .interactive(sessionID: "tab-1~3")).keepaliveSeconds, 30)
        // Nothing is visible while the app is in the background, even the front tab.
        let background = LivenessGovernor(phase: .background, visibleSessionID: "tab-1", power: .nominal)
        XCTAssertEqual(policy(background, tab), expected)
        let none = LivenessGovernor(phase: .active, visibleSessionID: nil, power: .nominal)
        XCTAssertEqual(policy(none, tab), expected)
    }

    func testServiceAndTransferHaveNoKeepaliveAnd20sDrop() {
        let expected = SSHLivenessPolicy(keepaliveSeconds: 0, tcpDropSeconds: 20)
        for power in [PowerStateSnapshot.nominal, PowerStateSnapshot(isExpensiveNetwork: true)] {
            let governor = LivenessGovernor(phase: .active, visibleSessionID: "tab-1", power: power)
            XCTAssertEqual(policy(governor, .service(serverID: "s1")), expected)
            XCTAssertEqual(policy(governor, .transfer(serverID: "s1")), expected)
            XCTAssertEqual(policy(governor, .service(serverID: "s1")).effectiveTCPKeepaliveIdleSeconds, 0)
        }
    }
}
