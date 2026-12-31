import Foundation
import ShinMosh
import XCTest
@testable import Sessions

final class MoshTerminalSourceTests: XCTestCase {
    func testConformsToRemoteTerminalSourceAndForwardsOutputInputResize() async throws {
        let harness = try await LoopbackMoshServerHarness.start(
            initialSize: (columns: 100, rows: 32)
        )
        defer { Task { await harness.stop() } }

        let source: RemoteTerminalSource = harness.source
        XCTAssertTrue(source.answersTerminalQueries)
        XCTAssertTrue(source.ownsScreen)
        XCTAssertEqual(source.state, .idle)

        let collector = OutputCollector()
        harness.source.onOutput = { data in collector.appendOutput(data) }
        harness.source.onStateChange = { state in collector.appendState(state) }
        harness.source.onHostResize = { cols, rows in collector.appendHostResize((cols, rows)) }
        harness.source.onEchoAck = { ack in collector.appendEchoAck(ack) }

        source.start()
        try await waitFor { collector.states.contains(.running) }
        XCTAssertEqual(source.state, .running)

        // Initial resize should reach server automatically.
        try await waitFor {
            await harness.server.receivedResizes().contains { $0 == (100, 32) }
        }

        // Send keystrokes and subsequent resize.
        source.send(Data("hello-mosh\n".utf8))
        harness.source.resize(columns: 132, rows: 43)

        try await waitFor {
            collector.outputText.contains("hello-mosh\n")
        }
        try await waitFor {
            await harness.server.receivedResizes().contains { $0 == (132, 43) }
        }

        // Server pushes host resize and echoAck ops.
        try await harness.server.sendHostOps([
            .resize(width: 120, height: 40),
            .echoAck(42),
            .hostBytes(Data("server-push".utf8)),
        ])
        try await waitFor {
            collector.outputText.contains("server-push")
                && collector.hostResizes.contains { $0 == (120, 40) }
                && collector.echoAcks.contains(42)
        }

        await harness.stop()
    }

    func testCleanStopCancelsSessionAndSuppressesFurtherOutput() async throws {
        let harness = try await LoopbackMoshServerHarness.start()
        defer { Task { await harness.stop() } }

        let collector = OutputCollector()
        harness.source.onOutput = { data in collector.appendOutput(data) }
        harness.source.onStateChange = { state in collector.appendState(state) }

        harness.source.start()
        try await waitFor { collector.states.contains(.running) }

        harness.source.send(Data("before-stop\n".utf8))
        try await waitFor { collector.outputText.contains("before-stop\n") }

        await harness.source.stopAndWait()
        XCTAssertEqual(harness.source.state, .stopped)
        XCTAssertNil(harness.source.failure)
        try await waitFor { collector.states.last == .stopped }

        // Idempotent second stop and ignored post-stop writes.
        harness.source.stop()
        harness.source.send(Data("after-stop\n".utf8))
        harness.source.resize(columns: 90, rows: 30)

        let outputCountBefore = collector.outputText.count
        try? await harness.server.sendHostOps([.hostBytes(Data("stale-after-stop".utf8))])
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(collector.outputText.count, outputCountBefore)
        XCTAssertFalse(collector.outputText.contains("stale-after-stop"))

        await harness.stop()
    }

