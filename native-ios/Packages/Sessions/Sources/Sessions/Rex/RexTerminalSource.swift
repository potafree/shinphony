import Foundation

/// One Rex terminal block as a `RemoteTerminalSource`: control WebSocket
/// (attach, take ownership, resize, write) plus the data WebSocket (snapshot
/// restore, then the live PTY stream). Port of the Rex branch of Dart
/// `SshService` attach. Rex answers terminal queries and owns the screen.
public final class RexTerminalSource: RemoteTerminalSource, @unchecked Sendable {
    public static let terminalWrite = "com.superlogical.terminal.write"
    public static let terminalResize = "com.superlogical.terminal.resize"

    public var onOutput: ((Data) -> Void)?
    public var onStateChange: ((SourceState) -> Void)?
    public var answersTerminalQueries: Bool { true }
    public var ownsScreen: Bool { true }

    public var state: SourceState { lock.withLock { currentState } }
    /// Why the source stopped on its own; nil after `stop()` or while running.
    public var failure: Error? { lock.withLock { storedFailure } }
    public var resolvedTarget: RexTarget? { lock.withLock { resolved } }

    private let target: RexTarget
    private let server: RexServerStatus
    private let openStream: RexStreamOpener
    private let convert: RexTerminalDecoder.Converter
    private let readyTimeout: TimeInterval
    private let delivery: DispatchQueue
    private let lock = NSLock()
    private var currentState: SourceState = .idle
    private var storedFailure: Error?
    private var resolved: RexTarget?
    private var generation = 0
    private var control: RexControl?
    private var data: RexDataStream?
    private var decoder: RexTerminalDecoder?
    private var tasks: [Task<Void, Never>] = []
    private var scope: [String: Any]?
    private var size: (columns: Int, rows: Int)
    private var pendingSize: (columns: Int, rows: Int)?
    private var resizing = false
    private var programExited = false
    private var input: AsyncStream<Data>.Continuation?

    public init(
        target: RexTarget,
        server: RexServerStatus,
        columns: Int,
        rows: Int,
        openStream: @escaping RexStreamOpener,
        convert: @escaping RexTerminalDecoder.Converter,
        readyTimeout: TimeInterval = 8,
        delivery: DispatchQueue = .main
    ) {
        self.target = target
        self.server = server
        self.openStream = openStream
        self.convert = convert
        self.readyTimeout = readyTimeout
        self.delivery = delivery
        size = (columns, rows)
    }

    public func start() {
        let gen: Int? = lock.withLock {
            guard currentState == .idle || currentState == .stopped else { return nil }
            generation += 1
            storedFailure = nil
            programExited = false
            return generation
        }
        guard let gen else { return }
        setState(.running, generation: gen)
        let inputs = AsyncStream<Data> { continuation in lock.withLock { input = continuation } }
        track(Task { [self] in await attach(gen, inputs: inputs) }, generation: gen)
    }

    public func send(_ data: Data) {
        guard !data.isEmpty else { return }
        lock.withLock { _ = input?.yield(data) }
    }

    public func resize(columns: Int, rows: Int) {
        let next = (min(max(columns, 1), 65535), min(max(rows, 1), 65535))
        let gen: Int? = lock.withLock {
            size = next
            guard scope != nil, currentState == .running else { return nil }
            pendingSize = next
            guard !resizing else { return nil }
            resizing = true
            return generation
        }
        guard let gen else { return }
        track(Task { [self] in await drainResizes(gen) }, generation: gen)
    }

    public func stop() {
        let gen: Int? = lock.withLock {
            guard currentState == .running else { return nil }
            storedFailure = nil
            return generation
        }
        guard let gen else { return }
        teardown(generation: gen, state: .stopped)
    }

    private func attach(_ gen: Int, inputs: AsyncStream<Data>) async {
        do {
            guard target.hasRoute else { throw RexFailure("invalid_target") }
            let control = try await RexControl.connect(over: openStream())
            guard keep(control, gen) else { return await control.close() }
            let server = server
            let viewTargets: ([String: Any]) throws -> [RexTarget] = {
                try RexProvider.targets(view: $0, socket: server.socket, instance: server.instance, host: server.host)
            }
            let located = target.sessionId != nil ? target : try await RexProvider.locate(
                block: target.block,
                sessions: { try await RexProvider.sessionIds(control) },
                view: { try viewTargets(try await RexProvider.readView(control, session: $0)) })
            guard let session = located.sessionId else { throw RexFailure("invalid_target") }
            let view = try await RexProvider.readView(control, session: session)
            let resolved = try RexProvider.reresolve(located, in: try viewTargets(view))
            let scope: [String: Any] = ["session_id": session, "block_id": resolved.block]
            _ = try await control.call("session.own_block", [
                "session_id": session, "block_ids": [resolved.block], "mode": "take",
            ])
            let first: (columns: Int, rows: Int)? = lock.withLock {
                guard generation == gen else { return nil }
                self.resolved = resolved
                self.scope = scope
                return size
            }
            guard let first else { return }
            try await sendResize(control, scope, first)

            let decoder = RexTerminalDecoder(onControl: { [weak self] message in
                if message["type"] as? String == "child_exited" { self?.markExited() }
            }, convert: convert)
            guard keep(decoder, gen) else { return decoder.close() }
            track(Task { [self] in await deliverOutput(decoder, gen) }, generation: gen)

            let ticket = try await control.call("data.connect", scope.merging([
                "data_ref_id": "terminal", "subprotocol": RexDataStream.subprotocol,
            ]) { a, _ in a })
            guard let ticketValue = ticket["ticket"] as? String else { throw RexFailure("invalid_ticket") }
            let data = try await RexDataStream.open(over: openStream(), ticket: ticketValue)
            guard keep(data, gen) else { return await data.close() }
            decoder.nonce = data.nonceString
            track(Task { [self] in await pump(data, into: decoder, gen) }, generation: gen)

            try await withRexDeadline(readyTimeout, timeoutError: RexFailure("timeout")) {
                try await decoder.ready()
            }
            let current = lock.withLock { size }
            resize(columns: current.columns, rows: current.rows)
            track(Task { [self] in await forwardInput(inputs, control, scope, gen) }, generation: gen)
            track(Task { [self] in
                await control.waitUntilDone()
                streamEnded(gen)
            }, generation: gen)
        } catch {
            fail(error, generation: gen)
        }
    }

