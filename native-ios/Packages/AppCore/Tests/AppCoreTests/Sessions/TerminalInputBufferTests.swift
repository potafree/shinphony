@testable import AppCore
import Foundation
import ShinKitTesting
import XCTest

final class TerminalInputBufferTests: XCTestCase {
    private func make(
        _ clock: ManualClock, _ writes: SessionRecorder<String>, initialHold: Duration = .zero,
        flushDelay: Duration = .milliseconds(8), retryDelay: Duration = .milliseconds(16),
        stamps: SessionRecorder<Duration> = SessionRecorder()
    ) -> TerminalInputBuffer {
        TerminalInputBuffer(
            clock: clock, flushDelay: flushDelay, retryDelay: retryDelay, initialHold: initialHold, maxRetries: 2
        ) { data in
            await stamps.add(clock.uptime)
            await writes.add(text(data))
        }
    }

    func testCoalescesTerminalInputWritesAndPreservesOrder() async {
        let clock = ManualClock(), writes = SessionRecorder<String>()
        let stamps = SessionRecorder<Duration>()
        let buffer = make(clock, writes, stamps: stamps)
        await buffer.write("a")
        await buffer.write("b")
        await buffer.write("c")
        let before = await writes.values
        XCTAssertEqual(before, [])
        await drive(clock, "a write") { await !writes.values.isEmpty }
        let values = await writes.values, at = await stamps.values
        XCTAssertEqual(values, ["abc"])
        XCTAssertGreaterThanOrEqual(at[0], .milliseconds(8))
    }

    func testFlushesPendingTerminalInputOnClose() async {
        let clock = ManualClock(), writes = SessionRecorder<String>()
        let buffer = make(clock, writes)
        await buffer.write("last")
        await buffer.close()
        let values = await writes.values
        XCTAssertEqual(values, ["last"])
        await buffer.write("after close")
        await buffer.flush()
        let after = await writes.values
        XCTAssertEqual(after, ["last"])
    }

    func testSerializesAsyncTerminalInputWrites() async {
        let clock = ManualClock(), writes = SessionRecorder<String>()
        let buffer = TerminalInputBuffer(
            clock: clock, flushDelay: .milliseconds(8), retryDelay: .zero, initialHold: .zero, maxRetries: 2
        ) { data in
            for _ in 0..<50 { await Task.yield() }
            await writes.add(text(data))
        }
        await buffer.write("a")
        await buffer.flush()
        await buffer.write("b")
        await buffer.flush()
        let values = await writes.values
        XCTAssertEqual(values, ["a", "b"])
    }

    func testReschedulesFlushWhenInputArrivesDuringAsyncWrite() async {
        let clock = ManualClock(), writes = SessionRecorder<String>()
        let (gate, release) = AsyncStream.makeStream(of: Void.self)
        let buffer = TerminalInputBuffer(
            clock: clock, flushDelay: .milliseconds(8), retryDelay: .zero, initialHold: .zero, maxRetries: 2
        ) { data in
            await writes.add(text(data))
            if await writes.values.count == 1 {
                for await _ in gate { break }
            }
        }
        await buffer.write("a")
        await drive(clock, "first write started") { await writes.values == ["a"] }
        await buffer.write("b")
        clock.advance(by: .milliseconds(20))
        for _ in 0..<200 { await Task.yield() }
        let during = await writes.values
        XCTAssertEqual(during, ["a"])
        release.yield()
        await drive(clock, "second write after the first") { await writes.values == ["a", "b"] }
    }

    func testFlushesTextAndFollowingControlSequenceAsOneOrderedWrite() async {
        let clock = ManualClock(), writes = SessionRecorder<String>()
        let buffer = make(clock, writes)
        await buffer.write("tmux attach")
        await buffer.write("\u{01}")
        await buffer.write("w")
        await buffer.flush()
        let values = await writes.values
        XCTAssertEqual(values, ["tmux attach\u{01}", "w"])
    }

    func testSendsConsecutiveControlSequencesInOrderImmediately() async {
        let clock = ManualClock(), writes = SessionRecorder<String>()
        let buffer = make(clock, writes)
        await buffer.write("\u{01}")
        await buffer.write("\u{1b}[5~")
        await buffer.write("\u{7f}")
        await buffer.flush()
        let values = await writes.values
        XCTAssertEqual(values, ["\u{01}", "\u{1b}[5~", "\u{7f}"])
        XCTAssertEqual(clock.sleeperCount, 0)
    }

