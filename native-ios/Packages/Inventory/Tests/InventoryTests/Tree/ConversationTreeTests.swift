import Foundation
import XCTest
@testable import Inventory
import ShinModels

final class ConversationTreeTests: XCTestCase {

    func testEqualTimestampRemoteRenameAndClearRespectManualTitle() {
        var saved = hc("t1", observedAt: t(1))
        saved.hcName = "Old"
        var live = saved
        live.hcName = "New"
        live.hcNameKnown = true
        var open = OpenConversation(id: "tab", title: "Old", target: saved, hasCustomTitle: false)
        func title() -> String? { build(machine(open: [open], discovered: [live])).groups.first?.conversations.first?.title }
        XCTAssertEqual(title(), "New")
        live.hcName = nil
        XCTAssertEqual(title(), "Shinphony")
        open.hasCustomTitle = true
        XCTAssertEqual(title(), "Old")
        open.hasCustomTitle = nil
        XCTAssertEqual(title(), "Old")
    }

    func testTargetLevelCustomTitleAppliesToUnopenedAndNonCustomOpenTabsWhileExplicitOpenTitleWins() {
        var unopened = hc("t1", observedAt: t(1))
        unopened.hcName = "Remote HC"
        unopened.hcSpace = "Space"
        unopened.directory = "/repos/app"

        let openAuto = OpenConversation(
            id: "tab-auto", title: "Remote HC", target: hc("t2", observedAt: t(2)), hasCustomTitle: false)
        let openCustom = OpenConversation(
            id: "tab-custom", title: "Manual Tab Title", target: hc("t3", observedAt: t(3)), hasCustomTitle: true)
        let discoveredTmux = RemoteSessionTarget(
            manager: .tmux, name: "work", sessionId: "$1", serverPid: 100, sessionCreated: 500)

        let customTitles: [String: [String: String]] = [
            "mac-mini": [
                unopened.withoutNotification().identity: "Pinned Alias",
                openAuto.target!.withoutNotification().identity: "Saved Target Alias",
                openCustom.target!.withoutNotification().identity: "Stale Target Alias",
                discoveredTmux.withoutNotification().identity: "Tmux Alias",
            ]
        ]

        let tree = ConversationTree.build(
            [machine(open: [openAuto, openCustom], discovered: [unopened, hc("t2", observedAt: t(2)), hc("t3", observedAt: t(3)), discoveredTmux])],
            customTitles: customTitles
        )
        let byId = Dictionary(uniqueKeysWithValues: tree.machines.flatMap(\.groups).flatMap(\.conversations).map { ($0.id, $0.title) })
        XCTAssertEqual(byId[unopened.identity], "Pinned Alias")
        XCTAssertEqual(byId[openAuto.target!.identity], "Saved Target Alias")
        XCTAssertEqual(byId[openCustom.target!.identity], "Manual Tab Title")
        XCTAssertEqual(byId[discoveredTmux.identity], "Tmux Alias")
    }

    func testCustomTitleAppliesToLiveTmuxWindowsAndPartialIncarnations() {
        let singleTmux = RemoteSessionTarget(
            manager: .tmux, name: "api", sessionId: "$1", serverPid: 10, sessionCreated: 100)
        let multiTmux = RemoteSessionTarget(
            manager: .tmux, name: "web", sessionId: "$2", serverPid: 10, sessionCreated: 200)
        let hcFull = hc("t8", observedAt: t(8))
        let hcPartialKey = RemoteSessionTarget(manager: .hc, name: "t8", hcSession: "default").withoutNotification().identity

        let windows: [TreeTmuxWindow] = [
            TreeTmuxWindow(sessionName: "api", index: 0, name: "zsh", active: true, paneCount: 1),
            TreeTmuxWindow(sessionName: "web", index: 0, name: "zsh", active: true, paneCount: 1),
            TreeTmuxWindow(sessionName: "web", index: 1, name: "vim", active: false, paneCount: 1),
        ]
        let customTitles: [String: [String: String]] = [
            "mac-mini": [
                singleTmux.withoutNotification().identity: "API Server",
                "tmux:web": "Web Stack",
                hcPartialKey: "Resumed HC",
            ]
        ]

        let tree = ConversationTree.build(
            [machine(discovered: [singleTmux, multiTmux, hcFull], tmuxWindows: windows)],
            customTitles: customTitles
        )
        let machine = tree.machines[0]
        let apiGroup = machine.groups.first { $0.id == "tmux:api" }
        let webGroup = machine.groups.first { $0.id == "tmux:web" }
        XCTAssertEqual(apiGroup?.label, "API Server")
        XCTAssertEqual(apiGroup?.conversations.map(\.title), ["API Server"])
        XCTAssertEqual(webGroup?.label, "Web Stack")
        XCTAssertEqual(Set(webGroup?.conversations.map(\.title) ?? []), ["Web Stack · zsh", "Web Stack · vim"])

        let hcConv = machine.conversations.first { $0.id == hcFull.identity }
        XCTAssertEqual(hcConv?.title, "Resumed HC")

        let pin = HomePinRecord(key: singleTmux.homePinKey(serverID: "mac-mini"), source: .local, rank: 0, shortTitle: "api")
        let pins = HomePinIndex.build(tree: tree, records: [pin])
        XCTAssertEqual(pins.first?.title, "API Server")

        let apiConv = try? XCTUnwrap(apiGroup?.conversations.first)
        XCTAssertEqual(apiConv?.rawTitle, "zsh")

        let route = AgentRouteContext(
            title: "zsh", session: "api", thread: "th1", route: "evt-tmux",
            multiplexer: "tmux", window: "zsh", agentSession: "s1")
        let pushRow = AgentConversation(
            id: "push-tmux-1", title: "zsh", mux: "tmux",
            agent: "claude", state: .question, stateSource: .hook, since: t(20),
            route: route, session: "api", window: "zsh")
        let merged = HomePushStatus.apply(tree, views: ["mac-mini": AgentHostView(conversations: [pushRow])])
        XCTAssertNil(merged.tree.machines[0].groups.first { $0.id == HomePushStatus.pushGroupId })
        XCTAssertEqual(merged.needsYou.first?.title, "API Server")
    }

