import Foundation
import ShinKit

public struct MoshEndpoint: Equatable, Hashable, Sendable {
    public let host: String
    public let port: UInt16
    public let keyBase64: String

    public init(host: String, port: UInt16, keyBase64: String) {
        self.host = host
        self.port = port
        self.keyBase64 = keyBase64
    }
}

public struct MoshClientConfig: Equatable, Sendable {
    public let sendMinDelayMs: Int
    public let maxBufferedHostOps: Int
    public let ackIntervalMs: Int
    public let ackDelayMs: Int
    public let networkTimeoutMs: Int
    public let maxRetransmitCount: Int
    public let initialRtoMs: Int
    public let maxRtoMs: Int
    public let heartbeatIntervalMs: Int
    public let mtu: Int
    public let localPort: UInt16?
    public let useNetworkCrypto: Bool

    public init(
        sendMinDelayMs: Int = 8,
        maxBufferedHostOps: Int = 1024,
        ackIntervalMs: Int = 3000,
        ackDelayMs: Int = 100,
        networkTimeoutMs: Int = 30000,
        maxRetransmitCount: Int = 32,
        initialRtoMs: Int = 600,
        maxRtoMs: Int = 4000,
        heartbeatIntervalMs: Int = 3000,
        mtu: Int = 1200,
        localPort: UInt16? = nil,
        useNetworkCrypto: Bool = true
    ) {
        self.sendMinDelayMs = sendMinDelayMs
        self.maxBufferedHostOps = maxBufferedHostOps
        self.ackIntervalMs = ackIntervalMs
        self.ackDelayMs = ackDelayMs
        self.networkTimeoutMs = networkTimeoutMs
        self.maxRetransmitCount = maxRetransmitCount
        self.initialRtoMs = initialRtoMs
        self.maxRtoMs = maxRtoMs
        self.heartbeatIntervalMs = heartbeatIntervalMs
        self.mtu = mtu
        self.localPort = localPort
        self.useNetworkCrypto = useNetworkCrypto
    }

    public func normalized() -> MoshClientConfig {
        let normalizedInitialRto = max(50, initialRtoMs)
        return MoshClientConfig(
            sendMinDelayMs: max(0, sendMinDelayMs),
            maxBufferedHostOps: max(1, maxBufferedHostOps),
            ackIntervalMs: max(0, ackIntervalMs),
            ackDelayMs: max(0, ackDelayMs),
            networkTimeoutMs: max(500, networkTimeoutMs),
            maxRetransmitCount: max(1, maxRetransmitCount),
            initialRtoMs: normalizedInitialRto,
            maxRtoMs: max(normalizedInitialRto, maxRtoMs),
            heartbeatIntervalMs: max(250, heartbeatIntervalMs),
            mtu: max(128, mtu),
            localPort: localPort,
            useNetworkCrypto: useNetworkCrypto
        )
    }
}

public enum MoshSessionState: Equatable, Sendable {
    case idle
    case starting
    case running
    case stopping
    case stopped
    case failed
}

public enum MoshSessionFailureKind: Equatable, Sendable {
    case timeout
    case protocolViolation
    case authenticationFailure
    case retryLimitExceeded
    case transportFailure
}

public struct MoshSessionFailure: Error, Equatable, Sendable {
    public let kind: MoshSessionFailureKind
    public let message: String

    public init(kind: MoshSessionFailureKind, message: String) {
        self.kind = kind
        self.message = message
    }
}

public enum MoshSessionError: Error, Equatable, Sendable {
    case invalidEndpoint
    case notStarted
    case failed(MoshSessionFailure?)
}

public enum MoshClientOp: Equatable, Sendable {
    case keystroke(Data)
    case resize(cols: Int32, rows: Int32)
}

public enum MoshHostOp: Equatable, Sendable {
    case bytes(Data)
    case resize(cols: Int32, rows: Int32)
    case echoAck(UInt64)
}

public typealias MoshEndpointFactory = @Sendable (MoshEndpoint, MoshClientConfig) -> any DatagramEndpoint

private struct PendingOutboundInstruction: Sendable {
    let stateNum: UInt64
    let payload: Data
    var retryCount: Int
    var nextRetryAtMs: Int64
}

