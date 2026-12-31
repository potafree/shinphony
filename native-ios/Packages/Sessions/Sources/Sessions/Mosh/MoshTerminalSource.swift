import Foundation
import ShinMosh

/// `RemoteTerminalSource` backed by `ShinMosh.MoshClientSession`.
///
/// `mosh-server` runs its own terminal emulator and keeps the screen framebuffer
/// on the remote host, so this source reports `answersTerminalQueries == true`
/// (M96) and `ownsScreen == true` (M97).
public final class MoshTerminalSource: RemoteTerminalSource, @unchecked Sendable {
    public let endpoint: MoshEndpoint
    public let config: MoshClientConfig

    public var onOutput: ((Data) -> Void)? {
        get { lock.withLock { _onOutput } }
        set { lock.withLock { _onOutput = newValue } }
    }

    public var onStateChange: ((SourceState) -> Void)? {
        get { lock.withLock { _onStateChange } }
        set { lock.withLock { _onStateChange = newValue } }
    }

    public var onHostResize: ((Int, Int) -> Void)? {
        get { lock.withLock { _onHostResize } }
        set { lock.withLock { _onHostResize = newValue } }
    }

    public var onEchoAck: ((UInt64) -> Void)? {
        get { lock.withLock { _onEchoAck } }
        set { lock.withLock { _onEchoAck = newValue } }
    }

    public var answersTerminalQueries: Bool { true }
    public var ownsScreen: Bool { true }

    public var state: SourceState { lock.withLock { currentState } }
    public var failure: Error? { lock.withLock { storedFailure } }

    private let endpointFactory: MoshEndpointFactory?
    private let delivery: DispatchQueue
    private let lock = NSLock()

    private var _onOutput: ((Data) -> Void)?
    private var _onStateChange: ((SourceState) -> Void)?
    private var _onHostResize: ((Int, Int) -> Void)?
    private var _onEchoAck: ((UInt64) -> Void)?

    private var currentState: SourceState = .idle
    private var storedFailure: Error?
    private var generation: UInt64 = 0
    private var initialSize: (columns: Int, rows: Int)?
    private var inputContinuation: AsyncStream<MoshClientOp>.Continuation?
    private var activeSession: MoshClientSession?
    private var isForegroundVisible = true
    private var tasks: [Task<Void, Never>] = []

    public init(
        endpoint: MoshEndpoint,
        config: MoshClientConfig = MoshClientConfig(),
        initialSize: (columns: Int, rows: Int)? = nil,
        endpointFactory: MoshEndpointFactory? = nil,
        delivery: DispatchQueue = .main
    ) {
        self.endpoint = endpoint
        self.config = config
        if let initialSize {
            self.initialSize = (
                Self.clampDimension(initialSize.columns),
                Self.clampDimension(initialSize.rows)
            )
        }
        self.endpointFactory = endpointFactory
        self.delivery = delivery
    }

    public convenience init(
        bootstrap: MoshBootstrapResult,
        config: MoshClientConfig = MoshClientConfig(),
        initialSize: (columns: Int, rows: Int)? = nil,
        endpointFactory: MoshEndpointFactory? = nil,
        delivery: DispatchQueue = .main
    ) {
        self.init(
            endpoint: bootstrap.endpoint,
            config: config,
            initialSize: initialSize,
            endpointFactory: endpointFactory,
            delivery: delivery
        )
    }

    deinit {
        let (session, pendingTasks, continuation) = lock.withLock {
            let s = activeSession
            let t = tasks
            let c = inputContinuation
            activeSession = nil
            tasks = []
            inputContinuation = nil
            return (s, t, c)
        }
        continuation?.finish()
        for task in pendingTasks {
            task.cancel()
        }
        if let session {
            Task { await session.stop() }
        }
    }

    public func start() {
        var continuationBox: AsyncStream<MoshClientOp>.Continuation?
        let inputs = AsyncStream<MoshClientOp> { continuation in
            continuationBox = continuation
        }

        let startPlan: (generation: UInt64, initialSize: (Int, Int)?)? = lock.withLock {
            guard currentState == .idle || currentState == .stopped else {
                return nil
            }
            generation &+= 1
            storedFailure = nil
            currentState = .running
            inputContinuation = continuationBox
            return (generation, initialSize)
        }

        guard let startPlan else {
            continuationBox?.finish()
            return
        }

        if let size = startPlan.initialSize {
            _ = continuationBox?.yield(
                .resize(cols: Int32(size.0), rows: Int32(size.1))
            )
        }

        notifyState(.running)

        let gen = startPlan.generation
        let runner = Task<Void, Never> { [weak self] in
            await self?.runSession(generation: gen, inputs: inputs)
        }
        track(runner, generation: gen)
    }

    public func send(_ data: Data) {
        guard !data.isEmpty else { return }
        lock.withLock {
            guard currentState == .running else { return }
            _ = inputContinuation?.yield(.keystroke(data))
        }
    }

    public func resize(columns: Int, rows: Int) {
        let clampedCols = Self.clampDimension(columns)
        let clampedRows = Self.clampDimension(rows)
        lock.withLock {
            initialSize = (clampedCols, clampedRows)
            guard currentState == .running else { return }
            _ = inputContinuation?.yield(
                .resize(cols: Int32(clampedCols), rows: Int32(clampedRows))
            )
        }
    }