    func testNameOnlyChangeRetainsTreePinSnapshotPushAndDedupKeys() {
        let old = hc("t1", pinned: true)
        var renamed = old
        renamed.hcName = "New"
        renamed.hcNameKnown = true
        let before = build(machine(discovered: [old]))
        let after = build(machine(discovered: [renamed, renamed]))
        XCTAssertEqual(before.groups.flatMap { $0.conversations.map(\.id) }, after.groups.flatMap { $0.conversations.map(\.id) })
        XCTAssertEqual(old.identity, renamed.identity)
        XCTAssertEqual(old.homePinKey(serverID: "mac-mini"), renamed.homePinKey(serverID: "mac-mini"))
        XCTAssertEqual(HomeSnapshotKey.resolve(serverID: "mac-mini", target: old, sessionID: "tab"),
                       HomeSnapshotKey.resolve(serverID: "mac-mini", target: renamed, sessionID: "tab"))
        let store = AgentInventoryStore(clock: { Date(timeIntervalSince1970: 100) })
        let route = AgentRouteContext(title: "Raw", session: "default", thread: "thread", route: "event",
            multiplexer: "hc", window: "t1", agentSession: "session")
        let push = AgentPushInput(hostId: "mac-mini", eventId: "event", status: "attention", project: "Raw",
            questionText: "Continue?", agent: "claude", context: route, category: "question", session: "session",
            at: t(10), body: nil)
        store.recordPush("mac-mini", push, planRoute: route, now: t(10))
        let views = ["mac-mini": store.viewFor("mac-mini", now: t(11))]
        let beforePush = HomePushStatus.apply(.init(machines: [before]), views: views)
        let afterPush = HomePushStatus.apply(.init(machines: [after]), views: views)
        XCTAssertEqual(beforePush.needsYou.map(\.id), afterPush.needsYou.map(\.id))
        XCTAssertEqual(beforePush.needsYou.map { $0.conversation.paneKey }, afterPush.needsYou.map { $0.conversation.paneKey })
        XCTAssertEqual(beforePush.tree.machines.first?.conversations.map(\.id), afterPush.tree.machines.first?.conversations.map(\.id))
        XCTAssertEqual(afterPush.needsYou.first?.title, "New")
        XCTAssertEqual(before.groups.first?.conversations.first?.target?.identity, after.groups.first?.conversations.first?.target?.identity)
        XCTAssertEqual(after.groups.first?.conversations.first?.title, "New")
    }


    private func at(_ seconds: Int) -> Date { Date(timeIntervalSince1970: TimeInterval(seconds)) }
    private func t(_ seconds: Int) -> Date { at(seconds) }

    private func hc(
        _ name: String, space: String? = "Shinphony", spaceId: String? = "sp1",
        title: String = "Claude Code — Shinphony", agent: String? = "Claude Code",
        activity: String? = "done", message: String? = nil, pinned: Bool = false,
        parent: String? = nil, observedAt: Date? = nil
    ) -> RemoteSessionTarget {
        RemoteSessionTarget(
            manager: .hc, name: name, agent: agent, activity: activity, observedAt: observedAt,
            hcCoreId: "core1", hcCreatedMs: 1794273025958, hcSession: "default",
            hcSpace: space, hcSpaceId: spaceId, hcPinned: pinned, hcParent: parent,
            hcMessage: message, hcName: title.contains(" — ") || title == "codex" ? nil : title, displayName: title)
    }