public actor MoshClientSession {
    public let endpoint: MoshEndpoint
    public let config: MoshClientConfig
    private let clock: any AppClock
    private let endpointFactory: MoshEndpointFactory
    private let compression = MoshCompressionCodec()

    private var pendingHostOps: [MoshHostOp] = []
    private var hostStreams: [UInt64: AsyncThrowingStream<MoshHostOp, any Error>.Continuation] = [:]
    private var nextStreamId: UInt64 = 0

    private var pendingOutbound: [UInt64: PendingOutboundInstruction] = [:]
    private var pendingOutboundOrder: [UInt64] = []
    private var appliedRemoteStateNums: Set<UInt64> = []

    private var engine: TransportEngine?
    private var receiveTask: Task<Void, Never>?
    private var maintenanceTask: Task<Void, Never>?

    public private(set) var state: MoshSessionState = .idle
    public private(set) var failure: MoshSessionFailure?

    private var lastSentStateNum: UInt64 = 0
    private var latestReceivedStateNum: UInt64 = 0
    private var lastInboundAtMs: Int64 = 0
    private var lastOutboundAtMs: Int64 = 0
    private var lastStateSendAtMs: Int64?
    private var ackDirtyAtMs: Int64?
    private var lastAckSentAtMs: Int64 = 0
    private var lastAckReportedNum: UInt64 = 0
    private var srttMs: Double?
    private var rttvarMs: Double?
    private var currentRtoMs: Double

    private var sendBusy = false
    private var sendWaiters: [CheckedContinuation<Void, Never>] = []
    private var maintaining = false
    public private(set) var maintenanceWakeupCount = 0
    private var maintenanceSleep: Task<Void, any Error>?
    private var wakePending = false
    private var quiesced = false

    public init(
        endpoint: MoshEndpoint,
        config: MoshClientConfig = MoshClientConfig(),
        clock: any AppClock = MoshSystemClock(),
        endpointFactory: MoshEndpointFactory? = nil
    ) {
        let normalized = config.normalized()
        self.endpoint = endpoint
        self.config = normalized
        self.clock = clock
        self.endpointFactory = endpointFactory ?? { endpoint, config in
            UdpDatagramEndpoint(
                remote: UdpRemoteAddress(host: endpoint.host, port: endpoint.port),
                bindPort: config.localPort ?? 0,
                clock: clock
            )
        }
        self.currentRtoMs = Double(normalized.initialRtoMs)
    }

    public func start() async throws {
        if state == .running || state == .starting {
            return
        }
        if state == .failed {
            throw MoshSessionError.failed(failure)
        }
        if endpoint.host.isEmpty || endpoint.port == 0 {
            throw MoshSessionError.invalidEndpoint
        }

        state = .starting
        do {
            let key = try MoshBase64Key(printable: endpoint.keyBase64).raw
            let cipher = config.useNetworkCrypto ? try MoshEncryptedDatagramCodec(key: key) : nil
            let transportEngine = TransportEngine(
                endpoint: endpointFactory(endpoint, config),
                outgoingDirection: .toServer,
                mtu: config.mtu,
                cipher: cipher,
                clock: clock
            )
            try await transportEngine.start()
            engine = transportEngine

            let now = clock.nowMs
            lastInboundAtMs = now
            lastOutboundAtMs = now
            lastAckSentAtMs = now
            lastStateSendAtMs = nil
            ackDirtyAtMs = nil
            quiesced = false
            wakePending = false
            currentRtoMs = Double(config.initialRtoMs)
            srttMs = nil
            rttvarMs = nil
            failure = nil
            state = .running

            receiveTask = Task { [weak self] in
                await self?.receiveLoop()
            }
            maintenanceTask = Task { [weak self] in
                await self?.maintenanceLoop()
            }
        } catch {
            state = .idle
            throw error
        }
    }

    public func stop() async {
        if state == .stopped {
            return
        }
        state = .stopping
        let activeMaintenance = maintenanceTask
        maintenanceTask = nil
        activeMaintenance?.cancel()

        let activeReceive = receiveTask
        receiveTask = nil
        activeReceive?.cancel()

        let activeEngine = engine
        engine = nil
        await activeEngine?.stop()

        await activeReceive?.value
        await activeMaintenance?.value

        let continuations = Array(hostStreams.values)
        hostStreams.removeAll()
        for continuation in continuations {
            continuation.finish()
        }
        state = .stopped
    }

    public func enqueue(_ op: MoshClientOp) async throws {
        await acquireSendTurn()
        defer { releaseSendTurn() }

        guard state == .running else {
            if state == .failed {
                throw MoshSessionError.failed(failure)
            }
            throw MoshSessionError.notStarted
        }

        try await applySendMinDelayIfNeeded()
        let diff = encodeUserDiff(op)
        let stateNum = lastSentStateNum &+ 1
        let instruction = TransportInstruction(
            protocolVersion: MoshWire.protocolVersion,
            oldNum: lastSentStateNum,
            newNum: stateNum,
            ackNum: latestReceivedStateNum,
            throwawayNum: computeThrowawayNum(),
            diff: diff,
            chaff: Data()
        )
        let payload = try encodeInstruction(instruction)
        try await sendPayload(payload)

        let now = clock.nowMs
        pendingOutbound[stateNum] = PendingOutboundInstruction(
            stateNum: stateNum,
            payload: payload,
            retryCount: 0,
            nextRetryAtMs: now + Int64(currentRtoClampedMs())
        )
        pendingOutboundOrder.append(stateNum)
        lastSentStateNum = stateNum
        wakeMaintenance()
    }

    public func quiesce() async {
        guard state == .running, !quiesced else { return }
        quiesced = true
        wakeMaintenance()
    }

    public func unquiesce() async {
        guard state == .running, quiesced else { return }
        let now = clock.nowMs
        lastInboundAtMs = now
        quiesced = false
        do {
            try await sendHeartbeat(now: now)
        } catch {
            if state == .running && !Task.isCancelled {
                await fail(failureFromError(error))
            }
            return
        }
        wakeMaintenance()
    }

    public func drainHostOps() -> [MoshHostOp] {
        let drained = pendingHostOps
        pendingHostOps.removeAll()
        return drained
    }

    public func hostOpStream() -> AsyncThrowingStream<MoshHostOp, any Error> {
        nextStreamId &+= 1
        let streamId = nextStreamId
        let buffered = pendingHostOps
        let currentState = state
        let currentFailure = failure

        return AsyncThrowingStream { continuation in
            for op in buffered {
                continuation.yield(op)
            }
            if currentState == .stopped {
                continuation.finish()
                return
            }
            if currentState == .failed {
                continuation.finish(throwing: currentFailure ?? MoshSessionFailure(
                    kind: .transportFailure,
                    message: "session failed"
                ))
                return
            }
            hostStreams[streamId] = continuation
            continuation.onTermination = { [weak self] _ in
                guard let self else { return }
                Task { await self.removeStream(id: streamId) }
            }
        }
    }

    private func removeStream(id: UInt64) {
        hostStreams.removeValue(forKey: id)
    }

    private func acquireSendTurn() async {
        if !sendBusy {
            sendBusy = true
            return
        }
        await withCheckedContinuation { continuation in
            sendWaiters.append(continuation)
        }
    }

    private func releaseSendTurn() {
        if !sendWaiters.isEmpty {
            let next = sendWaiters.removeFirst()
            next.resume()
        } else {
            sendBusy = false
        }
    }

    private func receiveLoop() async {
        while state == .running && !Task.isCancelled {
            let keepGoing = await runReceiveLoopIteration()
            if !keepGoing {
                return
            }
        }
    }

    private func runReceiveLoopIteration() async -> Bool {
        guard let activeEngine = engine else {
            return false
        }
        do {
            let incoming = try await activeEngine.receivePayload()
            guard state == .running else { return false }
            lastInboundAtMs = clock.nowMs
            updateRtt(incoming)
            let hostOps = try decodeHostOps(incoming)
            if !hostOps.isEmpty {
                publishHostOps(hostOps)
            }
            if !quiesced && ackDirtyAtMs != nil && latestReceivedStateNum > lastAckReportedNum {
                try await sendAckOnly(now: clock.nowMs)
            }
            if ackDirtyAtMs != nil {
                wakeMaintenance()
            }
            return true
        } catch {
            if state == .stopping || state == .stopped || Task.isCancelled {
                return false
            }
            await fail(failureFromError(error))
            return false
        }
    }

    private func maintenanceLoop() async {
        while state == .running && !Task.isCancelled {
            if !wakePending {
                await sleepUntilNextDeadline()
            }
            wakePending = false
            guard state == .running && !Task.isCancelled else { return }
            maintenanceWakeupCount += 1
            await runMaintenance()
        }
    }

    private func sleepUntilNextDeadline() async {
        let now = clock.nowMs
        var delayMs = Self.parkMs
        var toleranceMs: Int64 = 0
        if let next = nextDeadline() {
            delayMs = max(1, next.atMs - now)
            toleranceMs = next.heartbeatOnly ? min(delayMs / 10, 250) : 0
        }
        let clock = self.clock
        let sleeper = Task<Void, any Error> {
            if toleranceMs > 0, let tolerant = clock as? any MoshToleranceSleeping {
                try await tolerant.sleep(for: .milliseconds(delayMs), tolerance: .milliseconds(toleranceMs))
            } else {
                try await clock.sleep(for: .milliseconds(delayMs))
            }
        }
        maintenanceSleep = sleeper
        await withTaskCancellationHandler {
            _ = try? await sleeper.value
        } onCancel: {
            sleeper.cancel()
        }
        maintenanceSleep = nil
    }

    private static let parkMs: Int64 = 86_400_000

    private func wakeMaintenance() {
        wakePending = true
        maintenanceSleep?.cancel()
    }

    private func nextDeadline() -> (atMs: Int64, heartbeatOnly: Bool)? {
        guard !quiesced else { return nil }
        let heartbeatAt = lastOutboundAtMs + Int64(config.heartbeatIntervalMs)
        var earliest = lastInboundAtMs + Int64(config.networkTimeoutMs) + 1
        var heartbeatOnly = false
        if let retransmitAt = pendingOutbound.values.map(\.nextRetryAtMs).min(), retransmitAt < earliest {
            earliest = retransmitAt
        }
        if let ackAt = ackDueAtMs(), ackAt < earliest {
            earliest = ackAt
        }
        if heartbeatAt <= earliest {
            earliest = heartbeatAt
            heartbeatOnly = pendingOutbound.isEmpty && ackDueAtMs() == nil
        }
        return (earliest, heartbeatOnly)
    }

    private func ackDueAtMs() -> Int64? {
        let intervalAt = lastAckSentAtMs + Int64(config.ackIntervalMs)
        if let dirtyAt = ackDirtyAtMs {
            return min(dirtyAt + Int64(config.ackDelayMs), intervalAt)
        }
        return latestReceivedStateNum > lastAckReportedNum ? intervalAt : nil
    }

    private func runMaintenance() async {
        if maintaining { return }
        maintaining = true
        defer { maintaining = false }
        await maintain()
    }

    private func maintain() async {
        guard state == .running, !quiesced else { return }
        let now = clock.nowMs
        if now > lastInboundAtMs && now - lastInboundAtMs > Int64(config.networkTimeoutMs) {
            await fail(
                MoshSessionFailure(
                    kind: .timeout,
                    message: "\(config.networkTimeoutMs)ms"
                )
            )
            return
        }

        do {
            try await processRetransmitQueue(now: now)
            try await maybeSendAck(now: now)
            try await maybeSendHeartbeat(now: now)
        } catch {
            if state == .stopping || state == .stopped || Task.isCancelled {
                return
            }
            await fail(failureFromError(error))
        }
    }

    private func encodeUserDiff(_ op: MoshClientOp) -> Data {
        let instruction: UserInstruction
        switch op {
        case .keystroke(let bytes):
            instruction = .keystroke(bytes)
        case .resize(let cols, let rows):
            instruction = .resize(width: cols, height: rows)
        }
        return UserMessage(instructions: [instruction]).encoded()
    }

    private func encodeInstruction(_ instruction: TransportInstruction) throws -> Data {
        try compression.compress(instruction.encoded())
    }

    private func decodeHostOps(_ incoming: TransportReceivedPayload) throws -> [MoshHostOp] {
        if incoming.payload.isEmpty { return [] }

        var resolvedInstruction: TransportInstruction?
        if let decompressed = tryDecompress(incoming.payload) {
            if let candidate = try? TransportInstruction.decode(decompressed),
               instructionHasContent(candidate)
            {
                resolvedInstruction = candidate
            }
        }
        let instruction = try resolvedInstruction ?? TransportInstruction.decode(incoming.payload)

        if let version = instruction.protocolVersion, version != MoshWire.protocolVersion {
            throw MoshSessionFailure(
                kind: .protocolViolation,
                message: "mosh protocol mismatch: got \(version)"
            )
        }

        if let ack = instruction.ackNum {
            acknowledgePendingOutbound(ackNum: ack)
        }
        if let throwaway = instruction.throwawayNum, throwaway > 0 {
            appliedRemoteStateNums = appliedRemoteStateNums.filter { $0 >= throwaway }
        }

        if let newNum = instruction.newNum {
            if appliedRemoteStateNums.contains(newNum) { return [] }
            if let oldNum = instruction.oldNum, oldNum > latestReceivedStateNum { return [] }
            if newNum > latestReceivedStateNum {
                latestReceivedStateNum = newNum
            }
            appliedRemoteStateNums.insert(newNum)
            if appliedRemoteStateNums.count > 4096 {
                let floor = latestReceivedStateNum > 2048 ? latestReceivedStateNum - 2048 : 0
                appliedRemoteStateNums = appliedRemoteStateNums.filter { $0 >= floor }
            }
            ackDirtyAtMs = clock.nowMs
        }

        guard let diff = instruction.diff else { return [] }

        do {
            let hostMessage = try HostMessage.decode(diff)
            if hostMessage.instructions.isEmpty { return [] }
            return hostMessage.instructions.map { hostInstruction in
                switch hostInstruction {
                case .hostBytes(let bytes):
                    return .bytes(bytes)
                case .resize(let width, let height):
                    return .resize(cols: width, rows: height)
                case .echoAck(let value):
                    return .echoAck(value)
                }
            }
        } catch is ProtoLiteError {
            return [.bytes(diff)]
        }
    }

    private func tryDecompress(_ payload: Data) -> Data? {
        try? compression.decompress(payload)
    }

    private func instructionHasContent(_ instruction: TransportInstruction) -> Bool {
        instruction.protocolVersion != nil
            || instruction.oldNum != nil
            || instruction.newNum != nil
            || instruction.ackNum != nil
            || instruction.throwawayNum != nil
            || instruction.diff != nil
            || instruction.chaff != nil
    }

    private func updateRtt(_ incoming: TransportReceivedPayload) {
        guard incoming.timestampReply != 65535 else { return }
        let now16 = MoshWire.timestamp16(clock.nowMs)
        let sample = Double(MoshWire.timestampDiff(newer: now16, older: incoming.timestampReply))
        guard sample > 0 && sample < 5000 else { return }
        if let oldSrtt = srttMs {
            let alpha = 1.0 / 8.0
            let beta = 1.0 / 4.0
            let oldRttvar = rttvarMs ?? (sample / 2.0)
            let nextRttvar = ((1.0 - beta) * oldRttvar) + (beta * abs(oldSrtt - sample))
            let nextSrtt = ((1.0 - alpha) * oldSrtt) + (alpha * sample)
            rttvarMs = nextRttvar
            srttMs = nextSrtt
        } else {
            srttMs = sample
            rttvarMs = sample / 2.0
        }
        guard let srtt = srttMs, let rttvar = rttvarMs else { return }
        let candidate = srtt + max(10.0, 4.0 * rttvar)
        currentRtoMs = min(max(candidate, Double(config.initialRtoMs)), Double(config.maxRtoMs))
    }

    private func acknowledgePendingOutbound(ackNum: UInt64) {
        pendingOutbound = pendingOutbound.filter { $0.key > ackNum }
        pendingOutboundOrder.removeAll { $0 <= ackNum }
    }

    private func processRetransmitQueue(now: Int64) async throws {
        for stateNum in pendingOutboundOrder {
            guard var pending = pendingOutbound[stateNum], now >= pending.nextRetryAtMs else {
                continue
            }
            if pending.retryCount >= config.maxRetransmitCount {
                throw MoshSessionFailure(
                    kind: .retryLimitExceeded,
                    message: "state \(stateNum) retry \(pending.retryCount)"
                )
            }
            try await sendPayload(pending.payload)
            pending.retryCount += 1
            pending.nextRetryAtMs = now + Int64(currentRtoClampedMs())
            pendingOutbound[stateNum] = pending
        }
    }

    private func maybeSendAck(now: Int64) async throws {
        guard let dirtyAt = ackDirtyAtMs else {
            if now >= lastAckSentAtMs
                && now - lastAckSentAtMs >= Int64(config.ackIntervalMs)
                && latestReceivedStateNum > lastAckReportedNum
            {
                try await sendAckOnly(now: now)
            }
            return
        }
        let delayElapsed = now >= dirtyAt && now - dirtyAt >= Int64(config.ackDelayMs)
        let intervalElapsed = now >= lastAckSentAtMs && now - lastAckSentAtMs >= Int64(config.ackIntervalMs)
        if delayElapsed || intervalElapsed {
            try await sendAckOnly(now: now)
        }
    }

    private func maybeSendHeartbeat(now: Int64) async throws {
        guard now >= lastOutboundAtMs && now - lastOutboundAtMs >= Int64(config.heartbeatIntervalMs) else {
            return
        }
        try await sendHeartbeat(now: now)
    }

    private func sendHeartbeat(now: Int64) async throws {
        try await sendAckOnly(now: now)
    }

    private func sendAckOnly(now: Int64) async throws {
        let instruction = TransportInstruction(
            protocolVersion: MoshWire.protocolVersion,
            oldNum: lastSentStateNum,
            newNum: lastSentStateNum,
            ackNum: latestReceivedStateNum,
            throwawayNum: computeThrowawayNum(),
            chaff: Data()
        )
        try await sendPayload(try encodeInstruction(instruction))
        lastAckSentAtMs = now
        lastAckReportedNum = latestReceivedStateNum
        ackDirtyAtMs = nil
    }

    private func applySendMinDelayIfNeeded() async throws {
        guard config.sendMinDelayMs > 0 else { return }
        guard let previous = lastStateSendAtMs else {
            lastStateSendAtMs = clock.nowMs
            return
        }
        let now = clock.nowMs
        let elapsed = now >= previous ? now - previous : 0
        if elapsed < Int64(config.sendMinDelayMs) {
            try await clock.sleep(for: .milliseconds(Int64(config.sendMinDelayMs) - elapsed))
        }
        lastStateSendAtMs = clock.nowMs
    }

    private func sendPayload(_ payload: Data) async throws {
        guard let activeEngine = engine else {
            throw MoshSessionError.notStarted
        }
        try await activeEngine.sendPayload(payload)
        lastOutboundAtMs = clock.nowMs
    }

    private func computeThrowawayNum() -> UInt64 {
        pendingOutboundOrder.first ?? 0
    }

    private func currentRtoClampedMs() -> Int {
        min(max(Int(currentRtoMs.rounded()), config.initialRtoMs), config.maxRtoMs)
    }

    private func publishHostOps(_ hostOps: [MoshHostOp]) {
        pendingHostOps.append(contentsOf: hostOps)
        if pendingHostOps.count > config.maxBufferedHostOps {
            pendingHostOps.removeFirst(pendingHostOps.count - config.maxBufferedHostOps)
        }
        let activeStreams = Array(hostStreams.values)
        for continuation in activeStreams {
            for op in hostOps {
                continuation.yield(op)
            }
        }
    }

    private func fail(_ sessionFailure: MoshSessionFailure) async {
        if state == .failed { return }
        failure = sessionFailure
        state = .failed

        let activeMaintenance = maintenanceTask
        maintenanceTask = nil
        activeMaintenance?.cancel()

        let activeReceive = receiveTask
        receiveTask = nil
        activeReceive?.cancel()

        let activeEngine = engine
        engine = nil
        await activeEngine?.stop()

        let continuations = Array(hostStreams.values)
        hostStreams.removeAll()
        for continuation in continuations {
            continuation.finish(throwing: sessionFailure)
        }
    }

    private func failureFromError(_ error: any Error) -> MoshSessionFailure {
        if let failure = error as? MoshSessionFailure {
            return failure
        }
        if error is OCBCipherError {
            return MoshSessionFailure(kind: .authenticationFailure, message: "\(error)")
        }
        if error is ProtoLiteError || error is MoshWireError {
            return MoshSessionFailure(kind: .protocolViolation, message: "\(error)")
        }
        return MoshSessionFailure(kind: .transportFailure, message: "\(error)")
    }
}
