@testable import AppCore
import Foundation
import Sessions

final class FakeSource: RemoteTerminalSource, @unchecked Sendable {
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "fake-source")
    private var output: ((Data) -> Void)?
    private var stateChange: ((SourceState) -> Void)?
    private var current: SourceState = .idle
    private var written: [Data] = []
    private var resized: [TerminalSize] = []
    private var starts = 0
    private var stops = 0
    private var foregroundVisible = true
    private var visibilityChanges: [Bool] = []
    let answersTerminalQueries: Bool
    let ownsScreen: Bool

    init(answersTerminalQueries: Bool = false, ownsScreen: Bool = false) {
        self.answersTerminalQueries = answersTerminalQueries
        self.ownsScreen = ownsScreen
    }

    var onOutput: ((Data) -> Void)? {
        get { lock.withLock { output } }
        set { lock.withLock { output = newValue } }
    }

    var onStateChange: ((SourceState) -> Void)? {
        get { lock.withLock { stateChange } }
        set { lock.withLock { stateChange = newValue } }
    }

    var state: SourceState { lock.withLock { current } }
    var sent: [String] { lock.withLock { written.map { String(decoding: $0, as: UTF8.self) } } }
    var sizes: [TerminalSize] { lock.withLock { resized } }
    var startCount: Int { lock.withLock { starts } }
    var stopCount: Int { lock.withLock { stops } }
    var isForegroundVisible: Bool { lock.withLock { foregroundVisible } }
    var visibilityLog: [Bool] { lock.withLock { visibilityChanges } }

    func setForegroundVisible(_ visible: Bool) {
        lock.withLock {
            foregroundVisible = visible
            visibilityChanges.append(visible)
        }
    }

    func start() {
        lock.withLock {
            starts += 1
            current = .running
        }
    }

    func send(_ data: Data) {
        lock.withLock { if current == .running { written.append(data) } }
    }

    func stop() {
        lock.withLock {
            stops += 1
            current = .stopped
        }
    }

    func emit(_ text: String) {
        queue.sync { onOutput?(Data(text.utf8)) }
    }

    func emit(_ data: Data) {
        queue.sync { onOutput?(data) }
    }

    func end(_ state: SourceState) {
        queue.sync {
            lock.withLock { current = state }
            onStateChange?(state)
        }
    }

    func bundle() -> SessionSource {
        SessionSource(source: self) { [weak self] columns, rows in
            guard let self else { return }
            self.lock.withLock { self.resized.append(TerminalSize(columns: columns, rows: rows)) }
        }
    }
}

final class OutputReader: @unchecked Sendable {
    private let lock = NSLock()
    private var kept: [TerminalOutput] = []
    private var task: Task<Void, Never>?

    var values: [TerminalOutput] { lock.withLock { kept } }

    var text: String {
        values.map { output in
            switch output {
            case let .bytes(data): String(decoding: data, as: UTF8.self)
            case let .gap(dropped): "<gap \(dropped)>"
            }
        }.joined()
    }

    func read(_ terminal: any SessionTerminal) async {
        let stream = await terminal.output()
        task = Task { for await output in stream { self.lock.withLock { self.kept.append(output) } } }
    }
}

/// Runs the first closure it is given; later calls do nothing.
final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func run(_ body: () -> Void) {
        let first = lock.withLock {
            defer { done = true }
            return !done
        }
        if first { body() }
    }
}

/// #944: the attach PTY of a real `HcAttachSource`: it records what reaches its stdin and echoes it back, as a
/// remote shell with echo on does. `drop()` is the socket the system closed while the phone was locked.
final class EchoPTY: TerminalTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var received: [Data] = []
    private var closes = 0
    let openedAt: TerminalSize
    var onReceive: ((Data) -> Void)?
    var onStderrReceive: ((Data) -> Void)?
    var onClose: ((TransportClose) -> Void)?

    init(columns: Int, rows: Int) {
        openedAt = TerminalSize(columns: columns, rows: rows)
    }

    var stdin: String { lock.withLock { received.map { String(decoding: $0, as: UTF8.self) }.joined() } }
    var closeCount: Int { lock.withLock { closes } }

    func send(_ data: Data) {
        lock.withLock { received.append(data) }
        onReceive?(data)
    }

    func close() { lock.withLock { closes += 1 } }

    func drop() { onClose?(.failed("connection reset")) }
}
