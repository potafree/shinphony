import ShinAuth
import ShinKit
import ShinKitTesting
import XCTest

/// AU-1 (3): the gate's first load is one shared task, and nothing is answered from the defaults before it ends.
actor HeldBiometricSettings: BiometricSettingsStore {
    private let stored: StoredBiometricSettings
    private(set) var loads = 0
    private var held = true
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(_ stored: StoredBiometricSettings) {
        self.stored = stored
    }

    func load() async -> StoredBiometricSettings {
        loads += 1
        if held { await withCheckedContinuation { waiters.append($0) } }
        return stored
    }

    func save(_ values: StoredBiometricValues) -> Bool { true }

    func release() {
        held = false
        waiters.forEach { $0.resume() }
        waiters = []
    }
}

final class GateColdStartTests: XCTestCase {
    private func concurrentFirstUnlocks(_ policy: BiometricKeyPolicy) async -> (results: [KeyUnlock], prompts: Int, loads: Int) {
        let store = HeldBiometricSettings(.ok(StoredBiometricValues(enabled: true, policy: policy)))
        let auth = ScriptedAuthenticator(fallback: .unlocked)
        let gate = BiometricGate(settings: store, authenticator: auth, clock: ManualClock(),
                                 promptText: { "prompt.\($0)" })

        async let first = gate.unlockForKey("k")
        async let second = gate.unlockForKey("k")
        for _ in 0..<200 { await Task.yield() }
        await store.release()
        let results = await [first, second]
        return (results, await auth.prompts, await store.loads)
    }

    func testConcurrentFirstUnlocksBothAskWhenStoredOnEveryConnection() async {
        let run = await concurrentFirstUnlocks(.everyConnection)
        XCTAssertEqual(run.results, [.confirmed, .confirmed])
        XCTAssertEqual(run.prompts, 2)
        XCTAssertEqual(run.loads, 1)
    }

    /// Once per unlock: one Face ID may cover both, but neither is let through as "not needed".
    func testConcurrentFirstUnlocksNeverFailOpenOncePerUnlock() async {
        let run = await concurrentFirstUnlocks(.oncePerUnlock)
        XCTAssertFalse(run.results.contains(.notNeeded), "\(run.results)")
        XCTAssertTrue(run.results.contains(.confirmed), "\(run.results)")
        XCTAssertGreaterThanOrEqual(run.prompts, 1)
        XCTAssertEqual(run.loads, 1)
    }

    func testBeforeTheLoadEndsNoWindowIsOpen() async {
        let store = HeldBiometricSettings(.ok(StoredBiometricValues(enabled: true, policy: .keepWhileOpen)))
        let gate = BiometricGate(settings: store, authenticator: ScriptedAuthenticator(), clock: ManualClock(),
                                 promptText: { "prompt.\($0)" })
        async let loading = gate.currentSettings()
        for _ in 0..<50 { await Task.yield() }
        let open = await gate.hasOpenWindow()
        XCTAssertFalse(open)
        await store.release()
        let settings = await loading
        XCTAssertEqual(settings.policy, .keepWhileOpen)
        XCTAssertTrue(settings.enabled)
    }
}
