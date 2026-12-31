import Foundation
import Sessions
import ShinKit

/// How a session's terminal stream ended without the app asking for it.
enum LinkEnd: Sendable, Hashable {
    /// The transport closed or the remote program finished.
    case closed
    /// The person detached from the remote session; the connection may still be up.
    case detached
}

/// What happens to a session's output.
enum OutputMode: Sendable, Hashable {
    case live
    /// Background, in scope: keep the newest output up to the limit.
    case keepLatest
    /// Background, out of scope or "pause reading": nothing is shown. A callback transport cannot stop reading, so
    /// what still arrives is held up to the same limit.
    case paused
    case discard
}

/// Hands a session's output to its one consumer. Output that arrives before the consumer is held up to `limit`.
final class OutputRelay: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: AsyncStream<TerminalOutput>.Continuation?
    private var held: BackgroundOutputBuffer

    init(limit: Int) {
        held = BackgroundOutputBuffer(limit: limit)
    }

    var heldBytes: Int { lock.withLock { held.heldBytes } }

    func emit(_ output: TerminalOutput) {
        lock.withLock {
            if let continuation {
                continuation.yield(output)
                return
            }
            switch output {
            case let .bytes(data): held.append(data)
            case let .gap(droppedBytes): held.noteDropped(droppedBytes)
            }
        }
    }

    func claim() -> AsyncStream<TerminalOutput> {
        let (stream, next) = AsyncStream.makeStream(of: TerminalOutput.self)
        lock.withLock {
            continuation?.finish()
            held.drain().forEach { next.yield($0) }
            continuation = next
        }
        return stream
    }

    func finish() {
        lock.withLock {
            continuation?.finish()
            continuation = nil
        }
    }
}