    private func tmuxTarget(
        _ name: String, sessionId: String? = "$1", serverPid: Int? = 42,
        activity: String? = nil, agent: String? = nil, observedAt: Date? = nil
    ) -> RemoteSessionTarget {
        RemoteSessionTarget(
            manager: .tmux, name: name, sessionId: sessionId, serverPid: serverPid,
            agent: agent, activity: activity, observedAt: observedAt)
    }

    private func machine(
        open: [OpenConversation] = [], discovered: [RemoteSessionTarget] = [],
        tmuxWindows: [TreeTmuxWindow] = [], connected: Bool = true,
        agentRows: [AgentConversation] = []
    ) -> MachineTreeInput {
        MachineTreeInput(
            server: ServerProfile(id: "mac-mini", name: "Mac mini", host: "192.0.2.10", port: 22, username: "dev"), connected: connected,
            open: open, discovered: discovered, tmuxWindows: tmuxWindows, agentRows: agentRows)
    }

    private func build(_ input: MachineTreeInput) -> TreeMachine {
        ConversationTree.build([input]).machines[0]
    }

    func testGroupsHcTerminalsBySpaceAndLabelsTmuxAndShells() {
        let m = build(machine(
            open: [OpenConversation(id: "tab-1", title: "Shell", activity: "idle")],
            discovered: [
                hc("t1jv", space: "Shinphony", activity: "working"),
                hc("t2ab", space: "Demo-project", spaceId: "sp2", title: "codex — Demo-project"),
                tmuxTarget("work"),
            ]))
        XCTAssertEqual(m.groups.map(\.label), ["Demo-project", "Shinphony", "work", "Shells"])
        XCTAssertEqual(m.groups[2].subtitle, "tmux")
        XCTAssertEqual(m.groups.last?.kind, .shells)
        XCTAssertEqual(m.groups.last?.conversations.first?.title, "Shell")
    }

    func testPinnedHcTerminalsComeFirstInPinnedThenMostRecentActivity() {
        let now = t(1762951200)
        let m = build(machine(discovered: [
            hc("t1jv", pinned: true, observedAt: now.addingTimeInterval(-7200)),
            hc("t1jw", title: "pi — Shinphony", observedAt: now.addingTimeInterval(-10800)),
            hc("t1jx", space: "Demo-project", spaceId: "sp2", title: "codex — Demo-project", observedAt: now),
        ]))
        XCTAssertEqual(m.groups.first?.label, "Pinned")
        XCTAssertEqual(m.groups.first?.kind, .pinned)
        XCTAssertEqual(m.groups.first?.pinned, true)
        XCTAssertTrue(m.groups.first?.conversations.first?.id.contains("t1jv") == true)
        XCTAssertEqual(m.groups[1].label, "Demo-project")
        XCTAssertEqual(m.groups[2].label, "Shinphony")
        XCTAssertEqual(m.groups[2].pinned, false)
        XCTAssertEqual(m.groups[2].conversations.count, 1)
        XCTAssertTrue(m.groups[2].conversations.first?.id.contains("t1jw") == true)
        XCTAssertFalse(m.groups[2].conversations.contains { $0.id.contains("t1jv") })
    }

    func testPinnedSessionIsAlsoListedUnderItsOwnSpace() {
        let m = build(machine(discovered: [
            hc("t20f", space: "spendflare", spaceId: "sp5fe0", title: "Claude Code — spendflare", pinned: true),
            hc("t1jx", space: "Demo-project", spaceId: "sp2", title: "codex"),
        ]))
        let pinned = m.groups.first { $0.kind == .pinned }
        let space = m.groups.first { $0.id == "hc:sp5fe0" }
        XCTAssertNotNil(pinned)
        XCTAssertNil(space)
        XCTAssertEqual(m.groups.flatMap(\.conversations).filter { $0.id.contains("t20f") }.count, 1)
        XCTAssertEqual(m.conversations.count, 2)
    }

    func testPinnedSessionListedInPinnedAndUnderSpace() {
        let m = build(machine(discovered: [
            hc("t20f", space: "spendflare", spaceId: "sp5fe0", title: "Claude Code — spendflare", pinned: true),
        ]))
        XCTAssertNotNil(m.groups.first { $0.id == "pinned" })
        XCTAssertNil(m.groups.first { $0.id == "hc:sp5fe0" })
        XCTAssertEqual(treeKeyScope(kind: .hcSpace, groupId: "hc:sp5fe0", target: m.groups.first?.conversations.first?.target), "")
        XCTAssertEqual(treeKeyScope(kind: .pinned, groupId: "pinned", target: m.groups.first?.conversations.first?.target), "")
    }

