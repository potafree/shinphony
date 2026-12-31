import AppCore
@testable import AppWiring
import Inventory
import ShinConnect
import ShinKit
import ShinKitTesting
import ShinModels
import XCTest

private let mini = ServerProfile(id: "mac-mini", name: "Mac mini", host: "192.0.2.10", port: 22, username: "dev")

final class DiscoveryPoolTests: XCTestCase {
    func testFaceIDAuditThePoolOpensSSHInsideADiscoveryFlow() async throws {
        let intents = Recorder<ConnectIntent>()
        let pool = DiscoveryPool(open: { _, intent in
            await intents.add(intent)
            return FakeDiscoverySession()
        })
        let clock = ManualClock()
        let feed = DiscoveryFeed(
            read: { server in
                let found = try? await pool.poll(server)
                return DiscoveryReadResult(outcome: found == nil ? .failed : .read, discovery: found)
            },
            clock: clock
        )
        await feed.setServers([mini])
        await feed.setLifecycleActive(true)
        await feed.setHomeVisible(true)
        await feed.start()
        await feed.waitUntilBatchCount(1)
        let seen = await intents.items
        XCTAssertEqual(seen, [.silent], "a discovery never prompts: the silent intent")
        await feed.stop()
        await pool.closeAll()
    }

    func testSixPollsWhileVisiblePayOneConnection() async throws {
        let opens = Recorder<String>()
        let session = FakeDiscoverySession()
        let pool = DiscoveryPool(open: { server, _ in await opens.add(server.id); return session })
        let clock = ManualClock()
        let feed = DiscoveryFeed(
            read: { server in
                let found = try? await pool.poll(server)
                return DiscoveryReadResult(outcome: found == nil ? .failed : .read, discovery: found)
            },
            clock: clock
        )
        await feed.setServers([mini])
        await feed.setLifecycleActive(true)
        await feed.setHomeVisible(true)
        await feed.start()
        await feed.waitUntilBatchCount(1)
        for step in 2...6 {
            await clock.waitForSleepers(1)
            clock.advance(by: .seconds(5))
            await feed.waitUntilBatchCount(step)
        }
        let count = await opens.items.count
        XCTAssertEqual(count, 1)
        let polls = await session.polls
        XCTAssertEqual(polls, 6)
        let open = await pool.isOpen("mac-mini")
        XCTAssertTrue(open)
        await feed.stop()
        await pool.closeAll()
        let closed = await session.closed
        XCTAssertTrue(closed)
    }

    func testAConnectedTabServesEveryPollNothingIsOpened() async throws {
        let opens = Recorder<String>()
        let lent = Recorder<String>()
        let pool = DiscoveryPool(open: { server, _ in await opens.add(server.id); return FakeDiscoverySession() })
        let clock = ManualClock()
        let feed = DiscoveryFeed(
            read: { server in
                let found = try? await pool.poll(server, sideband: { await lent.add("poll"); return TreeDiscovery() })
                return DiscoveryReadResult(outcome: found == nil ? .failed : .read, discovery: found)
            },
            clock: clock
        )
        await feed.setServers([mini])
        await feed.setLifecycleActive(true)
        await feed.setHomeVisible(true)
        await feed.start()
        await feed.waitUntilBatchCount(1)
        for step in 2...6 {
            await clock.waitForSleepers(1)
            clock.advance(by: .seconds(5))
            await feed.waitUntilBatchCount(step)
        }
        let opened = await opens.items.count
        let sidebandPolls = await lent.items.count
        XCTAssertEqual(opened, 0)
        XCTAssertEqual(sidebandPolls, 6)
        let open = await pool.isOpen("mac-mini")
        XCTAssertFalse(open)
        await feed.stop()
    }

