import XCTest
@testable import ShinNotify

/// #913 follow-up (STATE-HELPERS-PR1 note 3): a foreground federated helper (`machine/tN`) reports presence like a
/// local one; traversal, nested and flag-like addresses still do not.
final class HcPresenceFederatedTests: XCTestCase {
    private func target(_ address: String) -> HcPresenceTarget {
        HcPresenceTarget(coreId: "core-a", address: address, createdMs: 100, pid: 42, session: "default", socket: nil)
    }

    func testFederatedAddressHasHcIdentityAndInvalidOnesDoNot() {
        for good in ["t1", "t2sh", "devbox/t76", "win-box.1/t0"] {
            XCTAssertTrue(target(good).hasHcIdentity, good)
            XCTAssertNotNil(target(good).foregroundTarget(attachmentActive: true), good)
        }
        for bad in ["../t1", "a/b/t1", "devbox/t1;id", "-t1", "", "t1\n", "devbox/"] {
            XCTAssertFalse(target(bad).hasHcIdentity, bad)
        }
    }
}
