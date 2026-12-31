import Foundation
import XCTest
@testable import ShinMosh

final class MoshTransportTests: XCTestCase {
    func testFL1IPv6Loopback() async throws {
        let udp = UdpDatagramEndpoint(remote: UdpRemoteAddress(host: "::1", port: 1))
        defer { Task { await udp.stop() } }

        try await udp.start()
        let rawPort = await udp.localPort
        let port = try XCTUnwrap(rawPort)
        try await udp.setRemote(UdpRemoteAddress(host: "::1", port: port))
        try await udp.send(Data([42]))

        let received = try await withTimeout(seconds: 2) {
            try await udp.receive()
        }
        XCTAssertEqual(received.data, Data([42]))
        await udp.stop()
    }

    func testFL1RejectOutOfRangeFragmentBeforeOrAfterFinal() throws {
        func part(_ n: UInt16) -> MoshFragment {
            MoshFragment(
                id: 1,
                fragmentNumber: n,
                finalFragment: n == 1,
                contents: Data([UInt8(n)])
            )
        }

        for order: [UInt16] in [[1, 2], [2, 1]] {
            var assembly = MoshFragmentAssembly()
            for n in order {
                XCTAssertFalse(assembly.add(part(n)))
            }
            XCTAssertTrue(assembly.add(part(0)))
            XCTAssertEqual(try assembly.assembled(), Data([0, 1]))
        }
    }

    func testBadDatagramsNeitherAdvanceStateNorPreventSubsequentValidPacket() async throws {
        let endpoint = InMemoryDatagramEndpoint()
        let codec = try MoshEncryptedDatagramCodec(key: Data(count: 16))
        let engine = TransportEngine(
            endpoint: endpoint,
            outgoingDirection: .toServer,
            cipher: codec
        )
        try await engine.start()

        let before = await engine.makeSnapshot()
        let receiveTask = Task { try await engine.receivePayload() }

        await endpoint.inject(TransportDatagram(data: Data(count: 1), receivedAtMs: 111))
        await endpoint.inject(TransportDatagram(data: Data(count: 32), receivedAtMs: 222))
        let malformedFragmentDatagram = try codec.encodePacket(
            MoshPacket(
                sequence: 0,
                direction: .toClient,
                timestamp: 0,
                timestampReply: 0,
                payload: Data(count: 1)
            )
        )
        await endpoint.inject(TransportDatagram(data: malformedFragmentDatagram, receivedAtMs: 333))

        try await Task.sleep(for: .milliseconds(20))
        let during = await engine.makeSnapshot()
        XCTAssertEqual(during.lastReceivedAtMs, before.lastReceivedAtMs)
        XCTAssertEqual(during.expectedIncomingSequence, before.expectedIncomingSequence)

        let validDatagram = try codec.encodePacket(
            MoshPacket(
                sequence: 0,
                direction: .toClient,
                timestamp: 7,
                timestampReply: 8,
                payload: MoshFragment(
                    id: 1,
                    fragmentNumber: 0,
                    finalFragment: true,
                    contents: Data([9])
                ).encoded()
            )
        )
        await endpoint.inject(TransportDatagram(data: validDatagram, receivedAtMs: 444))

        let received = try await withTimeout(seconds: 2) { try await receiveTask.value }
        XCTAssertEqual(received.payload, Data([9]))
        let after = await engine.makeSnapshot()
        XCTAssertEqual(after.lastReceivedAtMs, 444)
        XCTAssertEqual(after.expectedIncomingSequence, 1)
        await engine.stop()
    }

    func testLocalEndpointShutdownStillAbortsWaitingTransportReceive() async throws {
        let endpoint = InMemoryDatagramEndpoint()
        let engine = TransportEngine(
            endpoint: endpoint,
            outgoingDirection: .toServer
        )
        try await engine.start()

        let waiting = Task { () -> Error? in
            do {
                _ = try await engine.receivePayload()
                return nil
            } catch {
                return error
            }
        }
        try await Task.sleep(for: .milliseconds(10))
        await engine.stop()

        let receivedError = await waiting.value
        XCTAssertEqual(receivedError as? TransportError, .cancelled)
    }

