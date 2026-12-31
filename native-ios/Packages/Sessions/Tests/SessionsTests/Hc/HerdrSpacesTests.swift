import Foundation
import ShinModels
import XCTest
@testable import Sessions

final class HerdrSpacesTests: XCTestCase {
    private let op = "0123456789abcdef0123456789abcdef"

    private func hc(_ address: String, space: String? = nil, spaceId: String? = nil) -> RemoteSessionTarget {
        RemoteSessionTarget(
            manager: .hc, name: address, hcCoreId: "core-a", hcCreatedMs: 100,
            hcSpace: space, hcSpaceId: spaceId)
    }

    private func labels(_ request: RemoteSessionCreateRequest) -> [String: String] {
        ((HcProvider.runParams(request)["labels"] as? [String: Any]) ?? [:])
            .compactMapValues { $0 as? String }
    }

    func testExistingSpaceLabels() {
        let request = RemoteSessionCreateRequest(
            manager: .hc, operationId: op, name: "shell-1",
            inSpace: "sp0128808a207f07ef5f886c6ea30bc477",
            inTab: "tb9f0e1d2c3b4a59687766554433221100")
        XCTAssertEqual(labels(request), [
            "shinphony.operation": op,
            "herdr.space": "sp0128808a207f07ef5f886c6ea30bc477",
            "herdr.tab": "tb9f0e1d2c3b4a59687766554433221100",
        ])
    }

    func testNewSpaceAlsoNamesItWhere() {
        let request = RemoteSessionCreateRequest(
            manager: .hc, operationId: op, name: "shell-1",
            inSpace: "sp0128808a207f07ef5f886c6ea30bc477",
            inTab: "tb9f0e1d2c3b4a59687766554433221100",
            newSpace: "Shinphony")
        XCTAssertEqual(labels(request)["where"], "Shinphony / 1")
        XCTAssertEqual(labels(request)["herdr.tab"], "tb9f0e1d2c3b4a59687766554433221100")
    }

    func testNoSpaceOnlyOperationLabel() {
        let request = RemoteSessionCreateRequest(
            manager: .hc, operationId: op, name: "shell-1")
        XCTAssertEqual(labels(request), ["shinphony.operation": op])
    }

    func testIdsSpTbAnd32RandomHexCharacters() {
        let fixed: (Int) -> [UInt8] = { count in (0..<count).map { UInt8($0 & 0xff) } }
        let a = HerdrSpaces.newId("sp", randomBytes: fixed)
        let b = HerdrSpaces.newId("tb", randomBytes: fixed)
        XCTAssertEqual(a, "sp000102030405060708090a0b0c0d0e0f")
        XCTAssertEqual(b, "tb000102030405060708090a0b0c0d0e0f")
        XCTAssertNotEqual(HerdrSpaces.newId("sp"), HerdrSpaces.newId("sp"))
        for id in [HerdrSpaces.newId("sp"), HerdrSpaces.newId("tb")] {
            XCTAssertEqual(id.count, 34)
            XCTAssertTrue(matchesPattern(String(id.dropFirst(2)), "^[0-9a-f]{32}$"))
        }
    }

    func testValidationTabAndNewSpaceOnlyForHcInASpace() {
        func request(
            space: String? = "sp0128808a207f07ef5f886c6ea30bc477",
            tab: String? = "tb9f0e1d2c3b4a59687766554433221100",
            name: String? = nil,
            manager: RemoteSessionManager = .hc
        ) -> RemoteSessionCreateRequest {
            RemoteSessionCreateRequest(
                manager: manager, operationId: op, name: "shell-1",
                inSpace: space, inTab: tab, newSpace: name)
        }
        XCTAssertTrue(request().isValid)
        XCTAssertTrue(request(name: "Shinphony").isValid)
        XCTAssertTrue(request(name: "My Project (2)").isValid)
        XCTAssertFalse(request(space: nil).isValid)
        XCTAssertFalse(request(space: nil, tab: nil, name: "x").isValid)
        XCTAssertFalse(request(tab: "tb 1").isValid)
        XCTAssertFalse(request(name: "").isValid)
        XCTAssertFalse(request(name: "  ").isValid)
        XCTAssertFalse(request(name: "a\nb").isValid)
        XCTAssertFalse(request(name: "a\u{202e}b").isValid)
        XCTAssertFalse(request(name: String(repeating: "x", count: 129)).isValid)
        XCTAssertFalse(request(manager: .tmux).isValid)
    }

    func testLabelDefaultSpaceChoice() {
        let shinphony = HerdrSpace(id: "sp-a", name: "Shinphony", live: 2)
        let lower = HerdrSpace(id: "sp-b", name: "shinphony", live: 5)
        let busy = HerdrSpace(id: "sp-c", name: "Shinphony", live: 4)
        let other = HerdrSpace(id: "sp-d", name: "Hook", live: 1)
        func check(_ spaces: [HerdrSpace], _ folder: String, _ kind: HerdrSpaceKind, _ id: String?) {
            let choice = HerdrSpaces.defaultFor(spaces, folder)
            XCTAssertEqual(choice.kind, kind)
            XCTAssertEqual(choice.space?.id, id)
        }
        check([other, shinphony], "Shinphony", .existing, "sp-a")
        check([lower, shinphony], "Shinphony", .existing, "sp-a")
        check([lower, other], "SHINPHONY", .existing, "sp-b")
        check([shinphony, busy], "Shinphony", .existing, "sp-c")
        check([other], "Shinphony", .create, nil)
        check([], "Shinphony", .create, nil)
    }

