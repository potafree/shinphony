import AppCore
import AppWiring
import Inventory
import Sessions
import ShinModels
import XCTest

@MainActor
final class SessionDisplayProjectionTests: XCTestCase {
    func testScopedTargetAndTabFallbackChooseSameTitleAcrossSurfaces() {
        let target = RemoteSessionTarget(manager: .hc, name: "t1", hcCoreId: "core", hcCreatedMs: 1, hcName: "Project")
        let session = OpenSession(id: "tab", serverID: "s1", title: "Old", target: target, hasCustomTitle: false)
        XCTAssertEqual(SessionDisplayProjection.title(for: session).primary, "Project")
        XCTAssertEqual(SessionDisplayProjection.title(for: session, liveTarget: target).primary, "Project")
        let server = ServerProfile(id: "s1", name: "Studio", host: "studio.example", port: 22, username: "dev")
        let store = HerdrTreeStore()
        let snapshot = RegistrySnapshot(sessions: [session])
        let tree = HomeTree.build(servers: [server], snapshot: snapshot, discovered: [:], treeStore: store)
        XCTAssertEqual(SessionDisplayProjection.conversation(for: session, tree: tree)?.title, "Project")
        XCTAssertEqual(SessionDisplayProjection.header(for: session, host: "Studio", treeStore: store).title, "Project")
        let tab = OpenSession(id: "plain", serverID: "s1", title: "Shell")
        let plainTree = HomeTree.build(servers: [server], snapshot: .init(sessions: [tab]), discovered: [:], treeStore: store)
        XCTAssertEqual(SessionDisplayProjection.conversation(for: tab, tree: plainTree)?.title, "Shell")
        let wiring = QuickSwitcherAppWiring()
        XCTAssertEqual(wiring.switcherSession(for: session, hostTitle: "Studio", sessions: [session], treeStore: store).name, "Project")
        XCTAssertEqual(wiring.project(sessions: [session], currentID: session.id, previousID: nil, treeStore: store, needsYouIDs: []).current?.title, "Project")
    }

    func testForeignAndStaleHCNamesCannotOverrideCurrentBinding() {
        let target = RemoteSessionTarget(manager: .hc, name: "t1", hcCoreId: "core", hcCreatedMs: 1, hcName: "Current")
        let session = OpenSession(id: "tab", serverID: "s1", title: "Old", target: target, hasCustomTitle: false)
        var foreign = target
        foreign.hcCoreId = "other"
        foreign.hcName = "Wrong"
        XCTAssertEqual(SessionDisplayProjection.title(for: session, liveTarget: foreign).primary, "Current")
        foreign.hcCoreId = "core"
        foreign.hcCreatedMs = 2
        XCTAssertEqual(SessionDisplayProjection.title(for: session, liveTarget: foreign).primary, "Current")
        let store = HerdrTreeStore()
        let rows = HcProvider.parseListJSON(#"{"terminals":[{"address":"t1","name":"Wrong"}]}"#)
        store.record(rows: rows, for: target, serverID: "foreign", source: .discoveryRead,
            startedEpoch: store.beginEpoch(), entries: [.init(target: target, status: nil, template: nil)])
        XCTAssertNil(SessionDisplayProjection.liveTarget(for: session, treeStore: store))
        var renamed = target
        renamed.hcName = "New"
        let epoch = store.beginEpoch()
        store.record(rows: rows, for: target, serverID: "s1", source: .discoveryRead,
            startedEpoch: epoch, entries: [.init(target: renamed, status: nil, template: nil)])
        XCTAssertEqual(SessionDisplayProjection.title(for: session, treeStore: store).primary, "New")
        store.markStale(for: target, serverID: "s1", startedEpoch: store.beginEpoch())
        XCTAssertEqual(SessionDisplayProjection.title(for: session, treeStore: store).primary, "Current")
    }

    func testUnnamedHcSessionProjectsSpaceAcrossHomeHeaderSwitcherRailWidgetAndLiveActivity() {
        let now = Date(timeIntervalSince1970: 1_766_000_000)
        let target = RemoteSessionTarget(
            manager: .hc, name: "t1", directory: "/repos/Shinphony", agent: "codex", activity: "working",
            observedAt: now, hcCoreId: "core", hcCreatedMs: 1, hcSpace: "Shinphony", hcSpaceId: "sp1",
            hcTitle: "Codex — Auto"
        )
        let session = OpenSession(id: "tab", serverID: "s1", title: "Codex — Old", target: target, hasCustomTitle: false)
        let server = ServerProfile(id: "s1", name: "Studio", host: "studio.example", port: 22, username: "dev")
        let store = HerdrTreeStore()
        let tree = HomeTree.build(servers: [server], snapshot: RegistrySnapshot(sessions: [session]), discovered: [:], treeStore: store)

        XCTAssertEqual(SessionDisplayProjection.title(for: session, treeStore: store).primary, "Shinphony")
        let header = SessionDisplayProjection.header(for: session, host: "Studio", treeStore: store)
        XCTAssertEqual(header.title, "Shinphony")
        XCTAssertEqual(header.subtitle, "Codex · Studio")
        XCTAssertEqual(SessionDisplayProjection.conversation(for: session, tree: tree)?.title, "Shinphony")

        let wiring = QuickSwitcherAppWiring()
        XCTAssertEqual(wiring.switcherSession(for: session, hostTitle: "Studio", sessions: [session], treeStore: store).name, "Shinphony")
        XCTAssertEqual(wiring.project(sessions: [session], currentID: session.id, previousID: nil, treeStore: store, needsYouIDs: []).current?.title, "Shinphony")

        let pulse = WidgetPulseProjection.build(tree: tree, needsYou: [], privateMode: false, now: now)
        XCTAssertEqual(pulse.items.first?.title, "Shinphony")
        let board = LiveActivityLocalBoard.build(forHostId: "s1", from: pulse)
        XCTAssertEqual(board.items.first?.title, "Shinphony")
    }

    func testHerdrHelperTabsBreadcrumbUsesProjectedParentTitleNotStaleStoredOpenTitle() {
        let parentTarget = RemoteSessionTarget(
            manager: .hc, name: "t2sh", directory: "/repos/Shinphony",
            hcCoreId: "core1", hcCreatedMs: 1, hcSpace: "Shinphony", hcTitle: "Codex — Auto"
        )
        let helperTarget = RemoteSessionTarget(
            manager: .hc, name: "t36k", hcCoreId: "core1", hcCreatedMs: 2, hcParent: "t2sh"
        )
        let parent = OpenSession(id: "P", serverID: "s1", title: "Codex — Old", target: parentTarget, status: .connected, hasCustomTitle: false)
        let helper = OpenSession(id: "H", serverID: "s1", title: "Helper", target: helperTarget, status: .connected, hasCustomTitle: false)
        var tabs = HerdrHelperTabs()
        tabs.opened(child: "H", target: helperTarget, parent: "P")
        let snapshot = RegistrySnapshot(sessions: [parent, helper], activeID: "H")
        XCTAssertEqual(
            tabs.breadcrumb(for: "H", in: snapshot, blockedSiblings: 1),
            .parentBreadcrumb(parentTitle: "Shinphony", parentAddress: "t2sh", blockedSiblings: 1)
        )
    }
}