    func testPinnedHelperIsListedInPinnedNotUnderItsParent() {
        let m = build(machine(discovered: [
            hc("t1jv"),
            hc("t1mk", title: "pi-one", pinned: true, parent: "t1jv"),
        ]))
        XCTAssertEqual(m.groups.first?.label, "Pinned")
        XCTAssertEqual(m.groups.first?.conversations.first?.title, "pi-one")
        XCTAssertEqual(m.groups.last?.pinned, false)
        XCTAssertFalse(m.groups.last?.conversations.contains { $0.title == "pi-one" } ?? true)
        XCTAssertTrue(m.groups.last?.conversations.allSatisfy { $0.helpers.isEmpty } ?? false)
    }

    func testDiscoveredTerminalMatchingOpenTabIsOneConversation() {
        let open = OpenConversation(id: "tab-1", title: "Claude Code — Shinphony", target: hc("t1jv"), updatedAt: t(1762951200), hasCustomTitle: false)
        let m = build(machine(open: [open], discovered: [hc("t1jv", activity: "working")]))
        XCTAssertEqual(m.groups.count, 1)
        XCTAssertEqual(m.groups[0].conversations.count, 1)
        XCTAssertEqual(m.groups[0].conversations[0].title, "Shinphony")
        XCTAssertEqual(m.groups[0].conversations[0].isOpen, true)
    }

    func testSameDiscoveredTargetListedTwiceAppearsOnce() {
        let m = build(machine(discovered: [hc("t1jv"), hc("t1jv")]))
        XCTAssertEqual(m.groups[0].conversations.count, 1)
    }

    func testHelpersNestUnderParentCollapsedWithSummary() {
        let m = build(machine(discovered: [
            hc("t1jv", activity: "working"),
            hc("t1mk", title: "pi-a", activity: "working", parent: "t1jv"),
            hc("t1mn", title: "pi-b", activity: "done", parent: "t1jv"),
            hc("t1mp", title: "pi-c", activity: "done", parent: "t1jv"),
            hc("t1mq", title: "pi-d", activity: "done", parent: "t1jv"),
        ]))
        XCTAssertEqual(m.groups[0].conversations.count, 1)
        let parent = m.groups[0].conversations[0]
        XCTAssertEqual(parent.title, "Shinphony")
        XCTAssertEqual(parent.helpers.count, 4)
        XCTAssertEqual(parent.helperSummary, "4 helpers · 1 working")
        XCTAssertTrue(parent.helpers.allSatisfy { $0.isHelper })
        XCTAssertEqual(parent.semanticsLabel, "Shinphony, working")
    }

    func testHelperOfHelperNestsUnderSameTopConversation() {
        let m = build(machine(discovered: [
            hc("t1jv"),
            hc("t1mk", title: "pi-a", parent: "t1jv"),
            hc("t1mn", title: "pi-b", parent: "t1mk"),
        ]))
        XCTAssertEqual(m.groups[0].conversations[0].helpers.map(\.title), ["pi-a", "pi-b"])
    }

    func testOrphanHelperPromotedToTopLevel() {
        let m = build(machine(discovered: [hc("t1mk", title: "pi-a", parent: "t9zz")]))
        XCTAssertEqual(m.groups[0].conversations.count, 1)
        XCTAssertEqual(m.groups[0].conversations[0].title, "pi-a")
        XCTAssertEqual(m.groups[0].conversations[0].hasHelpers, false)
    }

    func testHelperWhoseParentIsNotLiveBecomesTopLevel() {
        let both = build(machine(discovered: [
            hc("t1jv", title: "Claude Code — Shinphony"),
            hc("t1mk", title: "pi-a", parent: "t1jv"),
        ]))
        XCTAssertEqual(both.groups[0].conversations[0].helpers.count, 1)
        let orphan = build(machine(discovered: [hc("t1mk", title: "pi-a", parent: "t1jv")]))
        XCTAssertEqual(orphan.groups[0].conversations[0].title, "pi-a")
    }