    func testTransitionsToDisconnectedOnSessionFailure() async throws {
        let key = Data(repeating: 0x33, count: 16)
        let keyBase64 = try MoshBase64Key(raw: key).printable
        let (clientEndpoint, serverEndpoint) = await InMemoryDatagramPair.makeLinked()
        let serverEngine = TransportEngine(
            endpoint: serverEndpoint,
            outgoingDirection: .toClient,
            cipher: try MoshEncryptedDatagramCodec(key: key)
        )
        try await serverEngine.start()
        defer { Task { await serverEngine.stop() } }

        let delivery = DispatchQueue(label: "test.mosh.disconnect")
        let source = MoshTerminalSource(
            endpoint: MoshEndpoint(host: "127.0.0.1", port: 60001, keyBase64: keyBase64),
            config: MoshClientConfig(
                sendMinDelayMs: 0,
                ackIntervalMs: 5000,
                ackDelayMs: 5000,
                networkTimeoutMs: 5000,
                heartbeatIntervalMs: 5000
            ),
            endpointFactory: { _, _ in clientEndpoint },
            delivery: delivery
        )
        let collector = OutputCollector()
        source.onStateChange = { state in collector.appendState(state) }

        source.start()
        try await waitFor { collector.states.contains(.running) }

        // Send a protocol-version mismatch instruction from the server to trigger failure.
        let badInstruction = TransportInstruction(
            protocolVersion: 99,
            oldNum: 0,
            newNum: 1,
            ackNum: 0
        )
        let compressed = try MoshCompressionCodec().compress(badInstruction.encoded())
        try await serverEngine.sendPayload(compressed)

        try await waitFor { source.state == .disconnected }
        try await waitFor { collector.states.last == .disconnected }

        let failure = try XCTUnwrap(source.failure as? MoshSessionFailure)
        XCTAssertEqual(failure.kind, .protocolViolation)

        await source.stopAndWait()
        await serverEngine.stop()

        // Invalid key at start also transitions cleanly to disconnected with failure.
        let invalidSource = MoshTerminalSource(
            endpoint: MoshEndpoint(host: "127.0.0.1", port: 60001, keyBase64: "not-valid-key"),
            delivery: delivery
        )
        let invalidCollector = OutputCollector()
        invalidSource.onStateChange = { state in invalidCollector.appendState(state) }
        invalidSource.start()
        try await waitFor { invalidSource.state == .disconnected }
        XCTAssertNotNil(invalidSource.failure)
        await invalidSource.stopAndWait()
    }

    func testBuffersPreStartResizeAndPreservesKeystrokeResizeOrder() async throws {
        let harness = try await LoopbackMoshServerHarness.start()
        defer { Task { await harness.stop() } }

        let collector = OutputCollector()
        harness.source.onOutput = { data in collector.appendOutput(data) }

        // Resize before start() is retained as initial size.
        harness.source.resize(columns: 111, rows: 37)
        harness.source.start()

        // Interleave keystrokes and resize immediately after start().
        harness.source.send(Data("first-".utf8))
        harness.source.resize(columns: 120, rows: 40)
        harness.source.send(Data("second\n".utf8))

        try await waitFor {
            collector.outputText.contains("first-second\n")
        }
        let resizes = await harness.server.receivedResizes()
        XCTAssertEqual(resizes.count, 2)
        XCTAssertEqual(resizes.first?.0, 111)
        XCTAssertEqual(resizes.first?.1, 37)
        XCTAssertEqual(resizes.last?.0, 120)
        XCTAssertEqual(resizes.last?.1, 40)

        await harness.stop()
    }

    func testSurvives30PercentPacketLossOverInMemoryLoopback() async throws {
        let clientLoss = DeterministicLossPolicy(dropPercent: 30)
        let serverLoss = DeterministicLossPolicy(dropPercent: 30)
        let harness = try await LoopbackMoshServerHarness.start(
            useRealUDP: false,
            clientLoss: clientLoss,
            serverLoss: serverLoss,
            initialSize: (columns: 80, rows: 24)
        )
        defer { Task { await harness.stop() } }

        let collector = OutputCollector()
        harness.source.onOutput = { data in collector.appendOutput(data) }
        harness.source.start()

        let markers = (1...6).map { "LOSS30_MEM_MARKER_\($0)\n" }
        for (index, marker) in markers.enumerated() {
            harness.source.send(Data(marker.utf8))
            if index == 2 {
                harness.source.resize(columns: 100, rows: 30)
            }
        }

        try await waitFor(timeoutSeconds: 6) {
            let hasMarkers = markers.allSatisfy { collector.outputText.contains($0) }
            let hasResize = await harness.server.receivedResizes().contains { $0 == (100, 30) }
            return hasMarkers && hasResize
        }

        let clientStats = clientLoss.stats
        let serverStats = serverLoss.stats
        XCTAssertGreaterThan(clientStats.dropped, 0, "expected client->server drops under 30% loss")
        XCTAssertGreaterThan(serverStats.dropped, 0, "expected server->client drops under 30% loss")
        XCTAssertEqual(harness.source.state, .running)

        await harness.stop()
    }