    private func keep(_ control: RexControl, _ gen: Int) -> Bool {
        lock.withLock {
            guard generation == gen, currentState == .running else { return false }
            self.control = control
            return true
        }
    }

    private func keep(_ decoder: RexTerminalDecoder, _ gen: Int) -> Bool {
        lock.withLock {
            guard generation == gen, currentState == .running else { return false }
            self.decoder = decoder
            return true
        }
    }

    private func keep(_ data: RexDataStream, _ gen: Int) -> Bool {
        lock.withLock {
            guard generation == gen, currentState == .running else { return false }
            self.data = data
            return true
        }
    }

    private func markExited() {
        lock.withLock { programExited = true }
    }

    private func deliverOutput(_ decoder: RexTerminalDecoder, _ gen: Int) async {
        do {
            for try await chunk in decoder.output {
                delivery.async { [weak self] in
                    guard let self, self.lock.withLock({ self.generation == gen }) else { return }
                    self.onOutput?(chunk)
                }
            }
        } catch {
            fail(error, generation: gen)
        }
    }

    private func pump(_ data: RexDataStream, into decoder: RexTerminalDecoder, _ gen: Int) async {
        do {
            for try await bytes in data.bytes { decoder.add(bytes) }
            try? await withRexDeadline(readyTimeout, timeoutError: RexFailure("timeout")) {
                try await decoder.ready()
            }
            streamEnded(gen)
            decoder.fail(RexFailure("disconnected"))
        } catch {
            decoder.fail(error)
            fail(error, generation: gen)
        }
    }

    private func forwardInput(_ inputs: AsyncStream<Data>, _ control: RexControl, _ scope: [String: Any],
                              _ gen: Int) async {
        for await bytes in inputs {
            do {
                _ = try await control.call(Self.terminalWrite, scope.merging([
                    "args": ["data": String(decoding: bytes, as: UTF8.self)],
                ]) { a, _ in a })
            } catch {
                fail(error, generation: gen)
                return
            }
        }
    }

    private func sendResize(_ control: RexControl, _ scope: [String: Any], _ size: (columns: Int, rows: Int)) async throws {
        _ = try await control.call(Self.terminalResize, scope.merging([
            "args": ["columns": size.columns, "rows": size.rows],
        ]) { a, _ in a })
    }

    private func drainResizes(_ gen: Int) async {
        while true {
            let next: (RexControl, [String: Any], (columns: Int, rows: Int))? = lock.withLock {
                guard generation == gen, currentState == .running, let control, let scope,
                      let size = pendingSize else {
                    resizing = false
                    return nil
                }
                pendingSize = nil
                return (control, scope, size)
            }
            guard let (control, scope, size) = next else { return }
            do {
                try await sendResize(control, scope, size)
            } catch {
                lock.withLock { resizing = false }
                fail(error, generation: gen)
                return
            }
        }
    }

    private func streamEnded(_ gen: Int) {
        let exited: Bool? = lock.withLock {
            guard generation == gen, currentState == .running else { return nil }
            return programExited
        }
        guard let exited else { return }
        if exited {
            teardown(generation: gen, state: .finished)
        } else {
            fail(RexFailure("server_gone"), generation: gen)
        }
    }

    private func fail(_ error: Error, generation gen: Int) {
        let mapped: Error = error is CancellationError ? RexFailure("disconnected") : error
        let proceed: Bool = lock.withLock {
            guard generation == gen, currentState == .running else { return false }
            storedFailure = mapped
            return true
        }
        if proceed { teardown(generation: gen, state: .stopped) }
    }

    private func teardown(generation gen: Int, state final: SourceState) {
        let resources: (RexControl?, RexDataStream?, RexTerminalDecoder?, [Task<Void, Never>])? = lock.withLock {
            guard generation == gen, currentState == .running else { return nil }
            currentState = final
            input?.finish()
            input = nil
            scope = nil
            pendingSize = nil
            defer {
                control = nil
                data = nil
                decoder = nil
                tasks = []
            }
            return (control, data, decoder, tasks)
        }
        guard let (control, data, decoder, tasks) = resources else { return }
        notify(final)
        decoder?.close()
        Task {
            await data?.close()
            await control?.close()
            for task in tasks { task.cancel() }
        }
    }

    private func setState(_ state: SourceState, generation gen: Int) {
        let changed: Bool = lock.withLock {
            guard generation == gen, currentState != state else { return false }
            currentState = state
            return true
        }
        if changed { notify(state) }
    }

    private func notify(_ state: SourceState) {
        delivery.async { [weak self] in self?.onStateChange?(state) }
    }

    private func track(_ task: Task<Void, Never>, generation gen: Int) {
        let keep: Bool = lock.withLock {
            guard generation == gen, currentState == .running else { return false }
            tasks.append(task)
            return true
        }
        if !keep { task.cancel() }
    }
}