    func testTmuxListsWindowsAndPanesUnderSplitWindow() {
        let output = [
            "work__SHINPHONY_FIELD__0__SHINPHONY_FIELD__api__SHINPHONY_FIELD__0__SHINPHONY_FIELD__1",
            "work__SHINPHONY_FIELD__1__SHINPHONY_FIELD__logs__SHINPHONY_FIELD__1__SHINPHONY_FIELD__2",
            "__SHINPHONY_PANES_V1__",
            "work__SHINPHONY_FIELD__1__SHINPHONY_FIELD__0__SHINPHONY_FIELD__tail__SHINPHONY_FIELD__/srv/app__SHINPHONY_FIELD__1__SHINPHONY_FIELD__2",
            "work__SHINPHONY_FIELD__1__SHINPHONY_FIELD__1__SHINPHONY_FIELD__zsh__SHINPHONY_FIELD__/srv__SHINPHONY_FIELD__0__SHINPHONY_FIELD__2",
            "broken row with one field",
        ].joined(separator: "\n")
        let windows = parseTmuxTree(output)
        XCTAssertEqual(windows.count, 2)
        XCTAssertEqual(windows[0].sessionName, "work")
        XCTAssertEqual(windows[0].name, "api")
        XCTAssertEqual(windows[1].active, true)
        XCTAssertEqual(windows[1].paneCount, 2)
        XCTAssertEqual(windows[1].panes.map(\.command), ["tail", "zsh"])
        XCTAssertEqual(windows[1].panes.first?.directory, "/srv/app")

        let m = build(machine(discovered: [tmuxTarget("work", activity: "working")], tmuxWindows: windows))
        XCTAssertEqual(m.groups[0].kind, .tmuxSession)
        XCTAssertEqual(m.groups[0].conversations.map(\.title), ["api", "logs"])
        XCTAssertEqual(m.groups[0].conversations[0].isCurrent, false)
        XCTAssertEqual(m.groups[0].conversations[1].isCurrent, true)
        XCTAssertNil(m.groups[0].conversations[0].activity)
        XCTAssertNil(m.groups[0].conversations[0].message)
        XCTAssertNil(m.groups[0].conversations[0].agent)
        XCTAssertEqual(m.groups[0].conversations.map { $0.target?.name }, ["work", "work"])
        XCTAssertEqual(m.groups[0].conversations[1].panes.count, 2)
        XCTAssertEqual(m.groups[0].conversations[0].panes.count, 0)
    }

    func testTmuxSessionWithoutWindowRowsIsOneConversation() {
        let m = build(machine(discovered: [tmuxTarget("work")]))
        XCTAssertEqual(m.groups[0].conversations[0].title, "work")
    }

    func testTwoTmuxSessionsAreTwoGroupsEvenOnOneServer() {
        let m = build(machine(discovered: [
            tmuxTarget("work"),
            tmuxTarget("build", sessionId: "$2"),
        ]))
        XCTAssertEqual(m.groups.map(\.label), ["build", "work"])
    }

    private func searchTree() -> ConversationTree {
        ConversationTree.build([machine(discovered: [
            hc("t1jv", message: "Waiting for review"),
            hc("t1mk", title: "pi-ghostty-s4", activity: "working", parent: "t1jv"),
            hc("t2ab", space: "Demo-project", spaceId: "sp2", title: "codex — Demo-project"),
        ])])
    }

    func testSearchMatchesGroupTitleAgentAndMessage() {
        let tree = searchTree()
        XCTAssertEqual(tree.search("demo-project").machines[0].groups.count, 1)
        XCTAssertEqual(tree.search("ghostty").machines[0].groups[0].conversations.count, 1)
        XCTAssertEqual(tree.search("ghostty").machines[0].groups[0].conversations[0].helpers.first?.title, "pi-ghostty-s4")
        XCTAssertEqual(tree.search("review").machines[0].groups.count, 1)
        XCTAssertEqual(tree.search("needs you").machines.count, 0)
    }

    func testSearchEmptyQueryReturnsWholeTreeMissReturnsNothing() {
        let tree = searchTree()
        XCTAssertEqual(tree.search("  ").machines[0].groups.count, 2)
        XCTAssertEqual(tree.search("nothing-here").machines.count, 0)
    }

    private func locationTree() -> ConversationTree {
        ConversationTree.build([machine(
            discovered: [
                hc("t1jv", activity: "working"),
                hc("t1mk", title: "pi-a", parent: "t1jv"),
                hc("t2ab", space: "Demo-project", spaceId: "sp2", title: "codex — Demo-project"),
                tmuxTarget("work"),
            ],
            tmuxWindows: parseTmuxTree([
                "work__SHINPHONY_FIELD__0__SHINPHONY_FIELD__api__SHINPHONY_FIELD__0__SHINPHONY_FIELD__1",
                "work__SHINPHONY_FIELD__1__SHINPHONY_FIELD__logs__SHINPHONY_FIELD__0__SHINPHONY_FIELD__1",
            ].joined(separator: "\n")))])
    }

    func testHelperLocatesWithParentAndGroup() {
        let tree = locationTree()
        let loc = tree.location(of: hc("t1mk").identity)
        XCTAssertEqual(loc?.conversation.title, "pi-a")
        XCTAssertEqual(loc?.parent?.title, "Shinphony")
        XCTAssertEqual(loc?.group.id, "hc:sp1")
        XCTAssertEqual(loc?.machine.serverName, "Mac mini")
    }

    func testTopLevelConversationHasNoParent() {
        let loc = locationTree().location(of: hc("t2ab").identity)
        XCTAssertNil(loc?.parent)
        XCTAssertEqual(loc?.group.label, "Demo-project")
    }

