import Foundation
import ShinModels
import XCTest
@testable import Sessions

final class HcIdentityProtocolTests: XCTestCase {
    private func target(
        address: String = "t1", created: Int = 100, pid: Int? = 42,
        coreId: String? = "core-a", parent: String? = nil,
        displayName: String? = nil, socket: String? = "/private/local-only"
    ) -> RemoteSessionTarget {
        RemoteSessionTarget(
            manager: .hc, name: address, hcCoreId: coreId, hcCreatedMs: created,
            hcPid: pid, hcSocket: socket, hcParent: parent, displayName: displayName)
    }

    func testKeptProgramPidChangeMatchesTheSameTerminal() {
        let before = target(pid: 42)
        let after = target(pid: 4242)
        XCTAssertEqual(after.identity, before.identity)
        XCTAssertTrue(after.sameIdentity(before))
        XCTAssertTrue(after.sameHcTerminal(before))
    }

    func testCoreRestartWithTheSameAddressAndCreatedMsMatches() {
        let before = target(coreId: "core-a")
        let after = target(coreId: "core-b")
        XCTAssertNotEqual(after.identity, before.identity)
        XCTAssertTrue(after.sameIdentity(before))
        XCTAssertTrue(after.sameHcTerminal(before))
    }

    func testExplicitHookSocketMatchesADefaultSocketSnapshot() {
        let picker = target(socket: nil)
        let hook = target()
        XCTAssertTrue(hook.sameIdentity(picker))
        XCTAssertTrue(hook.sameHcTerminal(picker))
        var named = target()
        named.hcSession = "work"
        XCTAssertFalse(named.sameIdentity(hook))
    }

    func testRecreatedTerminalNewCreatedMsDoesNotMatch() {
        let before = target(created: 100)
        let after = target(created: 101)
        XCTAssertFalse(after.sameIdentity(before))
        XCTAssertFalse(after.sameHcTerminal(before))
    }

    func testOldStoredTargetsKeepTheirPidButReattachByTheStablePart() throws {
        let stored = target(pid: 7)
        XCTAssertEqual(stored.hcPid, 7)
        XCTAssertEqual(stored.identity, target(pid: 9000).identity)
        XCTAssertTrue(stored.sameIdentity(target(pid: 9000)))
        let restored = try JSONDecoder().decode(
            RemoteSessionTarget.self, from: JSONEncoder().encode(stored))
        XCTAssertEqual(restored.hcPid, 7)
        XCTAssertTrue(restored.hasHcIdentity)
        var withoutPid = target()
        withoutPid.hcPid = nil
        XCTAssertTrue(withoutPid.hasHcIdentity)
    }

    func testKnownAndKnownEqualTheSameTerminal() {
        func hc(_ created: Int?) -> RemoteSessionTarget {
            RemoteSessionTarget(
                manager: .hc, name: "t2",
                hcCoreId: created == nil ? nil : "core", hcCreatedMs: created)
        }
        XCTAssertTrue(hc(5).sameHcTerminal(hc(5)))
    }

    func testKnownAndKnownUnequalARecreatedTerminal() {
        func hc(_ created: Int?) -> RemoteSessionTarget {
            RemoteSessionTarget(
                manager: .hc, name: "t2",
                hcCoreId: created == nil ? nil : "core", hcCreatedMs: created)
        }
        XCTAssertFalse(hc(5).sameHcTerminal(hc(6)))
    }

    func testUnknownAndKnownTheSameAddressIsTheSameTerminal() {
        func hc(_ created: Int?) -> RemoteSessionTarget {
            RemoteSessionTarget(
                manager: .hc, name: "t2",
                hcCoreId: created == nil ? nil : "core", hcCreatedMs: created)
        }
        XCTAssertTrue(hc(nil).sameHcTerminal(hc(5)))
        XCTAssertTrue(hc(5).sameHcTerminal(hc(nil)))
    }

    func testUnknownAndUnknownTheSameAddressIsTheSameTerminal() {
        func hc() -> RemoteSessionTarget {
            RemoteSessionTarget(manager: .hc, name: "t2")
        }
        XCTAssertTrue(hc().sameHcTerminal(hc()))
    }

    func testAnotherAddressAnotherHcSessionOrAnotherManagerIsNot() {
        func hc(_ address: String = "t2", session: String = "default") -> RemoteSessionTarget {
            RemoteSessionTarget(manager: .hc, name: address, hcSession: session)
        }
        XCTAssertFalse(hc().sameHcTerminal(hc("t3")))
        XCTAssertFalse(hc().sameHcTerminal(hc(session: "other")))
        XCTAssertFalse(hc().sameHcTerminal(
            RemoteSessionTarget(manager: .tmux, name: "t2")))
    }

