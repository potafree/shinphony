import AppCore
import Foundation
import Inventory
import ShinConnect
import ShinKit
import ShinKitTesting
import ShinModels
import XCTest

private final class ReadLog: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [(id: String, at: Duration)] = []
    private var sleeps: [(duration: Duration, tolerance: Duration)] = []
    private var outcomes: [String: DiscoveryReadResult] = [:]

    var reads: [(id: String, at: Duration)] { lock.withLock { entries } }
    var recordedSleeps: [(duration: Duration, tolerance: Duration)] { lock.withLock { sleeps } }

    func count(for id: String) -> Int {
        lock.withLock { entries.filter { $0.id == id }.count }
    }

    func resetCounts() {
        lock.withLock { entries.removeAll() }
    }

    func setResult(_ result: DiscoveryReadResult, for id: String) {
        lock.withLock { outcomes[id] = result }
    }

    func recordRead(_ id: String, at: Duration) -> DiscoveryReadResult {
        lock.withLock {
            entries.append((id: id, at: at))
            return outcomes[id] ?? DiscoveryReadResult(outcome: .read, discovery: TreeDiscovery())
        }
    }

    func recordSleep(duration: Duration, tolerance: Duration) {
        lock.withLock { sleeps.append((duration: duration, tolerance: tolerance)) }
    }
}

final class DiscoveryFeedCadenceTests: XCTestCase {
    private func server(_ id: String, protectedRef: String? = nil) -> ServerProfile {
        var profile = ServerProfile(id: id, name: id, host: "\(id).invalid", port: 22, username: "dev")
        profile.protectedPasswordRef = protectedRef
        return profile
    }

    func testHomeVisiblePollsAllThreeComputers12TimesEachIn60sEvenWithActiveTab() async {
        let clock = ManualClock()
        let log = ReadLog()
        let servers = [server("c1"), server("c2"), server("c3")]
        let feed = DiscoveryFeed(
            read: { server in log.recordRead(server.id, at: clock.uptime) },
            clock: clock,
            sleep: { duration, tolerance in
                log.recordSleep(duration: duration, tolerance: tolerance)
                try await clock.sleep(for: duration)
            }
        )

        await feed.setServers(servers)
        await feed.setActiveServer("c1")
        await feed.setLifecycleActive(true)
        await feed.setHomeVisible(true)
        await feed.start()

        await feed.waitUntilBatchCount(1)
        XCTAssertEqual(log.count(for: "c1"), 1)
        XCTAssertEqual(log.count(for: "c2"), 1)
        XCTAssertEqual(log.count(for: "c3"), 1)

        log.resetCounts()
        let baselineBatches = await feed.batchWakeups

        for step in 1...12 {
            await clock.waitForSleepers(1)
            clock.advance(by: .seconds(5))
            await feed.waitUntilBatchCount(baselineBatches + step)
        }

        XCTAssertEqual(log.count(for: "c1"), 12)
        XCTAssertEqual(log.count(for: "c2"), 12)
        XCTAssertEqual(log.count(for: "c3"), 12)
        XCTAssertEqual(log.reads.count, 36)
        let wakeups = await feed.batchWakeups - baselineBatches
        XCTAssertEqual(wakeups, 12)
        XCTAssertTrue(log.recordedSleeps.allSatisfy { $0.tolerance == $0.duration / 10 })

        await feed.stop()
    }

    func testHomeHiddenUnpairedOrPushDeniedBacksOff30sTo120s() async {
        let clock = ManualClock()
        let log = ReadLog()
        let servers = [server("c1"), server("c2"), server("c3")]
        let feed = DiscoveryFeed(
            read: { server in log.recordRead(server.id, at: clock.uptime) },
            clock: clock
        )

        await feed.setServers(servers)
        await feed.setLifecycleActive(true)
        await feed.setHomeVisible(false)
        await feed.setNeedsYouActive(true)
        await feed.setPushState(DiscoveryPushState(
            registered: false,
            authorization: .unavailable,
            relayPairedHostIDs: ["c1"]
        ))
        await feed.start()

        await clock.waitForSleepers(1)
        clock.advance(by: .seconds(30))
        await feed.waitUntilBatchCount(1)
        await clock.waitForSleepers(1)
        clock.advance(by: .seconds(30))
        await feed.waitUntilBatchCount(2)

        XCTAssertLessThanOrEqual(log.count(for: "c1"), 2)
        XCTAssertLessThanOrEqual(log.count(for: "c2"), 2)
        XCTAssertLessThanOrEqual(log.count(for: "c3"), 2)
        XCTAssertEqual(log.count(for: "c1"), 2)

        await clock.waitForSleepers(1)
        clock.advance(by: .seconds(30))
        await feed.waitUntilBatchCount(3)
        await clock.waitForSleepers(1)
        clock.advance(by: .seconds(30))
        await feed.waitUntilBatchCount(4)

        await clock.waitForSleepers(1)
        clock.advance(by: .seconds(90))
        await Task.yield()
        XCTAssertEqual(log.count(for: "c1"), 4)

        clock.advance(by: .seconds(30))
        await feed.waitUntilBatchCount(5)
        XCTAssertEqual(log.count(for: "c1"), 5)

        await feed.userAction()
        await clock.waitForSleepers(1)
        clock.advance(by: .seconds(30))
        await feed.waitUntilBatchCount(6)
        XCTAssertEqual(log.count(for: "c1"), 6)

        await feed.stop()
    }

