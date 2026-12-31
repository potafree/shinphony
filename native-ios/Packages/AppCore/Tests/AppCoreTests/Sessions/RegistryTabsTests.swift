@testable import AppCore
import Foundation
import ShinConnect
import ShinModels
import XCTest

final class RegistryTabsTests: XCTestCase {

    func testEqualTextRenameStillRecordsIntentAcrossRestore() async {
        let world = World()
        _ = await world.registry.restore(connect: false)
        let opened = await world.open(World.prod, hc(displayName: "Pi"))
        let changed = await world.registry.rename(opened.id, to: opened.title)
        XCTAssertTrue(changed)
        await world.registry.flushPersistence()
        let saved = await world.workspace.layout
        XCTAssertEqual(saved?.tabs.first?.hasCustomTitle, true)
        let again = World(layout: saved)
        _ = await again.registry.restore(connect: false)
        let snapshot = await again.registry.snapshot()
        XCTAssertEqual(snapshot.active?.hasCustomTitle, true)
    }

    func testRebindDuplicateDropAndTakeBackRespectNameOwnership() async {
        let world = World()
        let orig = await world.open(World.prod, hc(displayName: "Old"))
        _ = await world.registry.rename(orig.id, to: "Literal")
        let duplicate = await world.registry.duplicate(orig.id)
        XCTAssertEqual(duplicate?.hasCustomTitle, true)
        let switched = await world.registry.switchTarget(of: orig.id, to: hc("t2", created: 2, displayName: "Other"))
        XCTAssertTrue(switched.succeeded)
        let result = await world.session(orig.id)
        XCTAssertEqual(result.hasCustomTitle, false)
        XCTAssertEqual(result.title, "Other")

        var named = hc(displayName: "Automatic")
        named.hcName = "Remote alias"
        let layout = TerminalWorkspaceLayout(tabs: [.init(id: "fallen", serverId: World.prod.id,
            title: "Literal", hasCustomTitle: true, remoteTarget: named)], activeSessionId: "fallen")
        let dropped = World(layout: layout, access: .no)
        _ = await dropped.registry.restore(connect: false)
        await dropped.registry.retry("fallen")
        let shell = await dropped.session("fallen")
        XCTAssertNil(shell.target)
        XCTAssertEqual(shell.hasCustomTitle, false)
        XCTAssertEqual(shell.formerHasCustomTitle, true)
        XCTAssertEqual(shell.formerTitle, "Literal")
        await dropped.registry.disconnect("fallen")
        await dropped.registry.accessChanged(.yes)
        let resumed = await dropped.session("fallen")
        XCTAssertEqual(resumed.id, "fallen")
        XCTAssertEqual(resumed.title, "Literal")
        XCTAssertEqual(resumed.hasCustomTitle, true)
        XCTAssertEqual(resumed.target?.hcName, "Remote alias")
    }

    func testOpeningHcTargetStoresCleanDisplayTitleNotLegacyRawGeneratedTitle() async {
        let world = World()
        _ = await world.registry.restore(connect: false)
        let target = RemoteSessionTarget(
            manager: .hc, name: "t4h", directory: "/repos/Shinphony", agent: "codex",
            hcCoreId: "core-1", hcCreatedMs: 1_794_925_179_070, hcSession: "default",
            hcSpace: "Shinphony", hcTitle: "Codex — Generated", hcRawTitle: "Codex — Generated",
            displayName: "Shinphony"
        )
        let opened = await world.open(World.prod, target)
        XCTAssertEqual(opened.title, "Shinphony")
        XCTAssertEqual(opened.hasCustomTitle, false)
    }

    func testOpeningTargetWithSavedCustomTitleInitializesHasCustomTitleAndPreservesTitle() async throws {
        let world = World()
        _ = await world.registry.restore(connect: false)
        let target = hc("t9", created: 99, displayName: "Generated")
        let opened = await world.registry.open(
            OpenRequest(serverID: World.prod.id, target: target, entry: .tap, focus: false, customTitle: "  My Custom HC  "))
        XCTAssertEqual(opened?.title, "My Custom HC")
        XCTAssertEqual(opened?.hasCustomTitle, true)

        let id = try XCTUnwrap(opened?.id)
        let rejected = await world.registry.rename(id, to: "   \n\t ")
        XCTAssertFalse(rejected)
        let still = await world.session(id)
        XCTAssertEqual(still.title, "My Custom HC")
        XCTAssertEqual(still.hasCustomTitle, true)

        let cleared = await world.registry.clearCustomTitle(id)
        XCTAssertTrue(cleared)
        let afterClear = await world.session(id)
        XCTAssertEqual(afterClear.hasCustomTitle, false)
    }

