@testable import AppCore
import Foundation
import ShinConnect
import ShinModels
import XCTest

final class RegistrySwitchTests: XCTestCase {
    private func world(_ names: String...) async -> (World, [OpenSession]) {
        let world = World()
        _ = await world.registry.restore(connect: false)
        var sessions: [OpenSession] = []
        for name in names { sessions.append(await world.open(World.prod, tmux(name))) }
        return (world, sessions)
    }

    private func switching(_ world: World, _ id: String, to name: String) -> Task<TargetSwitchResult, Never> {
        Task { await world.registry.switchTarget(of: id, to: tmux(name)) }
    }

    private func settle() async {
        for _ in 0..<2_000 { await Task.yield() }
    }

    func testSwitchPreparesSeparatelyCommitsOneSessionAndRetainsTargetDrafts() async {
        let (world, sessions) = await world("old")
        let old = sessions[0], oldSource = world.sources.last(old.id)
        await world.registry.setDraft(old.id, "never send")
        await world.ensurer.gate("next")
        let next = switching(world, old.id, to: "next")
        await eventually("preparing") { await world.ensurer.waitingCount("next") == 1 }
        var now = await world.session(old.id)
        let front = await world.registry.snapshot().activeID
        XCTAssertEqual(front, old.id)
        XCTAssertEqual(now.target?.name, "old")
        XCTAssertEqual(now.status, .connected, "the old connection stays while the new one is prepared")
        XCTAssertEqual(now.pendingTarget?.name, "next")
        XCTAssertTrue(now.inputLocked)
        XCTAssertEqual(oldSource?.stopCount, 0)

        await world.ensurer.release("next")
        let result = await next.value
        now = await world.session(old.id)
        let count = await world.registry.snapshot().sessions.count
        let ended = await world.ensurer.ended
        XCTAssertEqual(result, TargetSwitchResult(succeeded: true, sessionID: old.id, reused: false))
        XCTAssertEqual(count, 1)
        XCTAssertEqual(now.target?.name, "next")
        XCTAssertEqual(now.title, "next")
        XCTAssertEqual(now.status, .connected)
        XCTAssertEqual(now.draft, "")
        XCTAssertNil(now.pendingTarget)
        XCTAssertFalse(now.inputLocked)
        XCTAssertEqual(oldSource?.stopCount, 1)
        XCTAssertEqual(ended, [old.id], "the old connection is given back; nothing is typed into either program")
        XCTAssertEqual(world.sources.last(old.id)?.startCount, 1)

        let back = await world.registry.switchTarget(of: old.id, to: tmux("old"))
        now = await world.session(old.id)
        XCTAssertTrue(back.succeeded)
        XCTAssertEqual(now.draft, "never send")
        await world.registry.flushPersistence()
        let saved = await world.workspace.layout
        XCTAssertEqual(saved?.tabs.map { $0.remoteTarget?.name }, ["old"])
    }

    func testLateBCannotReplaceCAndAFailureKeepsTheOriginalTargetAndLink() async {
        let (world, sessions) = await world("old")
        let old = sessions[0], source = world.sources.last(old.id)
        await world.ensurer.gate("b")
        await world.ensurer.gate("c")
        let b = switching(world, old.id, to: "b")
        await eventually("b preparing") { await world.ensurer.waitingCount("b") == 1 }
        let c = switching(world, old.id, to: "c")
        await eventually("c preparing") { await world.ensurer.waitingCount("c") == 1 }
        await world.ensurer.release("b")
        let late = await b.value
        let closed = await world.ensurer.closedConnections()
        XCTAssertFalse(late.succeeded)
        XCTAssertEqual(closed, 1, "what the late preparation opened is closed")
        XCTAssertEqual(source?.stopCount, 0)
        await world.ensurer.release(
            "c", .failed(EnsureFailure(cause: .targetUnconfirmed, attach: tmux("c"), rounds: 1)))
        let failed = await c.value
        let now = await world.session(old.id)
        let front = await world.registry.snapshot().activeID
        XCTAssertFalse(failed.succeeded)
        XCTAssertEqual(front, old.id)
        XCTAssertEqual(now.target?.name, "old")
        XCTAssertEqual(now.status, .connected)
        XCTAssertNil(now.failure)
        XCTAssertFalse(now.inputLocked)
        XCTAssertNil(now.pendingTarget)
        XCTAssertEqual(source?.stopCount, 0)
        XCTAssertEqual(world.sources.count, 1)
    }

