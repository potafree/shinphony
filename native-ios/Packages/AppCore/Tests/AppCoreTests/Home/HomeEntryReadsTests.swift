import AppCore
import Foundation
import Inventory
import ShinConnect
import ShinKit
import ShinKitTesting
import ShinModels
import ShinTrace
import XCTest

private final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) { self.value = value }

    func get() -> Value { lock.withLock { value } }

    func set(_ newValue: Value) { lock.withLock { value = newValue } }
}

private actor CountingGate: CredentialGate {
    private(set) var needsUserCalls = 0
    private(set) var unlockCalls = 0

    func needsUser(_ request: UnlockRequest) -> Tri {
        needsUserCalls += 1
        return .yes
    }

    func unlock(_ request: UnlockRequest) -> UnlockOutcome {
        unlockCalls += 1
        return .unlocked
    }
}

private final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recordedReads: [String] = []
    private var recordedOutcomes: [String: EntryReadOutcome] = [:]
    private var recordedPrompting: Set<String> = []

    var reads: [String] { lock.withLock { recordedReads } }

    func setRead(_ id: String) {
        lock.withLock {
            recordedReads.append(id)
            return recordedOutcomes[id] ?? .read
        }
    }

    func outcome(_ id: String) -> EntryReadOutcome { lock.withLock { recordedOutcomes[id] ?? .read } }

    func setOutcome(_ id: String, _ outcome: EntryReadOutcome) {
        lock.withLock { recordedOutcomes[id] = outcome }
    }

    func setPrompting(_ ids: Set<String>) {
        lock.withLock { recordedPrompting = ids }
    }

    func prompting(_ id: String) -> Bool { lock.withLock { recordedPrompting.contains(id) } }
}

final class HomeEntryReadsTests: XCTestCase {
    private func at(_ seconds: Int) -> Date { Date(timeIntervalSince1970: TimeInterval(seconds)) }

    private func server(_ id: String) -> ServerProfile {
        ServerProfile(id: id, name: id, host: "\(id).invalid", port: 22, username: "demo")
    }

    private func results(_ trace: TapTrace) -> [String] {
        trace.records.compactMap { record in
            guard record.reason == .rowEntryRead,
                  let raw = record.data?["result"], case let .string(result) = raw
            else { return nil }
            return "\(record.outcome.rawValue):\(result)"
        }
    }

    private func makeReads(
        trace: TapTrace,
        clock: ManualClock,
        recorder: Recorder,
        read: HomeEntryReads.Read? = nil,
        wouldPrompt: HomeEntryReads.WouldPrompt? = nil
    ) -> HomeEntryReads {
        HomeEntryReads(
            read: read ?? { server in
                _ = recorder.setRead(server.id)
                return recorder.outcome(server.id)
            },
            wouldPrompt: wouldPrompt ?? { server in recorder.prompting(server.id) },
            clock: clock,
            trace: trace
        )
    }

    func testReadsEveryHostWhoseConnectWouldNotPrompt() async {
        let trace = TapTrace(clock: { Date(timeIntervalSince1970: 1763200000) })
        let clock = ManualClock(wallTime: at(1763200000))
        let recorder = Recorder()
        recorder.setPrompting(["faceid"])
        let reads = makeReads(trace: trace, clock: clock, recorder: recorder)

        await reads.enter([server("a"), server("faceid"), server("b")])

        XCTAssertEqual(Set(recorder.reads), ["a", "b"])
        XCTAssertEqual(Set(results(trace)), ["ok:read", "skip:needs_prompt"])
    }

    func testPromptCheckThatFailsCountsAsPrompt() async {
        let trace = TapTrace(clock: { Date(timeIntervalSince1970: 1763200000) })
        let clock = ManualClock(wallTime: at(1763200000))
        let recorder = Recorder()
        let reads = makeReads(
            trace: trace, clock: clock, recorder: recorder,
            wouldPrompt: { _ in throw NSError(domain: "keychain", code: 1) }
        )

        await reads.enter([server("a")])

        XCTAssertTrue(recorder.reads.isEmpty)
        XCTAssertEqual(results(trace), ["skip:needs_prompt"])
    }