    func testTmuxTabLocatesItsWindow() {
        let loc = locationTree().location(of: tmuxTarget("work").identity)
        XCTAssertEqual(loc?.conversation.title, "api")
        XCTAssertEqual(loc?.group.kind, .tmuxSession)
    }

    func testMissingIdLocatesNothing() {
        XCTAssertNil(locationTree().location(of: "hc:core1:default:gone"))
    }

    func testHelperSearchMatchNamesParentToExpand() {
        let tree = locationTree()
        XCTAssertEqual(tree.helperParentIdsMatching("pi-a"), [hc("t1jv").identity])
        XCTAssertEqual(tree.helperParentIdsMatching("codex"), [])
    }

    func testActivityLabelUsesApprovedEnglishWords() {
        XCTAssertEqual(conversationActivityLabel("working"), "Working")
        XCTAssertEqual(conversationActivityLabel("blocked"), "Needs you")
        XCTAssertEqual(conversationActivityLabel("done"), "Done")
        XCTAssertEqual(conversationActivityLabel("idle"), "Idle")
        XCTAssertEqual(conversationActivityLabel("error"), "Error")
        XCTAssertEqual(conversationActivityLabel(nil), "")
    }

    func testSemanticsLabelsReadTitleActivityAndOpen() {
        let m = build(machine(open: [
            OpenConversation(
                id: "tab-1", title: "Claude Code — Shinphony",
                target: hc("t1jv", agent: "Claude Code", activity: "working")),
        ]))
        XCTAssertEqual(
            m.groups[0].conversations[0].semanticsLabel,
            "Claude Code — Shinphony, working, in a tab")
    }

    private func onlyRow(_ input: MachineTreeInput) -> TreeConversation {
        ConversationTree.build([input]).machines[0].groups.flatMap(\.conversations)[0]
    }

    private func openTab(_ target: RemoteSessionTarget, updatedAt: Date) -> OpenConversation {
        OpenConversation(
            id: "tab-1", title: "Claude Code", target: target, agent: target.agent,
            activity: target.activity, message: target.hcMessage, updatedAt: updatedAt)
    }

    func testFresherDiscoveryReadOfOpenTerminalWins() {
        let asked = t(1763176200)
        let read = t(1763176500)
        let stale = hc("t2bj", activity: "blocked", message: "answer: Qwen…", observedAt: asked)
        let row = onlyRow(machine(
            open: [openTab(stale, updatedAt: read.addingTimeInterval(60))],
            discovered: [hc("t2bj", activity: "done", observedAt: read)]))
        XCTAssertEqual(row.activity, "done")
        XCTAssertNil(row.message)
        XCTAssertEqual(row.isOpen, true)
    }

    func testOlderDiscoveryReadDoesNotWin() {
        let asked = t(1763176200)
        let read = t(1763176500)
        let row = onlyRow(machine(
            open: [openTab(hc("t2bj", activity: "working", observedAt: read), updatedAt: read.addingTimeInterval(60))],
            discovered: [hc("t2bj", activity: "blocked", message: "q", observedAt: asked)]))
        XCTAssertEqual(row.activity, "working")
    }

    private func agentRow(_ state: AgentState, _ since: Date, message: String? = nil) -> AgentConversation {
        AgentConversation(
            id: "r1", title: "Claude Code", mux: "hc", agent: "claude",
            state: state, stateSource: .hook, since: since, message: message,
            session: "default", window: "t2bj")
    }

    func testRelayReadNewerThanTabReadWins() {
        let asked = t(1763176200)
        let answered = t(1763176322)
        let read = t(1763176500)
        let stale = hc("t2bj", activity: "blocked", message: "answer: Qwen…", observedAt: asked)
        let row = onlyRow(machine(
            open: [openTab(stale, updatedAt: read.addingTimeInterval(60))],
            agentRows: [agentRow(.working, answered)]))
        XCTAssertEqual(row.activity, "working")
        XCTAssertNil(row.message)
    }

    func testOlderPushNeverOverridesNewerRead() {
        let asked = t(1763176200)
        let read = t(1763176500)
        let row = onlyRow(machine(
            open: [openTab(hc("t2bj", activity: "done", observedAt: read), updatedAt: read.addingTimeInterval(60))],
            agentRows: [agentRow(.question, asked, message: "Which model?")]))
        XCTAssertEqual(row.activity, "done")
        XCTAssertNil(row.message)
    }