    private var hello: [String: Any] {
        [
            "generation": 1,
            "core": ["id": "core-a"],
            "methods": ["terminal.list", "terminal.attach"],
        ]
    }

    private func row(
        address: String = "t1", name: String? = nil,
        labels: [String: Any]? = nil, status: Any? = nil,
        foreground: [String: Any]? = nil, parent: String? = nil,
        cwd: String = "/Volumes/work/repos/Shinphony"
    ) -> [String: Any] {
        var row: [String: Any] = [
            "address": address,
            "labels": labels ?? ["where": "Shinphony / 1"],
            "foreground": foreground ?? ["argv": ["/bin/zsh", "-l"], "name": "zsh", "cwd": cwd],
            "created_ms": 100,
            "pid": 42,
            "cwd": cwd,
            "state": "live",
            "reason": NSNull(),
            "title": "terminal",
        ]
        if let name { row["name"] = name }
        if let status { row["status"] = status }
        if let parent { row["parent"] = parent }
        return row
    }

    private func parse(_ rows: [[String: Any]]) throws -> [RemoteSessionTarget] {
        try HcProvider.parseSnapshot(hello, ["terminals": rows], windows: false)
    }

    func testNameWinsThenAppPlusSpaceThenProgramPlusFolderThenId() throws {
        let targets = try parse([
            row(address: "t1", name: "pi-ghostty-s6"),
            row(address: "t2", status: ["app": "claude-code", "state": "working"]),
            row(address: "t3"),
            row(address: "t4", labels: [:], foreground: ["argv": [String]()], cwd: ""),
        ])
        func title(_ address: String) -> String {
            targets.first { $0.name == address }?.title ?? ""
        }
        XCTAssertEqual(title("t1"), "pi-ghostty-s6")
        XCTAssertEqual(title("t2"), "Shinphony")
        XCTAssertEqual(title("t3"), "Shinphony")
        XCTAssertEqual(title("t4"), "t4")
    }

    func testTwoPiHelpersInOneLocationGetDistinctTitles() throws {
        let targets = try parse([
            row(address: "t1mn", name: "pi-ghostty-s6", parent: "t1jv"),
            row(address: "t1mp", name: "pi-selection", parent: "t1jv"),
        ])
        XCTAssertEqual(Set(targets.map(\.title)).count, 2)
        XCTAssertTrue(targets.allSatisfy { $0.title != "Shinphony / 1" })
    }

    func testHerdrSpaceTabPinAndParentRoundTripAsMetadata() throws {
        let parsed = try XCTUnwrap(parse([
            row(
                address: "t1jv",
                labels: [
                    "where": "Shinphony / 2",
                    "herdr.space": "sp123",
                    "herdr.tab": "tb456",
                    "herdr.pinned": "1",
                ],
                status: ["app": "pi"],
                parent: "t1jv"),
        ]).first)
        XCTAssertEqual(parsed.hcSpace, "Shinphony")
        XCTAssertEqual(parsed.hcTabIndex, 2)
        XCTAssertEqual(parsed.hcSpaceId, "sp123")
        XCTAssertEqual(parsed.hcTabId, "tb456")
        XCTAssertEqual(parsed.hcPinned, true)
        XCTAssertEqual(parsed.hcParent, "t1jv")
        let restored = try JSONDecoder().decode(
            RemoteSessionTarget.self, from: JSONEncoder().encode(parsed))
        XCTAssertEqual(restored.hcSpaceId, "sp123")
        XCTAssertEqual(restored.hcTabIndex, 2)
        XCTAssertEqual(restored.hcPinned, true)
        XCTAssertEqual(restored.hcParent, "t1jv")
        XCTAssertEqual(restored.title, parsed.title)
    }

    func testHcGetJSONParsesWithTheSameTitleAndParentRules() throws {
        let raw = try XCTUnwrap(JSONSerialization.data(withJSONObject: row(
            address: "t1mn", name: "pi-ghostty-s6",
            status: ["app": "pi", "state": "done"], parent: "t1jv")))
        let parsed = try XCTUnwrap(HcProvider.parseTerminalJSON(
            String(decoding: raw, as: UTF8.self), coreId: "core-a", windows: false))
        XCTAssertEqual(parsed.name, "t1mn")
        XCTAssertEqual(parsed.hcParent, "t1jv")
        XCTAssertEqual(parsed.title, "pi-ghostty-s6")
        XCTAssertEqual(parsed.activity, "done")
        XCTAssertNil(HcProvider.parseTerminalJSON("{", coreId: "core-a", windows: false))
        XCTAssertTrue(try HcProvider.getCommand("t1jv", windows: false).contains("get 't1jv' --json"))
    }
}
