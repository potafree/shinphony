import Foundation
import XCTest
@testable import Inventory

private final class SyncCredentials: InventoryRelayCredentialStore, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: String?
    init(_ value: String?) { stored = value }
    func read() async -> String? { currentValue() }

    func currentValue() -> String? {
        lock.lock(); defer { lock.unlock() }
        return stored
    }
}

private final class SyncRelay: @unchecked Sendable {
    private let lock = NSLock()
    private var storedEntries: [String]
    var status = 200
    private var storedCalls: [URL] = []
    var failAfter: Int?

    init(_ entries: [String]) { storedEntries = entries }

    var entries: [String] {
        get { lock.lock(); defer { lock.unlock() }; return storedEntries }
        set { lock.lock(); storedEntries = newValue; lock.unlock() }
    }

    var calls: [URL] {
        lock.lock(); defer { lock.unlock() }
        return storedCalls
    }

    func record(_ url: URL) -> InventoryRelayResponse {
        lock.lock()
        storedCalls.append(url)
        let count = storedCalls.count
        let status = self.status
        let entries = storedEntries
        let failAfter = self.failAfter
        lock.unlock()
        if let failAfter, count > failAfter {
            return InventoryRelayResponse(statusCode: 503, body: "")
        }
        return InventoryRelayResponse(statusCode: status, body: "[\(entries.joined(separator: ","))]")
    }

    var transport: InventoryRelayTransport {
        { url, _ in self.record(url) }
    }
}

private final class SleepGate: @unchecked Sendable {
    private let lock = NSLock()
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var entered = 0

    var enteredCount: Int {
        lock.lock(); defer { lock.unlock() }
        return entered
    }

    func sleep() async {
        await withCheckedContinuation { continuation in
            lock.lock()
            entered += 1
            waiters.append(continuation)
            lock.unlock()
        }
    }

    func tick() {
        lock.lock()
        let first = waiters.isEmpty ? nil : waiters.removeFirst()
        lock.unlock()
        first?.resume()
    }

    func releaseAll() {
        lock.lock()
        let all = waiters
        waiters.removeAll()
        lock.unlock()
        for waiter in all { waiter.resume() }
    }
}

private final class AsyncGate: @unchecked Sendable {
    private let lock = NSLock()
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var isOpen = false

    func wait() async {
        await withCheckedContinuation { continuation in
            lock.lock()
            if isOpen {
                lock.unlock()
                continuation.resume()
            } else {
                waiters.append(continuation)
                lock.unlock()
            }
        }
    }

    func open() {
        lock.lock()
        isOpen = true
        let all = waiters
        waiters.removeAll()
        lock.unlock()
        for waiter in all { waiter.resume() }
    }
}

private final class CallCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = 0
    var value: Int {
        lock.lock(); defer { lock.unlock() }
        return stored
    }
    func increment() {
        lock.lock(); defer { lock.unlock() }
        stored += 1
    }
}

final class AgentRemoteSyncTests: XCTestCase, @unchecked Sendable {
    private let owner = String(repeating: "o", count: 43)
    private var relay: SyncRelay!
    private var credentials: SyncCredentials!
    private var store: AgentInventoryStore!
    private var hostsValue: [String: RelayHostPair]?
    private var hostsError: Error?
    private var opened: [(String, RelaySealedEnvelope)] = []
    private var openedLock = NSLock()
    private var inventoryData: Data!

    private func at(_ seconds: Int) -> Date { Date(timeIntervalSince1970: TimeInterval(seconds)) }

    private func sealedFor(_ hostRef: String) -> String {
        "{\"v\":1,\"epk\":\"\(String(repeating: "E", count: 43))\",\"n\":\"\(String(repeating: "N", count: 16))\",\"ct\":\"\(Data("sealed-for:\(hostRef)".utf8).base64EncodedString())\"}"
    }