    func testRexPanesGroupUnderTheirRexSessionInTree() {
        let sessionA = "session:01a2175a-3f61-792f-b654-b049b17763a4"
        let sessionB = "session:01a2175a-3f61-792f-b654-b049b17763a5"
        func rexPane(_ block: String, _ session: String, _ label: String?) -> RemoteSessionTarget {
            RemoteSessionTarget(
                manager: .rex, name: block,
                rexInstanceId: "11111111-1111-4111-8111-111111111111",
                rexSessionId: session, rexSocket: "/tmp/example/rex.sock", rexSessionLabel: label)
        }
        let m = build(machine(discovered: [
            rexPane("block:01a2175a-3f61-7b5a-8db9-f85873473501", sessionA, "example"),
            rexPane("block:01a2175a-3f61-7b5a-8db9-f85873473502", sessionA, "example"),
            rexPane("block:01a2175a-3f61-7b5a-8db9-f85873473503", sessionB, nil),
        ]))
        let groups = m.groups.filter { $0.subtitle == "Rex" }
        XCTAssertEqual(Set(groups.map(\.id)), ["rex:\(sessionA)", "rex:\(sessionB)"])
        XCTAssertEqual(groups.first { $0.id == "rex:\(sessionA)" }?.label, "example")
        XCTAssertEqual(groups.first { $0.id == "rex:\(sessionA)" }?.conversations.count, 2)
        XCTAssertEqual(groups.first { $0.id == "rex:\(sessionB)" }?.label, "session 17763a5")
    }

    func testANotConnectedComputerThatNeedsTheUserSaysTapToConnect() {
        let tree = ConversationTree.build([machine(connected: false)]).markingNeedsUser(["mac-mini"])
        XCTAssertEqual(tree.machines[0].stateLabel, "Not connected · Tap to connect")
        XCTAssertEqual(tree.machines[0].stateLabel, ConversationTree.tapToConnectLabel)
        XCTAssertTrue(tree.machines[0].asksToConnect)
    }

    func testAConnectedComputerNeverAsksToConnect() {
        let tree = ConversationTree.build([machine(connected: true)]).markingNeedsUser(["mac-mini"])
        XCTAssertEqual(tree.machines[0].stateLabel, "0 tabs · Connected")
        XCTAssertFalse(tree.machines[0].asksToConnect)
        let other = ConversationTree.build([machine(connected: false)]).markingNeedsUser(["elsewhere"])
        XCTAssertEqual(other.machines[0].stateLabel, "Not connected")
    }

    /// (d) Pinned hc terminals appear ONLY in Pinned and never repeat inside their Space group.
    func testPinnedHcTerminalNeverRepeatsInsideSpaceGroup() {
        let m = build(machine(discovered: [
            hc("t20f", space: "spendflare", spaceId: "sp5fe0", title: "Claude Code — spendflare", pinned: true),
            hc("t21a", space: "spendflare", spaceId: "sp5fe0", title: "pi — spendflare", pinned: false),
        ]))
        let allAppearances = m.groups.flatMap(\.conversations).filter { $0.id.contains("t20f") }
        XCTAssertEqual(allAppearances.count, 1)
        XCTAssertEqual(m.groups.first { $0.kind == .pinned }?.conversations.count, 1)
        XCTAssertFalse(m.groups.first { $0.id == "hc:sp5fe0" }?.conversations.contains { $0.id.contains("t20f") } ?? true)
    }

    func testFinishedHcTerminalsPopulateMachineHistoryAndRemainSearchable() throws {
        var finishedOk = hc("t8a", title: "Migration dry run", observedAt: t(1762951300))
        finishedOk.hcState = "finished"
        finishedOk.hcFinishedMs = 1762951300 * 1000
        finishedOk.hcExitCode = 0
        finishedOk.hcReason = "exited"

        var finishedErr = hc("t8b", title: "Broken deploy", observedAt: t(1762951400))
        finishedErr.hcState = "finished"
        finishedErr.hcFinishedMs = 1762951400 * 1000
        finishedErr.hcExitCode = 2
        finishedErr.hcReason = "exited"

        let tree = ConversationTree.build([machine(discovered: [
            hc("t1jv", title: "Live worker", activity: "working", observedAt: t(1762951200)),
            finishedOk,
            finishedErr,
        ])])
        let m = tree.machines[0]
        XCTAssertEqual(m.conversations.count, 1)
        XCTAssertEqual(m.history.map(\.title), ["Broken deploy", "Migration dry run"])
        XCTAssertEqual(m.history.map(\.statusLabel), ["Exited (2)", "Exited"])

        let selection = ConversationTree.makeHistorySelection(serverId: "mac-mini", address: "t8b")
        let located = try XCTUnwrap(tree.historyLocation(of: selection))
        XCTAssertEqual(located.machine.serverId, "mac-mini")
        XCTAssertEqual(located.conversation.title, "Broken deploy")

        let searched = tree.search("migration")
        XCTAssertEqual(searched.machines.first?.history.map(\.title), ["Migration dry run"])
    }

    func testMarkingKeepsTheMachineError() {
        var input = machine(connected: false)
        input.error = "Can't reach this computer. Open it to retry."
        let tree = ConversationTree.build([input]).markingNeedsUser(["mac-mini"])
        XCTAssertEqual(tree.machines[0].error, input.error)
    }

