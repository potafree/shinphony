import AppCore
@testable import AppWiring
import Foundation
import Inventory
import Sessions
import ShinModels
import XCTest

final class HomeRenameResolverTests: XCTestCase {
    func testResolvesPushBackedAgentEntryToLiveTargetAndRejectsUnplacedPush() {
        let server = ServerProfile(id: "s1", name: "Mac mini", host: "h", port: 22, username: "me")
        let hcTarget = RemoteSessionTarget(
            manager: .hc, name: "t1", agent: "claude", activity: "blocked",
            hcCoreId: "c1", hcCreatedMs: 100, hcSpace: "Work", hcName: "Deploy")
        let route = AgentRouteContext(
            title: "Deploy", session: "default", thread: "th1", route: "evt1",
            multiplexer: "hc", window: "t1", agentSession: "as1")
        let agent = AgentConversation(
            id: "agent-1", title: "Deploy", mux: "hc",
            agent: "claude", state: .question, stateSource: .hook, since: Date(),
            route: route, window: "t1")
        let entry = AgentEntry(conversation: agent, hostId: "s1", hostName: "Mac mini")

        let tree = ConversationTree.build([
            MachineTreeInput(server: server, connected: true, discovered: [hcTarget])
        ])
        let resolved = HomeRenameResolver.resolve(
            rowId: "agent-1", serverId: "s1", tree: tree,
            sessions: [], servers: [server], agentEntries: [entry])
        XCTAssertEqual(resolved, .target(serverID: "s1", target: hcTarget))

        let unplaced = HomeRenameResolver.resolve(
            rowId: "push:evt-unknown", serverId: "s1", tree: tree,
            sessions: [], servers: [server], agentEntries: [entry])
        XCTAssertNil(unplaced)

        let orphanAgent = AgentConversation(
            id: "agent-orphan", title: "Ghost", mux: "hc",
            agent: "claude", state: .question, stateSource: .hook, since: Date(), window: "t999")
        let orphanEntry = AgentEntry(conversation: orphanAgent, hostId: "s1", hostName: "Mac mini")
        XCTAssertNil(HomeRenameResolver.resolve(
            rowId: "agent-orphan", serverId: "s1", tree: tree,
            sessions: [], servers: [server], agentEntries: [orphanEntry]))
    }

    func testTmuxPrefillUsesSessionCustomTitleInsteadOfWindowCommand() {
        let tmux = RemoteSessionTarget(
            manager: .tmux, name: "api", sessionId: "$1", serverPid: 10, sessionCreated: 500)
        let prefillCustom = HomeRenameResolver.prefillTitle(
            target: .target(serverID: "s1", target: tmux),
            fallbackTitle: "API Server · zsh",
            sessions: [],
            customTitles: ["s1": [tmux.withoutNotification().identity: "API Server"]]
        )
        XCTAssertEqual(prefillCustom, "API Server")

        let prefillDefault = HomeRenameResolver.prefillTitle(
            target: .target(serverID: "s1", target: tmux),
            fallbackTitle: "zsh",
            sessions: [],
            customTitles: [:]
        )
        XCTAssertEqual(prefillDefault, "api")
    }