    func testASidebandFailureFallsBackToTheOwnedConnection() async throws {
        let session = FakeDiscoverySession()
        let opens = Recorder<String>()
        let pool = DiscoveryPool(open: { server, _ in await opens.add(server.id); return session })
        let clock = ManualClock()
        let feed = DiscoveryFeed(
            read: { server in
                let found = try? await pool.poll(server, sideband: { throw PoolTestError.closed })
                return DiscoveryReadResult(outcome: found == nil ? .failed : .read, discovery: found)
            },
            clock: clock
        )
        await feed.setServers([mini])
        await feed.setLifecycleActive(true)
        await feed.setHomeVisible(true)
        await feed.start()
        await feed.waitUntilBatchCount(1)
        let opened = await opens.items.count
        let polls = await session.polls
        XCTAssertEqual(opened, 1)
        XCTAssertEqual(polls, 1)
        await feed.stop()
        await pool.closeAll()
    }

    func testTheConnectionClosesAfterTheIdleTimeoutNotBefore() async throws {
        let clock = ManualClock()
        let session = FakeDiscoverySession()
        let pool = DiscoveryPool(open: { _, _ in session }, idleTimeout: .seconds(30), clock: clock)
        _ = try await pool.poll(mini)
        await pool.release("mac-mini")
        await clock.waitForSleepers(1)
        clock.advance(by: .seconds(29))
        await Task.yield()
        let early = await session.closed
        XCTAssertFalse(early)
        clock.advance(by: .seconds(1))
        let late = await eventually { await session.closed }
        XCTAssertTrue(late)
        let open = await pool.isOpen("mac-mini")
        XCTAssertFalse(open)
    }

    func testShowingTheTreeAgainCancelsThePendingClose() async throws {
        let clock = ManualClock()
        let session = FakeDiscoverySession()
        let pool = DiscoveryPool(open: { _, _ in session }, idleTimeout: .seconds(30), clock: clock)
        _ = try await pool.poll(mini)
        await pool.release("mac-mini")
        await clock.waitForSleepers(1)
        clock.advance(by: .seconds(15))
        _ = try await pool.poll(mini)
        clock.advance(by: .seconds(30))
        await Task.yield()
        let closed = await session.closed
        let polls = await session.polls
        XCTAssertFalse(closed)
        XCTAssertEqual(polls, 2)
        await pool.closeAll()
    }

    func testAZeroIdleTimeoutClosesAtOnce() async throws {
        let session = FakeDiscoverySession()
        let pool = DiscoveryPool(open: { _, _ in session }, idleTimeout: .zero)
        _ = try await pool.poll(mini)
        await pool.release("mac-mini")
        let closed = await session.closed
        XCTAssertTrue(closed)
    }

    func testClosingAPooledSessionEndsTheConnectionInsteadOfDisconnectingIt() async throws {
        let connection = FakeChainConnection()
        let ensurer = PoolCloseEnsurer(connection: connection)
        let pool = DiscoveryPool(open: EnsuredDiscoverySession.opener(ensurer: ensurer, pins: { _ in nil }))
        _ = try await pool.poll(mini)
        await pool.closeAll()

        XCTAssertEqual(ensurer.ended, [])
        XCTAssertEqual(ensurer.disconnected, [])

        _ = try await pool.poll(mini)
        XCTAssertEqual(ensurer.disconnected, [])
    }

    func testAFailedPollDropsTheSessionSoTheNextOneReconnects() async throws {
        let opens = Recorder<String>()
        let pool = DiscoveryPool(open: { server, _ in
            await opens.add(server.id)
            return FakeDiscoverySession(fails: true)
        })
        let clock = ManualClock()
        let feed = DiscoveryFeed(
            read: { server in
                do {
                    return DiscoveryReadResult(outcome: .read, discovery: try await pool.poll(server))
                } catch {
                    return DiscoveryReadResult(outcome: .failed, discovery: TreeDiscovery(failure: HomeDiscoveryRead.unreadable))
                }
            },
            clock: clock
        )
        await feed.setServers([mini])
        await feed.setLifecycleActive(true)
        await feed.setHomeVisible(true)
        await feed.start()
        await feed.waitUntilBatchCount(1)
        await clock.waitForSleepers(1)
        clock.advance(by: .seconds(300))
        await feed.waitUntilBatchCount(2)
        let opened = await opens.items.count
        XCTAssertEqual(opened, 2)
        await feed.stop()
        await pool.closeAll()
    }
}