/// One open session's terminal stream: its own serial context. It owns the source; nothing else calls it. A source
/// is installed only for the newest connect attempt, so a late result of an older one installs nothing (M52).
actor LiveSession: SessionTerminal {
    private enum SourceEvent: Sendable {
        case bytes(Data)
        case ended(LinkEnd)
    }

    private struct Link {
        let number: Int
        let source: any RemoteTerminalSource
        let resize: (Int, Int) -> Void
        let input: TerminalInputBuffer
        let events: AsyncStream<SourceEvent>.Continuation
        let pump: Task<Void, Never>
    }

    let id: String
    private let clock: any AppClock
    private let policy: SessionPolicy
    private let onEnd: @Sendable (LinkEnd) async -> Void
    private let relay: OutputRelay
    private var attempt = 0
    private var linkNumber = 0
    private var link: Link?
    private var isForegroundVisible = true
    private var mode = OutputMode.live
    private var held: BackgroundOutputBuffer
    private var transform: (@Sendable (String) -> String)?
    private var inputNotice: (@Sendable () async -> Void)?
    private(set) var size = TerminalSize()
    /// True once the view reported a grid. Only a reported grid is handed to a new source (#944).
    private var sizeReported = false
    private(set) var discardedBytes = 0

    init(id: String, clock: any AppClock, policy: SessionPolicy, onEnd: @escaping @Sendable (LinkEnd) async -> Void) {
        self.id = id
        self.clock = clock
        self.policy = policy
        self.onEnd = onEnd
        relay = OutputRelay(limit: policy.backgroundBufferLimit)
        held = BackgroundOutputBuffer(limit: policy.backgroundBufferLimit)
    }

    var hasLink: Bool { link != nil }
    var heldInBackground: Int { held.heldBytes }
    /// Bytes dropped from the background buffer since it was last drained. With `heldInBackground` it shows that
    /// every emitted chunk was handled: the held count alone reaches the limit before the last chunk arrives (#542).
    var droppedInBackground: Int { held.droppedBytes }
    var heldBeforeFirstRead: Int { relay.heldBytes }
    var remoteOwnsScreen: Bool { link?.source.ownsScreen ?? false }
    var outputMode: OutputMode { mode }

    /// A new connect attempt. Every attempt before it can no longer install a source.
    func beginAttempt() -> Int {
        attempt += 1
        return attempt
    }

    /// Reconnect, target switch, background and a user disconnect call this: results in flight are now late.
    func invalidate() {
        attempt += 1
    }

    /// Installs and starts the source when `attempt` is still the newest. False: nothing was started and the caller
    /// closes what it opened.
    func attach(_ bundle: sending SessionSource, attempt: Int) -> Bool {
        guard attempt == self.attempt else { return false }
        dropLink()
        linkNumber += 1
        let number = linkNumber
        let source = bundle.source
        let (events, continuation) = Self.wire(source)
        let input = TerminalInputBuffer(
            clock: clock, flushDelay: policy.inputFlushDelay, retryDelay: policy.inputRetryDelay, initialHold: .zero,
            maxRetries: policy.inputRetries
        ) { [weak self] data in
            await self?.write(data, link: number)
        }
        let pump = Task {
            for await event in events { self.handle(event, link: number) }
        }
        link = Link(number: number, source: source, resize: bundle.resize, input: input, events: continuation, pump: pump)
        if !isForegroundVisible { source.setForegroundVisible(false) }
        source.start()
        // #944: the view reports its grid once and, since the TF-239 grid latch, not again for a height-only change
        // (status line, keyboard). An hc attach opens its PTY only at its first resize, so a source installed by a
        // reconnect or a Retry is handed the grid now, or it never opens: connected on screen, typing goes nowhere.
        // Before any reported grid nothing is sent, so an hc attach still waits for the real one (SP-15).
        if sizeReported { bundle.resize(size.columns, size.rows) }
        return true
    }

    /// Stops the source. Not reported through `onEnd`.
    func detach() {
        dropLink()
    }

    func setForegroundVisible(_ visible: Bool) {
        isForegroundVisible = visible
        link?.source.setForegroundVisible(visible)
    }

    func setOutputMode(_ next: OutputMode) {
        guard next != mode else { return }
        mode = next
        switch next {
        case .live: held.drain().forEach(relay.emit)
        case .discard: held.discard()
        case .keepLatest, .paused: break
        }
    }

    func flushInput() async {
        await link?.input.flush()
    }

    func close() {
        dropLink()
        relay.finish()
    }

    func output() -> AsyncStream<TerminalOutput> {
        relay.claim()
    }

    /// Runs `notice` once, at the next thing the person types.
    func notifyNextInput(_ notice: (@Sendable () async -> Void)?) {
        inputNotice = notice
    }

    func send(_ text: String) async {
        if let notice = inputNotice {
            inputNotice = nil
            Task { await notice() }
        }
        guard let link else { return }
        await link.input.write(transform?(text) ?? text)
    }

    func sendControl(_ data: Data) async {
        await link?.input.writeNow(data)
    }

    func sendReply(_ data: Data) async {
        guard let link, !link.source.answersTerminalQueries else { return }
        await link.input.writeNow(data)
    }

    func resize(columns: Int, rows: Int) {
        size = TerminalSize(columns: columns, rows: rows)
        sizeReported = true
        link?.resize(columns, rows)
    }

    func setInputTransform(_ transform: (@Sendable (String) -> String)?) {
        self.transform = transform
    }

    private func write(_ data: Data, link number: Int) {
        guard let link, link.number == number else { return }
        link.source.send(data)
    }

    private func handle(_ event: SourceEvent, link number: Int) {
        guard let link, link.number == number else { return }
        switch event {
        case let .bytes(data):
            switch mode {
            case .live: relay.emit(.bytes(data))
            case .keepLatest, .paused: held.append(data)
            case .discard: discardedBytes += data.count
            }
        case let .ended(end):
            dropLink()
            let onEnd = onEnd
            Task { await onEnd(end) }
        }
    }

    private func dropLink() {
        guard let link else { return }
        self.link = nil
        link.source.onOutput = nil
        link.source.onStateChange = nil
        link.source.stop()
        link.events.finish()
        let input = link.input
        Task { await input.close() }
    }

    private nonisolated static func wire(
        _ source: any RemoteTerminalSource
    ) -> (AsyncStream<SourceEvent>, AsyncStream<SourceEvent>.Continuation) {
        let (events, continuation) = AsyncStream.makeStream(of: SourceEvent.self)
        source.onOutput = { data in continuation.yield(.bytes(data)) }
        source.onStateChange = { state in
            switch state {
            case .idle, .running: break
            case .finished, .disconnected, .stopped: continuation.yield(.ended(.closed))
            case .detached: continuation.yield(.ended(.detached))
            }
        }
        return (events, continuation)
    }
}