    func testFormerHolderTakeBackAppliesSavedCustomTitleAndRenameRejectsControlOnlyInput() async {
        let target = hc("t12", created: 12, displayName: "Automatic")
        let layout = TerminalWorkspaceLayout(tabs: [
            .init(id: "fallen", serverId: World.prod.id, title: "Old Title", hasCustomTitle: true, remoteTarget: target)
        ], activeSessionId: "fallen")
        let world = World(layout: layout, access: .no)
        _ = await world.registry.restore(connect: false)
        await world.registry.retry("fallen")
        let shell = await world.session("fallen")
        XCTAssertNil(shell.target)
        XCTAssertEqual(shell.formerTarget?.identity, target.identity)
        await world.registry.disconnect("fallen")

        let reopened = await world.registry.open(
            OpenRequest(serverID: World.prod.id, target: target, entry: .tap, focus: false, customTitle: "  Renamed While Detached  "))
        XCTAssertEqual(reopened?.id, "fallen")
        XCTAssertEqual(reopened?.title, "Renamed While Detached")
        XCTAssertEqual(reopened?.hasCustomTitle, true)

        let controlRejected = await world.registry.rename("fallen", to: "\u{202E}\u{0007}\n")
        XCTAssertFalse(controlRejected)
        let after = await world.session("fallen")
        XCTAssertEqual(after.title, "Renamed While Detached")
    }

    func testPresentationChangeNeverSplitsDurableHolder() async {
        let world = World()
        let original = hc(displayName: "Before")
        let a = await world.registry.prepareOpenWithDisposition(.init(serverID: World.prod.id, target: original, entry: .tap))
        var renamed = original
        renamed.hcName = "After"
        let b = await world.registry.prepareOpenWithDisposition(.init(serverID: World.prod.id, target: renamed, entry: .tap))
        XCTAssertEqual(a?.disposition, .created)
        XCTAssertEqual(b?.disposition, .reused)
        XCTAssertEqual(a?.session.id, b?.session.id)
        XCTAssertEqual(a?.session.target?.identity, b?.session.target?.identity)
        if let session = a?.session {
            await world.registry.disconnect(session.id)
            let reopened = await world.registry.prepareOpenWithDisposition(.init(serverID: World.prod.id, target: renamed, entry: .tap))
            XCTAssertEqual(reopened?.disposition, .reused)
            XCTAssertEqual(reopened?.session.id, session.id)
            let closed = await world.registry.cancelPreparedOpen(session.id, bindingGeneration: session.bindingGeneration,
                                                                  closeIfConnecting: true)
            XCTAssertFalse(closed)
            let snapshot = await world.registry.snapshot()
            XCTAssertEqual(snapshot.sessions.map(\.id), [session.id])
        }
    }


    func testTerminalTabsCanBeRenamedDuplicatedAndReorderedGlobally() async {
        let world = World()
        let registry = world.registry
        let production = await world.open(World.prod, entry: .restore)
        let staging = await world.open(World.staging, entry: .restore)
        let copy = await registry.duplicate(production.id)
        var snapshot = await registry.snapshot()
        XCTAssertEqual(snapshot.sessions.map(\.id), [production.id, staging.id, copy?.id])
        XCTAssertEqual(copy?.serverID, World.prod.id)
        XCTAssertEqual(copy?.title, "Production Copy")
        XCTAssertEqual(snapshot.activeID, copy?.id)
        guard let copy else { return }

        let renamed = await registry.rename(copy.id, to: "  Deploy logs  ")
        let blank = await registry.rename(copy.id, to: "   ")
        XCTAssertTrue(renamed)
        XCTAssertFalse(blank)
        let title = await world.session(copy.id).title
        XCTAssertEqual(title, "Deploy logs")

        await registry.reorder(from: 2, to: 0)
        snapshot = await registry.snapshot()
        XCTAssertEqual(snapshot.sessions.map(\.id), [copy.id, production.id, staging.id])
        XCTAssertEqual(snapshot.activeID, copy.id)

        await registry.move(copy.id, by: 1)
        snapshot = await registry.snapshot()
        XCTAssertEqual(snapshot.sessions.map(\.id), [production.id, copy.id, staging.id])
        XCTAssertEqual(snapshot.active?.serverID, World.prod.id)
    }