    // MARK: - TF238 (#829): pin label changes sync for an already-open session

    /// `terminal.label` (Pin/Unpin) changes `herdr.pinned` without moving `status_ms`, so a fresh discovery row
    /// can carry the same `observedAt` as the open tab's read. The discovery row must still win for labels.
    func testPinnedLabelChangeSyncsForAnAlreadyOpenTerminal() {
        let at = t(1763176200)
        let open = hc("t2bj", pinned: false, observedAt: at)
        let row = onlyRow(machine(
            open: [openTab(open, updatedAt: at.addingTimeInterval(60))],
            discovered: [hc("t2bj", pinned: true, observedAt: at)]))
        XCTAssertEqual(row.target?.hcPinned, true, "a Pin on an open tab must reach the tree")
        XCTAssertTrue(row.isOpen)
    }

    func testUnpinLabelChangeSyncsForAnAlreadyOpenTerminal() {
        let at = t(1763176200)
        let open = hc("t2bj", pinned: true, observedAt: at)
        let row = onlyRow(machine(
            open: [openTab(open, updatedAt: at.addingTimeInterval(60))],
            discovered: [hc("t2bj", pinned: false, observedAt: at)]))
        XCTAssertEqual(row.target?.hcPinned, false, "an Unpin on an open tab must reach the tree")
    }

    func testPinnedLabelChangeMovesAnOpenTerminalIntoThePinnedGroup() {
        let at = t(1763176200)
        let m = build(machine(
            open: [openTab(hc("t2bj", pinned: false, observedAt: at), updatedAt: at.addingTimeInterval(60))],
            discovered: [hc("t2bj", pinned: true, observedAt: at)]))
        XCTAssertEqual(m.groups.first?.kind, .pinned, "the pinned open tab is grouped as Pinned")
        XCTAssertEqual(m.groups.first?.conversations.first?.target?.hcPinned, true)
    }

    /// The live discovery row is the latest `terminal.list` from the host, so it owns the pin label even when its
    /// `observedAt` is older: an open tab's `status_ms` can clear back to `created_ms` (agent exits to an idle
    /// shell) while a pin/unpin lands. Activity and message still keep their newer-wins rule.
    func testAnOlderDiscoverySyncsThePinButKeepsTheNewerTabActivity() {
        let cleared = t(1763176200)
        let newer = t(1763176500)
        let row = onlyRow(machine(
            open: [openTab(hc("t2bj", activity: "working", pinned: false, observedAt: newer),
                          updatedAt: newer.addingTimeInterval(60))],
            discovered: [hc("t2bj", activity: "blocked", message: "q", pinned: true, observedAt: cleared)]))
        XCTAssertEqual(row.activity, "working", "the newer tab status is kept")
        XCTAssertEqual(row.target?.hcPinned, true, "the live row still owns the pin label")
    }

    func testUnnamedHcConversationWithGeneratedHcTitleStillProjectsSpaceName() {
        let noisy = RemoteSessionTarget(
            manager: .hc, name: "t1n", directory: "/repos/Shinphony", agent: "agy",
            activity: "working", observedAt: t(100), hcCoreId: "core1", hcCreatedMs: 1,
            hcSpace: "Shinphony", hcSpaceId: "sp1", hcTitle: "✳ Antigravity — Noisy Title"
        )
        let m = build(machine(discovered: [noisy]))
        XCTAssertEqual(m.groups.first?.conversations.first?.title, "Shinphony")
    }

    func testFinishedHistoryConversationUsesHerdrNameOrSpaceNeverHcTitle() {
        let unnamed = RemoteSessionTarget(
            manager: .hc, name: "t8h", directory: "/repos/Shinphony", agent: "codex",
            observedAt: t(200), hcCoreId: "core1", hcCreatedMs: 1,
            hcSpace: "Shinphony", hcSpaceId: "sp1", hcState: "finished",
            hcFinishedMs: 200_000, hcExitCode: 0, hcReason: "exited",
            hcTitle: "Codex — Auto Generated"
        )
        let named = RemoteSessionTarget(
            manager: .hc, name: "t9h", directory: "/repos/Shinphony", agent: "codex",
            observedAt: t(300), hcCoreId: "core1", hcCreatedMs: 2,
            hcSpace: "Shinphony", hcSpaceId: "sp1", hcState: "finished",
            hcFinishedMs: 300_000, hcExitCode: 0, hcReason: "exited",
            hcTitle: "Codex — Auto Generated", hcName: "release-prep"
        )
        let m = build(machine(discovered: [unnamed, named]))
        XCTAssertEqual(m.history.map(\.title), ["release-prep", "Shinphony"])
    }
}
