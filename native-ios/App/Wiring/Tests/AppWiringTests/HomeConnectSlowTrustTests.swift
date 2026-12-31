import AppCore
import AppWiring
import Foundation
import Inventory
import Sessions
import ShinConnect
import ShinKit
import ShinKitTesting
import ShinModels
import XCTest

/// R7b (#702 B run2): after Save the trust page is up for seconds before the person taps Trust. The connect bound
/// must not run while the page waits, and the Trust must be stored.
final class HomeConnectSlowTrustTests: XCTestCase {
    private let studio = ServerProfile(id: "s1", name: "M3 Host", host: "127.0.0.1", port: 22, username: "bench")

    actor GatedTrustPrompt: HostKeyTrustPrompt {
        private var waiting: CheckedContinuation<HostKeyDecision, Never>?
        private var shownWaiters: [CheckedContinuation<Void, Never>] = []
        private(set) var asked = 0

        func decide(_ question: HostKeyQuestion, note: KnownHostsNote) async -> HostKeyDecision {
            asked += 1
            return await withCheckedContinuation { continuation in
                waiting = continuation
                shownWaiters.forEach { $0.resume() }
                shownWaiters = []
            }
        }

        func waitUntilShown() async {
            if waiting != nil { return }
            await withCheckedContinuation { shownWaiters.append($0) }
        }

        func answer(_ decision: HostKeyDecision) {
            waiting?.resume(returning: decision)
            waiting = nil
        }
    }

    func testATrustTappedAfterTheConnectBoundStillConnectsAndIsStored() async throws {
        let clock = ManualClock()
        let records = MemoryHostRecords()
        let prompt = GatedTrustPrompt()
        let pool = ConnectionPool(services: EnsureServices(
            connector: HostKeyConnector(connection: HomeHosts.linux(tmux: true)), knownHosts: records, hostKeyPrompt: prompt,
            gate: CountingCredentialGate(needsUser: .no, outcome: .unlocked),
            secrets: { _ in ReadySecrets() }, targetCheck: PresentTargetCheck(),
            lifecycle: ManualLifecyclePhaseSource(.active), clock: clock,
            userWait: DeadlineUserWaitClock(clock: clock), trace: RecordingTraceSink()))
        let reads = HomeDiscoveryRead(ensurer: pool, pins: { _ in nil })
        let server = studio
        let connect = Task { await reads.connect(server) }
        await prompt.waitUntilShown()
        // The person reads the fingerprint for 25 s (the connect bound is 20 s).
        for _ in 0..<25 {
            clock.advance(by: .seconds(1))
            await Task.yield()
        }
        await prompt.answer(.trust)
        let outcome = await connect.value
        XCTAssertEqual(outcome, .read)
        let asks = await reads.asksToConnect([server])
        XCTAssertEqual(asks, [])
        guard case .readable(let book) = await records.load() else { return XCTFail("records unreadable") }
        XCTAssertEqual(book.entries.count, 1, "the Trust is stored")
    }
}
