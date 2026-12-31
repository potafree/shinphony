import AppCore
import Foundation
import TerminalCore
import TerminalUI

/// Joins one terminal controller to one open session's terminal stream: output in, typing and keys out, query
/// replies only when the source does not answer them itself (M96), and the grid size. Calls to the session go out
/// in the order they were made.
@MainActor
public final class TerminalSessionBridge {
    public let controller: TerminalController
    public let keys: KeyBarInput
    public private(set) var traits: TerminalSourceTraits
    public var isReadOnly = false
    public private(set) var currentDirectory: String?
    /// The host of the first OSC 7 report that named one (#958 PR C): the machine the shell started on.
    public private(set) var initialOsc7Host: String?
    /// The host of the last OSC 7 report that named one.
    public private(set) var currentOsc7Host: String?
    /// True while the shell reports a different host than the first one: a nested `ssh` that emits OSC 7, so
    /// relative paths are not this computer's. Hostless reports change nothing; returning to the first host clears it.
    public var hasOsc7HostMismatch: Bool {
        guard let initialOsc7Host, let currentOsc7Host else { return false }
        return initialOsc7Host != currentOsc7Host
    }
    public var writeClipboard: ((String) -> Void)?

    private let outbox: AsyncStream<Outbound>.Continuation
    private var pump: Task<Void, Never>?
    private var reader: Task<Void, Never>?

    private enum Outbound: Sendable {
        case text(String)
        case control(Data)
        case reply(Data)
        case resize(Int, Int)
        case barrier(CheckedContinuation<Void, Never>)
    }

    public init(controller: TerminalController, traits: TerminalSourceTraits) {
        self.controller = controller
        self.traits = traits
        keys = KeyBarInput(controller: controller)
        let (stream, continuation) = AsyncStream<Outbound>.makeStream()
        outbox = continuation
        controller.forwardsQueryReplies = !traits.answersTerminalQueries
        controller.scrollSource = traits.scrollSource
        controller.onSend = { [weak self] data in self?.typed(data) }
        controller.onResize = { [weak self] columns, rows in self?.outbox.yield(.resize(columns, rows)) }
        controller.terminal.setWritePty { [weak self] bytes in
            MainActor.assumeIsolated { self?.reply(Data(bytes)) }
        }
        controller.terminal.onPwdChanged = { [weak self] value in
            MainActor.assumeIsolated { self?.recordDirectory(value) }
        }
        controller.terminal.onClipboardWriteBytes = { [weak self] bytes, _ in
            MainActor.assumeIsolated {
                guard let write = self?.writeClipboard, let text = String(bytes: bytes, encoding: .utf8) else { return false }
                write(text)
                return true
            }
        }
        pump = Task { [weak self] in
            for await item in stream {
                guard let terminal = self?.terminal else {
                    if case let .barrier(waiter) = item { waiter.resume() }
                    continue
                }
                switch item {
                case let .text(text): await terminal.send(text)
                case let .control(data): await terminal.sendControl(data)
                case let .reply(data): await terminal.sendReply(data)
                case let .resize(columns, rows): await terminal.resize(columns: columns, rows: rows)
                case let .barrier(waiter): waiter.resume()
                }
            }
        }
    }

    public private(set) var terminal: (any SessionTerminal)?

    /// Starts reading `terminal`'s output into `feed` and sends input to it. The current grid size goes first.
    public func attach(_ terminal: any SessionTerminal, feed: @escaping @MainActor (Data) -> Void) {
        reader?.cancel()
        self.terminal = terminal
        if let grid = controller.reportedGrid { outbox.yield(.resize(grid.cols, grid.rows)) }
        reader = Task { [weak self] in
            let stream = await terminal.output()
            for await chunk in stream {
                guard self != nil, !Task.isCancelled else { break }
                if case let .bytes(data) = chunk { feed(data) }
            }
        }
    }

    public func update(traits: TerminalSourceTraits) {
        self.traits = traits
        controller.forwardsQueryReplies = !traits.answersTerminalQueries
        controller.scrollSource = traits.scrollSource
    }

    /// Waits until every call made so far has reached the session.
    public func flush() async {
        await withCheckedContinuation { outbox.yield(.barrier($0)) }
    }

    public func detach() {
        reader?.cancel()
        reader = nil
        terminal = nil
    }

    private func recordDirectory(_ value: String) {
        currentDirectory = TerminalDirectory.path(fromOSC7: value)
        guard let host = TerminalDirectory.osc7Host(value) else { return }
        if initialOsc7Host == nil { initialOsc7Host = host }
        currentOsc7Host = host
    }

    private func typed(_ data: Data) {
        guard !isReadOnly else { return }
        keys.didSend()
        if let text = String(data: data, encoding: .utf8), text.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value != 0x7F }) {
            outbox.yield(.text(text))
        } else {
            outbox.yield(.control(data))
        }
    }

    private func reply(_ data: Data) {
        guard !traits.answersTerminalQueries, !isReadOnly else { return }
        outbox.yield(.reply(data))
    }

    deinit {
        outbox.finish()
        reader?.cancel()
    }
}