final class TreePollingTests: XCTestCase {
    func testTheFiveSecondPollDoesNotReuseTheEntryReadsConnection() async {
        let session = FakeDiscoverySession()
        let pool = DiscoveryPool(open: { _, _ in session })
        let clock = ManualClock()
        let feed = DiscoveryFeed(
            read: { server in
                let found = try? await pool.poll(server)
                return DiscoveryReadResult(outcome: found == nil ? .failed : .read, discovery: found)
            },
            clock: clock
        )
        var locked = mini
        locked.protectedPasswordRef = "ref-locked"
        await feed.setServers([locked])
        await feed.setLifecycleActive(true)
        await feed.setHomeVisible(true)
        await feed.start()
        clock.advance(by: .seconds(30))
        await Task.yield()
        let polls = await session.polls
        XCTAssertEqual(polls, 0)
        XCTAssertEqual(TreePolling.ensureID(serverID: "mac-mini"), HomeDiscoveryRead.ensureID(serverID: "mac-mini"))
        await feed.stop()
    }

    func testAHostTheUserConnectedKeepsItsFiveSecondPoll() async {
        let session = FakeDiscoverySession()
        let opens = Recorder<String>()
        let pool = DiscoveryPool(open: { server, _ in await opens.add(server.id); return session })
        let clock = ManualClock()
        let feed = DiscoveryFeed(
            read: { server in
                let found = try? await pool.poll(server)
                return DiscoveryReadResult(outcome: found == nil ? .failed : .read, discovery: found)
            },
            clock: clock
        )
        await feed.setServers([mini])
        await feed.setActiveServer("mac-mini")
        await feed.setLifecycleActive(true)
        await feed.setHomeVisible(true)
        await feed.start()
        await feed.waitUntilBatchCount(1)
        for step in 2...3 {
            await clock.waitForSleepers(1)
            clock.advance(by: .seconds(5))
            await feed.waitUntilBatchCount(step)
        }
        let polls = await session.polls
        let closed = await session.closed
        let opened = await opens.items.count
        XCTAssertEqual(polls, 3)
        XCTAssertFalse(closed)
        XCTAssertEqual(opened, 1)
        await feed.stop()
        await pool.closeAll()
    }

    func testNoDiscoveryRunsWhileTheTreeIsHidden() async {
        let session = FakeDiscoverySession()
        let pool = DiscoveryPool(open: { _, _ in session })
        let clock = ManualClock()
        let feed = DiscoveryFeed(
            read: { server in
                let found = try? await pool.poll(server)
                return DiscoveryReadResult(outcome: found == nil ? .failed : .read, discovery: found)
            },
            clock: clock
        )
        await feed.setServers([mini])
        await feed.setLifecycleActive(true)
        await feed.setHomeVisible(false)
        await feed.setNeedsYouActive(false)
        await feed.start()
        clock.advance(by: .seconds(60))
        await Task.yield()
        let polls = await session.polls
        XCTAssertEqual(polls, 0)
        XCTAssertEqual(clock.sleeperCount, 0)
        await feed.stop()
    }

    func testAVisibleTreePollsAllMachinesFairlyOncePerRoundNotPerRow() async {
        let studio = ServerProfile(id: "studio", name: "Studio", host: "studio.example", port: 22, username: "me")
        let calls = Recorder<String>()
        let pool = DiscoveryPool(open: { server, _ in await calls.add(server.id); return FakeDiscoverySession() })
        let clock = ManualClock()
        let feed = DiscoveryFeed(
            read: { server in
                let found = try? await pool.poll(server)
                return DiscoveryReadResult(outcome: found == nil ? .failed : .read, discovery: found)
            },
            clock: clock
        )
        await feed.setServers([mini, studio])
        await feed.setActiveServer("studio")
        await feed.setLifecycleActive(true)
        await feed.setHomeVisible(true)
        await feed.start()
        await feed.waitUntilBatchCount(1)
        let opened = await calls.items
        XCTAssertEqual(Set(opened), ["mac-mini", "studio"])
        XCTAssertEqual(opened.count, 2)
        await feed.stop()
        await pool.closeAll()
    }
}

