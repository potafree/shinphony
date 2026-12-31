import Foundation
import XCTest
@testable import ShinTrace

/// Store whose first save blocks until the test releases it (TT-1, #607).
final class GatedStore: TapTraceStore, @unchecked Sendable {
    private let lock = NSLock()
    private var saves = 0
    private var gateFirst: Bool
    let entered = DispatchSemaphore(value: 0)
    let release = DispatchSemaphore(value: 0)
    let saved = DispatchSemaphore(value: 0)

    init(gateFirst: Bool = true) { self.gateFirst = gateFirst }

    var saveCount: Int { lock.withLock { saves } }

    func load() throws -> [String] { [] }

    func save(_ lines: [String]) throws {
        let gated = lock.withLock { () -> Bool in
            let g = gateFirst
            gateFirst = false
            return g
        }
        if gated {
            entered.signal()
            release.wait()
        }
        lock.withLock { saves += 1 }
        saved.signal()
    }

    func clear() throws {}
}

final class TapTraceDrainTests: XCTestCase {
    /// NI-P0-2: a record that arrives while a save is in progress must be
    /// saved by a later drain, not by a re-entrant drain on the same thread
    /// (drainLock is not recursive → saveQueue deadlocked forever).
    func testRecordDuringSlowSaveDrainsWithoutDeadlock() {
        let store = GatedStore()
        let trace = TapTrace(store: store)
        trace.record(.appLaunched)
        XCTAssertEqual(store.entered.wait(timeout: .now() + 2), .success, "first save never started")
        trace.record(.appForeground)
        store.release.signal()
        XCTAssertEqual(store.saved.wait(timeout: .now() + 1), .success, "first save never finished")
        XCTAssertEqual(store.saved.wait(timeout: .now() + 1), .success, "record during save was never drained (deadlock)")
        XCTAssertEqual(store.saveCount, 2)

        let flushed = expectation(description: "flush completes")
        Task { await trace.flush(); flushed.fulfill() }
        wait(for: [flushed], timeout: 1)
    }

    /// NI-P0-2: flush() must not park a cooperative thread on saveQueue.sync
    /// while a save is in progress. A flush storm wider than the cooperative
    /// pool must leave room for an unrelated task to run.
    func testFlushDuringSlowSaveDoesNotBlockCooperativePool() {
        let store = GatedStore()
        let trace = TapTrace(store: store)
        trace.record(.appLaunched)
        XCTAssertEqual(store.entered.wait(timeout: .now() + 2), .success, "first save never started")

        let storm = ProcessInfo.processInfo.activeProcessorCount * 4
        let flushed = expectation(description: "flushes complete")
        flushed.expectedFulfillmentCount = storm
        for _ in 0..<storm {
            Task.detached { await trace.flush(); flushed.fulfill() }
        }
        let probe = expectation(description: "unrelated task runs")
        Task.detached {
            try? await Task.sleep(nanoseconds: 50_000_000)
            probe.fulfill()
        }
        wait(for: [probe], timeout: 1)

        store.release.signal()
        wait(for: [flushed], timeout: 2)
    }
}