    func testPacedThirtySecondsAfterReadFiveMinutesAfterFailure() async {
        let trace = TapTrace(clock: { Date(timeIntervalSince1970: 1763200000) })
        let clock = ManualClock(wallTime: at(1763200000))
        let recorder = Recorder()
        recorder.setOutcome("down", .failed)
        let reads = makeReads(trace: trace, clock: clock, recorder: recorder)

        await reads.enter([server("a"), server("down")])
        clock.advance(by: .seconds(29))
        await reads.enter([server("a"), server("down")])
        XCTAssertEqual(Set(recorder.reads), ["a", "down"])
        clock.advance(by: .seconds(1))
        await reads.enter([server("a"), server("down")])
        XCTAssertEqual(Set(recorder.reads), ["a", "down", "a"])
        clock.advance(by: .seconds(300))
        await reads.enter([server("a"), server("down")])
        XCTAssertEqual(Set(recorder.reads), ["a", "down", "a", "down"])
        XCTAssertEqual(results(trace).filter { $0 == "skip:paced" }.count, 3)
        XCTAssertEqual(results(trace).filter { $0 == "fail:failed" }.count, 2)
    }

    func testLeavingHomeCancelsReadNotStartedYet() async {
        let trace = TapTrace(clock: { Date(timeIntervalSince1970: 1763200000) })
        let clock = ManualClock(wallTime: at(1763200000))
        let recorder = Recorder()
        let gate = AsyncGate()
        let reads = makeReads(
            trace: trace, clock: clock, recorder: recorder,
            wouldPrompt: { _ in await gate.wait() }
        )
        let only = server("a")
        let entry = Task { await reads.enter([only]) }
        await gate.waitUntilWaiting()
        await reads.leave()
        await gate.open(false)
        await entry.value

        XCTAssertTrue(recorder.reads.isEmpty)
        XCTAssertEqual(results(trace), ["skip:cancelled"])
    }

    func testOneReadPerHostAtATime() async {
        let trace = TapTrace(clock: { Date(timeIntervalSince1970: 1763200000) })
        let clock = ManualClock(wallTime: at(1763200000))
        let recorder = Recorder()
        let gate = AsyncGate()
        let reads = makeReads(
            trace: trace, clock: clock, recorder: recorder,
            read: { server in
                _ = recorder.setRead(server.id)
                return await gate.waitOutcome()
            }
        )
        let only = server("a")
        let first = Task { await reads.enter([only]) }
        await gate.waitUntilWaiting()
        await reads.leave()
        await reads.enter([server("a")])
        await gate.openOutcome(.read)
        await first.value

        XCTAssertEqual(recorder.reads, ["a"])
        XCTAssertEqual(results(trace), ["skip:in_flight", "ok:read"])
    }

    func testReadThatThrowsIsFailureAndNextIsFiveMinutesAway() async {
        let trace = TapTrace(clock: { Date(timeIntervalSince1970: 1763200000) })
        let clock = ManualClock(wallTime: at(1763200000))
        let recorder = Recorder()
        let reads = makeReads(
            trace: trace, clock: clock, recorder: recorder,
            read: { _ in throw NSError(domain: "socket", code: 1) }
        )

        await reads.enter([server("a")])
        clock.advance(by: .seconds(60))
        await reads.enter([server("a")])

        XCTAssertEqual(results(trace), ["fail:failed", "skip:paced"])
    }

    func testReadCannotPromptAndGateIsNeverCalled() async {
        let trace = TapTrace(clock: { Date(timeIntervalSince1970: 1763200000) })
        let clock = ManualClock(wallTime: at(1763200000))
        let recorder = Recorder()
        let gate = CountingGate()
        let duringRead = Locked<(needs: Int, unlock: Int)?>(nil)
        let reads = makeReads(
            trace: trace, clock: clock, recorder: recorder,
            read: { server in
                _ = recorder.setRead(server.id)
                duringRead.set((await gate.needsUserCalls, await gate.unlockCalls))
                return .read
            },
            wouldPrompt: { server in entryReadMetadataWouldPrompt(server) }
        )

        await reads.enter([server("a")])

        XCTAssertEqual(duringRead.get()?.needs, 0)
        XCTAssertEqual(duringRead.get()?.unlock, 0)
        let needsFinal = await gate.needsUserCalls
        let unlockFinal = await gate.unlockCalls
        XCTAssertEqual(needsFinal, 0)
        XCTAssertEqual(unlockFinal, 0)
    }

