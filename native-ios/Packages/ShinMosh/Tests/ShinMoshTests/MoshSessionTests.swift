import Foundation
import ShinKit
import ShinKitTesting
import XCTest
@testable import ShinMosh

final class MoshSessionTests: XCTestCase {
    func testFL1ConcurrentResizeAndKeyAdvanceStatesInOrder() async throws {
        let harness = try await MoshTestHarness.start()
        defer { Task { await harness.stop() } }

        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                try await harness.session.enqueue(.resize(cols: 80, rows: 24))
            }
            group.addTask {
                try await harness.session.enqueue(.keystroke(Data([97])))
            }
            try await group.waitForAll()
        }

        for n: UInt64 in 0..<2 {
            let packet = try await withTimeout(seconds: 2) {
                try await harness.serverEngine.receivePayload()
            }
            let op = try decodeTransportInstruction(packet.payload)
            XCTAssertEqual(op.oldNum, n)
            XCTAssertEqual(op.newNum, n + 1)
        }
        await harness.stop()
    }

    func testSessionContinuesNormalOutputAndInputAfterUnauthenticatedTraffic() async throws {
        let harness = try await MoshTestHarness.start()
        defer { Task { await harness.stop() } }

        try await harness.serverEndpoint.send(Data(count: 1))
        try await harness.serverEndpoint.send(Data(count: 32))
        try await harness.sendServerInstruction(
            TransportInstruction(
                protocolVersion: MoshWire.protocolVersion,
                oldNum: 0,
                newNum: 1,
                ackNum: 0,
                diff: HostMessage(instructions: [
                    .hostBytes(Data("still-connected".utf8)),
                ]).encoded(),
                chaff: Data()
            )
        )

        let output = await collectHostBytes(session: harness.session) { text in
            text.contains("still-connected")
        }
        XCTAssertTrue(output.contains("still-connected"))
        let state = await harness.session.state
        XCTAssertEqual(state, .running)

        try await harness.session.enqueue(.keystroke(Data([97])))
        var diff: Data?
        for _ in 0..<5 where diff == nil {
            let input = try await withTimeout(seconds: 2) {
                try await harness.serverEngine.receivePayload()
            }
            diff = try decodeTransportInstruction(input.payload).diff
        }
        let receivedDiff = try XCTUnwrap(diff)
        let message = try UserMessage.decode(receivedDiff)
        XCTAssertTrue(message.instructions.contains(.keystroke(Data([97]))))
        await harness.stop()
    }

    func testSessionSendsCompressedUserInstructionsOverEncryptedTransport() async throws {
        let harness = try await MoshTestHarness.start()
        defer { Task { await harness.stop() } }

        try await harness.session.enqueue(.keystroke(Data("a".utf8)))

        let payload = try await withTimeout(seconds: 2) {
            try await harness.serverEngine.receivePayload()
        }
        let instruction = try decodeTransportInstruction(payload.payload)
        XCTAssertEqual(instruction.protocolVersion, MoshWire.protocolVersion)
        XCTAssertEqual(instruction.oldNum, 0)
        XCTAssertEqual(instruction.newNum, 1)
        XCTAssertEqual(instruction.ackNum, 0)

        let diff = try XCTUnwrap(instruction.diff)
        let userMessage = try UserMessage.decode(diff)
        XCTAssertEqual(userMessage.instructions, [.keystroke(Data("a".utf8))])
        await harness.stop()
    }

    func testSessionAcceptsRapidServerStatesWithRepeatedOldNum() async throws {
        let harness = try await MoshTestHarness.start(
            config: MoshClientConfig(
                ackIntervalMs: 5000,
                ackDelayMs: 5000,
                heartbeatIntervalMs: 5000
            )
        )
        defer { Task { await harness.stop() } }

        for stateNum: UInt64 in 1...5 {
            try await harness.sendServerInstruction(
                TransportInstruction(
                    protocolVersion: MoshWire.protocolVersion,
                    oldNum: 0,
                    newNum: stateNum,
                    ackNum: 0,
                    throwawayNum: 0,
                    diff: HostMessage(instructions: [
                        .hostBytes(Data("output-\(stateNum)\n".utf8)),
                    ]).encoded(),
                    chaff: Data()
                )
            )
        }

        let output = await collectHostBytes(session: harness.session) { text in
            text.contains("output-5")
        }
        for stateNum in 1...5 {
            XCTAssertTrue(output.contains("output-\(stateNum)\n"))
        }
        await harness.stop()
    }

    func testHostOpStreamReplaysBufferedOutput() async throws {
        let harness = try await MoshTestHarness.start(
            config: MoshClientConfig(
                ackIntervalMs: 5000,
                ackDelayMs: 5000,
                heartbeatIntervalMs: 5000
            )
        )
        defer { Task { await harness.stop() } }

        try await harness.sendServerInstruction(
            TransportInstruction(
                protocolVersion: MoshWire.protocolVersion,
                oldNum: 0,
                newNum: 1,
                ackNum: 0,
                diff: HostMessage(instructions: [.hostBytes(Data("ready\r\n".utf8))]).encoded(),
                chaff: Data()
            )
        )
        try await waitFor { await !harness.session.drainHostOps().isEmpty }

        try await harness.sendServerInstruction(
            TransportInstruction(
                protocolVersion: MoshWire.protocolVersion,
                oldNum: 0,
                newNum: 2,
                ackNum: 0,
                diff: HostMessage(instructions: [.hostBytes(Data("replay\r\n".utf8))]).encoded(),
                chaff: Data()
            )
        )
        try await waitFor {
            let ops = await harness.session.drainHostOps()
            return ops.contains { op in
                if case .bytes(let data) = op {
                    return String(decoding: data, as: UTF8.self).contains("replay")
                }
                return false
            }
        }

        try await harness.sendServerInstruction(
            TransportInstruction(
                protocolVersion: MoshWire.protocolVersion,
                oldNum: 0,
                newNum: 3,
                ackNum: 0,
                diff: HostMessage(instructions: [.hostBytes(Data("buffered".utf8))]).encoded(),
                chaff: Data()
            )
        )
        try await waitFor {
            let ops = await harness.session.drainHostOps()
            return ops.contains { op in
                if case .bytes(let data) = op {
                    return String(decoding: data, as: UTF8.self).contains("buffered")
                }
                return false
            }
        }

        try await harness.sendServerInstruction(
            TransportInstruction(
                protocolVersion: MoshWire.protocolVersion,
                oldNum: 0,
                newNum: 4,
                ackNum: 0,
                diff: HostMessage(instructions: [.hostBytes(Data("streamed".utf8))]).encoded(),
                chaff: Data()
            )
        )

        let stream = await harness.session.hostOpStream()
        let firstBytes = try await withTimeout(seconds: 2) { () -> Data? in
            for try await op in stream {
                if case .bytes(let data) = op {
                    return data
                }
            }
            return nil
        }
        let text = String(decoding: try XCTUnwrap(firstBytes), as: UTF8.self)
        XCTAssertTrue(text.contains("streamed"))
        await harness.stop()
    }

    func testRetransmitsUnackedOutboundAndClearsOnServerAck() async throws {
        let clock = ManualClock()
        let harness = try await MoshTestHarness.start(
            config: MoshClientConfig(
                sendMinDelayMs: 0,
                ackIntervalMs: 10_000,
                ackDelayMs: 10_000,
                networkTimeoutMs: 30_000,
                maxRetransmitCount: 5,
                initialRtoMs: 200,
                maxRtoMs: 1000,
                heartbeatIntervalMs: 10_000
            ),
            clock: clock
        )
        defer { Task { await harness.stop() } }

        await clock.waitForSleepers(1)
        try await harness.session.enqueue(.keystroke(Data("x".utf8)))

        let initial = try await withTimeout(seconds: 2) {
            try await harness.serverEngine.receivePayload()
        }
        XCTAssertEqual(try decodeTransportInstruction(initial.payload).newNum, 1)

        // Advance past initial RTO (200ms) -> expect retransmit of state 1
        clock.advance(by: .milliseconds(250))
        let retried = try await withTimeout(seconds: 2) {
            try await harness.serverEngine.receivePayload()
        }
        let retriedInstruction = try decodeTransportInstruction(retried.payload)
        XCTAssertEqual(retriedInstruction.newNum, 1)

        // Server ACKs state 1 -> subsequent RTO advances should not retransmit
        try await harness.sendServerInstruction(
            TransportInstruction(
                protocolVersion: MoshWire.protocolVersion,
                oldNum: 0,
                newNum: 1,
                ackNum: 1,
                chaff: Data()
            )
        )
        // Consume the client's ACK-only packet for state 1
        let ackReply = try await withTimeout(seconds: 2) {
            try await harness.serverEngine.receivePayload()
        }
        XCTAssertEqual(try decodeTransportInstruction(ackReply.payload).ackNum, 1)

        await clock.waitForSleepers(1)
        clock.advance(by: .milliseconds(500))
        try await Task.sleep(for: .milliseconds(10))
        let stray = await harness.serverEndpoint.takeInbox()
        XCTAssertTrue(stray.isEmpty)
        await harness.stop()
    }

    func testSendsKeepaliveHeartbeatWhenIdle() async throws {
        let clock = ManualClock()
        let harness = try await MoshTestHarness.start(
            config: MoshClientConfig(
                sendMinDelayMs: 0,
                ackIntervalMs: 10_000,
                ackDelayMs: 10_000,
                networkTimeoutMs: 30_000,
                heartbeatIntervalMs: 500
            ),
            clock: clock
        )
        defer { Task { await harness.stop() } }

        await clock.waitForSleepers(1)
        clock.advance(by: .milliseconds(550))

        let heartbeat = try await withTimeout(seconds: 2) {
            try await harness.serverEngine.receivePayload()
        }
        let instruction = try decodeTransportInstruction(heartbeat.payload)
        XCTAssertEqual(instruction.protocolVersion, MoshWire.protocolVersion)
        XCTAssertEqual(instruction.oldNum, 0)
        XCTAssertEqual(instruction.newNum, 0)
        XCTAssertEqual(instruction.ackNum, 0)
        XCTAssertNil(instruction.diff)
        await harness.stop()
    }

    func testDecodesHostResizeAndEchoAckOps() async throws {
        let harness = try await MoshTestHarness.start()
        defer { Task { await harness.stop() } }

        try await harness.sendServerInstruction(
            TransportInstruction(
                protocolVersion: MoshWire.protocolVersion,
                oldNum: 0,
                newNum: 1,
                ackNum: 0,
                diff: HostMessage(instructions: [
                    .resize(width: 132, height: 43),
                    .echoAck(77),
                    .hostBytes(Data("ok".utf8)),
                ]).encoded(),
                chaff: Data()
            )
        )

        var received: [MoshHostOp] = []
        try await waitFor {
            let batch = await harness.session.drainHostOps()
            received.append(contentsOf: batch)
            return received.count >= 3
        }
        XCTAssertEqual(received, [
            .resize(cols: 132, rows: 43),
            .echoAck(77),
            .bytes(Data("ok".utf8)),
        ])
        await harness.stop()
    }

    func testIdle10sWakesAtMostFourTimes() async throws {
        let clock = ManualClock()
        let harness = try await MoshTestHarness.start(
            config: MoshClientConfig(sendMinDelayMs: 0),
            clock: clock
        )
        defer { Task { await harness.stop() } }

        await clock.waitForSleepers(1)
        for _ in 0..<100 {
            clock.advance(by: .milliseconds(100))
            await clock.waitForSleepers(1)
        }
        let wakeups = await harness.session.maintenanceWakeupCount
        XCTAssertLessThanOrEqual(wakeups, 4)
        await harness.stop()
    }

    func testInboundStateMidSleepWakesWithin100msForDelayedAck() async throws {
        let clock = ManualClock()
        let harness = try await MoshTestHarness.start(
            config: MoshClientConfig(sendMinDelayMs: 0),
            clock: clock
        )
        defer { Task { await harness.stop() } }
        await clock.waitForSleepers(1)

        try await harness.sendServerInstruction(
            TransportInstruction(
                protocolVersion: MoshWire.protocolVersion,
                oldNum: 0,
                newNum: 5,
                ackNum: 0,
                chaff: Data()
            )
        )
        let immediate = try await withTimeout(seconds: 2) {
            try await harness.serverEngine.receivePayload()
        }
        XCTAssertEqual(try decodeTransportInstruction(immediate.payload).ackNum, 5)

        let before = await harness.session.maintenanceWakeupCount
        try await harness.sendServerInstruction(
            TransportInstruction(
                protocolVersion: MoshWire.protocolVersion,
                oldNum: 0,
                newNum: 3,
                ackNum: 0,
                chaff: Data()
            )
        )
        try await waitFor { await harness.session.maintenanceWakeupCount > before }
        await clock.waitForSleepers(1)
        clock.advance(by: .milliseconds(100))

        let delayed = try await withTimeout(seconds: 2) {
            try await harness.serverEngine.receivePayload()
        }
        XCTAssertEqual(try decodeTransportInstruction(delayed.payload).ackNum, 5)
        await harness.stop()
    }

    func testQuiesced120sSendsZeroPacketsAndUnquiesceResumesWithoutSpuriousTimeout() async throws {
        let clock = ManualClock()
        let harness = try await MoshTestHarness.start(
            config: MoshClientConfig(sendMinDelayMs: 0),
            clock: clock
        )
        defer { Task { await harness.stop() } }
        await clock.waitForSleepers(1)

        await harness.session.quiesce()
        for _ in 0..<12 {
            clock.advance(by: .seconds(10))
            try await Task.sleep(for: .milliseconds(5))
        }
        let quietInbox = await harness.serverEndpoint.takeInbox()
        XCTAssertTrue(quietInbox.isEmpty)
        let quietState = await harness.session.state
        XCTAssertEqual(quietState, .running)

        await harness.session.unquiesce()
        let heartbeat = try await withTimeout(seconds: 2) {
            try await harness.serverEngine.receivePayload()
        }
        let instruction = try decodeTransportInstruction(heartbeat.payload)
        XCTAssertEqual(instruction.oldNum, instruction.newNum)
        XCTAssertNil(instruction.diff)

        await clock.waitForSleepers(1)
        clock.advance(by: .seconds(1))
        try await Task.sleep(for: .milliseconds(20))
        let state = await harness.session.state
        let failure = await harness.session.failure
        XCTAssertEqual(state, .running)
        XCTAssertNil(failure)
        await harness.stop()
    }

    func testFailsOnNetworkTimeoutAndProtocolVersionMismatch() async throws {
        let clock = ManualClock()
        let timeoutHarness = try await MoshTestHarness.start(
            config: MoshClientConfig(
                networkTimeoutMs: 600,
                heartbeatIntervalMs: 5000
            ),
            clock: clock
        )
        defer { Task { await timeoutHarness.stop() } }

        await clock.waitForSleepers(1)
        clock.advance(by: .milliseconds(700))
        try await waitFor {
            await timeoutHarness.session.state == .failed
        }
        let timeoutFailure = await timeoutHarness.session.failure
        XCTAssertEqual(timeoutFailure?.kind, .timeout)
        await timeoutHarness.stop()

        let mismatchHarness = try await MoshTestHarness.start()
        defer { Task { await mismatchHarness.stop() } }
        try await mismatchHarness.sendServerInstruction(
            TransportInstruction(
                protocolVersion: 99,
                oldNum: 0,
                newNum: 1,
                ackNum: 0
            )
        )
        try await waitFor {
            await mismatchHarness.session.state == .failed
        }
        let mismatchFailure = await mismatchHarness.session.failure
        XCTAssertEqual(mismatchFailure?.kind, .protocolViolation)
        await mismatchHarness.stop()
    }
}