    func testGeneratedTerminalTitlesRemainUniqueAcrossTheWorkspace() async {
        let first = ServerProfile(id: "first", name: "Shell", host: "first.example", port: 22, username: "deploy")
        let second = ServerProfile(id: "second", name: "Shell", host: "second.example", port: 22, username: "deploy")
        let world = World(servers: [first, second])
        let a = await world.open(first, entry: .restore)
        let b = await world.open(second, entry: .restore)
        let c = await world.open(first, entry: .restore)
        XCTAssertEqual([a.title, b.title, c.title], ["Shell", "Shell #2", "Shell #3"])
    }

    func testDuplicatingATargetSessionKeepsOneSessionPerTarget() async {
        let world = World()
        let target = RemoteSessionTarget(manager: .zellij, name: "release", isAttached: true)
        let session = await world.open(World.prod, target)
        let other = await world.open(World.prod, entry: .restore)
        let duplicate = await world.registry.duplicate(session.id)
        let snapshot = await world.registry.snapshot()
        XCTAssertEqual(session.title, "release")
        XCTAssertEqual(session.target?.identity, "zellij:release")
        XCTAssertEqual(duplicate?.id, session.id, "a target is open once (D13): its duplicate is itself")
        XCTAssertEqual(snapshot.sessions.count, 2)
        XCTAssertEqual(snapshot.activeID, session.id)
        XCTAssertEqual(snapshot.previousID, other.id)
    }

    func testRestoresADisconnectedMultiServerWorkspaceAndSavesChanges() async {
        let layout = TerminalWorkspaceLayout(
            tabs: [
                TerminalWorkspaceTabState(id: "missing-tab", serverId: "removed-server", title: "Removed"),
                TerminalWorkspaceTabState(
                    id: "prod-tab", serverId: "production", title: "Production logs", isPinnedForBackground: true,
                    remoteTarget: RemoteSessionTarget(manager: .tmux, name: "production-shell", windowCount: 3)),
            ],
            activeSessionId: "prod-tab")
        let world = World(layout: layout)
        let restoredNow = await world.registry.restore(connect: false)
        XCTAssertTrue(restoredNow)
        var snapshot = await world.registry.snapshot()
        XCTAssertEqual(snapshot.sessions.count, 1)
        let restored = snapshot.active
        XCTAssertEqual(restored?.id, "prod-tab")
        XCTAssertEqual(restored?.title, "Production logs")
        XCTAssertEqual(restored?.status, .disconnected)
        XCTAssertEqual(restored?.isPinnedForBackground, true)
        XCTAssertEqual(restored?.target?.identity, "tmux:production-shell")
        let calls = await world.ensurer.calls
        XCTAssertEqual(calls, [])

        let stagingTab = await world.open(World.staging, entry: .restore)
        _ = await world.registry.rename(stagingTab.id, to: "Release shell")
        await world.registry.reorder(from: 1, to: 0)
        await world.registry.flushPersistence()
        let saved = await world.workspace.layout
        XCTAssertEqual(saved?.activeSessionId, stagingTab.id)
        XCTAssertEqual(saved?.tabs.map(\.title), ["Release shell", "Production logs"])

        let again = World(layout: saved)
        _ = await again.registry.restore(connect: false)
        snapshot = await again.registry.snapshot()
        XCTAssertEqual(snapshot.sessions.map(\.title), ["Release shell", "Production logs"])
        XCTAssertEqual(snapshot.active?.title, "Release shell")
        XCTAssertEqual(snapshot.sessions.last?.target?.name, "production-shell")
    }

