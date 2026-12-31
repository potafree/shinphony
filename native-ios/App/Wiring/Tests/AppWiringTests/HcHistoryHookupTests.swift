import Foundation
import Sessions
import ShinModels
import XCTest
@testable import AppWiring

/// #898 wiring: the hookup reads the first 200-line page, pages older, flags live output and cancels on close.
@MainActor
final class HcHistoryHookupTests: XCTestCase {
    private let target = RemoteSessionTarget(
        manager: .hc, name: "t1a", hcCoreId: "core1", hcCreatedMs: 1, hcSession: "main")

    private final class Commands: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [String] = []
        func add(_ c: String) { lock.withLock { items.append(c) } }
        var all: [String] { lock.withLock { items } }
    }

    nonisolated private static func lines(_ n: Int) -> String { (0 ..< n).map { "row \($0)" }.joined(separator: "\n") }

    func testStartReadsTheFirst200LinePageWithOneExec() async throws {
        let commands = Commands()
        let hookup = HcHistoryHookup(target: target) { command in
            commands.add(command)
            return Self.lines(200)
        }
        var states: [HcHistoryState] = []
        hookup.onState = { states.append($0) }
        await hookup.start()
        XCTAssertEqual(commands.all, [try HcProvider.readHistoryCommand("t1a", lines: 200, session: "main")])
        XCTAssertEqual(states.map(\.isFetching), [true, false], "fetching first, then the loaded page")
        XCTAssertEqual(states.last?.lineCount, 200)
        XCTAssertEqual(states.last?.requestedLines, 200)
        XCTAssertEqual(states.last?.hasMore, true)
    }

    func testLoadOlderAsksForTheNextStep() async throws {
        let commands = Commands()
        let hookup = HcHistoryHookup(target: target) { command in
            commands.add(command)
            return Self.lines(commands.all.count == 1 ? 200 : 600)
        }
        await hookup.start()
        await hookup.loadOlder()
        XCTAssertEqual(commands.all.last, try HcProvider.readHistoryCommand("t1a", lines: 600, session: "main"))
        XCTAssertEqual(hookup.coordinator.state.requestedLines, 600)
    }

    func testLiveOutputAfterTheSnapshotShowsTheNewOutputDot() async {
        let hookup = HcHistoryHookup(target: target) { _ in Self.lines(5) }
        var last = HcHistoryState()
        hookup.onState = { last = $0 }
        await hookup.start()
        XCTAssertFalse(last.newOutput)
        hookup.noteLiveOutput()
        XCTAssertTrue(last.newOutput)
    }

    func testCloseCancelsTheReadInFlightAndSilencesCallbacks() async {
        let started = expectation(description: "read started")
        let hookup = HcHistoryHookup(target: target) { _ in
            started.fulfill()
            try await Task.sleep(nanoseconds: 30_000_000_000)
            return "late"
        }
        var calls = 0
        hookup.onState = { _ in calls += 1 }
        let task = Task { await hookup.start() }
        await fulfillment(of: [started], timeout: 5)
        let before = calls
        hookup.close()
        await task.value
        XCTAssertEqual(calls, before, "nothing is published after close")
        XCTAssertFalse(hookup.coordinator.state.isFetching)
        hookup.noteLiveOutput()
        XCTAssertEqual(calls, before)
    }
}