    private func entryJSON(_ hostRef: String, receivedAt: Int = 1763200000000) -> String {
        "{\"hostRef\":\"\(hostRef)\",\"receivedAt\":\(receivedAt),\"envelope\":\(sealedFor(hostRef))}"
    }

    func currentHosts() throws -> [String: RelayHostPair]? {
        if let hostsError { throw hostsError }
        return hostsValue
    }

    func openedDocument(_ hostRef: String, _ envelope: RelaySealedEnvelope) -> Data? {
        openedLock.lock()
        opened.append((hostRef, envelope))
        openedLock.unlock()
        let sealed = String(decoding: Data(base64Encoded: envelope.ct) ?? Data(), as: UTF8.self)
        return sealed == "sealed-for:\(hostRef)" ? inventoryData : nil
    }

    override func setUp() {
        super.setUp()
        relay = SyncRelay([entryJSON(String(repeating: "A", count: 22))])
        credentials = SyncCredentials(owner)
        store = AgentInventoryStore(clock: { [self] in at(1763200000) })
        hostsValue = [String(repeating: "A", count: 22): RelayHostPair(hostId: "mac-mini", name: "Mac mini")]
        hostsError = nil
        opened = []
        inventoryData = Data(FixturePaths.inventoryFixture("all-states.json").utf8)
    }

    private func makeSync(
        client: InventoryRelayClient? = nil,
        sleep: AgentRemoteSync.Sleep? = nil,
        open: AgentRemoteSync.Opener? = nil
    ) -> AgentRemoteSync {
        AgentRemoteSync(
            client: client ?? InventoryRelayClient(lane: .sandbox, store: credentials, transport: relay.transport),
            store: store,
            hostRefs: { [self] in try currentHosts() },
            open: open ?? { [self] hostRef, envelope in openedDocument(hostRef, envelope) },
            sleep: sleep
        )
    }

    func testSealedSnapshotBecomesRowsForOwnHost() async {
        await makeSync().refresh()
        XCTAssertEqual(store.conversationsFor("mac-mini").count, 14)
        XCTAssertTrue(store.isPrivate("mac-mini"))
        XCTAssertEqual(store.viewFor("mac-mini").source, .relay)
        XCTAssertEqual(opened.first?.0, String(repeating: "A", count: 22))
    }

    func testUnknownHostRefSkippedNeverGuessed() async {
        relay.entries = [entryJSON(String(repeating: "Z", count: 22)), entryJSON(String(repeating: "A", count: 22))]
        let sync = makeSync()
        await sync.refresh()
        XCTAssertEqual(opened.count, 1)
        XCTAssertEqual(store.conversationsFor("mac-mini").count, 14)
        XCTAssertEqual(sync.skippedUnknownHosts, 1)
        XCTAssertEqual(store.hostCount, 1)
    }

    func testEnvelopeThatWillNotOpenSkippedNotFatal() async {
        let envelope = "{\"v\":1,\"epk\":\"\(String(repeating: "E", count: 43))\",\"n\":\"\(String(repeating: "N", count: 16))\",\"ct\":\"\(Data("sealed-for:someone-else".utf8).base64EncodedString())\"}"
        relay.entries = ["{\"hostRef\":\"\(String(repeating: "A", count: 22))\",\"receivedAt\":1763200000000,\"envelope\":\(envelope)}"]
        let sync = makeSync()
        await sync.refresh()
        XCTAssertTrue(store.conversationsFor("mac-mini").isEmpty)
        XCTAssertEqual(sync.skippedEnvelopes, 1)
        XCTAssertEqual(sync.decodeErrors, 0)
    }

    func testDecryptedDocumentThatIsNotInventorySkipped() async {
        let sync = makeSync(open: { _, _ in Data("{\"hello\":\"not an inventory\"}".utf8) })
        await sync.refresh()
        XCTAssertTrue(store.conversationsFor("mac-mini").isEmpty)
        XCTAssertEqual(sync.decodeErrors, 1)
    }