    func testNothingIsRestoredOrSavedBeforeTheServersLoad() async {
        let layout = TerminalWorkspaceLayout(
            tabs: [TerminalWorkspaceTabState(id: "prod-tab", serverId: "production", title: "Production")],
            activeSessionId: "prod-tab")
        let world = World(servers: nil, layout: layout)
        let early = await world.registry.restore(connect: false)
        var snapshot = await world.registry.snapshot()
        XCTAssertFalse(early)
        XCTAssertEqual(snapshot.sessions, [])
        world.servers.set([World.prod])
        let late = await world.registry.restore(connect: false)
        snapshot = await world.registry.snapshot()
        await world.registry.flushPersistence()
        let saves = await world.workspace.saves
        XCTAssertTrue(late)
        XCTAssertEqual(snapshot.sessions.map(\.id), ["prod-tab"])
        XCTAssertEqual(saves, 0, "an unchanged layout is not written back")
    }

    func testFocusTerminalSessionSelectsItsServerAndTerminalSession() async {
        let world = World()
        let first = await world.open(World.prod, entry: .restore)
        let second = await world.open(World.staging, entry: .restore)
        await world.registry.focus(first.id)
        var snapshot = await world.registry.snapshot()
        XCTAssertEqual(snapshot.active?.serverID, World.prod.id)
        await world.registry.focus(second.id)
        snapshot = await world.registry.snapshot()
        XCTAssertEqual(snapshot.activeID, second.id)
        XCTAssertEqual(snapshot.active?.serverID, World.staging.id)
        XCTAssertGreaterThanOrEqual(snapshot.active?.lastOpenedAt ?? .distantPast, world.clock.wallTime)
        await world.registry.focus("unknown")
        snapshot = await world.registry.snapshot()
        XCTAssertEqual(snapshot.activeID, second.id)
    }

    func testTheRegistryRemembersTheSessionBeforeTheSwitchAnyComputer() async {
        let world = World()
        let agent = await world.open(World.prod, hc(displayName: "Claude Code"))
        let staging = await world.open(World.staging, entry: .restore)
        await world.registry.focus(agent.id)
        var snapshot = await world.registry.snapshot()
        XCTAssertEqual(snapshot.previousID, staging.id)
        await world.registry.focus(staging.id)
        snapshot = await world.registry.snapshot()
        XCTAssertEqual(snapshot.previousID, agent.id)
        await world.registry.focus(staging.id)
        snapshot = await world.registry.snapshot()
        XCTAssertEqual(snapshot.previousID, agent.id, "focusing the session in front is not a switch")
    }

    func testWorkspaceSessionsSpanServersAndKeepOneGlobalSelection() async {
        let world = World()
        let production = await world.open(World.prod, entry: .restore)
        let staging = await world.open(World.staging, entry: .restore)
        var snapshot = await world.registry.snapshot()
        XCTAssertEqual(snapshot.sessions.count, 2)
        XCTAssertEqual(staging.title, "Staging")
        XCTAssertEqual(snapshot.activeID, staging.id)
        await world.registry.focus(production.id)
        snapshot = await world.registry.snapshot()
        XCTAssertEqual(snapshot.active?.serverID, World.prod.id)

        let secondStaging = await world.open(World.staging, entry: .restore)
        snapshot = await world.registry.snapshot()
        XCTAssertEqual(secondStaging.title, "Staging #2")
        XCTAssertEqual(snapshot.sessions.count, 3)
        XCTAssertEqual(snapshot.activeID, secondStaging.id)

        await world.registry.close(secondStaging.id)
        snapshot = await world.registry.snapshot()
        XCTAssertEqual(snapshot.sessions.count, 2)
        XCTAssertEqual(snapshot.active?.serverID, World.staging.id)
        XCTAssertEqual(snapshot.active?.title, "Staging")
        let source = world.sources.last(secondStaging.id)
        XCTAssertEqual(source?.stopCount, 1)
    }

    func testOpeningWithoutFocusLeavesTheSessionInFrontAlone() async {
        let world = World()
        let first = await world.open(World.prod, entry: .restore)
        let typing = await world.open(World.prod, entry: .restore)
        let background = await world.open(World.prod, entry: .restore, focus: false)
        var snapshot = await world.registry.snapshot()
        XCTAssertEqual(Set(snapshot.sessions.map(\.id)), [first.id, typing.id, background.id])
        XCTAssertEqual(snapshot.activeID, typing.id)
        XCTAssertEqual(snapshot.previousID, first.id)
        XCTAssertEqual(background.status, .disconnected)
        let before = await world.ensurer.calls.count
        XCTAssertEqual(before, 2, "a session opened behind is not connected")
        let shown = await world.open(World.prod, entry: .restore)
        snapshot = await world.registry.snapshot()
        XCTAssertEqual(snapshot.activeID, shown.id)
    }