func eventually(_ condition: @Sendable () async -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(10)
    while Date() < deadline {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return await condition()
}

enum PoolTestError: Error { case closed, lost }

actor Recorder<Value: Sendable> {
    private(set) var items: [Value] = []
    func add(_ value: Value) { items.append(value) }
}

final class PoolCloseEnsurer: ConnectionEnsurer, @unchecked Sendable {
    private let lock = NSLock()
    private let connection: FakeChainConnection
    private var _disconnected: [String] = []
    private var _ended: [String] = []
    private var held: Set<String> = []

    init(connection: FakeChainConnection) { self.connection = connection }

    var disconnected: [String] { lock.withLock { _disconnected } }
    var ended: [String] { lock.withLock { _ended } }

    func ensureConnected(_ target: EnsureTarget, intent: ConnectIntent, entry: EnsureEntry) async -> EnsureOutcome {
        let poisoned = lock.withLock { held.contains(target.id) }
        if poisoned {
            guard entry.overridesDisconnect else { return .held(.userDisconnected) }
            lock.withLock { held.remove(target.id) }
        }
        return .connected(EnsuredConnection(connection: connection, attach: nil, reused: false))
    }

    func disconnect(_ targetID: String) async {
        lock.withLock { _disconnected.append(targetID); held.insert(targetID) }
    }

    func connectionEnded(_ targetID: String) async {
        lock.withLock { _ended.append(targetID); held.remove(targetID) }
    }
}

actor FakeDiscoverySession: DiscoverySession {
    private(set) var polls = 0
    private(set) var closed = false
    private let fails: Bool

    init(fails: Bool = false) {
        self.fails = fails
    }

    func poll() async throws -> TreeDiscovery {
        polls += 1
        if fails { throw PoolTestError.lost }
        return TreeDiscovery()
    }

    func close() async {
        closed = true
    }
}

final class TreePollLoopTests: XCTestCase {
    func testTheAppLoopPollsWhileShownAndReleasesTheConnectionWhenHidden() async {
        let session = FakeDiscoverySession()
        let pool = DiscoveryPool(open: { _, _ in session }, idleTimeout: .zero)
        let clock = ManualClock()
        let feed = DiscoveryFeed(
            read: { server in
                let found = try? await pool.poll(server)
                return DiscoveryReadResult(outcome: found == nil ? .failed : .read, discovery: found)
            },
            clock: clock,
            onIdle: { ids in
                for id in ids { await pool.release(id) }
            }
        )
        await feed.setServers([mini])
        await feed.setLifecycleActive(true)
        await feed.setHomeVisible(true)
        await feed.start()
        await feed.waitUntilBatchCount(1)
        let found = await feed.snapshot.discovered["mac-mini"]
        XCTAssertNotNil(found)

        await clock.waitForSleepers(1)
        clock.advance(by: .seconds(5))
        await feed.waitUntilBatchCount(2)
        let polls = await session.polls
        XCTAssertEqual(polls, 2)

        await feed.setHomeVisible(false)
        await feed.setNeedsYouActive(false)
        let closed = await eventually { await session.closed }
        XCTAssertTrue(closed)

        var locked = mini
        locked.protectedPasswordRef = "ref-locked"
        await feed.setServers([locked])
        await feed.setHomeVisible(true)
        clock.advance(by: .seconds(10))
        await Task.yield()
        let pollsLocked = await session.polls
        XCTAssertEqual(pollsLocked, 2)

        await feed.setServers([mini])
        await feed.waitUntilBatchCount(3)
        let zeroTabRead = await feed.snapshot.discovered["mac-mini"]
        XCTAssertNotNil(zeroTabRead)
        await feed.stop()
    }
}