    func testNoPrivatePairingMeansNoRequestAtAll() async {
        hostsValue = [:]
        await makeSync().refresh()
        XCTAssertTrue(relay.calls.isEmpty)
        XCTAssertEqual(store.hostCount, 0)
    }

    func testNoPlatformSupportLeavesWhatAppAlreadyKnows() async {
        let sync = makeSync()
        await sync.refresh()
        XCTAssertEqual(store.conversationsFor("mac-mini").count, 14)
        hostsValue = nil
        await sync.refresh()
        XCTAssertEqual(relay.calls.count, 1)
        XCTAssertEqual(store.conversationsFor("mac-mini").count, 14)
    }

    func testFailedReadKeepsLastSnapshots() async {
        let sync = makeSync()
        await sync.refresh()
        relay.failAfter = 0
        await sync.refresh()
        XCTAssertEqual(relay.calls.count, 2)
        XCTAssertEqual(store.conversationsFor("mac-mini").count, 14)
    }

    func testRefusedDeviceCredentialForgetsEverySnapshot() async {
        let sync = makeSync()
        await sync.refresh()
        XCTAssertFalse(store.conversationsFor("mac-mini").isEmpty)
        relay.status = 401
        await sync.refresh()
        XCTAssertTrue(store.conversationsFor("mac-mini").isEmpty)
    }

    func testAnotherDeviceLaneReadNeverLeaksRow() async {
        relay.entries = [entryJSON(String(repeating: "B", count: 22))]
        hostsValue = [String(repeating: "B", count: 22): RelayHostPair(hostId: "staging", name: "Staging")]
        await makeSync().refresh()
        XCTAssertEqual(store.conversationsFor("staging").count, 14)
        XCTAssertTrue(store.conversationsFor("mac-mini").isEmpty)
    }

    func testOneReadOnStartThenEvery30sNeverAfterStop() async {
        let gate = SleepGate()
        let sync = makeSync(sleep: { _ in await gate.sleep() })
        sync.start()
        await waitUntil { self.relay.calls.count == 1 }
        await waitUntil { gate.enteredCount >= 1 }
        gate.tick()
        await waitUntil { self.relay.calls.count == 2 }
        await waitUntil { gate.enteredCount >= 2 }
        gate.tick()
        await waitUntil { self.relay.calls.count == 3 }
        await waitUntil { gate.enteredCount >= 3 }
        sync.stop()
        XCTAssertFalse(sync.polling)
        gate.tick()
        for _ in 0..<50 { await Task.yield() }
        XCTAssertEqual(relay.calls.count, 3)
        sync.start()
        sync.start()
        await waitUntil { self.relay.calls.count == 4 }
        await waitUntil { gate.enteredCount >= 4 }
        gate.tick()
        await waitUntil { self.relay.calls.count == 5 }
        sync.stop()
        gate.releaseAll()
    }

    func testSlowReadIsNotStackedByNextTick() async {
        let gate = SleepGate()
        let readGate = AsyncGate()
        let counter = CallCounter()
        let client = InventoryRelayClient(lane: .sandbox, store: credentials, transport: { _, _ in
            counter.increment()
            await readGate.wait()
            return InventoryRelayResponse(statusCode: 200, body: "[]")
        })
        let sync = makeSync(client: client, sleep: { _ in await gate.sleep() }, open: { _, _ in nil })
        sync.start()
        await waitUntil { counter.value == 1 }
        let overlapping = Task { await sync.refresh() }
        for _ in 0..<50 { await Task.yield() }
        XCTAssertEqual(counter.value, 1)
        readGate.open()
        await overlapping.value
        await waitUntil { gate.enteredCount >= 1 }
        gate.tick()
        await waitUntil { counter.value == 2 }
        sync.stop()
        gate.releaseAll()
    }

    private func waitUntil(_ label: String = "", _ condition: () -> Bool) async {
        for _ in 0..<3000 {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        XCTFail("condition never became true: \(label)")
    }
}
