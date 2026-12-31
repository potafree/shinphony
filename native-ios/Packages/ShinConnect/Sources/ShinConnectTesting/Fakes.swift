import Foundation
import ShinConnect
import ShinKit

/// A `ChainConnector` that answers from a script and keeps every plan it was given. An exhausted script answers
/// `.cancelled`.
public actor ScriptedChainConnector: ChainConnector {
    private var outcomes: [ChainOutcome]
    public private(set) var plans: [ConnectionPlan] = []

    public init(outcomes: [ChainOutcome]) {
        self.outcomes = outcomes
    }

    public func connect(_ plan: ConnectionPlan, hostKeys: any HopHostKeys, secrets: any HopSecrets) -> ChainOutcome {
        plans.append(plan)
        return outcomes.isEmpty ? .cancelled : outcomes.removeFirst()
    }
}

/// What a `FakeChainConnection` was asked to open.
public enum FakeChainCommand: Sendable, Hashable {
    case shell(ShellRequest)
    case exec(String)
    case tcpStream(host: String, port: Int)
    case sftp
}

/// A `ChainConnection` that records each request and hands out a fresh `FakeByteChannel`, or throws `failure`.
public actor FakeChainConnection: ChainConnection {
    public nonisolated let plan: ConnectionPlan
    public private(set) var commands: [FakeChainCommand] = []
    public private(set) var channels: [FakeByteChannel] = []
    public private(set) var closed = false
    private var failure: ConnectFailure?
    /// PW-D2: every liveness class the pool applied, in order, and the keepalive probes it sent.
    public private(set) var livenessApplied: [TransportLiveness] = []
    public private(set) var livenessProbes = 0
    private var answersProbes = false
    private var holdsProbes = false

    public init(plan: ConnectionPlan, failure: ConnectFailure? = nil) {
        self.plan = plan
        self.failure = failure
    }

    public func fail(with failure: ConnectFailure?) {
        self.failure = failure
    }

    /// `exec("true")` (the pool's reuse probe) answers exit 0 at once.
    public func answerProbes(_ on: Bool = true) {
        answersProbes = on
    }

    /// `probeLiveness()` never answers until cancelled.
    public func holdLivenessProbe(_ on: Bool = true) {
        holdsProbes = on
    }

    public func openShell(_ request: ShellRequest) throws -> any ByteChannel { try open(.shell(request)) }
    public func exec(_ command: String) async throws -> any ByteChannel {
        let channel = try open(.exec(command))
        if answersProbes, command == "true" { await channel.finish(exitStatus: 0) }
        return channel
    }
    public func openTCPStream(host: String, port: Int) throws -> any ByteChannel {
        try open(.tcpStream(host: host, port: port))
    }
    public func openSFTPStream() throws -> any ByteChannel { try open(.sftp) }

    public func close() {
        closed = true
    }

    private func open(_ command: FakeChainCommand) throws -> FakeByteChannel {
        commands.append(command)
        if let failure { throw failure }
        let channel = FakeByteChannel()
        channels.append(channel)
        return channel
    }
}

/// A `ByteChannel` whose far end the test drives: `send`, `sendError`, `finish`. Keeps what was written.
public actor FakeByteChannel: ByteChannel {
    public nonisolated let output: AsyncThrowingStream<Data, any Error>
    public nonisolated let errors: AsyncThrowingStream<Data, any Error>
    private let outputContinuation: AsyncThrowingStream<Data, any Error>.Continuation
    private let errorsContinuation: AsyncThrowingStream<Data, any Error>.Continuation
    public private(set) var written: [Data] = []
    public private(set) var inputClosed = false
    public private(set) var closed = false
    public private(set) var resizes: [[Int]] = []
    private var status: Int32?
    private var finished = false
    private var statusWaiters: [CheckedContinuation<Int32?, Never>] = []

    public init() {
        (output, outputContinuation) = AsyncThrowingStream.makeStream(of: Data.self, throwing: (any Error).self)
        (errors, errorsContinuation) = AsyncThrowingStream.makeStream(of: Data.self, throwing: (any Error).self)
    }

    public func send(_ data: Data) {
        outputContinuation.yield(data)
    }

    public func sendError(_ data: Data) {
        errorsContinuation.yield(data)
    }

    /// Ends `output` and reports `exitStatus`. `errors` stays open until `finishErrors`, as stderr can trail (M67).
    public func finish(exitStatus: Int32?, endErrors: Bool = true) {
        outputContinuation.finish()
        if endErrors { errorsContinuation.finish() }
        complete(exitStatus)
    }

    public func finishErrors() {
        errorsContinuation.finish()
    }

    public func write(_ data: Data) throws {
        guard !closed, !inputClosed else { throw ConnectFailure(hop: .target, stage: .channel, cause: .closed) }
        written.append(data)
    }

    public func resize(columns: Int, rows: Int) {
        resizes.append([columns, rows])
    }

    public func closeInput() {
        inputClosed = true
    }

    public func exitStatus() async -> Int32? {
        if finished { return status }
        return await withCheckedContinuation { statusWaiters.append($0) }
    }

    public func close() {
        closed = true
        outputContinuation.finish()
        errorsContinuation.finish()
        complete(nil)
    }

    private func complete(_ exitStatus: Int32?) {
        guard !finished else { return }
        finished = true
        status = exitStatus
        let waiters = statusWaiters
        statusWaiters.removeAll()
        for waiter in waiters { waiter.resume(returning: exitStatus) }
    }
}

/// A `HopHostKeys` that gives one verdict to every hop and keeps the order it was asked in.
public actor ScriptedHopHostKeys: HopHostKeys {
    private let verdicts: [HopScope: HostKeyVerdict]
    private let fallback: HostKeyVerdict
    private let algorithms: [HopScope: [String]]
    public private(set) var asked: [HopScope] = []

    public init(verdict: HostKeyVerdict, overrides: [HopScope: HostKeyVerdict] = [:],
                hostKeyAlgorithms: [HopScope: [String]] = [:]) {
        fallback = verdict
        verdicts = overrides
        algorithms = hostKeyAlgorithms
    }

    public func hostKeyAlgorithms(for hop: Hop) -> [String] {
        algorithms[hop.scope] ?? []
    }

    public func verify(_ key: PresentedHostKey, for hop: Hop) -> HostKeyVerdict {
        asked.append(hop.scope)
        return verdicts[hop.scope] ?? fallback
    }
}

/// A `HopSecrets` that answers per credential and keeps every request (hop scope and credential) in order.
public actor ScriptedHopSecrets: HopSecrets {
    private let lookups: [HopCredential: SecretLookup]
    public private(set) var requests: [Hop] = []

    public init(lookups: [HopCredential: SecretLookup]) {
        self.lookups = lookups
    }

    public func secret(for hop: Hop) -> SecretLookup {
        requests.append(hop)
        return lookups[hop.credential] ?? .failed(.passwordUnavailable)
    }
}

extension FakeChainConnection: LivenessControl {
    public func applyLiveness(_ liveness: TransportLiveness) {
        livenessApplied.append(liveness)
    }

    public func probeLiveness() async throws {
        livenessProbes += 1
        if let failure { throw failure }
        if holdsProbes { try await Task.sleep(for: .seconds(3600)) }
    }
}