    func testSurvives30PercentPacketLossOverRealUDPLoopback() async throws {
        let clientLoss = DeterministicLossPolicy(dropPercent: 30)
        let serverLoss = DeterministicLossPolicy(dropPercent: 30)
        let harness = try await LoopbackMoshServerHarness.start(
            useRealUDP: true,
            clientLoss: clientLoss,
            serverLoss: serverLoss,
            initialSize: (columns: 80, rows: 24)
        )
        defer { Task { await harness.stop() } }

        let collector = OutputCollector()
        harness.source.onOutput = { data in collector.appendOutput(data) }
        harness.source.start()

        let markers = (1...5).map { "LOSS30_UDP_MARKER_\($0)\n" }
        for marker in markers {
            harness.source.send(Data(marker.utf8))
        }
        harness.source.resize(columns: 96, rows: 28)

        try await waitFor(timeoutSeconds: 6) {
            let hasMarkers = markers.allSatisfy { collector.outputText.contains($0) }
            let hasResize = await harness.server.receivedResizes().contains { $0 == (96, 28) }
            return hasMarkers && hasResize
        }

        let clientStats = clientLoss.stats
        let serverStats = serverLoss.stats
        XCTAssertGreaterThan(clientStats.dropped, 0, "expected real UDP client->server drops under 30% loss")
        XCTAssertGreaterThan(serverStats.dropped, 0, "expected real UDP server->client drops under 30% loss")
        XCTAssertEqual(harness.source.state, .running)

        await harness.source.stopAndWait()
        XCTAssertEqual(harness.source.state, .stopped)
        await harness.stop()
    }

    func testSetForegroundVisibleFalseQuiescesIdleUDPAndTrueUnquiesces() async throws {
        let clientCounter = CountingDatagramRecorder()
        let harness = try await LoopbackMoshServerHarness.start(
            clientRecorder: clientCounter,
            config: MoshClientConfig(
                sendMinDelayMs: 0,
                ackIntervalMs: 120,
                ackDelayMs: 20,
                networkTimeoutMs: 600,
                maxRetransmitCount: 40,
                initialRtoMs: 50,
                maxRtoMs: 120,
                heartbeatIntervalMs: 250
            )
        )
        defer { Task { await harness.stop() } }

        let collector = OutputCollector()
        harness.source.onOutput = { data in collector.appendOutput(data) }
        harness.source.onStateChange = { state in collector.appendState(state) }

        harness.source.start()
        try await waitFor { collector.states.contains(.running) }

        // Establish traffic so the session is running and activeSession is live.
        harness.source.send(Data("ping\n".utf8))
        try await waitFor { collector.outputText.contains("ping\n") }

        // Hide the tab: MoshClientSession should quiesce and emit zero idle UDP packets
        // across multiple heartbeat intervals and beyond networkTimeoutMs.
        harness.source.setForegroundVisible(false)
        try await Task.sleep(for: .milliseconds(80))
        let sentAtQuiesce = clientCounter.sentCount
        try await Task.sleep(for: .milliseconds(700))

        XCTAssertEqual(
            clientCounter.sentCount,
            sentAtQuiesce,
            "expected zero idle UDP packets while hidden/quiesced"
        )
        XCTAssertEqual(harness.source.state, .running)
        XCTAssertNil(harness.source.failure)

        // Show the tab again: unquiesce() should immediately send a heartbeat and resume I/O.
        harness.source.setForegroundVisible(true)
        try await waitFor(timeoutSeconds: 2) {
            clientCounter.sentCount > sentAtQuiesce
        }

        harness.source.send(Data("after-unquiesce\n".utf8))
        try await waitFor { collector.outputText.contains("after-unquiesce\n") }
        XCTAssertEqual(harness.source.state, .running)

        await harness.stop()
    }