    func testAlreadyOpenTargetsFocusTheExistingSessionWithoutConnecting() async {
        let (world, sessions) = await world("a", "b")
        await world.registry.focus(sessions[0].id)
        let before = await world.ensurer.calls.count
        let result = await world.registry.switchTarget(of: sessions[0].id, to: tmux("b"))
        let after = await world.ensurer.calls.count
        let a = await world.session(sessions[0].id)
        let front = await world.registry.snapshot().activeID
        XCTAssertEqual(result, TargetSwitchResult(succeeded: true, sessionID: sessions[1].id, reused: true))
        XCTAssertEqual(after, before)
        XCTAssertEqual(a.target?.name, "a")
        XCTAssertEqual(front, sessions[1].id)
        let again = await world.open(World.prod, tmux("b"))
        let count = await world.registry.snapshot().sessions.count
        XCTAssertEqual(again.id, sessions[1].id)
        XCTAssertEqual(count, 2)
    }

    func testRepeatedSelectionSharesOnePreparationAndCancelKeepsTheOriginal() async {
        let (world, sessions) = await world("old")
        let old = sessions[0]
        await world.ensurer.gate("b")
        let first = switching(world, old.id, to: "b")
        await eventually("preparing") { await world.ensurer.waitingCount("b") == 1 }
        let repeated = switching(world, old.id, to: "b")
        await settle()
        let prepared = await world.ensurer.attaches("b")
        var now = await world.session(old.id)
        XCTAssertEqual(prepared, 1)
        XCTAssertTrue(now.inputLocked)
        XCTAssertEqual(now.pendingTarget?.name, "b")
        await world.ensurer.release("b")
        let one = await first.value, two = await repeated.value
        XCTAssertTrue(one.succeeded)
        XCTAssertEqual(two.sessionID, old.id)

        await world.ensurer.gate("c")
        let next = switching(world, old.id, to: "c")
        await eventually("c preparing") { await world.ensurer.waitingCount("c") == 1 }
        await world.registry.cancelTargetSwitch(of: old.id)
        now = await world.session(old.id)
        XCTAssertFalse(now.inputLocked)
        XCTAssertNil(now.pendingTarget)
        await world.ensurer.release("c")
        let cancelled = await next.value
        now = await world.session(old.id)
        XCTAssertFalse(cancelled.succeeded)
        XCTAssertEqual(now.target?.name, "b")
        XCTAssertEqual(now.status, .connected)
    }

    func testCancelThenImmediateSameTargetRetryStartsFresh() async {
        let (world, sessions) = await world("old")
        let old = sessions[0]
        await world.ensurer.gate("b")
        let first = switching(world, old.id, to: "b")
        await eventually("preparing") { await world.ensurer.waitingCount("b") == 1 }
        await world.registry.cancelTargetSwitch(of: old.id)
        let retry = switching(world, old.id, to: "b")
        await eventually("retry preparing") { await world.ensurer.waitingCount("b") == 2 }
        await world.ensurer.release("b")
        let abandoned = await first.value
        await world.ensurer.release("b")
        let result = await retry.value
        let now = await world.session(old.id)
        XCTAssertFalse(abandoned.succeeded)
        XCTAssertTrue(result.succeeded, "a retry after a cancel never reuses the cancelled preparation")
        XCTAssertEqual(now.target?.name, "b")
    }

    func testCancelRetryKeepsItsOwnRequestWhenTheOldCompletionArrives() async {
        let (world, sessions) = await world("old")
        let old = sessions[0]
        await world.ensurer.gate("b")
        let first = switching(world, old.id, to: "b")
        await eventually("preparing") { await world.ensurer.waitingCount("b") == 1 }
        await world.registry.cancelTargetSwitch(of: old.id)
        let retry = switching(world, old.id, to: "b")
        await eventually("retry preparing") { await world.ensurer.waitingCount("b") == 2 }
        await world.ensurer.release("b")
        let abandoned = await first.value
        let closed = await world.ensurer.closedConnections()
        XCTAssertFalse(abandoned.succeeded)
        XCTAssertEqual(closed, 1)
        let repeated = switching(world, old.id, to: "b")
        await settle()
        let prepared = await world.ensurer.attaches("b")
        XCTAssertEqual(prepared, 2, "the old completion does not erase the retry: the repeat shares it")
        await world.ensurer.release("b")
        let one = await retry.value, two = await repeated.value
        let front = await world.registry.snapshot().activeID
        XCTAssertTrue(one.succeeded)
        XCTAssertEqual(two.sessionID, front)
    }

