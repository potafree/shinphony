import Foundation

/// A byte stream to one Rex endpoint: a forwarded Unix socket
/// (`direct-streamlocal`), `rex __internal dial-stdio` on an exec channel,
/// or a loopback socket in tests. Each WebSocket owns one stream.
/// `incoming` is iterated by exactly one consumer.
public protocol RexByteStream: AnyObject, Sendable {
    var incoming: AsyncThrowingStream<Data, Error> { get }
    func write(_ data: Data) async throws
    func close() async
}

/// Opens a fresh byte stream to the same Rex server (control and data
/// each need their own).
public typealias RexStreamOpener = @Sendable () async throws -> RexByteStream

/// A one-shot result many tasks can await; waiting is cancellable.
final class RexPromise<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var result: Result<Value, Error>?
    private var waiters: [Int: CheckedContinuation<Value, Error>] = [:]
    private var nextWaiter = 0

    var isResolved: Bool { lock.withLock { result != nil } }

    @discardableResult
    func resolve(_ value: Result<Value, Error>) -> Bool {
        let pending: [CheckedContinuation<Value, Error>]
        lock.lock()
        guard result == nil else {
            lock.unlock()
            return false
        }
        result = value
        pending = Array(waiters.values)
        waiters.removeAll()
        lock.unlock()
        for waiter in pending { waiter.resume(with: value) }
        return true
    }

    func succeed(_ value: Value) { resolve(.success(value)) }
    func fail(_ error: Error) { resolve(.failure(error)) }

    func value() async throws -> Value {
        let id: Int = lock.withLock {
            nextWaiter += 1
            return nextWaiter
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Value, Error>) in
                lock.lock()
                if let result {
                    lock.unlock()
                    continuation.resume(with: result)
                } else if Task.isCancelled {
                    lock.unlock()
                    continuation.resume(throwing: CancellationError())
                } else {
                    waiters[id] = continuation
                    lock.unlock()
                }
            }
        } onCancel: {
            let waiter = lock.withLock { waiters.removeValue(forKey: id) }
            waiter?.resume(throwing: CancellationError())
        }
    }
}

/// Runs `operation`, failing with `timeoutError` after `seconds`. The
/// operation is cancelled when the deadline wins, so it must honour
/// cancellation.
func withRexDeadline<T>(_ seconds: TimeInterval, timeoutError: Error,
                        _ operation: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask { try await operation() }
        group.addTask {
            try await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
            throw timeoutError
        }
        defer { group.cancelAll() }
        guard let first = try await group.next() else { throw timeoutError }
        return first
    }
}