    public func setForegroundVisible(_ visible: Bool) {
        let session: MoshClientSession? = lock.withLock {
            guard isForegroundVisible != visible else { return nil }
            isForegroundVisible = visible
            return activeSession
        }
        guard let session else { return }
        Task { [weak self] in
            guard let self else { return }
            let desired = self.lock.withLock { self.isForegroundVisible }
            if desired {
                await session.unquiesce()
            } else {
                await session.quiesce()
            }
        }
    }

    public func stop() {
        let (session, pendingTasks) = teardown(
            nextState: .stopped,
            failure: nil,
            expectedGeneration: nil
        )
        if session != nil || !pendingTasks.isEmpty {
            Task {
                await session?.stop()
                for task in pendingTasks {
                    task.cancel()
                }
            }
        }
    }

    public func stopAndWait() async {
        let (session, pendingTasks) = teardown(
            nextState: .stopped,
            failure: nil,
            expectedGeneration: nil
        )
        for task in pendingTasks {
            task.cancel()
        }
        await session?.stop()
        for task in pendingTasks {
            await task.value
        }
    }

    private func runSession(
        generation gen: UInt64,
        inputs: AsyncStream<MoshClientOp>
    ) async {
        let session = MoshClientSession(
            endpoint: endpoint,
            config: config,
            endpointFactory: endpointFactory
        )

        let attached: Bool = lock.withLock {
            guard generation == gen, currentState == .running else { return false }
            activeSession = session
            return true
        }
        guard attached else { return }

        do {
            try await session.start()
        } catch {
            await disconnect(error, generation: gen)
            return
        }

        guard isActive(generation: gen) else {
            await session.stop()
            return
        }

        if !lock.withLock({ isForegroundVisible }) {
            await session.quiesce()
            if lock.withLock({ isForegroundVisible }) {
                await session.unquiesce()
            }
        }

        let stream = await session.hostOpStream()
        let forwarder = Task<Void, Never> { [weak self] in
            await self?.forwardInputs(inputs, to: session, generation: gen)
        }
        track(forwarder, generation: gen)

        do {
            for try await op in stream {
                guard isActive(generation: gen) else { return }
                deliverHostOp(op, generation: gen)
            }
            if isActive(generation: gen) {
                let sessionFailure = await session.failure
                await disconnect(sessionFailure, generation: gen)
            }
        } catch {
            if isActive(generation: gen) {
                await disconnect(error, generation: gen)
            }
        }
    }

    private func forwardInputs(
        _ inputs: AsyncStream<MoshClientOp>,
        to session: MoshClientSession,
        generation gen: UInt64
    ) async {
        for await op in inputs {
            guard isActive(generation: gen), !Task.isCancelled else { return }
            do {
                try await session.enqueue(op)
            } catch {
                if isActive(generation: gen) && !Task.isCancelled {
                    await disconnect(error, generation: gen)
                }
                return
            }
        }
    }

    private func deliverHostOp(_ op: MoshHostOp, generation gen: UInt64) {
        switch op {
        case .bytes(let data):
            guard !data.isEmpty else { return }
            delivery.async { [weak self] in
                guard let self, self.isActive(generation: gen) else { return }
                self.onOutput?(data)
            }
        case .resize(let cols, let rows):
            delivery.async { [weak self] in
                guard let self, self.isActive(generation: gen) else { return }
                self.onHostResize?(Int(cols), Int(rows))
            }
        case .echoAck(let value):
            delivery.async { [weak self] in
                guard let self, self.isActive(generation: gen) else { return }
                self.onEchoAck?(value)
            }
        }
    }

    private func disconnect(_ error: Error?, generation gen: UInt64) async {
        let (session, pendingTasks) = teardown(
            nextState: .disconnected,
            failure: error,
            expectedGeneration: gen
        )
        for task in pendingTasks {
            task.cancel()
        }
        await session?.stop()
    }

    private func teardown(
        nextState: SourceState,
        failure: Error?,
        expectedGeneration: UInt64?
    ) -> (MoshClientSession?, [Task<Void, Never>]) {
        let result: (MoshClientSession?, [Task<Void, Never>], Bool) = lock.withLock {
            if let expectedGeneration {
                guard generation == expectedGeneration, currentState == .running else {
                    return (nil, [], false)
                }
            } else {
                guard currentState != .stopped else {
                    return (nil, [], false)
                }
            }
            generation &+= 1
            currentState = nextState
            storedFailure = failure
            inputContinuation?.finish()
            inputContinuation = nil
            let session = activeSession
            let currentTasks = tasks
            activeSession = nil
            tasks = []
            return (session, currentTasks, true)
        }
        if result.2 {
            notifyState(nextState)
        }
        return (result.0, result.1)
    }

    private func isActive(generation gen: UInt64) -> Bool {
        lock.withLock { generation == gen && currentState == .running }
    }

    private func track(_ task: Task<Void, Never>, generation gen: UInt64) {
        let keep: Bool = lock.withLock {
            guard generation == gen, currentState == .running else { return false }
            tasks.append(task)
            return true
        }
        if !keep {
            task.cancel()
        }
    }

    private func notifyState(_ state: SourceState) {
        delivery.async { [weak self] in
            self?.onStateChange?(state)
        }
    }

    private static func clampDimension(_ value: Int) -> Int {
        min(max(value, 1), 65535)
    }
}