    func testAToBToACannotReuseTheFirstAPreparation() async {
        let (world, sessions) = await world("old")
        let old = sessions[0]
        await world.ensurer.gate("a")
        await world.ensurer.gate("b")
        let firstA = switching(world, old.id, to: "a")
        await eventually("a preparing") { await world.ensurer.waitingCount("a") == 1 }
        let b = switching(world, old.id, to: "b")
        await eventually("b preparing") { await world.ensurer.waitingCount("b") == 1 }
        let secondA = switching(world, old.id, to: "a")
        await eventually("a preparing again") { await world.ensurer.waitingCount("a") == 2 }
        await world.ensurer.release("a", newest: true)
        let won = await secondA.value
        await world.ensurer.release("a")
        await world.ensurer.release("b")
        let lostA = await firstA.value, lostB = await b.value
        let now = await world.session(old.id)
        XCTAssertTrue(won.succeeded)
        XCTAssertFalse(lostA.succeeded)
        XCTAssertFalse(lostB.succeeded)
        XCTAssertEqual(now.target?.name, "a")
        XCTAssertEqual(world.sources.count, 2)
    }

    func testSharedTargetOwnerCancellationCannotFocusACancelledFollower() async {
        let (world, sessions) = await world("owner", "follower")
        let owner = sessions[0], follower = sessions[1]
        await world.ensurer.gate("b")
        let first = switching(world, owner.id, to: "b")
        await eventually("preparing") { await world.ensurer.waitingCount("b") == 1 }
        let shared = switching(world, follower.id, to: "b")
        await settle()
        let prepared = await world.ensurer.attaches("b")
        XCTAssertEqual(prepared, 1, "two sessions asking for one target share its preparation")
        await world.registry.cancelTargetSwitch(of: owner.id)
        let retry = switching(world, follower.id, to: "b")
        await eventually("retry preparing") { await world.ensurer.waitingCount("b") == 2 }
        await world.ensurer.release("b", newest: true)
        let won = await retry.value
        await world.ensurer.release("b")
        let lost = await first.value, followed = await shared.value
        let snapshot = await world.registry.snapshot()
        XCTAssertTrue(won.succeeded)
        XCTAssertFalse(lost.succeeded)
        XCTAssertFalse(followed.succeeded)
        XCTAssertEqual(snapshot.activeID, follower.id)
        XCTAssertEqual(snapshot.session(owner.id)?.target?.name, "owner")
        XCTAssertEqual(snapshot.session(follower.id)?.target?.name, "b")
    }

    func testATargetOpenedWhileItIsPreparedStaysWithOneSession() async {
        let (world, sessions) = await world("old")
        let old = sessions[0]
        await world.ensurer.gate("b")
        let switched = switching(world, old.id, to: "b")
        await eventually("preparing") { await world.ensurer.waitingCount("b") == 1 }
        let opening = Task { await world.registry.open(OpenRequest(serverID: World.prod.id, target: tmux("b"), entry: .tap)) }
        await eventually("opening") { await world.ensurer.waitingCount("b") == 2 }
        await world.ensurer.release("b", newest: true)
        let opened = await opening.value
        await world.ensurer.release("b")
        let result = await switched.value
        let snapshot = await world.registry.snapshot()
        let closed = await world.ensurer.closedConnections()
        XCTAssertEqual(result, TargetSwitchResult(succeeded: true, sessionID: opened?.id, reused: true))
        XCTAssertEqual(snapshot.sessions.compactMap(\.target?.name), ["old", "b"], "one session per target (D13)")
        XCTAssertEqual(snapshot.activeID, opened?.id)
        XCTAssertEqual(closed, 1)
        XCTAssertEqual(snapshot.session(old.id)?.inputLocked, false)
    }

    func testTheBackgroundEndsAPreparation() async {
        let (world, sessions) = await world("old")
        let old = sessions[0]
        await world.ensurer.gate("b")
        let switched = switching(world, old.id, to: "b")
        await eventually("preparing") { await world.ensurer.waitingCount("b") == 1 }
        await world.registry.phaseChanged(.background)
        await world.ensurer.release("b", .held(.background))
        let result = await switched.value
        let now = await world.session(old.id)
        XCTAssertFalse(result.succeeded)
        XCTAssertEqual(now.target?.name, "old")
        XCTAssertFalse(now.inputLocked)
    }
}