    func testProtectedHostIsNotReadAndGateCallsAreZero() async {
        let trace = TapTrace(clock: { Date(timeIntervalSince1970: 1763200000) })
        let clock = ManualClock(wallTime: at(1763200000))
        let recorder = Recorder()
        let gate = CountingGate()
        let protectedServer = ServerProfile(
            id: "faceid", name: "faceid", host: "faceid.invalid", port: 22, username: "demo",
            protectedPasswordRef: "ref-1"
        )
        let jumpedProtected = ServerProfile(
            id: "jumped", name: "jumped", host: "jumped.invalid", port: 22, username: "demo",
            jumpChain: [SshJumpHost(host: "jump.invalid", username: "demo", protectedPasswordRef: "ref-2")]
        )
        let reads = makeReads(
            trace: trace, clock: clock, recorder: recorder,
            wouldPrompt: { server in entryReadMetadataWouldPrompt(server) }
        )

        await reads.enter([protectedServer, jumpedProtected, server("open")])

        XCTAssertEqual(recorder.reads, ["open"])
        XCTAssertEqual(Set(results(trace)), ["ok:read", "skip:needs_prompt"])
        let needsAfter = await gate.needsUserCalls
        let unlockAfter = await gate.unlockCalls
        XCTAssertEqual(needsAfter, 0)
        XCTAssertEqual(unlockAfter, 0)
        XCTAssertTrue(entryReadMetadataWouldPrompt(protectedServer))
        XCTAssertTrue(entryReadMetadataWouldPrompt(jumpedProtected))
        XCTAssertFalse(entryReadMetadataWouldPrompt(server("open")))
    }

    func testReadThroughTreeLandsInStoreAndFailureKeepsRows() async {
        let trace = TapTrace(clock: { Date(timeIntervalSince1970: 1763200100) })
        let clock = ManualClock(wallTime: at(1763200100))
        let recorder = Recorder()
        let store = AgentInventoryStore(clock: { Date(timeIntervalSince1970: 1763200100) })
        let fail = Locked(false)
        let inventory = AgentInventory(
            hostId: "h", generatedAt: at(1763200000),
            conversations: [
                AgentConversation(
                    id: "c_1", title: "c_1", mux: "hc", agent: "claude", state: .working,
                    stateSource: .hook, since: at(1763199990), session: "work", window: "t1",
                    agentSession: "claude:s1"
                )
            ]
        )
        let reads = makeReads(
            trace: trace, clock: clock, recorder: recorder,
            read: { server in
                _ = recorder.setRead(server.id)
                if fail.get() { return .failed }
                store.setLive(server.id, inventory)
                return .read
            }
        )

        await reads.enter([server("h")])
        XCTAssertEqual(store.viewFor("h").conversations.map(\.id), ["c_1"])
        fail.set(true)
        clock.advance(by: .seconds(300))
        await reads.enter([server("h")])
        XCTAssertEqual(store.viewFor("h").conversations.map(\.id), ["c_1"])
    }

    func testRelayReadOnForegroundEnter() async {
        let trace = TapTrace(clock: { Date(timeIntervalSince1970: 1763200000) })
        let clock = ManualClock(wallTime: at(1763200000))
        let recorder = Recorder()
        let reads = makeReads(trace: trace, clock: clock, recorder: recorder)

        await reads.enter([server("h")])
        XCTAssertEqual(recorder.reads, ["h"])
        await reads.leave()
        clock.advance(by: .seconds(31))
        await reads.enter([server("h")])
        XCTAssertEqual(recorder.reads, ["h", "h"])
    }

