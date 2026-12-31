import Foundation
import XCTest
@testable import Sessions

/// #898: the lazy, paginated `hc read --lines N` scrollback fetched on scroll-up.
@MainActor
final class HcHistoryCoordinatorTests: XCTestCase {
    /// Records the requested line counts; answers `min(lines, available)` lines.
    final class Remote: @unchecked Sendable {
        private let lock = NSLock()
        private var _commands: [String] = []
        var available: Int
        var tag = "a"
        init(available: Int) { self.available = available }
        var commands: [String] { lock.lock(); defer { lock.unlock() }; return _commands }
        var requested: [Int] {
            commands.compactMap { cmd in
                cmd.range(of: #"read --lines (\d+)"#, options: .regularExpression)
                    .flatMap { Int(cmd[$0].dropFirst("read --lines ".count)) }
            }
        }
        func answer(_ command: String) -> String {
            lock.lock(); defer { lock.unlock() }
            _commands.append(command)
            let lines = command.range(of: #"read --lines (\d+)"#, options: .regularExpression)
                .flatMap { Int(command[$0].dropFirst("read --lines ".count)) } ?? 0
            return (0 ..< min(lines, available)).map { "\(tag)\($0)" }.joined(separator: "\n") + "\n"
        }
    }

    private func make(_ remote: Remote) -> HcHistoryCoordinator {
        HcHistoryCoordinator(address: "t36k") { remote.answer($0) }
    }

    func testPagesGrow200Then600Then2000AndCapAtMax() async {
        XCTAssertEqual(HcHistoryCoordinator.steps, [200, 600, 2000, 6000, 20_000, HcProvider.maxHistoryLines])
        let remote = Remote(available: 1_000_000)
        let history = make(remote)
        for _ in 0 ..< 8 { _ = await history.loadOlder() }
        XCTAssertEqual(remote.requested, [200, 600, 2000, 6000, 20_000, 100_000])
        XCTAssertFalse(history.state.hasMore, "the cap ends pagination")
        XCTAssertEqual(history.state.requestedLines, HcProvider.maxHistoryLines)
    }

    func testHasMoreFalseWhenFewerLinesReturnedThanRequested() async {
        let remote = Remote(available: 350)
        let history = make(remote)
        XCTAssertTrue(history.state.hasMore, "unknown until the first page")
        var result = await history.loadOlder()
        XCTAssertEqual(result, .loaded(lineCount: 200))
        XCTAssertTrue(history.state.hasMore)
        result = await history.loadOlder()
        XCTAssertEqual(result, .loaded(lineCount: 350))
        XCTAssertFalse(history.state.hasMore, "350 < 600 requested")
        result = await history.loadOlder()
        XCTAssertEqual(result, .exhausted)
        XCTAssertEqual(remote.requested, [200, 600], "no request once exhausted")
    }

    func testUnchangedSnapshotIsDeduplicated() async {
        let remote = Remote(available: 120)
        let history = make(remote)
        _ = await history.loadOlder()
        let first = history.state
        XCTAssertEqual(first.lineCount, 120)
        XCTAssertFalse(first.hasMore)
        // Pretend more may exist again after a refresh: same text must not republish.
        let again = await history.refresh()
        XCTAssertEqual(again, .unchanged)
        XCTAssertEqual(history.state.text, first.text)
    }

    func testNonOverlappingInFlightGuard() async {
        let gate = Gate()
        let remote = Remote(available: 1000)
        let history = HcHistoryCoordinator(address: "t36k") { cmd in
            await gate.wait()
            return remote.answer(cmd)
        }
        let first = Task { await history.loadOlder() }
        await Task.yield()
        while !history.state.isFetching { await Task.yield() }
        let second = await history.loadOlder()
        XCTAssertEqual(second, .busy)
        await gate.open()
        let firstResult = await first.value
        XCTAssertEqual(firstResult, .loaded(lineCount: 200))
        XCTAssertEqual(remote.requested, [200], "exactly one remote read")
        XCTAssertFalse(history.state.isFetching)
    }

    func testNewOutputStaleness() async {
        let remote = Remote(available: 1000)
        let history = make(remote)
        history.noteLiveOutput(generation: 4)
        _ = await history.loadOlder()
        XCTAssertFalse(history.state.newOutput, "fetched at generation 4")
        history.noteLiveOutput(generation: 4)
        XCTAssertFalse(history.state.newOutput, "same generation: nothing new")
        history.noteLiveOutput(generation: 5)
        XCTAssertTrue(history.state.newOutput, "live output moved on: the pill dots")
        remote.tag = "b"
        let result = await history.refresh()
        XCTAssertEqual(result, .loaded(lineCount: 200))
        XCTAssertFalse(history.state.newOutput, "refresh re-syncs at generation 5")
        XCTAssertEqual(history.state.liveGeneration, 5)
    }

    func testCloseCancelsInFlightFetchAndRefusesFurtherWork() async {
        let gate = Gate()
        let remote = Remote(available: 1000)
        let history = HcHistoryCoordinator(address: "t36k") { cmd in
            await gate.wait()
            return remote.answer(cmd)
        }
        let pending = Task { await history.loadOlder() }
        while !history.state.isFetching { await Task.yield() }
        history.close()
        await gate.open()
        let result = await pending.value
        XCTAssertEqual(result, .closed)
        XCTAssertEqual(history.state.text, "", "a closed coordinator keeps no late result")
        XCTAssertFalse(history.state.isFetching)
        let after = await history.loadOlder()
        XCTAssertEqual(after, .closed)
    }

    func testDeinitCancelsInFlightFetch() async {
        let gate = Gate()
        var history: HcHistoryCoordinator? = HcHistoryCoordinator(address: "t36k") { _ in
            await gate.wait()
            return "x\n"
        }
        weak var weakHistory = history
        let pending = Task { [history] in await history?.loadOlder() }
        while !(weakHistory?.state.isFetching ?? true) { await Task.yield() }
        history = nil
        await gate.open()
        _ = await pending.value
        XCTAssertNil(weakHistory, "no strong cycle keeps the coordinator alive")
    }

    func testFailureKeepsStateAndAllowsRetry() async {
        struct Boom: Error {}
        nonisolated(unsafe) var fail = true
        let history = HcHistoryCoordinator(address: "t36k") { _ in
            if fail { throw Boom() }
            return "one\ntwo\n"
        }
        let failed = await history.loadOlder()
        XCTAssertEqual(failed, .failed)
        XCTAssertEqual(history.state.requestedLines, 0)
        fail = false
        let ok = await history.loadOlder()
        XCTAssertEqual(ok, .loaded(lineCount: 2))
        XCTAssertEqual(history.state.text, "one\ntwo")
    }

    func testInvalidAddressFailsWithoutRunning() async {
        let remote = Remote(available: 10)
        let history = HcHistoryCoordinator(address: "t36k; rm -rf /") { remote.answer($0) }
        let result = await history.loadOlder()
        XCTAssertEqual(result, .failed)
        XCTAssertTrue(remote.commands.isEmpty)
    }

    actor Gate {
        private var isOpen = false
        private var waiters: [CheckedContinuation<Void, Never>] = []
        func wait() async {
            if isOpen { return }
            await withCheckedContinuation { waiters.append($0) }
        }
        func open() {
            isOpen = true
            waiters.forEach { $0.resume() }
            waiters.removeAll()
        }
    }
}
