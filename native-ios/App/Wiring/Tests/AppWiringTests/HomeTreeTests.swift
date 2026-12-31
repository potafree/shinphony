import AppCore
import AppWiring
import Inventory
import ShinModels
import XCTest

final class HomeTreeTests: XCTestCase {
    private let studio = ServerProfile(id: "s1", name: "Studio", host: "studio.example", port: 22, username: "me")
    private let lab = ServerProfile(id: "s2", name: "Lab", host: "lab.example", port: 22, username: "me")

    func testMobileHomeOpensActiveTerminalSessions() throws {
        var session = OpenSession(id: "open-1", serverID: "s1", title: "zsh")
        session.status = .connected
        let tree = HomeTree.build(servers: [studio, lab], snapshot: RegistrySnapshot(sessions: [session]), discovered: [:])
        let location = try XCTUnwrap(tree.location(of: "tab:open-1"))
        XCTAssertEqual(location.machine.server.id, "s1")
        XCTAssertEqual(
            HomeRouting.route(selection: "tab:open-1", tree: tree, sessions: [session], servers: [studio, lab]),
            .focus(sessionID: "open-1"))
    }

    func testServerRowsShowConnectionBadgesAndRemoteDetails() {
        var session = OpenSession(id: "open-1", serverID: "s1", title: "zsh")
        session.status = .connected
        let hc = RemoteSessionTarget(manager: .hc, name: "t1a", hcCoreId: "core1", hcCreatedMs: 1)
        let tree = HomeTree.build(
            servers: [studio, lab], snapshot: RegistrySnapshot(sessions: [session]),
            discovered: ["s2": TreeDiscovery(targets: [hc])])
        XCTAssertEqual(tree.machines.map(\.server.id), ["s1", "s2"])
        // #732: a read alone is not a live connection — s2 has no tab and no pooled connection, so it stays offline.
        XCTAssertEqual(tree.machines.map(\.connected), [true, false])
        XCTAssertTrue(tree.machines[1].groups.flatMap(\.conversations).contains { $0.target?.identity == hc.identity })
    }

    /// #732: the header follows the pool's live connection, so a live `home:`/`tree:` session is connected even
    /// without an open tab, and a failed read stays offline.
    func testAComputerWithALivePoolConnectionIsConnectedWithoutATab() {
        let live = HomeTree.build(servers: [studio], snapshot: RegistrySnapshot(), discovered: [:], live: ["s1"])
        XCTAssertEqual(live.machines.first?.connected, true)
        XCTAssertEqual(live.machines.first?.stateLabel.contains("Connected"), true)
        let offline = HomeTree.build(
            servers: [studio], snapshot: RegistrySnapshot(),
            discovered: ["s1": TreeDiscovery(failure: "Can't reach this computer.")], live: [])
        XCTAssertEqual(offline.machines.first?.connected, false)
        XCTAssertEqual(offline.machines.first?.stateLabel, "Not connected")
    }

    func testAHostWithoutDiscoveryKeepsItsError() {
        let tree = HomeTree.build(
            servers: [studio], snapshot: RegistrySnapshot(),
            discovered: ["s1": TreeDiscovery(failure: "Detection timed out. Refresh to try again.")])
        XCTAssertEqual(tree.machines.first?.error, "Detection timed out. Refresh to try again.")
    }
}