    func testRetriesTransientTerminalInputWriteFailuresWithoutReordering() async {
        struct NotReady: Error {}
        let clock = ManualClock(), writes = SessionRecorder<String>(), attempts = SessionRecorder<Int>()
        let buffer = TerminalInputBuffer(
            clock: clock, flushDelay: .milliseconds(8), retryDelay: .zero, initialHold: .zero, maxRetries: 2
        ) { data in
            await attempts.add(1)
            if await attempts.values.count == 1 { throw NotReady() }
            await writes.add(text(data))
        }
        await buffer.write("abc")
        await buffer.write("\r")
        await buffer.flush()
        let values = await writes.values, tried = await attempts.values.count
        XCTAssertEqual(values, ["abc\r"])
        XCTAssertEqual(tried, 2)
    }

    func testHoldsTheFirstWriteBrieflyThenDrainsQueuedInputInOrder() async {
        let clock = ManualClock(), writes = SessionRecorder<String>()
        let stamps = SessionRecorder<Duration>()
        let buffer = make(clock, writes, initialHold: .milliseconds(30), stamps: stamps)
        await buffer.write("a")
        await clock.waitForSleepers(1)
        clock.advance(by: .milliseconds(8))
        await clock.waitForSleepers(1)
        clock.advance(by: .milliseconds(4))
        await buffer.write("b")
        await finish(clock) { await buffer.flush() }
        let drained = await writes.values, at = await stamps.values
        XCTAssertEqual(drained, ["a", "b"])
        XCTAssertGreaterThanOrEqual(at[0], .milliseconds(30), "the first write waits out the hold")
        let before = clock.uptime
        await buffer.write("c")
        await buffer.flush()
        let later = await writes.values
        XCTAssertEqual(later, ["a", "b", "c"])
        XCTAssertEqual(clock.uptime, before, "the hold is taken once")
    }

    func testCoalescesStartupTextTypedDuringTheInitialHold() async {
        let clock = ManualClock(), writes = SessionRecorder<String>()
        let buffer = make(clock, writes, initialHold: .milliseconds(30))
        await buffer.write("t")
        clock.advance(by: .milliseconds(2))
        await buffer.write("mux")
        clock.advance(by: .milliseconds(2))
        await buffer.write(" attach")
        await finish(clock) { await buffer.flush() }
        let values = await writes.values
        XCTAssertEqual(values, ["tmux attach"])
    }

    func testKeepsStartupTextBeforeATmuxControlPrefixDuringTheInitialHold() async {
        let clock = ManualClock(), writes = SessionRecorder<String>()
        let buffer = make(clock, writes, initialHold: .milliseconds(30))
        await buffer.write("tmux attach")
        clock.advance(by: .milliseconds(2))
        await buffer.write("\r")
        clock.advance(by: .milliseconds(2))
        await buffer.write("\u{01}")
        await buffer.write("w")
        await finish(clock) { await buffer.flush() }
        let values = await writes.values
        XCTAssertEqual(values, ["tmux attach\r", "\u{01}", "w"])
    }

    func testKeepsRapidStartupCommandEnterAndTmuxPrefixOrdered() async {
        let clock = ManualClock(), writes = SessionRecorder<String>()
        let buffer = TerminalInputBuffer(
            clock: clock, flushDelay: .milliseconds(8), retryDelay: .zero, initialHold: .milliseconds(30), maxRetries: 2
        ) { data in
            await Task.yield()
            await writes.add(text(data))
        }
        for chunk in ["tm", "ux", " attach", "\r", "\u{01}", "w", "\r"] { await buffer.write(chunk) }
        await finish(clock) { await buffer.flush() }
        let values = await writes.values
        XCTAssertEqual(values, ["tmux attach\r", "\u{01}", "w\r"])
    }

    func testCoalescesFirstCommandAndEnterDuringTheInitialHold() async {
        let clock = ManualClock(), writes = SessionRecorder<String>()
        let buffer = make(clock, writes, initialHold: .milliseconds(30))
        await buffer.write("echo ready")
        clock.advance(by: .milliseconds(2))
        await buffer.write("\r")
        await finish(clock) { await buffer.flush() }
        let values = await writes.values
        XCTAssertEqual(values, ["echo ready\r"])
    }

    func testUsesConfigurableTextFlushDelayForSofterRemoteWrites() async {
        let clock = ManualClock(), writes = SessionRecorder<String>()
        let buffer = make(clock, writes, flushDelay: .milliseconds(25))
        await buffer.write("a")
        clock.advance(by: .milliseconds(12))
        await buffer.write("b")
        for _ in 0..<200 { await Task.yield() }
        let early = await writes.values
        XCTAssertEqual(early, [])
        await buffer.flush()
        let values = await writes.values
        XCTAssertEqual(values, ["ab"])
    }
}
