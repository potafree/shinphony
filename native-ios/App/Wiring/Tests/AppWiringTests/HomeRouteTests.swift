import AppCore
import AppWiring
import Inventory
import ShinModels
import XCTest

final class HomeRouteTests: XCTestCase {
    private let server = ServerProfile(id: "s1", name: "Studio", host: "studio.example", port: 22, username: "me")
    private let hc = RemoteSessionTarget(manager: .hc, name: "agent")

    private func tree(open: [OpenConversation] = [], discovered: [RemoteSessionTarget] = []) -> ConversationTree {
        ConversationTree.build([MachineTreeInput(server: server, connected: true, open: open, discovered: discovered)])
    }

    func testNewSessionRowOpensAPlainShellOnASavedServer() {
        let route = HomeRouting.route(selection: "new-session:s1", tree: nil, sessions: [], servers: [server])
        XCTAssertEqual(route, .open(serverID: "s1", target: nil))
    }

    func testNewSessionRowOfAnUnsavedServerOpensNothing() {
        XCTAssertEqual(HomeRouting.route(selection: "new-session:gone", tree: nil, sessions: [], servers: [server]), .none)
    }

    func testADiscoveredTreeRowOpensItsTarget() throws {
        let tree = tree(discovered: [hc])
        let conversation = try XCTUnwrap(tree.machines.first?.groups.flatMap(\.conversations).first { $0.target != nil })
        let route = HomeRouting.route(selection: conversation.id, tree: tree, sessions: [], servers: [server])
        XCTAssertEqual(route, .open(serverID: "s1", target: conversation.target))
    }

    func testARowOfAnOpenSessionFocusesIt() {
        let session = OpenSession(id: "open-1", serverID: "s1", title: "shell")
        let route = HomeRouting.route(
            selection: "open-1", tree: tree(open: [OpenConversation(id: "open-1", title: "shell")]),
            sessions: [session], servers: [server])
        XCTAssertEqual(route, .focus(sessionID: "open-1"))
    }

    func testAnUnknownRowOpensNothingAndNeverAPlainShell() {
        XCTAssertEqual(HomeRouting.route(selection: "older:s1", tree: tree(), sessions: [], servers: [server]), .none)
        XCTAssertEqual(HomeRouting.route(selection: "agent-x", tree: tree(), sessions: [], servers: [server]), .none)
    }

    func testTheHomeAddButtonIsAMenuOnceAComputerExists() {
        XCTAssertEqual(HomeRouting.addButton(servers: [server]), .menu)
    }

    func testWithNoComputerTheAddButtonGoesStraightToAddingOne() {
        XCTAssertEqual(HomeRouting.addButton(servers: []), .addComputer)
    }

    func testAComputerRowEditsAndDeletesFromItsMenu() {
        let studio = ServerProfile(id: "s1", name: "Studio", host: "studio.example", port: 22, username: "me")
        let lab = ServerProfile(id: "s2", name: "Lab", host: "lab.example", port: 22, username: "me")
        XCTAssertEqual(HomeRouting.addMenu(servers: [studio, lab]), [
            .addComputer, .addManually, .importSshConfig, .importKey,
            .edit(serverID: "s1", name: "Studio"), .edit(serverID: "s2", name: "Lab"),
            .duplicate(serverID: "s1", name: "Studio"), .duplicate(serverID: "s2", name: "Lab"),
            .delete(serverID: "s1", name: "Studio"), .delete(serverID: "s2", name: "Lab"),
        ])
        XCTAssertEqual(HomeRouting.addMenu(servers: []), [.addComputer, .addManually, .importSshConfig, .importKey])
    }

    /// NR-99 (Dart "Home has one recent workspace, bounded others and distinct creation actions"): the native
    /// Home has no workspaces; its creation actions are distinct and pairing comes first, with or without computers.
    func testHomeOffersDistinctCreationActionsPairingFirst() {
        let studio = ServerProfile(id: "s1", name: "Studio", host: "studio.example", port: 22, username: "me")
        XCTAssertEqual(HomeRouting.addComputerMenu, [.addComputer, .addManually, .importSshConfig])
        for servers in [[ServerProfile](), [studio]] {
            let creation = HomeRouting.addMenu(servers: servers).filter {
                if case .edit = $0 { return false }
                if case .duplicate = $0 { return false }
                if case .delete = $0 { return false }
                return true
            }
            XCTAssertEqual(creation.first, .addComputer)
            XCTAssertEqual(Set(creation.map { "\($0)" }).count, creation.count, "distinct")
        }
    }
}