    func testPickerAndReconnectFocusTheExistingSessionWithNoNumberedTitle() async {
        let world = World()
        let first = await world.open(World.prod, hc(pid: 42, displayName: "zsh · Shinphony"))
        let again = await world.open(World.prod, hc(pid: 99, displayName: "zsh · Shinphony"))
        XCTAssertEqual(again.id, first.id)
        let switched = await world.registry.switchTarget(of: first.id, to: hc(pid: 1234, displayName: "zsh · Shinphony"))
        let snapshot = await world.registry.snapshot()
        XCTAssertTrue(switched.reused)
        XCTAssertEqual(switched.sessionID, first.id)
        XCTAssertEqual(snapshot.sessions.count, 1)
        XCTAssertEqual(snapshot.sessions[0].title, first.title)
        XCTAssertFalse(snapshot.sessions[0].title.contains("#2"))
    }

    func testDifferentTerminalsThatShareALocationGetDistinctTitles() async {
        let world = World()
        let a = await world.open(World.prod, hc("t1", displayName: "zsh · Shinphony"))
        let b = await world.open(World.prod, hc("t2", created: 101, displayName: "zsh · Shinphony"))
        let count = await world.registry.snapshot().sessions.count
        XCTAssertEqual(count, 2)
        XCTAssertEqual(a.title, "zsh · Shinphony")
        XCTAssertEqual(b.title, "zsh · Shinphony · t2")
        XCTAssertFalse(b.title.contains("#"))
    }

    func testTheSameRemoteSessionOnTwoComputersOpensPerComputer() async {
        let world = World()
        let target = tmux("agents")
        let onProd = await world.open(World.prod, target)
        var snapshot = await world.registry.snapshot()
        XCTAssertNil(snapshot.session(serverID: World.staging.id, target: target))
        XCTAssertEqual(snapshot.session(serverID: World.prod.id, target: target)?.id, onProd.id)

        let onStaging = await world.open(World.staging, target)
        snapshot = await world.registry.snapshot()
        XCTAssertEqual(onStaging.serverID, World.staging.id)
        XCTAssertNotEqual(onStaging.id, onProd.id)
        XCTAssertEqual(snapshot.activeID, onStaging.id)

        let prodAgain = await world.open(World.prod, target)
        let stagingAgain = await world.open(World.staging, target)
        XCTAssertEqual(prodAgain.id, onProd.id)
        XCTAssertEqual(stagingAgain.id, onStaging.id)
    }

    func testTwoAgentsInOneHcSessionAreTwoPanes() async {
        let world = World()
        let codex = await world.open(World.prod, hc("t7", created: 7, event: "question-a"))
        let claude = await world.open(World.prod, hc("t2", created: 2, event: "question-b"))
        let snapshot = await world.registry.snapshot()
        XCTAssertNotEqual(codex.id, claude.id)
        XCTAssertEqual(snapshot.sessions.compactMap(\.target?.name), ["t7", "t2"])
        XCTAssertEqual(world.sources.attached.compactMap { $0?.name }, ["t7", "t2"])
        XCTAssertEqual(snapshot.sessions.map(\.status), [.connected, .connected])
    }

    func testAnUnknownServerOrAnInvalidTargetOpensNothing() async {
        let world = World()
        let ghost = await world.registry.open(OpenRequest(serverID: "ghost", target: nil, entry: .restore))
        let invalid = await world.registry.open(
            OpenRequest(serverID: World.prod.id, target: tmux("-rm"), entry: .tap))
        let count = await world.registry.snapshot().sessions.count
        XCTAssertNil(ghost)
        XCTAssertNil(invalid)
        XCTAssertEqual(count, 0)
    }

    func testUpdatesCarryEveryChangeInOrder() async {
        let world = World()
        let stream = await world.registry.updates()
        let seen = Log<Int>()
        let reader = Task { for await snapshot in stream { seen.add(snapshot.sessions.count) } }
        let session = await world.open(World.prod, entry: .restore, focus: false)
        await world.registry.close(session.id)
        await eventually("three snapshots") { seen.values.count >= 3 }
        XCTAssertEqual(seen.values.first, 0)
        XCTAssertEqual(seen.values.last, 0)
        XCTAssertTrue(seen.values.contains(1))
        reader.cancel()
    }
}

