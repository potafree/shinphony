import Foundation
import ShinConnect
import ShinConnectTesting
import ShinKit
import ShinKitTesting
import ShinTrace
import XCTest

final class EnsurePoolTests: XCTestCase {
    func testSilentWithACredentialThatNeedsTheUserAnswersNeedsUserWithoutTheGate() async {
        let gate = CountingCredentialGate(needsUser: .yes, outcome: .unlocked)
        let world = EnsureWorld(gate: gate)
        let outcome = await world.ensure(EnsureWorld.target(attach: EnsureWorld.work), .silent, .foreground).value
        guard case .needsUser(.target) = outcome else { return XCTFail("\(outcome.label)") }
        let unlocks = await gate.unlockRequests
        XCTAssertEqual(unlocks.count, 0)
        let dials = await world.connector.dials
        XCTAssertEqual(dials, 0)
        XCTAssertEqual(world.entries("connect.needs_prompt").count, 1)
    }

    func testSilentWithAnUnresolvedCredentialAlsoAnswersNeedsUser() async {
        let gate = CountingCredentialGate(needsUser: .unknown, outcome: .unlocked)
        let world = EnsureWorld(gate: gate)
        let outcome = await world.ensure(EnsureWorld.target(), .silent, .restore).value
        XCTAssertEqual(outcome.label, "needsUser")
        let unlocks = await gate.unlockRequests
        XCTAssertEqual(unlocks.count, 0)
    }

    func testSilentWithAnUnknownHostKeyAnswersNeedsUserWithoutAPrompt() async {
        let world = EnsureWorld(knownHosts: MemoryKnownHosts(trusted: false))
        let outcome = await world.ensure(EnsureWorld.target(), .silent, .foreground).value
        XCTAssertEqual(outcome.label, "needsUser")
        let questions = await world.prompt.questions
        XCTAssertEqual(questions.count, 0)
    }

    func testTimeInTheHostKeyDialogDoesNotCountTowardTheConnectBound() async {
        let clock = ManualClock()
        let prompt = NotedPrompt(.trust) { _ in clock.advance(by: .seconds(60)) }
        let world = EnsureWorld(knownHosts: MemoryKnownHosts(trusted: false), prompt: prompt,
                                policy: EnsurePolicy(connectBound: .seconds(5)), clock: clock)
        let outcome = await world.ensure(EnsureWorld.target(), .interactive, .switchTo).value
        XCTAssertEqual(outcome.label, "connected")
        let saves = await world.knownHosts.saves
        XCTAssertEqual(saves, 1)
    }

    func testWhenEveryAttemptFailsNoSavedTargetIsRevokedOrDowngraded() async {
        let world = EnsureWorld(connector: ScriptConnector(then: .fail(.unreachable)))
        let target = EnsureWorld.target(attach: EnsureWorld.terminal)
        let outcome = await world.drive(world.ensure(target, .interactive, .restore))
        let failure = outcome.failure
        XCTAssertEqual(failure?.cause, .connect(ConnectFailure(hop: .target, stage: .session, cause: .unreachable)))
        XCTAssertEqual(failure?.attach, EnsureWorld.terminal)
        XCTAssertGreaterThan(failure?.rounds ?? 0, 3)
        XCTAssertGreaterThanOrEqual(world.clock.uptime, .seconds(30))
        let saves = await world.knownHosts.saves
        XCTAssertEqual(saves, 0)
        let book = await world.knownHosts.book
        XCTAssertEqual(book, MemoryKnownHosts.trustedBook)

        await world.connector.push([.connect])
        let retried = await world.ensure(target, .interactive, .retry).value
        XCTAssertEqual(retried.connected?.attach, EnsureWorld.terminal)
    }

    func testEachRoundDialsAtMostTwiceAndANewCallReArmsTheBackoff() async throws {
        let target = EnsureWorld.target(attach: EnsureWorld.work)
        let dropThenUnreachable = Array(repeating: [Dial.fail(.closed), .fail(.unreachable)], count: 40).flatMap { $0 }
        let alone = EnsureWorld(connector: ScriptConnector(dropThenUnreachable))
        let single = await alone.drive(alone.ensure(target, .interactive, .restore))
        let singleFailure = try await XCTUnwrapAsync(single.failure)
        let singleDials = await alone.connector.dials
        XCTAssertEqual(singleDials, 2 * singleFailure.rounds)
        XCTAssertEqual(alone.entries("connect.ssh_failed").map(\.outcome),
                       Array(repeating: [TraceOutcome.retry, .fail], count: singleFailure.rounds).flatMap { $0 })
        XCTAssertGreaterThanOrEqual(alone.clock.uptime, .seconds(30))
        XCTAssertLessThan(alone.clock.uptime, .seconds(36))

        let world = EnsureWorld(connector: ScriptConnector(dropThenUnreachable))
        let first = world.ensure(target, .interactive, .restore)
        while world.clock.uptime < .seconds(20) {
            for _ in 0..<40 { await Task.yield() }
            world.clock.advance(by: .milliseconds(250))
        }
        let second = world.ensure(target, .interactive, .tap)
        let outcome = await world.drive(first)
        let joined = await second.value
        let failure = try await XCTUnwrapAsync(outcome.failure)
        XCTAssertEqual(joined.failure, failure)
        let dials = await world.connector.dials
        XCTAssertEqual(dials, 2 * failure.rounds)
        XCTAssertGreaterThan(failure.rounds, singleFailure.rounds)
        XCTAssertGreaterThanOrEqual(world.clock.uptime, .seconds(50))
        XCTAssertLessThan(world.clock.uptime, .seconds(56))
    }