    func testSetForegroundVisibleFalseBeforeStartQuiescesOnStart() async throws {
        let clientCounter = CountingDatagramRecorder()
        let harness = try await LoopbackMoshServerHarness.start(
            clientRecorder: clientCounter,
            config: MoshClientConfig(
                sendMinDelayMs: 0,
                ackIntervalMs: 120,
                ackDelayMs: 20,
                networkTimeoutMs: 600,
                maxRetransmitCount: 40,
                initialRtoMs: 50,
                maxRtoMs: 120,
                heartbeatIntervalMs: 250
            )
        )
        defer { Task { await harness.stop() } }

        let collector = OutputCollector()
        harness.source.onOutput = { data in collector.appendOutput(data) }
        harness.source.onStateChange = { state in collector.appendState(state) }

        harness.source.setForegroundVisible(false)
        harness.source.start()
        try await waitFor { collector.states.contains(.running) }

        try await Task.sleep(for: .milliseconds(700))
        XCTAssertEqual(
            clientCounter.sentCount,
            0,
            "expected source hidden before start() to quiesce immediately after session.start()"
        )
        XCTAssertEqual(harness.source.state, .running)
        XCTAssertNil(harness.source.failure)

        harness.source.setForegroundVisible(true)
        try await waitFor(timeoutSeconds: 2) {
            clientCounter.sentCount > 0
        }

        harness.source.send(Data("woke\n".utf8))
        try await waitFor { collector.outputText.contains("woke\n") }

        await harness.stop()
    }
}

private final class OutputCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var _output = Data()
    private var _states: [SourceState] = []
    private var _hostResizes: [(Int, Int)] = []
    private var _echoAcks: [UInt64] = []

    func appendOutput(_ data: Data) { lock.withLock { _output.append(data) } }
    func appendState(_ state: SourceState) { lock.withLock { _states.append(state) } }
    func appendHostResize(_ size: (Int, Int)) { lock.withLock { _hostResizes.append(size) } }
    func appendEchoAck(_ ack: UInt64) { lock.withLock { _echoAcks.append(ack) } }

    var outputText: String { lock.withLock { String(decoding: _output, as: UTF8.self) } }
    var states: [SourceState] { lock.withLock { _states } }
    var hostResizes: [(Int, Int)] { lock.withLock { _hostResizes } }
    var echoAcks: [UInt64] { lock.withLock { _echoAcks } }
}

private final class DeterministicLossPolicy: @unchecked Sendable {
    private let lock = NSLock()
    private let dropPercent: Int
    private var totalCount = 0
    private var droppedCount = 0

    init(dropPercent: Int) {
        self.dropPercent = dropPercent
    }

    func shouldDrop() -> Bool {
        lock.withLock {
            let slot = totalCount % 10
            totalCount += 1
            let drop = (slot * 10) < dropPercent
            if drop { droppedCount += 1 }
            return drop
        }
    }

    var stats: (total: Int, dropped: Int) {
        lock.withLock { (totalCount, droppedCount) }
    }
}

private final class CountingDatagramRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func recordSend() {
        lock.withLock { count += 1 }
    }

    var sentCount: Int {
        lock.withLock { count }
    }
}

private actor LossyDatagramEndpoint: DatagramEndpoint {
    private let inner: any DatagramEndpoint
    private let sendLoss: DeterministicLossPolicy?
    private let recorder: CountingDatagramRecorder?

    init(
        inner: any DatagramEndpoint,
        sendLoss: DeterministicLossPolicy?,
        recorder: CountingDatagramRecorder? = nil
    ) {
        self.inner = inner
        self.sendLoss = sendLoss
        self.recorder = recorder
    }

    func start() async throws {
        try await inner.start()
    }

    func stop() async {
        await inner.stop()
    }

    func send(_ data: Data) async throws {
        recorder?.recordSend()
        if let sendLoss, sendLoss.shouldDrop() {
            return
        }
        try await inner.send(data)
    }

    func receive() async throws -> TransportDatagram {
        try await inner.receive()
    }
}

