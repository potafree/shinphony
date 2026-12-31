import Foundation
import ShinKit
import ShinKitTesting
import XCTest

private enum ConnectReason: String, TraceReason, CaseIterable {
    case needsUser = "needs_user"
    case targetGone = "target_gone"

    var step: TraceStep { TraceStep(rawValue: "connect") }
    var code: String { rawValue }
}

private func mayDropTab(entitled: Tri) -> Bool {
    switch entitled {
    case .unknown: false
    case .yes: false
    case .no: true
    }
}

private enum ConnectResult: Equatable {
    case connected
    case needsUser
    case failed(UnlockOutcome)
}

private func connect(intent: ConnectIntent, gate: any CredentialGate, trace: any TraceSink) async -> ConnectResult {
    let request = UnlockRequest(credentialID: "key-1", hop: .target)
    switch intent {
    case .silent:
        guard await gate.needsUser(request) == .no else {
            trace.record(.stopped(.skip, reason: ConnectReason.needsUser, event: "in-0000000000000000"))
            return .needsUser
        }
    case .interactive:
        let outcome = await gate.unlock(request)
        guard outcome == .unlocked else { return .failed(outcome) }
    }
    trace.record(.passed(TraceStep(rawValue: "connect"), event: "in-0000000000000000"))
    return .connected
}

private func mayStartSigning(in phase: LifecyclePhase) -> Tri {
    switch phase {
    case .active: .yes
    case .inactive: .unknown
    case .background: .no
    }
}

final class ContractUsageTests: XCTestCase {
    func testTriUnknownNeverTakesTheDestructiveBranch() {
        XCTAssertEqual(Tri.allCases.map(mayDropTab(entitled:)), [false, false, true])
        XCTAssertEqual(Tri.allCases, [.unknown, .yes, .no])
    }

    func testConnectIntentHasExactlyInteractiveAndSilent() {
        XCTAssertEqual(ConnectIntent.allCases, [.interactive, .silent])
    }

    func testSilentIntentMakesZeroUnlockCalls() async {
        let gate = CountingCredentialGate(needsUser: .yes, outcome: .unlocked)
        let trace = RecordingTraceSink()
        let silent = await connect(intent: .silent, gate: gate, trace: trace)
        XCTAssertEqual(silent, .needsUser)
        let silentCalls = await gate.unlockRequests
        XCTAssertEqual(silentCalls.count, 0)
        let interactive = await connect(intent: .interactive, gate: gate, trace: trace)
        XCTAssertEqual(interactive, .connected)
        let calls = await gate.unlockRequests
        XCTAssertEqual(calls, [UnlockRequest(credentialID: "key-1", hop: .target)])
    }

    func testLocalUnlockOutcomeKeepsItsCategoryAndHop() async {
        let gate = CountingCredentialGate(needsUser: .yes, outcome: .cancelled)
        let result = await connect(intent: .interactive, gate: gate, trace: RecordingTraceSink())
        XCTAssertEqual(result, .failed(.cancelled))
        XCTAssertEqual(UnlockOutcome.allCases, [.unlocked, .cancelled, .unavailable, .interrupted])
        XCTAssertNotEqual(UnlockRequest(credentialID: "k", hop: .jump(index: 0)), UnlockRequest(credentialID: "k", hop: .target))
    }

    func testEveryStoppedTraceEntryCarriesItsReason() {
        let sink = RecordingTraceSink()
        for reason in ConnectReason.allCases {
            sink.record(.stopped(.fail, reason: reason, event: "in-0000000000000000", session: nil, data: ["hop": .int(1)]))
        }
        sink.record(.passed(TraceStep(rawValue: "connect"), event: "in-0000000000000000"))
        let entries = sink.entries
        XCTAssertEqual(entries.map(\.reason), ["connect.needs_user", "connect.target_gone", nil])
        XCTAssertEqual(entries.map(\.outcome), [.fail, .fail, .ok])
        XCTAssertEqual(entries.filter { $0.outcome != .ok && $0.reason == nil }.count, 0)
        XCTAssertEqual(TraceStop.allCases.map(\.outcome), [.skip, .fail, .retry])
        XCTAssertEqual(entries[0].data, ["hop": .int(1)])
    }