    func testInMemoryEndpointLifecycleAndDelivery() async throws {
        let (left, right) = await InMemoryDatagramPair.makeLinked()

        do {
            _ = try await left.receive()
            XCTFail("Expected notStarted error")
        } catch {
            XCTAssertEqual(error as? TransportError, .notStarted)
        }

        try await left.start()
        try await right.start()
        do {
            try await left.start()
            XCTFail("Expected alreadyStarted error")
        } catch {
            XCTAssertEqual(error as? TransportError, .alreadyStarted)
        }

        try await left.send(Data([0x01, 0x02]))
        let datagram = try await right.receive()
        XCTAssertEqual(datagram.data, Data([0x01, 0x02]))

        let waiting = Task { () -> Error? in
            do {
                _ = try await right.receive()
                return nil
            } catch {
                return error
            }
        }
        try await Task.sleep(for: .milliseconds(10))
        await right.stop()
        let rightWaitError = await waiting.value
        XCTAssertEqual(rightWaitError as? TransportError, .cancelled)

        do {
            try await right.send(Data([0x03]))
            XCTFail("Expected notStarted error after stop")
        } catch {
            XCTAssertEqual(error as? TransportError, .notStarted)
        }
        await left.stop()
    }

    func testInMemoryEndpointSendWithoutPeerThrowsNotStarted() async throws {
        let endpoint = InMemoryDatagramEndpoint()
        try await endpoint.start()
        do {
            try await endpoint.send(Data([0xAA]))
            XCTFail("Expected notStarted error")
        } catch {
            XCTAssertEqual(error as? TransportError, .notStarted)
        }
        await endpoint.stop()
    }

    func testUdpEndpointExchangesLoopbackDatagrams() async throws {
        let left = UdpDatagramEndpoint(remote: UdpRemoteAddress(host: "127.0.0.1", port: 1))
        let right = UdpDatagramEndpoint(remote: UdpRemoteAddress(host: "127.0.0.1", port: 1))
        defer {
            Task {
                await left.stop()
                await right.stop()
            }
        }

        try await left.start()
        try await right.start()
        let rawLeftPort = await left.localPort
        let rawRightPort = await right.localPort
        let leftPort = try XCTUnwrap(rawLeftPort)
        let rightPort = try XCTUnwrap(rawRightPort)
        try await left.setRemote(UdpRemoteAddress(host: "127.0.0.1", port: rightPort))
        try await right.setRemote(UdpRemoteAddress(host: "127.0.0.1", port: leftPort))

        let rightReceive = Task { try await right.receive() }
        try await left.send(Data([0x10, 0x11, 0x12]))
        let fromLeft = try await withTimeout(seconds: 2) { try await rightReceive.value }
        XCTAssertEqual(fromLeft.data, Data([0x10, 0x11, 0x12]))

        let leftReceive = Task { try await left.receive() }
        try await right.send(Data([0x20, 0x21]))
        let fromRight = try await withTimeout(seconds: 2) { try await leftReceive.value }
        XCTAssertEqual(fromRight.data, Data([0x20, 0x21]))

        let waiting = Task { () -> Error? in
            do {
                _ = try await left.receive()
                return nil
            } catch {
                return error
            }
        }
        try await Task.sleep(for: .milliseconds(10))
        await left.stop()
        let leftWaitError = await waiting.value
        XCTAssertEqual(leftWaitError as? TransportError, .cancelled)
        await right.stop()
    }

    func testUdpEndpointReusedReceiveBufferKeepsSequentialDatagramsIntact() async throws {
        let left = UdpDatagramEndpoint(remote: UdpRemoteAddress(host: "127.0.0.1", port: 1))
        let right = UdpDatagramEndpoint(remote: UdpRemoteAddress(host: "127.0.0.1", port: 1))
        try await left.start()
        try await right.start()
        let rawRightPort = await right.localPort
        let rightPort = try XCTUnwrap(rawRightPort)
        try await left.setRemote(UdpRemoteAddress(host: "127.0.0.1", port: rightPort))

        let payloads = [
            Data(repeating: 0xAA, count: 9_000),
            Data([0x01, 0x02]),
            Data(repeating: 0xBB, count: 1_200),
            Data(),
            Data([0x7F]),
        ]
        for payload in payloads {
            try await left.send(payload)
            let received = try await withTimeout(seconds: 2) { try await right.receive() }
            XCTAssertEqual(received.data, payload)
        }
        await left.stop()
        await right.stop()
    }

