import Foundation

/// Runs every job of the global executor on the main queue, one at a time and in the order it was enqueued, so a
/// model run plays out the same way under any machine load. `quiet()` returns once no job is left to run, which with
/// a `ManualClock` means every task waits on the clock, the lifecycle or a finished call.
enum SerialJobs {
    private typealias Original = @convention(thin) (UnownedJob) -> Void
    private typealias Hook = @convention(thin) (UnownedJob, Original) -> Void

    nonisolated(unsafe) private static let slot: UnsafeMutablePointer<Hook?> = {
        guard let symbol = dlsym(dlopen(nil, 0), "swift_task_enqueueGlobal_hook") else {
            fatalError("swift_task_enqueueGlobal_hook is missing")
        }
        return symbol.assumingMemoryBound(to: Hook?.self)
    }()

    private static let lock = NSLock()
    nonisolated(unsafe) private static var count = 0
    nonisolated(unsafe) private static var resumingDriver = false

    static var enqueued: Int { lock.withLock { count } }

    fileprivate static func enqueue(_ job: UnownedJob) {
        lock.withLock { if !resumingDriver { count += 1 } }
        MainActor.shared.enqueue(job)
    }

    static func install() {
        slot.pointee = { job, _ in serialEnqueue(job) }
    }

    static func uninstall() {
        slot.pointee = nil
    }

    /// Waits one turn of the main queue: every job queued before it runs first. Its own resume is not counted.
    @MainActor
    static func turn() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async {
                lock.withLock { resumingDriver = true }
                continuation.resume()
                lock.withLock { resumingDriver = false }
            }
        }
    }

    /// Waits turns until one turn saw no new job. Returns false when the jobs never stop (a livelock).
    @MainActor
    static func quiet(limit: Int = 100_000) async -> Bool {
        for _ in 0..<limit {
            let before = enqueued
            await turn()
            if enqueued == before { return true }
        }
        return false
    }
}

private func serialEnqueue(_ job: UnownedJob) {
    SerialJobs.enqueue(job)
}
