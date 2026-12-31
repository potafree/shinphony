import AppCore
import AppWiring
import Inventory
import ShinModels
import XCTest

/// R2a (#670): Continue Working is fed from the registry's open sessions, keyed by their Home tree ids, and the
/// card/header "new-session:<id>" selection opens a new session on that computer.
final class HomeRecentsTests: XCTestCase {
    private let studio = ServerProfile(id: "s1", name: "Studio", host: "studio.example", port: 22, username: "me")

    func testRecentCandidatesAreOpenSessionsWithTreeIds() throws {
        var a = OpenSession(id: "open-1", serverID: "s1", title: "zsh", lastOpenedAt: Date(timeIntervalSince1970: 100))
        a.status = .connected
        let b = OpenSession(id: "open-2", serverID: "s1", title: "logs", lastOpenedAt: Date(timeIntervalSince1970: 200))
        let placeholder = OpenSession(id: "open-3", serverID: "s1", title: "", isPlaceholder: true)
        let snapshot = RegistrySnapshot(sessions: [a, b, placeholder])
        let tree = HomeTree.build(servers: [studio], snapshot: snapshot, discovered: [:])
        let candidates = HomeTree.recentCandidates(snapshot: snapshot, tree: tree, needsYouIds: ["tab:open-2"])
        XCTAssertEqual(candidates.map(\.id), ["tab:open-1", "tab:open-2"])
        XCTAssertEqual(candidates.map(\.serverId), ["s1", "s1"])
        XCTAssertEqual(candidates.map(\.connected), [true, false])
        XCTAssertEqual(candidates.map(\.needsYou), [false, true])
        XCTAssertEqual(candidates[1].focusedAt, Date(timeIntervalSince1970: 200))
        for candidate in candidates { XCTAssertNotNil(tree.location(of: candidate.id), candidate.id) }
    }

    func testSnapshotKeyIsTheOpenSessionId() {
        XCTAssertEqual(HomeTree.openSessionId(cardId: "tab:open-1"), "open-1")
        XCTAssertEqual(HomeTree.openSessionId(cardId: "open-1"), "open-1")
    }

    func testNewSessionSelection() {
        XCTAssertEqual(HomeRouting.newSessionServer(selection: "new-session:s1"), "s1")
        XCTAssertNil(HomeRouting.newSessionServer(selection: "tab:open-1"))
        XCTAssertNil(HomeRouting.newSessionServer(selection: "new-session:"))
    }
}