    func testFolderNameLastComponentHomeOrBlankSessionName() {
        XCTAssertEqual(HerdrSpaces.folderName("/Volumes/work/repos/Shinphony", "s"), "Shinphony")
        XCTAssertEqual(HerdrSpaces.folderName("/srv/app/", "s"), "app")
        XCTAssertEqual(HerdrSpaces.folderName("C:\\work\\Hook", "s"), "Hook")
        XCTAssertEqual(HerdrSpaces.folderName("", "shell-1"), "shell-1")
        XCTAssertEqual(HerdrSpaces.folderName("  ", "shell-1"), "shell-1")
        XCTAssertEqual(HerdrSpaces.folderName("/", "shell-1"), "shell-1")
        XCTAssertEqual(HerdrSpaces.folderName("~", "shell-1"), "shell-1")
        XCTAssertEqual(HerdrSpaces.folderName("/Users/carol", "shell-1"), "shell-1")
        XCTAssertEqual(HerdrSpaces.folderName("/home/carol/", "shell-1"), "shell-1")
        XCTAssertEqual(HerdrSpaces.folderName("/root", "shell-1"), "shell-1")
        XCTAssertEqual(HerdrSpaces.folderName("C:\\Users\\carol", "shell-1"), "shell-1")
        XCTAssertEqual(HerdrSpaces.folderName("/Users/carol/code", "s"), "code")
        XCTAssertEqual(HerdrSpaces.folderName("C:\\", "shell-1"), "shell-1")
        XCTAssertEqual(HerdrSpaces.folderName("/srv/" + String(repeating: "x", count: 80), "s").count, 64)
    }

    func testSpacesFromTheHostNamedOnesLiveTerminalsCounted() {
        let spaces = HerdrSpaces.of([
            hc("t1", space: "Shinphony", spaceId: "sp-a"),
            hc("t2", space: "Shinphony", spaceId: "sp-a"),
            hc("t3", space: "Hook", spaceId: "sp-d"),
            hc("t4", spaceId: "sp-x"),
            hc("t5"),
            RemoteSessionTarget(manager: .tmux, name: "t6", hcSpace: "Nope", hcSpaceId: "sp-t"),
        ])
        XCTAssertEqual(spaces.map { [$0.id, $0.name, String($0.live)] }, [
            ["sp-d", "Hook", "1"],
            ["sp-a", "Shinphony", "2"],
        ])
    }

    func testDefaultsToTheSpaceNamedAfterTheFolder() {
        let sessions = [hc("t1", space: "Shinphony", spaceId: "sp-a")]
        let folder = HerdrSpaces.folderName("/Volumes/work/repos/Shinphony", "shell-1")
        let choice = HerdrSpaces.defaultFor(HerdrSpaces.of(sessions), folder)
        XCTAssertEqual(choice.kind, .existing)
        XCTAssertEqual(choice.space?.id, "sp-a")
        let request = RemoteSessionCreateRequest(
            manager: .hc, operationId: op, name: "shell-1",
            inSpace: choice.space?.id, inTab: HerdrSpaces.newId("tb"))
        XCTAssertTrue(request.isValid)
        XCTAssertEqual(labels(request)["herdr.space"], "sp-a")
    }

    func testNoMatchingSpaceANewSpaceNamedAfterTheFolder() {
        let folder = HerdrSpaces.folderName("/srv/Hook", "shell-1")
        let choice = HerdrSpaces.defaultFor([], folder)
        XCTAssertEqual(choice.kind, .create)
        let spaceId = HerdrSpaces.newId("sp")
        let request = RemoteSessionCreateRequest(
            manager: .hc, operationId: op, name: "shell-1",
            inSpace: spaceId, newSpace: folder)
        XCTAssertTrue(request.isValid)
        XCTAssertEqual(labels(request)["where"], "Hook / 1")
        XCTAssertTrue(spaceId.hasPrefix("sp"))
        XCTAssertTrue(matchesPattern(String(spaceId.dropFirst(2)), "^[0-9a-f]{32}$"))
    }

    func testNoNewSpaceWhenASpaceHasExactlyTheFolderName() {
        let spaces = [HerdrSpace(id: "sp-a", name: "Shinphony", live: 1)]
        XCTAssertFalse(HerdrSpaces.offersNewSpace(spaces, "Shinphony"))
        XCTAssertTrue(HerdrSpaces.offersNewSpace(spaces, "shinphony"))
        XCTAssertTrue(HerdrSpaces.offersNewSpace([], "Shinphony"))
    }

    func testExistingOperationLookupParams() {
        let params = HcProvider.existingOperationParams(operationId: op)
        XCTAssertEqual(params["all"] as? Bool, true)
        XCTAssertEqual(
            (params["labels"] as? [String: Any])?["shinphony.operation"] as? String, op)
        let again = HcProvider.runParams(RemoteSessionCreateRequest(
            manager: .hc, operationId: op, name: "shell-1"))
        XCTAssertEqual(
            ((again["labels"] as? [String: Any])?["shinphony.operation"] as? String), op)
    }
}