    func testOpenTmuxPushResolvesToOpenSessionAndHelperResolvesThroughHelpers() {
        let server = ServerProfile(id: "s1", name: "Mac mini", host: "h", port: 22, username: "me")
        let tmux = RemoteSessionTarget(
            manager: .tmux, name: "api", sessionId: "$1", serverPid: 10, sessionCreated: 500)
        let openTmux = OpenSession(
            id: "tab-tmux", serverID: "s1", title: "API Server", target: tmux, hasCustomTitle: true)
        let tree = ConversationTree.build(
            [MachineTreeInput(
                server: server, connected: true,
                open: [OpenConversation(id: openTmux.id, title: openTmux.title, target: tmux, hasCustomTitle: true)],
                discovered: [tmux],
                tmuxWindows: [TreeTmuxWindow(sessionName: "api", index: 0, name: "zsh", active: true, paneCount: 1)])],
            customTitles: ["s1": [tmux.withoutNotification().identity: "API Server"]]
        )
        let tmuxRoute = AgentRouteContext(
            title: "zsh", session: "api", thread: "th1", route: "evt-t",
            multiplexer: "tmux", window: "zsh", agentSession: "s1")
        let tmuxPush = AgentEntry(
            conversation: AgentConversation(
                id: "agent-tmux", title: "zsh", mux: "tmux",
                agent: "claude", state: .question, stateSource: .hook, since: Date(),
                route: tmuxRoute, session: "api", window: "zsh"),
            hostId: "s1", hostName: "Mac mini")
        XCTAssertEqual(
            HomeRenameResolver.resolve(
                rowId: "agent-tmux", serverId: "s1", tree: tree,
                sessions: [openTmux], servers: [server], agentEntries: [tmuxPush]),
            .openSession(id: "tab-tmux")
        )

        let parentHc = RemoteSessionTarget(
            manager: .hc, name: "t1", agent: "claude", activity: "working",
            hcCoreId: "c1", hcCreatedMs: 100, hcSpace: "Work", hcName: "Parent")
        let childHc = RemoteSessionTarget(
            manager: .hc, name: "t2", agent: "codex", activity: "blocked",
            hcCoreId: "c1", hcCreatedMs: 200, hcSpace: "Work", hcParent: "t1", hcName: "Child Helper")
        let hcTree = ConversationTree.build([
            MachineTreeInput(server: server, connected: true, discovered: [parentHc, childHc])
        ])
        let childRoute = AgentRouteContext(
            title: "Child Helper", session: "default", thread: "th2", route: "evt-c",
            multiplexer: "hc", window: "t2", agentSession: "s2")
        let childConv = AgentConversation(
            id: "agent-child", title: "Child Helper", mux: "hc",
            agent: "codex", state: .question, stateSource: .hook, since: Date(),
            route: childRoute, window: "t2")
        let childEntry = AgentEntry(conversation: childConv, hostId: "s1", hostName: "Mac mini")

        XCTAssertEqual(
            HomeRenameResolver.resolve(
                rowId: "agent-child", serverId: "s1", tree: hcTree,
                sessions: [], servers: [server], agentEntries: [childEntry]),
            .target(serverID: "s1", target: childHc)
        )
        let mergedHc = HomePushStatus.apply(hcTree, views: ["s1": AgentHostView(conversations: [childConv])])
        XCTAssertEqual(mergedHc.needsYou.first?.title, "Child Helper")
    }

    func testPrefillUsesLiveHerdrTreeStoreNameWhenOpenSessionHasNoCustomTitle() {
        let store = HerdrTreeStore()
        let saved = RemoteSessionTarget(
            manager: .hc, name: "t5", agent: "codex",
            hcCoreId: "core-live", hcCreatedMs: 500, hcSession: "default", hcName: "Old HC")
        var live = saved
        live.hcName = "Live HC"
        live.hcNameKnown = true
        let rows = HcProvider.parseListJSON(#"{"terminals":[{"address":"t5","name":"Live HC"}]}"#)
        store.record(
            rows: rows, for: saved, serverID: "s1", source: .discoveryRead,
            startedEpoch: store.beginEpoch(),
            entries: [.init(target: live, status: nil, template: nil)])

        let open = OpenSession(
            id: "tab-hc", serverID: "s1", title: "Old HC", target: saved, hasCustomTitle: false)
        let prefill = HomeRenameResolver.prefillTitle(
            target: .openSession(id: "tab-hc"),
            fallbackTitle: "Old HC",
            sessions: [open],
            customTitles: [:],
            treeStore: store)
        XCTAssertEqual(prefill, "Live HC")
    }
}