    func testHomeHiddenVerifiedLivePushDoesZeroReads() async {
        let clock = ManualClock()
        let log = ReadLog()
        let servers = [server("c1"), server("c2"), server("c3")]
        let feed = DiscoveryFeed(
            read: { server in log.recordRead(server.id, at: clock.uptime) },
            clock: clock
        )

        await feed.setServers(servers)
        await feed.setLifecycleActive(true)
        await feed.setHomeVisible(false)
        await feed.setNeedsYouActive(true)
        await feed.setPushState(DiscoveryPushState(
            registered: true,
            authorization: .authorized,
            relayPairedHostIDs: ["c1", "c2", "c3"]
        ))
        await feed.start()

        await Task.yield()
        XCTAssertEqual(clock.sleeperCount, 0)
        clock.advance(by: .seconds(60))
        await Task.yield()
        clock.advance(by: .seconds(300))
        await Task.yield()
        XCTAssertEqual(log.reads.count, 0)
        let batches = await feed.batchWakeups
        XCTAssertEqual(batches, 0)

        await feed.setPushState(DiscoveryPushState(
            registered: true,
            authorization: .provisional,
            relayPairedHostIDs: ["c1", "c2", "c3"]
        ))
        await Task.yield()
        XCTAssertEqual(clock.sleeperCount, 0)

        await feed.stop()
    }

    func testM28LockedComputerNeverPolledSilently() async {
        let clock = ManualClock()
        let log = ReadLog()
        let open = server("open")
        let locked = server("locked", protectedRef: "ref-faceid")
        var jumped = server("jumped")
        jumped.jumpChain = [SshJumpHost(host: "jump.invalid", username: "dev", protectedPasswordRef: "ref-jump")]
        let feed = DiscoveryFeed(
            read: { server in log.recordRead(server.id, at: clock.uptime) },
            clock: clock
        )

        await feed.setServers([open, locked, jumped])
        await feed.setLifecycleActive(true)
        await feed.setHomeVisible(true)
        await feed.start()
        await feed.waitUntilBatchCount(1)

        for step in 2...4 {
            await clock.waitForSleepers(1)
            clock.advance(by: .seconds(5))
            await feed.waitUntilBatchCount(step)
        }
        await feed.refreshNow()

        XCTAssertEqual(log.count(for: "locked"), 0)
        XCTAssertEqual(log.count(for: "jumped"), 0)
        XCTAssertGreaterThanOrEqual(log.count(for: "open"), 5)
        let asks = await feed.snapshot.asksToConnect
        XCTAssertTrue(asks.contains("locked"))
        XCTAssertTrue(asks.contains("jumped"))

        await feed.stop()
    }

    func testFailureBackoff300sAndPullToRefreshImmediate() async {
        let clock = ManualClock()
        let log = ReadLog()
        log.setResult(DiscoveryReadResult(outcome: .failed, discovery: TreeDiscovery(failure: "unreachable")), for: "down")
        let feed = DiscoveryFeed(
            read: { server in log.recordRead(server.id, at: clock.uptime) },
            clock: clock
        )

        await feed.setServers([server("down")])
        await feed.setLifecycleActive(true)
        await feed.setHomeVisible(true)
        await feed.start()
        await feed.waitUntilBatchCount(1)
        XCTAssertEqual(log.count(for: "down"), 1)

        await clock.waitForSleepers(1)
        clock.advance(by: .seconds(299))
        await Task.yield()
        XCTAssertEqual(log.count(for: "down"), 1)

        clock.advance(by: .seconds(1))
        await feed.waitUntilBatchCount(2)
        XCTAssertEqual(log.count(for: "down"), 2)

        log.setResult(DiscoveryReadResult(outcome: .read, discovery: TreeDiscovery()), for: "down")
        await feed.refreshNow()
        XCTAssertEqual(log.count(for: "down"), 3)

        await feed.stop()
    }

    func testUnchangedSnapshotsDoNotPublishRedundantUpdates() async {
        let clock = ManualClock()
        let log = ReadLog()
        let target = RemoteSessionTarget(manager: .tmux, name: "work")
        log.setResult(DiscoveryReadResult(outcome: .read, discovery: TreeDiscovery(targets: [target])), for: "c1")
        let feed = DiscoveryFeed(
            read: { server in log.recordRead(server.id, at: clock.uptime) },
            clock: clock
        )

        let stream = await feed.updates()
        let published = LockedSnapshots()
        let collector = Task {
            for await snap in stream {
                published.append(snap)
            }
        }

        await feed.setServers([server("c1")])
        await feed.setLifecycleActive(true)
        await feed.setHomeVisible(true)
        await feed.start()
        await feed.waitUntilBatchCount(1)

        for step in 2...4 {
            await clock.waitForSleepers(1)
            clock.advance(by: .seconds(5))
            await feed.waitUntilBatchCount(step)
        }
        await Task.yield()
        let countUnchanged = published.values.count
        XCTAssertEqual(countUnchanged, 2)

        let second = RemoteSessionTarget(manager: .tmux, name: "build")
        log.setResult(DiscoveryReadResult(outcome: .read, discovery: TreeDiscovery(targets: [target, second])), for: "c1")
        await clock.waitForSleepers(1)
        clock.advance(by: .seconds(5))
        await feed.waitUntilBatchCount(5)
        await Task.yield()
        XCTAssertEqual(published.values.count, 3)

        collector.cancel()
        await feed.stop()
    }
}

private final class LockedSnapshots: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [DiscoveryFeedSnapshot] = []
    var values: [DiscoveryFeedSnapshot] { lock.withLock { items } }
    func append(_ snap: DiscoveryFeedSnapshot) { lock.withLock { items.append(snap) } }
}
