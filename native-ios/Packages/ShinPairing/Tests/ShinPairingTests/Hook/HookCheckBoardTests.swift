import Foundation
import ShinAuth
import XCTest
@testable import ShinPairing

/// app_controller_test.dart (the Hook check cases): the board is the one writer of per-computer Hook status.
final class HookCheckBoardTests: XCTestCase {
    /// The saved computers, as the app's server list would answer `isCurrent`.
    final class Servers: @unchecked Sendable {
        private let lock = NSLock()
        private var saved: [String: HookCheckTarget] = [:]
        func save(_ target: HookCheckTarget) { lock.withLock { saved[target.id] = target } }
        func delete(_ id: String) { lock.withLock { saved[id] = nil } }
        func isCurrent(_ target: HookCheckTarget) -> Bool { lock.withLock { saved[target.id] == target } }
    }

    final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var value = Date(timeIntervalSince1970: 1_800_000_000)
        var now: Date { lock.withLock { value } }
        func advance(_ seconds: TimeInterval) { lock.withLock { value += seconds } }
    }

    let target = HookCheckTarget(id: "host-1", host: "order.example", port: 22, username: "test")

    func board(_ servers: Servers = Servers(), clock: Clock = Clock()) -> (HookCheckBoard, Servers) {
        servers.save(target)
        return (HookCheckBoard(isCurrent: { servers.isCurrent($0) }, now: { clock.now }), servers)
    }

    /// Starts an explicit check that waits on `gate`, and returns once it is in flight.
    func pending(_ board: HookCheckBoard, _ gate: Gate, result: HookStatus) async -> Task<HookStatus?, Error> {
        await gate.close()
        let started = LockedList()
        let task = Task { [target] in
            try await board.check(target) {
                started.append("started")
                await gate.wait()
                return result
            }
        }
        _ = await eventually { started.items.count == 1 }
        return task
    }

    func testFaceIDAuditAConnectionRunsAsOneConnectFlowAndAHookCheckAsACheckFlow() async throws {
        let (board, _) = board()
        let seen = LockedList()
        _ = try await board.check(target) {
            seen.append(UnlockScope.run?.flow.rawValue ?? "none")
            return HookStatus(.ready, setupSupported: true)
        }
        XCTAssertEqual(seen.items, [UnlockFlow.check.rawValue])
        // Inside a connection's flow the check keeps that run (nested flows never stack a second prompt).
        let nested = LockedList()
        _ = try await UnlockScope.flow(.connect) {
            try await board.check(target) {
                nested.append(UnlockScope.run?.flow.rawValue ?? "none")
                return HookStatus(.ready, setupSupported: true)
            }
        }
        XCTAssertEqual(nested.items, [UnlockFlow.connect.rawValue])
    }

    func testAnInstalledHookThatRefusesItsFolderMakesHookSetupTheNextStep() async throws {
        let (board, _) = board()
        let ready = HookStatus(.ready, setupSupported: true)
        _ = try await board.check(target) { ready }
        var usable = await board.state("host-1")?.usable
        XCTAssertEqual(usable, true)
        await board.noteSetupFailure("host-1", code: "unsafe_state_directory_acl")
        let refused = await board.state("host-1")
        XCTAssertEqual(refused?.usable, false)
        XCTAssertEqual(refused?.failure, .stateDirectory)
        _ = try await board.check(target) { ready }
        await board.noteSetupFailure("host-1", code: "credentials_unsafe_acl")
        usable = await board.state("host-1")?.usable
        XCTAssertEqual(usable, false)
        _ = try await board.check(target) { ready }
        await board.noteSetupFailure("host-1", code: "pairing_needs_reconciliation")
        usable = await board.state("host-1")?.usable
        XCTAssertEqual(usable, true)
    }

    func testSameTargetChecksAreThrottledButExplicitRequestsSupersedeOldResults() async throws {
        let clock = Clock()
        let (board, _) = board(clock: clock)
        let passive = LockedList()
        _ = try await board.check(target, passive: true) { passive.append("1"); return HookStatus(.ready, setupSupported: true) }
        _ = try await board.check(target, passive: true) { passive.append("2"); return HookStatus(.unknown) }
        XCTAssertEqual(passive.items, ["1"])
        clock.advance(15 * 60 + 1)
        _ = try await board.check(target, passive: true) { passive.append("3"); return HookStatus(.ready, setupSupported: true) }
        XCTAssertEqual(passive.items, ["1", "3"], "the throttle is 15 minutes")
        let gate = Gate()
        let first = await pending(board, gate, result: HookStatus(.unknown))
        _ = try await board.check(target) { HookStatus(.updateAvailable, running: 1, latest: 2, setupSupported: true) }
        await gate.open()
        let old = try await first.value
        XCTAssertNil(old)
        let state = await board.state("host-1")?.state
        XCTAssertEqual(state, .updateAvailable)
    }

    func testActionInvalidatesOldExplicitRequestsEvenForTheSameEndpoint() async throws {
        for action in ["delete-recreate", "target-round-trip"] {
            let (board, servers) = board()
            let gate = Gate()
            let first = await pending(board, gate, result: HookStatus(.unknown))
            if action == "delete-recreate" {
                servers.delete(target.id)
            } else {
                servers.save(HookCheckTarget(id: target.id, host: "temporary.example", port: 22, username: "test"))
            }
            await board.invalidate(target.id)
            servers.save(target)
            await board.invalidate(target.id)
            _ = try await board.check(target, passive: true) { HookStatus(.ready, setupSupported: true) }
            await gate.open()
            let old = try await first.value
            XCTAssertNil(old, action)
            let state = await board.state("host-1")?.state
            XCTAssertEqual(state, .ready, action)
        }
    }

    func testAPassiveCheckCannotSupersedeAnExplicitOperation() async throws {
        let (board, _) = board()
        let gate = Gate()
        let request = await pending(board, gate, result: HookStatus(.ready, setupSupported: true))
        let passive = try await board.check(target, passive: true) {
            XCTFail("must not start")
            return HookStatus(.unknown)
        }
        XCTAssertNil(passive)
        await gate.open()
        let result = try await request.value
        XCTAssertEqual(result?.state, .ready)
    }

    func testAChangedComputerDropsTheResultInsteadOfRecordingIt() async throws {
        let (board, servers) = board()
        let gate = Gate()
        let first = await pending(board, gate, result: HookStatus(.ready, setupSupported: true))
        servers.save(HookCheckTarget(id: target.id, host: "moved.example", port: 22, username: "test"))
        await gate.open()
        let result = try await first.value
        XCTAssertNil(result)
        let state = await board.state("host-1")
        XCTAssertNil(state)
    }
}
