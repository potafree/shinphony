import Foundation
import ShinModels
import ShinStore
import XCTest
@testable import ShinPairing

/// A removed or unknown computer's relay pairing: revoked once, its local record removed, a failure queued and retried
/// (ported from `app_controller_test.dart`, moved here by NR-41).
final class RelayRevocationTests: XCTestCase {
    private let live = "live-host"
    private let stale = "stale-host"
    private let record = DefaultsValueSeed.json(#"{"binary":"\#(String(repeating: "a", count: 64))","profile":"profile","platform":"posix"}"#)

    private struct Parts {
        let revoker: FakeRelay
        let records: DefaultsNotificationHostRecords
        let pending: DefaultsPendingRelayRevokes
        let queue: RelayRevocationQueue

        init(_ store: DefaultsStore, _ receipt: MigrationReceipt, relay: FakeRelay = FakeRelay()) {
            revoker = relay
            records = DefaultsNotificationHostRecords(store: store, receipt: receipt)
            pending = DefaultsPendingRelayRevokes(store: store, receipt: receipt)
            queue = RelayRevocationQueue(relay: relay, records: records, pending: pending)
        }
    }

    func testAFailedRevokeStaysQueuedAndTheNextPassRetries() async throws {
        let (store, receipt) = await relayDefaults()
        let parts = Parts(store, receipt)
        await parts.revoker.setFail(true)
        let outcome = await parts.queue.dropUnknownHost(stale, savedServers: [live])
        XCTAssertEqual(outcome, .failed)
        let revoked = await parts.revoker.revoked
        XCTAssertTrue(revoked.isEmpty)
        let queued = await parts.pending.read()
        XCTAssertEqual(queued, [stale])
        let codes = await parts.queue.events
        XCTAssertEqual(codes.last, "revoke.failed")
        await parts.revoker.setFail(false)
        await parts.queue.retryPending(savedServers: [live])
        let after = await parts.revoker.revoked
        XCTAssertEqual(after, [stale])
        let empty = await parts.pending.read()
        XCTAssertTrue(empty.isEmpty)
    }

    func testNothingIsRevokedBeforeTheServersLoadNorForASavedHost() async throws {
        let (store, receipt) = await relayDefaults()
        let parts = Parts(store, receipt)
        let early = await parts.queue.dropUnknownHost(stale, savedServers: nil)
        XCTAssertEqual(early, .held)
        let none = await parts.revoker.revoked
        XCTAssertTrue(none.isEmpty, "not loaded yet")
        let codes = await parts.queue.events
        XCTAssertEqual(codes, ["push.host_unknown", "revoke.held"])
        let saved = await parts.queue.dropUnknownHost(live, savedServers: [live])
        XCTAssertEqual(saved, .held)
        let stillNone = await parts.revoker.revoked
        XCTAssertTrue(stillNone.isEmpty, "a saved host is never stale")
        let sent = await parts.queue.dropUnknownHost(stale, savedServers: [live])
        XCTAssertEqual(sent, .revoked)
        let revoked = await parts.revoker.revoked
        XCTAssertEqual(revoked, [stale])
    }

    func testAPairedServerIsRevokedOnceAndItsLocalRecordRemoved() async throws {
        let (store, receipt) = await relayDefaults(["notification.daemon.paired": record])
        let parts = Parts(store, receipt)
        await parts.queue.serverDeleted("paired")
        await parts.queue.retryPending(savedServers: [])
        await parts.queue.retryPending(savedServers: [])
        let revoked = await parts.revoker.revoked
        XCTAssertEqual(revoked, ["paired"])
        let hosts = await parts.records.storedHosts()
        XCTAssertTrue(hosts.isEmpty)
        let queued = await parts.pending.read()
        XCTAssertTrue(queued.isEmpty)
    }

    func testAServerWithoutNotificationsMakesNoRelayCall() async throws {
        let (store, receipt) = await relayDefaults()
        let parts = Parts(store, receipt)
        await parts.queue.serverDeleted("plain")
        await parts.queue.retryPending(savedServers: [])
        let calls = await parts.revoker.calls
        XCTAssertEqual(calls, 0)
        let queued = await parts.pending.read()
        XCTAssertTrue(queued.isEmpty)
    }

    func testAFailedRevokeStillDeletesQueuesTheHostAndTheNextStartRetries() async throws {
        let (store, receipt) = await relayDefaults(["notification.daemon.offline": record])
        let relay = FakeRelay()
        let parts = Parts(store, receipt, relay: relay)
        await relay.setFail(true)
        await parts.queue.serverDeleted("offline")
        await parts.queue.retryPending(savedServers: [])
        let none = await relay.revoked
        XCTAssertTrue(none.isEmpty)
        let hosts = await parts.records.storedHosts()
        XCTAssertTrue(hosts.isEmpty, "the local record goes even when the relay is offline")
        let queued = await parts.pending.read()
        XCTAssertEqual(queued, ["offline"])
        await relay.setFail(false)
        let nextStart = Parts(store, receipt, relay: relay)
        await nextStart.queue.retryPending(savedServers: ["other"])
        let revoked = await relay.revoked
        XCTAssertEqual(revoked, ["offline"])
        let empty = await nextStart.pending.read()
        XCTAssertTrue(empty.isEmpty)
    }

    func testStartUpCleanupRevokesOrphanRecordsAndKeepsLiveServers() async throws {
        let (store, receipt) = await relayDefaults(["notification.daemon.live-host": record,
                                                    "notification.daemon.orphan-host-id": record])
        let parts = Parts(store, receipt)
        await parts.queue.retryPending(savedServers: [live])
        let revoked = await parts.revoker.revoked
        XCTAssertEqual(revoked, ["orphan-host-id"])
        let hosts = await parts.records.storedHosts()
        XCTAssertEqual(hosts, [live])
        let queued = await parts.pending.read()
        XCTAssertTrue(queued.isEmpty)
    }

    func testConcurrentPassesShareOneRetryAndAQueuedHostIsRevokedOnce() async throws {
        let (store, receipt) = await relayDefaults(["notification.revoke.pending": .json(#"["queued"]"#)])
        let parts = Parts(store, receipt)
        await parts.revoker.hold()
        let queue = parts.queue
        let saved = [live]
        let first = Task { await queue.retryPending(savedServers: saved) }
        while await parts.revoker.calls == 0 { await Task.yield() }
        let second = Task { await queue.retryPending(savedServers: saved) }
        await parts.revoker.release()
        await first.value
        await second.value
        let calls = await parts.revoker.calls
        XCTAssertEqual(calls, 1)
        let revoked = await parts.revoker.revoked
        XCTAssertEqual(revoked, ["queued"])
        let empty = await parts.pending.read()
        XCTAssertTrue(empty.isEmpty)
    }

    func testAQueuedHostThatWasAddedAgainIsDroppedWithoutARelayCall() async throws {
        let (store, receipt) = await relayDefaults(["notification.revoke.pending": .json(#"["back","bad id!"]"#)])
        let parts = Parts(store, receipt)
        let read = await parts.pending.read()
        XCTAssertEqual(read, ["back"], "invalid ids are ignored")
        await parts.queue.retryPending(savedServers: ["back"])
        let calls = await parts.revoker.calls
        XCTAssertEqual(calls, 0)
        let empty = await parts.pending.read()
        XCTAssertTrue(empty.isEmpty)
    }
}