private actor FakeMoshEchoServer {
    private let engine: TransportEngine
    private let compression = MoshCompressionCodec()
    private var receiveTask: Task<Void, Never>?
    private var retransmitTask: Task<Void, Never>?
    private var running = false

    private var appliedClientStates: Set<UInt64> = []
    private var latestClientStateNum: UInt64 = 0
    private var serverStateNum: UInt64 = 0
    private var clientAckedServerStateNum: UInt64 = 0
    private var pendingServerStates: [(stateNum: UInt64, payload: Data)] = []
    private var resizes: [(Int, Int)] = []

    init(engine: TransportEngine) {
        self.engine = engine
    }

    func start() async throws {
        try await engine.start()
        running = true
        receiveTask = Task { [weak self] in
            await self?.receiveLoop()
        }
        retransmitTask = Task { [weak self] in
            await self?.retransmitLoop()
        }
    }

    func stop() async {
        running = false
        receiveTask?.cancel()
        retransmitTask?.cancel()
        receiveTask = nil
        retransmitTask = nil
        await engine.stop()
    }

    func receivedResizes() -> [(Int, Int)] {
        resizes
    }

    func sendHostOps(_ instructions: [HostInstruction]) async throws {
        let oldNum = serverStateNum
        serverStateNum &+= 1
        let instruction = TransportInstruction(
            protocolVersion: MoshWire.protocolVersion,
            oldNum: oldNum,
            newNum: serverStateNum,
            ackNum: latestClientStateNum,
            throwawayNum: clientAckedServerStateNum,
            diff: HostMessage(instructions: instructions).encoded(),
            chaff: Data()
        )
        let compressed = try compression.compress(instruction.encoded())
        pendingServerStates.append((stateNum: serverStateNum, payload: compressed))
        try await engine.sendPayload(compressed)
    }

    private func receiveLoop() async {
        while running && !Task.isCancelled {
            do {
                let incoming = try await engine.receivePayload()
                let decompressed = try compression.decompress(incoming.payload)
                let instruction = try TransportInstruction.decode(decompressed)

                if let ack = instruction.ackNum, ack > clientAckedServerStateNum {
                    clientAckedServerStateNum = ack
                    pendingServerStates.removeAll { $0.stateNum <= ack }
                }

                if let newNum = instruction.newNum, newNum > 0 {
                    if !appliedClientStates.contains(newNum) {
                        if let oldNum = instruction.oldNum, oldNum > latestClientStateNum {
                            try await sendAckOnly()
                            continue
                        }
                        appliedClientStates.insert(newNum)
                        if newNum > latestClientStateNum {
                            latestClientStateNum = newNum
                        }
                        if let diff = instruction.diff,
                           let userMessage = try? UserMessage.decode(diff)
                        {
                            var echoedBytes = Data()
                            for op in userMessage.instructions {
                                switch op {
                                case .keystroke(let data):
                                    echoedBytes.append(data)
                                case .resize(let width, let height):
                                    resizes.append((Int(width), Int(height)))
                                }
                            }
                            if !echoedBytes.isEmpty {
                                try await sendHostOps([.hostBytes(echoedBytes)])
                            } else {
                                try await sendAckOnly()
                            }
                        } else {
                            try await sendAckOnly()
                        }
                    } else {
                        try await sendAckOnly()
                    }
                }
            } catch {
                if !running || Task.isCancelled { return }
            }
        }
    }

    private func retransmitLoop() async {
        while running && !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(50))
            guard running && !Task.isCancelled else { return }
            for entry in pendingServerStates {
                try? await engine.sendPayload(entry.payload)
            }
        }
    }

    private func sendAckOnly() async throws {
        let instruction = TransportInstruction(
            protocolVersion: MoshWire.protocolVersion,
            oldNum: serverStateNum,
            newNum: serverStateNum,
            ackNum: latestClientStateNum,
            throwawayNum: clientAckedServerStateNum,
            chaff: Data()
        )
        let compressed = try compression.compress(instruction.encoded())
        try await engine.sendPayload(compressed)
    }
}

private struct LoopbackMoshServerHarness {
    let source: MoshTerminalSource
    let server: FakeMoshEchoServer