    func testRemoveHostClearsHostAndDropsWhatLandsAfterIt() {
        let store = AgentInventoryStore(clock: { Date(timeIntervalSince1970: 1763200100) })
        let inventory = AgentInventory(
            hostId: "h", generatedAt: at(1763200000),
            conversations: [AgentConversation(id: "c_1", title: "c_1", mux: "hc", agent: "claude", state: .working, stateSource: .hook, since: at(1763199990))]
        )
        let other = AgentInventory(hostId: "other", generatedAt: at(1763200000), conversations: inventory.conversations)
        store.setPrivateHosts(["h", "other"])
        store.setLive("h", inventory)
        store.setLive("other", other)
        let tap = AgentPushInput(hostId: "h", eventId: "e_1", status: "attention", category: "question", at: at(1763200100))
        _ = store.recordPush("h", tap)

        store.removeHost("h")

        XCTAssertNil(store.liveFor("h"))
        XCTAssertTrue(store.viewFor("h").conversations.isEmpty)
        store.setLive("h", AgentInventory(hostId: "h", generatedAt: at(1763200050), conversations: inventory.conversations))
        store.setRemote("h", AgentInventory(hostId: "h", generatedAt: at(1763200060), conversations: inventory.conversations), receivedAt: at(1763200060))
        _ = store.recordPush("h", tap)
        XCTAssertNil(store.liveFor("h"))
        XCTAssertNil(store.remoteFor("h"))
        XCTAssertTrue(store.viewFor("h").conversations.isEmpty)
        XCTAssertEqual(store.viewFor("h").source, .none)
        XCTAssertNotNil(store.liveFor("other"))
    }

    func testHostPairedAgainIsReadAgain() {
        let store = AgentInventoryStore(clock: { Date(timeIntervalSince1970: 1763200100) })
        store.removeHost("h")
        store.retainHosts(["h"])
        let inventory = AgentInventory(hostId: "h", generatedAt: at(1763200000), conversations: [])
        store.setLive("h", inventory)
        XCTAssertNotNil(store.liveFor("h"))
    }

    func testDeepPosixAndWindowsDirectoriesKeepSeparateIdentities() {
        let posix = RemoteSessionTarget(
            manager: .tmux, name: "first", sessionId: "$17", serverPid: 42,
            directory: "/srv/very/deep/directory/with/a/long/shared/prefix/alpha/project"
        )
        let windows = RemoteSessionTarget(
            manager: .tmux, name: "second", sessionId: "$29", serverPid: 42,
            directory: "C:\\Users\\bob\\very\\deep\\directory\\with\\a\\long\\shared\\prefix\\beta\\project"
        )

        XCTAssertFalse(posix.sameIdentity(windows))
        XCTAssertNotEqual(posix.directory, windows.directory)
        XCTAssertNotEqual(posix.identity, windows.identity)
    }
}

private actor AsyncGate {
    private var openedBool: Bool?
    private var openedOutcome: EntryReadOutcome?
    private var boolWaiter: CheckedContinuation<Bool, Never>?
    private var outcomeWaiter: CheckedContinuation<EntryReadOutcome, Never>?
    private var waitingCount = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async -> Bool {
        waitingCount += 1
        for waiter in waiters { waiter.resume() }
        waiters.removeAll()
        if let openedBool { return openedBool }
        return await withCheckedContinuation { boolWaiter = $0 }
    }

    func waitOutcome() async -> EntryReadOutcome {
        waitingCount += 1
        for waiter in waiters { waiter.resume() }
        waiters.removeAll()
        if let openedOutcome { return openedOutcome }
        return await withCheckedContinuation { outcomeWaiter = $0 }
    }

    func waitUntilWaiting() async {
        if waitingCount > 0 { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            waiters.append(continuation)
        }
    }

    func open(_ value: Bool) {
        openedBool = value
        boolWaiter?.resume(returning: value)
        boolWaiter = nil
    }

    func openOutcome(_ value: EntryReadOutcome) {
        openedOutcome = value
        outcomeWaiter?.resume(returning: value)
        outcomeWaiter = nil
    }
}
