/// First-in, first-out mutual exclusion for async work: a request that arrives while another runs waits its turn
/// instead of failing with `busy` (M86). Work is not cancelled by the gate; a waiter always runs eventually.
actor SerialGate {
    private var running = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func run<T: Sendable>(_ work: @Sendable () async throws -> T) async throws -> T {
        await acquire()
        defer { release() }
        return try await work()
    }

    private func acquire() async {
        guard running else {
            running = true
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    private func release() {
        if waiters.isEmpty {
            running = false
        } else {
            waiters.removeFirst().resume()
        }
    }
}