    func testTraceSinkAcceptsRecordsFromTwoTasks() async {
        let sink = RecordingTraceSink()
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<2 {
                group.addTask {
                    for _ in 0..<500 { sink.record(.passed(TraceStep(rawValue: "row"))) }
                }
            }
        }
        XCTAssertEqual(sink.entries.count, 1000)
    }

    func testAppClockSleepEndsWhenManualTimePasses() async throws {
        let clock = ManualClock(wallTime: Date(timeIntervalSince1970: 1_800_000_000))
        let woke = Task { try await (clock as any AppClock).sleep(for: .seconds(3)); return clock.uptime }
        await clock.waitForSleepers(1)
        clock.advance(by: .seconds(2))
        XCTAssertEqual(clock.sleeperCount, 1)
        clock.advance(by: .seconds(1))
        let at = try await woke.value
        XCTAssertEqual(at, .seconds(3))
        XCTAssertEqual(clock.wallTime, Date(timeIntervalSince1970: 1_800_000_003))
    }

    func testCancelledSleepThrowsAndLeavesNoSleeper() async {
        let clock = ManualClock()
        let sleeper = Task { try await clock.sleep(for: .seconds(60)) }
        await clock.waitForSleepers(1)
        sleeper.cancel()
        let result = await sleeper.result
        XCTAssertThrowsError(try result.get()) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(clock.sleeperCount, 0)
    }

    func testUserWaitClockKeepsTheDecisionOutOfTheBound() async throws {
        let clock = PassThroughUserWaitClock()
        let prompt = ScriptedHostKeyPrompt(decisions: [.trust])
        let question = HostKeyQuestion(
            host: "host.example", port: 22, hop: .target,
            algorithm: "ssh-ed25519", fingerprint: "SHA256:example", change: .firstSeen)
        let decision = try await clock.run(within: .seconds(20)) {
            await clock.userWait { await prompt.decide(question) }
        }
        XCTAssertEqual(decision, .trust)
        XCTAssertEqual(clock.log, ["run 20.0 seconds", "userWait"])
        XCTAssertEqual(DeadlineExceeded(limit: .seconds(20)), DeadlineExceeded(limit: .seconds(20)))
    }

    func testHostKeyPromptAnswersEachQuestionOnceInOrder() async {
        let prompt = ScriptedHostKeyPrompt(decisions: [.trust, .reject])
        let first = HostKeyQuestion(
            host: "host.example", port: 22, hop: .jump(index: 0),
            algorithm: "ssh-ed25519", fingerprint: "SHA256:new", change: .replaces(previousFingerprint: "SHA256:old"))
        let second = HostKeyQuestion(
            host: "192.0.2.7", port: 2222, hop: .target,
            algorithm: "ecdsa-sha2-nistp256", fingerprint: "SHA256:example", change: .firstSeen)
        let a = await prompt.decide(first)
        let b = await prompt.decide(second)
        let c = await prompt.decide(second)
        XCTAssertEqual([a, b, c], [.trust, .reject, .reject])
        let asked = await prompt.questions
        XCTAssertEqual(asked, [first, second, second])
        XCTAssertEqual(HostKeyDecision.allCases, [.trust, .reject])
    }

    func testLifecyclePhaseSourceReportsCurrentThenChanges() async {
        XCTAssertEqual(LifecyclePhase.allCases.map(mayStartSigning(in:)), [.yes, .unknown, .no])
        let source = ManualLifecyclePhaseSource(.inactive)
        var seen: [LifecyclePhase] = []
        let stream = source.phases()
        source.set(.active)
        source.set(.background)
        for await phase in stream {
            seen.append(phase)
            if phase == .background { break }
        }
        XCTAssertEqual(seen, [.inactive, .active, .background])
        let current = await source.currentPhase()
        XCTAssertEqual(current, .background)
    }

    func testDeleteComputerEntersRevocationOnlyWhenAKeyMayExist() async {
        let entry = CountingRevocationEntry(hasDeviceKey: ["server-1": .yes, "server-2": .no], outcome: .revoked)
        var outcomes: [RevocationOutcome] = []
        for id in ["server-1", "server-2", "server-3"] where await entry.hasDeviceKey(serverID: id) != .no {
            outcomes.append(await entry.revoke(serverID: id))
        }
        XCTAssertEqual(outcomes, [.revoked, .revoked])
        let revoked = await entry.revokedServerIDs
        XCTAssertEqual(revoked, ["server-1", "server-3"])
        XCTAssertEqual(RevocationOutcome.allCases, [.revoked, .nothingToRevoke, .unreachable, .cancelled])
    }
}

private final class PassThroughUserWaitClock: UserWaitClock, @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    var log: [String] { lock.withLock { lines } }

    func run<T: Sendable>(within limit: Duration, _ body: @escaping @Sendable () async throws -> T) async throws -> T {
        lock.withLock { lines.append("run \(limit)") }
        return try await body()
    }

    func userWait<T: Sendable>(_ prompt: @Sendable () async throws -> T) async rethrows -> T {
        lock.withLock { lines.append("userWait") }
        return try await prompt()
    }
}
