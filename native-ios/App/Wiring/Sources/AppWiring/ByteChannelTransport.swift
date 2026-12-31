import Foundation
import Sessions
import ShinConnect

/// A `TerminalTransport` over a `ByteChannel`. Reading starts with `start()` or when `onReceive` is set; callbacks run
/// on `delivery`, in order. Writes and resizes reach the channel in call order. All state is guarded by one lock.
public final class ByteChannelTransport: TerminalTransport, @unchecked Sendable {
    private enum Operation {
        case write(Data)
        case resize(columns: Int, rows: Int)
    }

    private let lock = NSLock()
    private let channel: any ByteChannel
    private let delivery: DispatchQueue
    private let operations: AsyncStream<Operation>.Continuation
    private var receiveHandler: ((Data) -> Void)?
    private var stderrHandler: ((Data) -> Void)?
    private var closeHandler: ((TransportClose) -> Void)?
    private var started = false
    private var ended = false

    public init(channel: any ByteChannel, delivery: DispatchQueue) {
        self.channel = channel
        self.delivery = delivery
        let (stream, continuation) = AsyncStream.makeStream(of: Operation.self)
        operations = continuation
        Task {
            for await operation in stream {
                switch operation {
                case let .write(data): try? await channel.write(data)
                case let .resize(columns, rows): try? await channel.resize(columns: columns, rows: rows)
                }
            }
        }
    }

    public var onReceive: ((Data) -> Void)? {
        get { lock.withLock { receiveHandler } }
        set {
            lock.withLock { receiveHandler = newValue }
            if newValue != nil { start() }
        }
    }

    public var onStderrReceive: ((Data) -> Void)? {
        get { lock.withLock { stderrHandler } }
        set { lock.withLock { stderrHandler = newValue } }
    }

    public var onClose: ((TransportClose) -> Void)? {
        get { lock.withLock { closeHandler } }
        set { lock.withLock { closeHandler = newValue } }
    }

    public func start() {
        let first = lock.withLock {
            defer { started = true }
            return !started
        }
        guard first else { return }
        let channel = channel
        Task { [self] in
            do {
                for try await data in channel.output {
                    delivery.async { self.lock.withLock { self.receiveHandler }?(data) }
                }
                finish(.ended(exitCode: await channel.exitStatus()))
            } catch {
                finish(.failed(String(describing: type(of: error))))
            }
        }
        Task { [self] in
            do {
                for try await data in channel.errors {
                    delivery.async { self.lock.withLock { self.stderrHandler }?(data) }
                }
            } catch {}
        }
    }

    public func send(_ data: Data) {
        operations.yield(.write(data))
    }

    public func resize(columns: Int, rows: Int) {
        operations.yield(.resize(columns: columns, rows: rows))
    }

    public func close() {
        operations.finish()
        let channel = channel
        Task { await channel.close() }
    }

    private func finish(_ close: TransportClose) {
        let first = lock.withLock {
            defer { ended = true }
            return !ended
        }
        guard first else { return }
        delivery.async { self.lock.withLock { self.closeHandler }?(close) }
    }
}