    func testUdpEndpointRoamingSetRemoteAndRebind() async throws {
        let client = UdpDatagramEndpoint(remote: UdpRemoteAddress(host: "127.0.0.1", port: 1))
        let serverA = UdpDatagramEndpoint(remote: UdpRemoteAddress(host: "127.0.0.1", port: 1))
        let serverB = UdpDatagramEndpoint(remote: UdpRemoteAddress(host: "127.0.0.1", port: 1))
        defer {
            Task {
                await client.stop()
                await serverA.stop()
                await serverB.stop()
            }
        }

        try await client.start()
        try await serverA.start()
        try await serverB.start()
        let rawPortA = await serverA.localPort
        let rawPortB = await serverB.localPort
        let portA = try XCTUnwrap(rawPortA)
        let portB = try XCTUnwrap(rawPortB)

        try await client.setRemote(UdpRemoteAddress(host: "127.0.0.1", port: portA))
        let recvA = Task { try await serverA.receive() }
        try await client.send(Data([0x01]))
        let gotA = try await withTimeout(seconds: 2) { try await recvA.value }
        XCTAssertEqual(gotA.data, Data([0x01]))

        // Roam remote address to serverB and rebind client's local socket (simulating Wi-Fi -> Cellular)
        let rawOriginalLocalPort = await client.localPort
        let originalLocalPort = try XCTUnwrap(rawOriginalLocalPort)
        try await client.rebind()
        let rawReboundLocalPort = await client.localPort
        let reboundLocalPort = try XCTUnwrap(rawReboundLocalPort)
        XCTAssertNotEqual(reboundLocalPort, 0)
        try await client.setRemote(UdpRemoteAddress(host: "127.0.0.1", port: portB))
        try await serverB.setRemote(UdpRemoteAddress(host: "127.0.0.1", port: reboundLocalPort))

        let recvB = Task { try await serverB.receive() }
        try await client.send(Data([0x02]))
        let gotB = try await withTimeout(seconds: 2) { try await recvB.value }
        XCTAssertEqual(gotB.data, Data([0x02]))

        let clientRecv = Task { try await client.receive() }
        try await serverB.send(Data([0x03]))
        let gotClient = try await withTimeout(seconds: 2) { try await clientRecv.value }
        XCTAssertEqual(gotClient.data, Data([0x03]))
        XCTAssertTrue(originalLocalPort > 0)

        await client.stop()
        await serverA.stop()
        await serverB.stop()
    }

    func testTransportEngineSendsFragmentsSnapshotsFiltersAndReassembles() async throws {
        let (endpoint, sentEndpoint) = await InMemoryDatagramPair.makeLinked()
        let engine = TransportEngine(
            endpoint: endpoint,
            outgoingDirection: .toServer,
            mtu: 40
        )

        try await engine.start()
        let seq0 = await engine.reserveOutgoingSequence()
        XCTAssertEqual(seq0, 0)

        let sendPayload = Data((0..<50).map { UInt8($0) })
        try await engine.sendPayload(sendPayload, sequence: seq0)
        let sentDatagrams = await sentEndpoint.takeInbox()
        XCTAssertGreaterThan(sentDatagrams.count, 1)
        let sentPackets = try sentDatagrams.map { try MoshPacketCodec.decode($0.data) }
        for (index, packet) in sentPackets.enumerated() {
            XCTAssertEqual(packet.sequence, UInt64(index))
        }

        var snapshot = await engine.makeSnapshot()
        XCTAssertEqual(snapshot.nextOutgoingSequence, UInt64(sentDatagrams.count))
        XCTAssertEqual(snapshot.nextInstructionId, 1)
        XCTAssertNotNil(snapshot.lastSentAtMs)

        snapshot.expectedIncomingSequence = 3
        await engine.restore(snapshot)

        await endpoint.inject(
            datagramFromPacket(
                seq: 3,
                dir: .toServer,
                fragmentId: 1,
                fragmentNumber: 0,
                finalFragment: true,
                contents: Data([0xA0])
            )
        )
        await endpoint.inject(
            datagramFromPacket(
                seq: 2,
                dir: .toClient,
                fragmentId: 1,
                fragmentNumber: 0,
                finalFragment: true,
                contents: Data([0xA1])
            )
        )

        let fullPayload = Data([0x10, 0x11, 0x12, 0x13, 0x14])
        await endpoint.inject(
            datagramFromPacket(
                seq: 3,
                dir: .toClient,
                fragmentId: 7,
                fragmentNumber: 0,
                finalFragment: false,
                contents: Data(fullPayload.prefix(2))
            )
        )
        await endpoint.inject(
            datagramFromPacket(
                seq: 3,
                dir: .toClient,
                fragmentId: 7,
                fragmentNumber: 1,
                finalFragment: true,
                contents: Data(fullPayload.dropFirst(2))
            )
        )

        let received = try await engine.receivePayload()
        XCTAssertEqual(received.sequence, 3)
        XCTAssertEqual(received.direction, .toClient)
        XCTAssertEqual(received.payload, fullPayload)

        let restoredSnapshot = await engine.makeSnapshot()
        XCTAssertEqual(restoredSnapshot.expectedIncomingSequence, 4)
        XCTAssertNotNil(restoredSnapshot.lastReceivedAtMs)
        await engine.stop()
        let stillStarted = await endpoint.isStarted
        XCTAssertFalse(stillStarted)
    }