    func testAnInactiveRoundTripDoesNotRaiseAFailure() async {
        let world = EnsureWorld(connector: ScriptConnector([.hold]))
        let task = world.ensure(EnsureWorld.target(attach: EnsureWorld.work), .interactive, .tap)
        while await world.connector.holding == 0 { await Task.yield() }
        world.lifecycle.set(.inactive)
        for _ in 0..<40 { await Task.yield() }
        world.lifecycle.set(.active)
        await world.connector.releaseHolds()
        let outcome = await task.value
        XCTAssertEqual(outcome.connected?.attach, EnsureWorld.work)
        XCTAssertTrue(world.trace.entries.allSatisfy { $0.outcome == .ok }, "\(world.reasons)")
    }

    func testAStartWhileInactiveWaitsForActive() async {
        let world = EnsureWorld(phase: .inactive)
        let task = world.ensure(EnsureWorld.target(), .interactive, .switchTo)
        for _ in 0..<40 { await Task.yield() }
        world.lifecycle.set(.active)
        let outcome = await task.value
        XCTAssertEqual(outcome.label, "connected")
        let dials = await world.connector.dials
        XCTAssertEqual(dials, 1)
    }

    func testGoingToTheBackgroundHoldsTheConnectInsteadOfFailingIt() async throws {
        let world = EnsureWorld(connector: ScriptConnector([.hold]))
        let task = world.ensure(EnsureWorld.target(attach: EnsureWorld.work), .interactive, .switchTo)
        while await world.connector.holding == 0 { await Task.yield() }
        world.lifecycle.set(.background)
        let outcome = await task.value
        XCTAssertEqual(outcome.label, "held:background")
        await world.connector.releaseHolds()
        while await world.connector.connections.isEmpty { await Task.yield() }
        let late = try await XCTUnwrapAsync(await world.connector.connections.first)
        while await !late.closed { await Task.yield() }
    }

    func testEveryEarlyReturnHasAReason() throws {
        let source = try String(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/ShinConnect/Ensure/ConnectionPool.swift"),
            encoding: .utf8)
        let sites = source.components(separatedBy: "return stop(.").dropFirst().map {
            String($0.prefix { $0.isLetter })
        }
        XCTAssertEqual(sites.count, EnsureStop.allCases.count)
        XCTAssertEqual(Set(sites), Set(EnsureStop.allCases.map { "\($0)" }))
    }

    func testEveryStopIsReachedAndRecordedOnce() async {
        var seen: [EnsureStop: Int] = [:]
        func count(_ world: EnsureWorld) {
            for stop in EnsureStop.allCases {
                let code = "connect.\(stop.code)"
                seen[stop, default: 0] += world.trace.entries.filter {
                    $0.reason == code && $0.data["held"] == .string(stop.rawValue)
                }.count
            }
        }
        let background = EnsureWorld(phase: .background)
        _ = await background.ensure(EnsureWorld.target(), .silent, .foreground).value
        count(background)

        let disconnected = EnsureWorld()
        await disconnected.pool.disconnect("session-1")
        _ = await disconnected.ensure(EnsureWorld.target(), .silent, .foreground).value
        count(disconnected)

        let silent = EnsureWorld(gate: CountingCredentialGate(needsUser: .yes, outcome: .unlocked))
        _ = await silent.ensure(EnsureWorld.target(), .silent, .restore).value
        count(silent)

        let cancelled = EnsureWorld(connector: ScriptConnector([.hold]))
        let task = cancelled.ensure(EnsureWorld.target(), .interactive, .switchTo)
        while await cancelled.connector.holding == 0 { await Task.yield() }
        task.cancel()
        _ = await task.value
        count(cancelled)

        let gone = EnsureWorld(check: ScriptTargetCheck([.gone]))
        _ = await gone.ensure(EnsureWorld.target(attach: EnsureWorld.work), .interactive, .tap).value
        count(gone)

        let unconfirmed = EnsureWorld(check: ScriptTargetCheck(then: .fails))
        _ = await unconfirmed.drive(unconfirmed.ensure(EnsureWorld.target(attach: EnsureWorld.work), .interactive, .tap))
        count(unconfirmed)

        let failed = EnsureWorld(connector: ScriptConnector([.fail(.authRejected)]))
        _ = await failed.ensure(EnsureWorld.target(), .interactive, .retry).value
        count(failed)

        XCTAssertEqual(seen, Dictionary(uniqueKeysWithValues: EnsureStop.allCases.map { ($0, 1) }))
    }

    /// #732: Home follows the pool's live set, so a surface shows "connected" only while the pool holds the
    /// connection and flips back when it closes.
    func testTheLiveObserverNamesAConnectionWhileThePoolHoldsItAndDropsItOnDisconnect() async {
        let world = EnsureWorld()
        var updates = await world.pool.liveUpdates().makeAsyncIterator()
        let first = await updates.next()
        XCTAssertEqual(first, [])
        let outcome = await world.ensure(EnsureWorld.target("home:s1"), .interactive, .tap).value
        XCTAssertEqual(outcome.label, "connected")
        let opened = await updates.next()
        XCTAssertEqual(opened, ["home:s1"])
        await world.pool.disconnect("home:s1")
        let closed = await updates.next()
        XCTAssertEqual(closed, [])
    }

    func testEveryTraceCodeIsInShinTracesList() {
        let known = Set(TapReason.allCases.map(\.rawValue))
        for reason in EnsureStop.allCases {
            XCTAssertTrue(known.contains("\(reason.step.rawValue).\(reason.code)"), "\(reason)")
        }
        for reason in EnsureStep.allCases {
            XCTAssertTrue(known.contains("\(reason.step.rawValue).\(reason.code)"), "\(reason)")
        }
    }
}
