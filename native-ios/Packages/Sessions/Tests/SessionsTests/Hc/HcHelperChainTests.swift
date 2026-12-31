import Foundation
import ShinModels
import XCTest
@testable import Sessions

final class HcHelperChainTests: XCTestCase {
    private func target(
        _ address: String, created: Int = 100, parent: String? = nil,
        displayName: String? = nil, event: String? = nil
    ) -> RemoteSessionTarget {
        RemoteSessionTarget(
            manager: .hc, name: address, notificationEvent: event,
            hcCoreId: "core-a", hcCreatedMs: created,
            hcParent: parent, displayName: displayName)
    }

    private func chain(parentLive: Bool, cycle: Bool = false) -> (RemoteSessionTarget, [String: RemoteSessionTarget]) {
        let helper = target("t1mn", parent: "t1jv", displayName: "pi-ghostty-s6")
        let parent = target(
            "t1jv", created: 200, parent: cycle ? "t1mn" : nil,
            displayName: "Claude Code — Shinphony")
        var byAddress = [helper.name: helper]
        if parentLive { byAddress[parent.name] = parent }
        return (helper, byAddress)
    }

    func testHelperTapFocusesTheParent() {
        let (helper, byAddress) = chain(parentLive: true)
        let resolved = HcHelperChain.resolve(helper) { byAddress[$0] }
        XCTAssertEqual(resolved.name, "t1jv")
        XCTAssertEqual(resolved.title, "Claude Code — Shinphony")
        XCTAssertTrue(HcHelperChain.isFoldedHelper(helper, among: Array(byAddress.values)))
        XCTAssertFalse(HcHelperChain.isFoldedHelper(resolved, among: Array(byAddress.values)))
    }

    func testMissingParentFallsBackToTheHelper() {
        let (helper, byAddress) = chain(parentLive: false)
        let resolved = HcHelperChain.resolve(helper) { byAddress[$0] }
        XCTAssertEqual(resolved.name, "t1mn")
        XCTAssertFalse(HcHelperChain.isFoldedHelper(helper, among: Array(byAddress.values)))
    }

    func testParentCycleStopsAtTheFirstAncestor() {
        let (helper, byAddress) = chain(parentLive: true, cycle: true)
        let resolved = HcHelperChain.resolve(helper) { byAddress[$0] }
        XCTAssertEqual(resolved.name, "t1jv")
    }

    func testGrandparentChainStopsAfterThreeHops() {
        let a = target("t1a", parent: "t1b")
        let b = target("t1b", parent: "t1c")
        let c = target("t1c", parent: "t1d")
        let d = target("t1d", parent: "t1e")
        let e = target("t1e")
        let byAddress = Dictionary(uniqueKeysWithValues: [a, b, c, d, e].map { ($0.name, $0) })
        XCTAssertEqual(HcHelperChain.resolve(a) { byAddress[$0] }.name, "t1d")
    }

    func testHelperWithoutIdentityResolvesToItself() {
        let hint = RemoteSessionTarget(
            manager: .hc, name: "hc task", notificationEvent: "event",
            notificationBinary: String(repeating: "a", count: 64))
        XCTAssertEqual(HcHelperChain.resolve(hint) { _ in nil }.name, "hc task")
    }
}