    func testTransportEngineDiscardsMalformedPlaintextDatagrams() async throws {
        let endpoint = InMemoryDatagramEndpoint()
        let engine = TransportEngine(endpoint: endpoint, outgoingDirection: .toServer)
        try await engine.start()

        await endpoint.inject(TransportDatagram(data: Data([0x01]), receivedAtMs: 0))
        await endpoint.inject(
            datagramFromPacket(
                seq: 0,
                dir: .toClient,
                fragmentId: 1,
                fragmentNumber: 0,
                finalFragment: true,
                contents: Data([42])
            )
        )

        let received = try await engine.receivePayload()
        XCTAssertEqual(received.payload, Data([42]))
        await engine.stop()
    }

    func testTransportEngineReceivesSinglePacketPayload() async throws {
        let endpoint = InMemoryDatagramEndpoint()
        let engine = TransportEngine(endpoint: endpoint, outgoingDirection: .toServer, mtu: 128)
        try await engine.start()

        let payload = Data([0x55, 0x56, 0x57])
        await endpoint.inject(
            datagramFromPacket(
                seq: 0,
                dir: .toClient,
                fragmentId: 44,
                fragmentNumber: 0,
                finalFragment: true,
                contents: payload
            )
        )

        let received = try await engine.receivePayload()
        XCTAssertEqual(received.sequence, 0)
        XCTAssertEqual(received.payload, payload)
        await engine.stop()
    }

    func testTransportEngineSupportsEncryptedDatagrams() async throws {
        let key = try moshHexToData("000102030405060708090A0B0C0D0E0F")
        let (endpoint, sentEndpoint) = await InMemoryDatagramPair.makeLinked()
        let clientEngine = TransportEngine(
            endpoint: endpoint,
            outgoingDirection: .toServer,
            mtu: 128,
            cipher: try MoshEncryptedDatagramCodec(key: key)
        )
        try await clientEngine.start()

        try await clientEngine.sendPayload(Data([0xDE, 0xAD]))
        let sentInbox = await sentEndpoint.takeInbox()
        XCTAssertEqual(sentInbox.count, 1)
        let sent = sentInbox[0].data
        XCTAssertGreaterThan(sent.count, 24)

        let serverCodec = try MoshEncryptedDatagramCodec(key: key)
        let decodedOutbound = try serverCodec.decodePacket(sent)
        XCTAssertEqual(decodedOutbound.direction, .toServer)

        let inboundPayload = Data([0xBE, 0xEF])
        let inboundPacket = MoshPacket(
            sequence: 0,
            direction: .toClient,
            timestamp: 7,
            timestampReply: 8,
            payload: MoshFragment(
                id: 9,
                fragmentNumber: 0,
                finalFragment: true,
                contents: inboundPayload
            ).encoded()
        )
        await endpoint.inject(
            TransportDatagram(data: try serverCodec.encodePacket(inboundPacket), receivedAtMs: 100)
        )

        let received = try await clientEngine.receivePayload()
        XCTAssertEqual(received.payload, inboundPayload)
        XCTAssertEqual(received.timestamp, 7)
        await clientEngine.stop()
    }

    private func datagramFromPacket(
        seq: UInt64,
        dir: MoshDirection,
        fragmentId: UInt64,
        fragmentNumber: UInt16,
        finalFragment: Bool,
        contents: Data
    ) -> TransportDatagram {
        let fragment = MoshFragment(
            id: fragmentId,
            fragmentNumber: fragmentNumber,
            finalFragment: finalFragment,
            contents: contents
        )
        let packet = MoshPacket(
            sequence: seq,
            direction: dir,
            timestamp: 1,
            timestampReply: 65535,
            payload: fragment.encoded()
        )
        return TransportDatagram(data: MoshPacketCodec.encode(packet), receivedAtMs: 1)
    }
}

enum TestTimeoutError: Error {
    case timedOut
}

func withTimeout<T: Sendable>(
    seconds: Double,
    operation: @escaping @Sendable () async throws -> T
) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask { try await operation() }
        group.addTask {
            try await Task.sleep(for: .milliseconds(Int64(seconds * 1000)))
            throw TestTimeoutError.timedOut
        }
        let result = try await group.next()!
        group.cancelAll()
        return result
    }
}