    static func start(
        useRealUDP: Bool = false,
        clientLoss: DeterministicLossPolicy? = nil,
        serverLoss: DeterministicLossPolicy? = nil,
        clientRecorder: CountingDatagramRecorder? = nil,
        config customConfig: MoshClientConfig? = nil,
        initialSize: (columns: Int, rows: Int)? = nil
    ) async throws -> LoopbackMoshServerHarness {
        let key = Data((0..<16).map { UInt8($0 + 1) })
        let keyBase64 = try MoshBase64Key(raw: key).printable
        let clientCipher = try MoshEncryptedDatagramCodec(key: key)
        _ = clientCipher

        let clientEndpoint: any DatagramEndpoint
        let serverEndpoint: any DatagramEndpoint
        let remotePort: UInt16

        if useRealUDP {
            // Bind both endpoints on 127.0.0.1 ephemeral ports and cross-connect their remotes.
            let rawServer = UdpDatagramEndpoint(
                remote: UdpRemoteAddress(host: "127.0.0.1", port: 9),
                bindAddress: "127.0.0.1",
                bindPort: 0
            )
            try await rawServer.start()
            let boundServerPort = await rawServer.localPort
            let serverPort = try XCTUnwrap(boundServerPort)

            let rawClient = UdpDatagramEndpoint(
                remote: UdpRemoteAddress(host: "127.0.0.1", port: serverPort),
                bindAddress: "127.0.0.1",
                bindPort: 0
            )
            try await rawClient.start()
            let boundClientPort = await rawClient.localPort
            let clientPort = try XCTUnwrap(boundClientPort)
            try await rawServer.setRemote(UdpRemoteAddress(host: "127.0.0.1", port: clientPort))

            clientEndpoint = PreStartedDatagramEndpoint(
                inner: LossyDatagramEndpoint(inner: rawClient, sendLoss: clientLoss, recorder: clientRecorder)
            )
            serverEndpoint = PreStartedDatagramEndpoint(
                inner: LossyDatagramEndpoint(inner: rawServer, sendLoss: serverLoss)
            )
            remotePort = serverPort
        } else {
            let (rawClient, rawServer) = await InMemoryDatagramPair.makeLinked()
            clientEndpoint = LossyDatagramEndpoint(inner: rawClient, sendLoss: clientLoss, recorder: clientRecorder)
            serverEndpoint = LossyDatagramEndpoint(inner: rawServer, sendLoss: serverLoss)
            remotePort = 60001
        }

        let serverEngine = TransportEngine(
            endpoint: serverEndpoint,
            outgoingDirection: .toClient,
            cipher: try MoshEncryptedDatagramCodec(key: key)
        )
        let server = FakeMoshEchoServer(engine: serverEngine)
        try await server.start()

        let config = customConfig ?? MoshClientConfig(
            sendMinDelayMs: 0,
            ackIntervalMs: 120,
            ackDelayMs: 20,
            networkTimeoutMs: 6000,
            maxRetransmitCount: 40,
            initialRtoMs: 50,
            maxRtoMs: 120,
            heartbeatIntervalMs: 300
        )
        let delivery = DispatchQueue(label: "test.mosh.delivery.\(UUID().uuidString)")
        let source = MoshTerminalSource(
            endpoint: MoshEndpoint(host: "127.0.0.1", port: remotePort, keyBase64: keyBase64),
            config: config,
            initialSize: initialSize,
            endpointFactory: { _, _ in clientEndpoint },
            delivery: delivery
        )
        return LoopbackMoshServerHarness(source: source, server: server)
    }

    func stop() async {
        await source.stopAndWait()
        await server.stop()
    }
}

private actor PreStartedDatagramEndpoint: DatagramEndpoint {
    private let inner: any DatagramEndpoint

    init(inner: any DatagramEndpoint) {
        self.inner = inner
    }

    func start() async throws {}

    func stop() async {
        await inner.stop()
    }

    func send(_ data: Data) async throws {
        try await inner.send(data)
    }

    func receive() async throws -> TransportDatagram {
        try await inner.receive()
    }
}

private func waitFor(
    timeoutSeconds: TimeInterval = 3,
    condition: () async -> Bool
) async throws {
    let deadline = ContinuousClock.now + .milliseconds(Int64(timeoutSeconds * 1000))
    while ContinuousClock.now < deadline {
        if await condition() {
            return
        }
        try? await Task.sleep(for: .milliseconds(20))
    }
    XCTFail("condition was not met before \(timeoutSeconds)s timeout")
}
