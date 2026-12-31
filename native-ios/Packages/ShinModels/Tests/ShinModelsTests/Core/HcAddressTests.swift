import XCTest
@testable import ShinModels

/// #913 PR 1: one hc address validator for local (`t2sh`) and federated (`devbox/t6x`) terminals.
final class HcAddressTests: XCTestCase {
    private func hc(_ name: String) -> RemoteSessionTarget {
        RemoteSessionTarget(manager: .hc, name: name, hcCoreId: "core1", hcCreatedMs: 1_700_000_000_000, hcPid: 42)
    }

    func testIsValidHcAddressAcceptsLocalAndFederatedRejectsTraversalAndFlags() {
        for good in ["t2sh", "t0", "devbox/t6x", "win-box.1/t0", "A/t1", String(repeating: "m", count: 64) + "/t1"] {
            XCTAssertTrue(RemoteSessionTarget.isValidHcAddress(good), good)
        }
        let tooLong = String(repeating: "m", count: 64) + "/t" + String(repeating: "1", count: 20)
        XCTAssertGreaterThan(tooLong.utf8.count, 80)
        for bad in [
            "", "-t1", "../t1", "a/b/t1", "devbox/t1;id", "t1;id", "devbox/../t1", "a..b/t1",
            "/t1", "devbox/", "devbox/x1", "T1", "t1 ", " t1", "t1\n", "home lab/t1", "-home/t1",
            ".home/t1", "devbox/T1", "h\u{0}/t1", "homé/t1", tooLong,
            String(repeating: "m", count: 65) + "/t1",
        ] {
            XCTAssertFalse(RemoteSessionTarget.isValidHcAddress(bad), bad.debugDescription)
        }
    }

    func testHcMachinePrefixAndIdentityAcceptFederatedTerminals() {
        XCTAssertNil(hc("t2sh").hcMachinePrefix)
        XCTAssertEqual(hc("devbox/t6x").hcMachinePrefix, "devbox")
        XCTAssertEqual(hc("win-box.1/t0").hcMachinePrefix, "win-box.1")
        XCTAssertNil(RemoteSessionTarget(manager: .tmux, name: "a/b").hcMachinePrefix)

        XCTAssertTrue(hc("devbox/t6x").hasHcIdentity)
        XCTAssertTrue(hc("devbox/t6x").isValid)
        XCTAssertTrue(hc("devbox/t6x").sameHcTerminal(hc("devbox/t6x")))
        XCTAssertFalse(hc("devbox/t6x").sameHcTerminal(hc("t6x")))
        for bad in ["../t1", "a/b/t1", "devbox/t1;id", "t1\n"] {
            XCTAssertFalse(hc(bad).hasHcIdentity, bad.debugDescription)
            XCTAssertFalse(hc(bad).isValid, bad.debugDescription)
            XCTAssertFalse(hc(bad).sameHcTerminal(hc(bad)), bad.debugDescription)
        }
    }
}
