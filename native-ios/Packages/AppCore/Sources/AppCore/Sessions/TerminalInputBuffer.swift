import Foundation
import ShinKit

/// What the person types on its way to the remote. Plain text is coalesced for `flushDelay`; anything with a control
/// byte goes at once together with the text before it, so order is kept. Writes run one after another; a failed
/// write is retried in place. The first write can be held for `initialHold` while the remote shell starts.
actor TerminalInputBuffer {
    private let clock: any AppClock
    private let flushDelay: Duration
    private let retryDelay: Duration
    private let initialHold: Duration
    private let maxRetries: Int
    private let writeBytes: @Sendable (Data) async throws -> Void
    private var pending = Data()
    private var timer: Task<Void, Never>?
    private var timerNumber = 0
    private var closed = false
    private var holdElapsed = false
    private var hold: Task<Void, Never>?
    private var tail: Task<Void, Never>?

    init(
        clock: any AppClock, flushDelay: Duration, retryDelay: Duration, initialHold: Duration, maxRetries: Int,
        writeBytes: @escaping @Sendable (Data) async throws -> Void
    ) {
        self.clock = clock
        self.flushDelay = flushDelay
        self.retryDelay = retryDelay
        self.initialHold = initialHold
        self.maxRetries = maxRetries
        self.writeBytes = writeBytes
    }

    func write(_ text: String) {
        guard !closed, !text.isEmpty else { return }
        pending.append(Data(text.utf8))
        if Self.containsControl(text) {
            cancelTimer()
            enqueuePending()
        } else {
            scheduleFlush()
        }
    }

    /// Bytes that must not wait (a control sequence, a reply): sent at once, after the text typed before them.
    func writeNow(_ data: Data) {
        guard !closed, !data.isEmpty else { return }
        pending.append(data)
        cancelTimer()
        enqueuePending()
    }

    func flush() async {
        cancelTimer()
        enqueuePending()
        await tail?.value
        if !closed, !pending.isEmpty { scheduleFlush() }
    }

    func close() async {
        closed = true
        await flush()
    }

    private func scheduleFlush() {
        guard timer == nil, !closed, !pending.isEmpty else { return }
        timerNumber += 1
        let number = timerNumber
        timer = Task {
            guard (try? await clock.sleep(for: flushDelay)) != nil else { return }
            await timerFired(number)
        }
    }

    private func timerFired(_ number: Int) async {
        guard number == timerNumber, timer != nil else { return }
        timer = nil
        await flush()
    }

    private func cancelTimer() {
        timer?.cancel()
        timer = nil
    }

    private func enqueuePending() {
        guard !pending.isEmpty else { return }
        let data = pending
        pending = Data()
        let previous = tail
        tail = Task {
            await previous?.value
            await waitForInitialHold()
            await writeWithRetry(data)
        }
    }

    private func waitForInitialHold() async {
        if closed || initialHold <= .zero || holdElapsed { return }
        if hold == nil {
            hold = Task {
                try? await clock.sleep(for: initialHold)
                holdElapsed = true
            }
        }
        await hold?.value
    }

    private func writeWithRetry(_ data: Data) async {
        var attempt = 0
        while true {
            do {
                try await writeBytes(data)
                return
            } catch {
                if closed || attempt >= maxRetries { return }
                attempt += 1
                try? await clock.sleep(for: retryDelay)
            }
        }
    }

    private static func containsControl(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0.value == 0x7f || $0.value == 0x1b || $0.value < 0x20 }
    }
}