final class OneSessionPerTargetTests: XCTestCase {
    private struct SplitMix: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private static let targets: [RemoteSessionTarget] = [
        tmux("main"), tmux("agents"), RemoteSessionTarget(manager: .zellij, name: "main"),
        hc("t1", created: 1), hc("t1", created: 1, pid: 42), hc("t2", created: 2), hc("t2", created: 2, event: "ev"),
        hc("t3", created: 3, session: "work"),
    ]

    private func check(_ snapshot: RegistrySnapshot, _ step: String) {
        let sessions = snapshot.sessions
        XCTAssertEqual(Set(sessions.map(\.id)).count, sessions.count, "ids are unique after \(step)")
        for (index, session) in sessions.enumerated() {
            guard let target = session.target else { continue }
            for other in sessions[(index + 1)...] where other.serverID == session.serverID {
                guard let otherTarget = other.target else { continue }
                XCTAssertFalse(
                    SessionTargets.same(target, otherTarget),
                    "two open sessions hold \(target.identity) on \(session.serverID) after \(step)")
            }
        }
        if let active = snapshot.activeID { XCTAssertNotNil(snapshot.session(active), "front exists after \(step)") }
        XCTAssertEqual(snapshot.activeID == nil, sessions.isEmpty, "a session is in front after \(step)")
    }

    func testOneRemoteTargetHasOneOpenSessionUnderSeededOperations() async {
        var coverage: [String: Int] = [:]
        for seed in 1...40 {
            var random = SplitMix(state: UInt64(seed))
            let world = World()
            _ = await world.registry.restore(connect: false)
            for _ in 0..<40 {
                let snapshot = await world.registry.snapshot()
                let server = Bool.random(using: &random) ? World.prod : World.staging
                let target = Self.targets.randomElement(using: &random)!
                let some = snapshot.sessions.randomElement(using: &random)?.id
                let step: String
                switch Int.random(in: 0..<9, using: &random) {
                case 0, 1, 2:
                    step = "open"
                    _ = await world.registry.open(OpenRequest(serverID: server.id, target: target, entry: .tap))
                case 3:
                    step = "open behind"
                    _ = await world.registry.open(
                        OpenRequest(serverID: server.id, target: target, entry: .tap, focus: false))
                case 4:
                    step = "shell"
                    _ = await world.registry.open(OpenRequest(serverID: server.id, target: nil, entry: .restore))
                case 5:
                    step = "duplicate"
                    if let some { _ = await world.registry.duplicate(some) }
                case 6:
                    step = "close"
                    if let some { await world.registry.close(some) }
                case 7:
                    step = "switch"
                    if let some { _ = await world.registry.switchTarget(of: some, to: target) }
                default:
                    step = "disconnect and focus"
                    if let some {
                        await world.registry.disconnect(some)
                        await world.registry.focus(some)
                    }
                }
                coverage[step, default: 0] += 1
                check(await world.registry.snapshot(), "\(step) (seed \(seed))")
            }
            await world.registry.flushPersistence()
            let saved = await world.workspace.layout
            let again = World(layout: saved)
            _ = await again.registry.restore(connect: false)
            check(await again.registry.snapshot(), "restore (seed \(seed))")
        }
        for step in ["open", "open behind", "shell", "duplicate", "close", "switch", "disconnect and focus"] {
            XCTAssertGreaterThan(coverage[step, default: 0], 50, step)
        }
    }

    func testARestoredLayoutWithTheSameTargetTwiceKeepsOneSession() async {
        let layout = TerminalWorkspaceLayout(
            tabs: [
                TerminalWorkspaceTabState(id: "a", serverId: "production", title: "release", remoteTarget: tmux("release")),
                TerminalWorkspaceTabState(id: "b", serverId: "production", title: "release Copy", remoteTarget: tmux("release")),
                TerminalWorkspaceTabState(id: "c", serverId: "staging", title: "release", remoteTarget: tmux("release")),
            ],
            activeSessionId: "b")
        let world = World(layout: layout)
        _ = await world.registry.restore(connect: false)
        let snapshot = await world.registry.snapshot()
        XCTAssertEqual(snapshot.sessions.map(\.id), ["a", "c"])
        XCTAssertEqual(snapshot.activeID, "a", "the session that holds the target comes to the front")
    }
}
