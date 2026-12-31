import Foundation

/// What the lazy-history overlay shows (#898): the newest `requestedLines` lines of the terminal's scrollback.
public struct HcHistoryState: Equatable, Sendable {
    public var text: String
    /// The `--lines` of the last successful read (0 before the first).
    public var requestedLines: Int
    public var lineCount: Int
    /// False once a read returned fewer lines than asked for, or the cap was read.
    public var hasMore: Bool
    /// Live output arrived after the snapshot was read: the "Back to Live" pill shows a dot.
    public var newOutput: Bool
    public var isFetching: Bool
    /// The live terminal's change counter when the snapshot was read.
    public var liveGeneration: Int

    public init(text: String = "", requestedLines: Int = 0, lineCount: Int = 0, hasMore: Bool = true,
                newOutput: Bool = false, isFetching: Bool = false, liveGeneration: Int = 0) {
        self.text = text
        self.requestedLines = requestedLines
        self.lineCount = lineCount
        self.hasMore = hasMore
        self.newOutput = newOutput
        self.isFetching = isFetching
        self.liveGeneration = liveGeneration
    }
}

/// Fetches older hc scrollback on demand (`hc read --lines N`), one page size at a time: 200, 600, 2000, 6000,
/// 20000, then `HcProvider.maxHistoryLines`. Modeled on `TmuxHistoryCoordinator`: one read in flight, a local
/// snapshot, staleness by the live terminal's generation, clean cancellation. Main-actor isolated; the runner
/// executes the command over whatever transport the session has.
@MainActor
public final class HcHistoryCoordinator {
    public typealias Runner = @Sendable (_ command: String) async throws -> String

    public enum Result: Equatable, Sendable {
        case loaded(lineCount: Int)
        /// The read returned the text already shown.
        case unchanged
        case busy
        /// Nothing older exists (or the cap was reached).
        case exhausted
        case failed
        case closed
    }

    public static let steps = [200, 600, 2000, 6000, 20_000, HcProvider.maxHistoryLines]

    public private(set) var state = HcHistoryState()
    public let address: String
    private let windows: Bool
    private let session: String
    private let socket: String?
    private let runner: Runner
    private var fetchTask: Task<String, Error>?
    private var liveGeneration = 0
    private var closed = false

    public init(address: String, windows: Bool = false, session: String = "default", socket: String? = nil,
                runner: @escaping Runner) {
        self.address = address
        self.windows = windows
        self.session = session
        self.socket = socket
        self.runner = runner
    }

    deinit { fetchTask?.cancel() }

    /// The live terminal produced output (`generation` is its change counter).
    public func noteLiveOutput(generation: Int) {
        liveGeneration = generation
        guard state.requestedLines > 0 else { return }
        state.newOutput = generation != state.liveGeneration
    }

    /// Reads the next, larger page. `.busy` while another read is in flight.
    @discardableResult
    public func loadOlder() async -> Result {
        guard !closed else { return .closed }
        guard !state.isFetching else { return .busy }
        guard state.hasMore else { return .exhausted }
        guard let lines = Self.steps.first(where: { $0 > state.requestedLines }) else {
            state.hasMore = false
            return .exhausted
        }
        return await read(lines: lines)
    }

    /// Re-reads the current size (to catch up with live output).
    @discardableResult
    public func refresh() async -> Result {
        guard !closed else { return .closed }
        guard !state.isFetching else { return .busy }
        return await read(lines: max(state.requestedLines, Self.steps[0]))
    }

    /// Stops any read in flight; the coordinator accepts no more work.
    public func close() {
        closed = true
        fetchTask?.cancel()
        fetchTask = nil
        state.isFetching = false
    }

    private func read(lines: Int) async -> Result {
        let command: String
        do {
            command = try HcProvider.readHistoryCommand(
                address, lines: lines, windows: windows, session: session, socket: socket)
        } catch {
            return .failed
        }
        let generation = liveGeneration
        let runner = runner
        let task = Task { try await runner(command) }
        fetchTask = task
        state.isFetching = true
        let output: String?
        do { output = try await task.value } catch { output = nil }
        guard !closed else { return .closed }
        fetchTask = nil
        state.isFetching = false
        guard let output else { return .failed }
        let text = Self.normalized(output)
        let count = text.isEmpty ? 0 : text.components(separatedBy: "\n").count
        let hasMore = count >= lines && lines < HcProvider.maxHistoryLines
        let changed = text != state.text
        state.requestedLines = lines
        state.hasMore = hasMore
        state.liveGeneration = generation
        state.newOutput = liveGeneration != generation
        if changed {
            state.text = text
            state.lineCount = count
            return .loaded(lineCount: count)
        }
        return .unchanged
    }

    private static func normalized(_ output: String) -> String {
        var text = output.replacingOccurrences(of: "\r\n", with: "\n")
        while text.hasSuffix("\n") { text.removeLast() }
        return text
    }
}
