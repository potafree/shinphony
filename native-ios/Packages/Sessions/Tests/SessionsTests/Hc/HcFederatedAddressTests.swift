import Foundation
import ShinModels
import XCTest
@testable import Sessions

/// #913 PR 1 criterion 1: local and federated (`machine/tN`) hc addresses pass every validator;
/// traversal, flags, multi-slash paths, metacharacters, empty and over-long inputs fail.
final class HcFederatedAddressTests: XCTestCase {
    static let accepted = ["t2sh", "devbox/t6x", "win-box.1/t0"]
    static let rejected = [
        "-t1", "../t1", "a/b/t1", "devbox/t1;id", "", "t1\n", "devbox/../t1", "home lab/t1",
        String(repeating: "m", count: 64) + "/t" + String(repeating: "1", count: 20),
    ]

    private func row(_ address: String, parent: String? = nil, created: Int = 1_700_000_000_000) -> [String: Any] {
        var row: [String: Any] = ["address": address, "state": "live", "created_ms": created, "pid": 4242]
        if let parent { row["parent"] = parent }
        return row
    }

    func testAcceptsLocalAndFederatedAddressesAndRejectsTraversalAndFlags() throws {
        for address in Self.accepted {
            XCTAssertTrue(RemoteSessionTarget.isValidHcAddress(address), address)
            XCTAssertEqual(try HcProvider.renameParams(address: address, name: "n")["terminal"] as? String, address)
            XCTAssertEqual(try HcProvider.pinParams(address: address, pinned: true)["terminal"] as? String, address)
            XCTAssertEqual(try HcProvider.seenParams(address: address, turn: 2)["terminal"] as? String, address)
            XCTAssertEqual(try HcProvider.readHistoryParams(address: address)["terminal"] as? String, address)
            XCTAssertEqual(try HcProvider.readParams(address: address, lines: 160)["terminal"] as? String, address)
            for windows in [false, true] {
                XCTAssertNoThrow(try HcProvider.getCommand(address, windows: windows))
                XCTAssertNoThrow(try HcProvider.pinCommand(address, pinned: true, windows: windows))
                XCTAssertNoThrow(try HcProvider.readHistoryCommand(address, windows: windows))
            }
            XCTAssertTrue(try HcProvider.getCommand(address, windows: false).contains("get '\(address)' --json"))
            let target = HcProvider.targetFromRow(
                row(address, parent: "devbox/t3b"), coreId: "core1", windows: false, session: "default", socket: nil)
            XCTAssertEqual(target?.name, address)
            XCTAssertEqual(target?.hcParent, "devbox/t3b")
            XCTAssertTrue(target?.hasHcIdentity == true)
            let attach = try HcProvider.attachCommand(XCTUnwrap(target))
            XCTAssertTrue(attach.contains("attach --history 60 '\(address)'"), attach)
        }
        XCTAssertEqual(
            RemoteSessionTarget(manager: .hc, name: "devbox/t6x", hcCoreId: "c", hcCreatedMs: 1).hcMachinePrefix,
            "devbox")
        XCTAssertEqual(
            RemoteSessionTarget(manager: .hc, name: "win-box.1/t0", hcCoreId: "c", hcCreatedMs: 1).hcMachinePrefix,
            "win-box.1")

        for address in Self.rejected {
            let label = address.debugDescription
            XCTAssertFalse(RemoteSessionTarget.isValidHcAddress(address), label)
            XCTAssertThrowsError(try HcProvider.renameParams(address: address, name: "n"), label)
            XCTAssertThrowsError(try HcProvider.pinParams(address: address, pinned: true), label)
            XCTAssertThrowsError(try HcProvider.seenParams(address: address, turn: 1), label)
            XCTAssertThrowsError(try HcProvider.readHistoryParams(address: address), label)
            XCTAssertThrowsError(try HcProvider.readParams(address: address, lines: 160), label)
            for windows in [false, true] {
                XCTAssertThrowsError(try HcProvider.getCommand(address, windows: windows), label)
                XCTAssertThrowsError(try HcProvider.pinCommand(address, pinned: true, windows: windows), label)
                XCTAssertThrowsError(try HcProvider.readHistoryCommand(address, windows: windows), label)
            }
            XCTAssertNil(
                HcProvider.targetFromRow(row(address), coreId: "core1", windows: false, session: "default", socket: nil),
                label)
            // A bad parent link is dropped, the row itself stays.
            let child = HcProvider.targetFromRow(
                row("t9", parent: address), coreId: "core1", windows: false, session: "default", socket: nil)
            XCTAssertEqual(child?.name, "t9", label)
            XCTAssertNil(child?.hcParent, label)
        }
    }

    /// OD-5: Home keeps federated helpers folded under a local parent; unparented federated roots are
    /// omitted unless the caller says which peer cores are not already listed as their own computer.
    func testHomeSnapshotKeepsFederatedHelpersUnderLocalParentAndDropsDuplicateFederatedRoots() throws {
        let hello: [String: Any] = [
            "generation": 1, "core": ["id": "mac-core"], "methods": ["terminal.list", "terminal.attach"],
        ]
        let result: [String: Any] = [
            "terminals": [
                row("t2sh"),
                row("devbox/t77", parent: "t2sh"),
                row("devbox/t3b"),
                row("devbox/t6x", parent: "devbox/t3b"),
            ],
            "machines": [["name": "devbox", "host": "devbox", "id": "devbox-core", "state": "connected"]],
        ]
        func names(_ duplicates: Set<String>?) throws -> [String] {
            try HcProvider.parseSnapshot(hello, result, windows: false, duplicateMachineCoreIds: duplicates).map(\.name)
        }
        // Unknown which peers are saved computers: never list a federated root twice (status quo for roots).
        XCTAssertEqual(try names(nil), ["devbox/t77", "t2sh"])
        // devbox is also saved as its own computer: its roots and their helpers stay there.
        XCTAssertEqual(try names(["devbox-core"]), ["devbox/t77", "t2sh"])
        // devbox is not saved anywhere else: its roots appear under this computer.
        XCTAssertEqual(try names(["other-core"]), ["devbox/t3b", "devbox/t6x", "devbox/t77", "t2sh"])
        XCTAssertEqual(try names([]), ["devbox/t3b", "devbox/t6x", "devbox/t77", "t2sh"])
    }
}