private struct MoshTestHarness {
    let session: MoshClientSession
    let serverEngine: TransportEngine
    let serverEndpoint: InMemoryDatagramEndpoint

    static func start(
        config: MoshClientConfig = MoshClientConfig(
            sendMinDelayMs: 0,
            ackIntervalMs: 5000,
            ackDelayMs: 5000,
            heartbeatIntervalMs: 5000
        ),
        clock: any AppClock = MoshSystemClock()
    ) async throws -> MoshTestHarness {
        let (clientEndpoint, serverEndpoint) = await InMemoryDatagramPair.makeLinked(clock: clock)
        let key = Data(repeating: 0x42, count: 16)
        let endpoint = MoshEndpoint(
            host: "127.0.0.1",
            port: 60001,
            keyBase64: try MoshBase64Key(raw: key).printable
        )
        let session = MoshClientSession(
            endpoint: endpoint,
            config: config,
            clock: clock,
            endpointFactory: { _, _ in clientEndpoint }
        )
        try await session.start()

        let serverEngine = TransportEngine(
            endpoint: serverEndpoint,
            outgoingDirection: .toClient,
            cipher: try MoshEncryptedDatagramCodec(key: key),
            clock: clock
        )
        try await serverEngine.start()
        return MoshTestHarness(
            session: session,
            serverEngine: serverEngine,
            serverEndpoint: serverEndpoint
        )
    }

    func sendServerInstruction(_ instruction: TransportInstruction) async throws {
        try await serverEngine.sendPayload(
            try MoshCompressionCodec().compress(instruction.encoded())
        )
    }

    func stop() async {
        await session.stop()
        if await serverEndpoint.isStarted {
            await serverEngine.stop()
        }
    }
}

private func decodeTransportInstruction(_ payload: Data) throws -> TransportInstruction {
    try TransportInstruction.decode(try MoshCompressionCodec().decompress(payload))
}

private func collectHostBytes(
    session: MoshClientSession,
    isDone: (String) -> Bool
) async -> String {
    let deadline = ContinuousClock.now + .seconds(2)
    var text = ""
    while ContinuousClock.now < deadline {
        let ops = await session.drainHostOps()
        for op in ops {
            if case .bytes(let data) = op {
                text += String(decoding: data, as: UTF8.self)
            }
        }
        if isDone(text) {
            return text
        }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return text
}

private func waitFor(condition: () async -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(2)
    while ContinuousClock.now < deadline {
        if await condition() {
            return
        }
        try? await Task.sleep(for: .milliseconds(20))
    }
    XCTFail("condition was not met before timeout")
}
