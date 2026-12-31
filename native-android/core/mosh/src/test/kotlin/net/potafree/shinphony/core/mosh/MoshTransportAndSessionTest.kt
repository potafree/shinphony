package net.potafree.shinphony.core.mosh

import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.jupiter.api.Assertions.assertArrayEquals
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNotEquals
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class MoshTransportAndSessionTest {

    @Test
    fun transportEstimatesRttTracksAckAndBackoffWithoutStorm() {
        val clock = VirtualMoshClock(1_000L)
        val key = MoshKey.fromRaw(ByteArray(16) { 0x33 })
        val config = MoshClientConfig(
            sendMinDelayMs = 0L,
            ackIntervalMs = 10_000L,
            ackDelayMs = 10_000L,
            networkTimeoutMs = 30_000L,
            maxRetransmitCount = 4,
            initialRtoMs = 200L,
            maxRtoMs = 1_000L,
            heartbeatIntervalMs = 10_000L,
        )
        val client = MoshTransport(MoshDirection.TO_SERVER, key, config, clock)
        val server = MoshTransport(MoshDirection.TO_CLIENT, key, config, clock)
        client.start(clock.nowMillis())
        server.start(clock.nowMillis())

        // Client sends keystroke (state 1).
        val outbound = client.sendUserOp(MoshClientOp.Keystroke("a".toByteArray()), clock.nowMillis())
        assertEquals(1, outbound.size)
        assertEquals(1, client.snapshot().pendingOutboundCount)
        val clientPacket = MoshDatagramCodec(key).decodePacket(outbound[0])

        // Before initial RTO (150ms): no retransmit yet.
        clock.advanceBy(150L)
        assertTrue(client.tick(clock.nowMillis()).outboundDatagrams.isEmpty())

        // At 200ms: first retransmit fires.
        clock.advanceBy(50L)
        val retry1 = client.tick(clock.nowMillis())
        assertEquals(1, retry1.outboundDatagrams.size)

        // Exponential backoff: 200ms later should NOT fire yet (backoff = 400ms).
        clock.advanceBy(200L)
        assertTrue(client.tick(clock.nowMillis()).outboundDatagrams.isEmpty())
        clock.advanceBy(200L)
        assertEquals(1, client.tick(clock.nowMillis()).outboundDatagrams.size)

        // Server replies echoing clientPacket.timestamp and ACKing state 1 (after 60ms RTT from initial send? Let's send fresh timestamp).
        clock.advanceBy(40L)
        val serverReplyInstruction = TransportInstruction(
            protocolVersion = MoshWire.PROTOCOL_VERSION,
            oldNum = 0L,
            newNum = 1L,
            ackNum = 1L,
            throwawayNum = 1L,
            diff = HostMessage(listOf(HostInstruction.HostBytes("ok".toByteArray()), HostInstruction.EchoAck(1L))).encoded(),
        )
        val serverDatagrams = server.sendRawPayload(
            payload = MoshCompression().compress(serverReplyInstruction.encoded()),
            nowMs = clock.nowMillis(),
            timestampReplyOverride = clientPacket.timestamp,
        )
        val rx = client.onDatagramReceived(ReceivedDatagram(serverDatagrams[0], clock.nowMillis()))
        assertNull(rx.failure)
        assertEquals(2, rx.hostOps.size)
        assertEquals(MoshHostOp.Bytes("ok".toByteArray()), rx.hostOps[0])
        assertEquals(MoshHostOp.EchoAck(1L), rx.hostOps[1])

        // Pending outbound cleared by ACK and RTT/SRTT estimated!
        val snap = client.snapshot()
        assertEquals(0, snap.pendingOutboundCount)
        assertNotNull(snap.srttMs)
        assertNotNull(snap.rttvarMs)
        assertTrue(snap.srttMs!! > 0.0)
    }

    @Test
    fun transportRejectsBadDatagramsWithoutAdvancingStateAndHandlesTimeoutAndProtocolMismatch() {
        val clock = VirtualMoshClock(0L)
        val key = MoshKey.fromRaw(ByteArray(16) { 0x55 })
        val config = MoshClientConfig(networkTimeoutMs = 600L, heartbeatIntervalMs = 5_000L)
        val transport = MoshTransport(MoshDirection.TO_SERVER, key, config, clock)
        transport.start(0L)

        // Garbage / unauthenticated datagrams must be ignored cleanly.
        val bad1 = transport.onDatagramReceived(ReceivedDatagram(byteArrayOf(0x01), 100L))
        assertNull(bad1.failure)
        assertTrue(bad1.hostOps.isEmpty())
        assertEquals(0L, transport.snapshot().expectedIncomingSequence)
        assertNull(transport.snapshot().lastReceivedAtMs)

        // Protocol mismatch triggers PROTOCOL_VIOLATION failure.
        val badVersion = TransportInstruction(protocolVersion = 99, oldNum = 0L, newNum = 1L, ackNum = 0L)
        val server = MoshTransport(MoshDirection.TO_CLIENT, key, config, clock)
        server.start(0L)
        val badVersionDatagram = server.sendRawPayload(MoshCompression().compress(badVersion.encoded()), 100L)[0]
        val mismatchRes = transport.onDatagramReceived(ReceivedDatagram(badVersionDatagram, 100L))
        assertEquals(MoshSessionFailureKind.PROTOCOL_VIOLATION, mismatchRes.failure?.kind)

        // Fresh transport times out after networkTimeoutMs with no inbound packets.
        val timeoutTransport = MoshTransport(MoshDirection.TO_SERVER, key, config, clock)
        timeoutTransport.start(0L)
        clock.advanceBy(650L)
        val timeoutRes = timeoutTransport.tick(clock.nowMillis())
        assertEquals(MoshSessionFailureKind.TIMEOUT, timeoutRes.failure?.kind)
    }

    @Test
    fun transportPrunesThrowawayStatesEnforcesRetryLimitAndMaintainsIdleHeartbeatBudget() {
        val clock = VirtualMoshClock(0L)
        val key = MoshKey.fromRaw(ByteArray(16) { 0x66 })
        val config = MoshClientConfig(
            sendMinDelayMs = 0L,
            maxRetransmitCount = 2,
            initialRtoMs = 100L,
            maxRtoMs = 400L,
            heartbeatIntervalMs = 3_000L,
            networkTimeoutMs = 30_000L,
        )
        val client = MoshTransport(MoshDirection.TO_SERVER, key, config, clock)
        val server = MoshTransport(MoshDirection.TO_CLIENT, key, config, clock)
        client.start(0L)
        server.start(0L)

        // Idle over 10 seconds produces at most 4 heartbeats (every 3000ms: at 3s, 6s, 9s = 3 heartbeats).
        var heartbeats = 0
        repeat(100) {
            clock.advanceBy(100L)
            heartbeats += client.tick(clock.nowMillis()).outboundDatagrams.size
        }
        assertTrue(heartbeats in 1..4, "Expected <=4 idle heartbeats in 10s, got $heartbeats")

        // Server sends states 1, 2, 3 then throwawayNum = 3 -> prunes old remote states 1 & 2.
        for (n in 1L..3L) {
            val ins = TransportInstruction(
                protocolVersion = MoshWire.PROTOCOL_VERSION,
                oldNum = n - 1L,
                newNum = n,
                ackNum = 0L,
                throwawayNum = if (n == 3L) 3L else 0L,
                diff = HostMessage(listOf(HostInstruction.HostBytes("s$n".toByteArray()))).encoded(),
            )
            val dg = server.sendRawPayload(MoshCompression().compress(ins.encoded()), clock.nowMillis())[0]
            assertNull(client.onDatagramReceived(ReceivedDatagram(dg, clock.nowMillis())).failure)
        }
        assertEquals(1, client.snapshot().appliedRemoteStateCount)

        // Exceeding maxRetransmitCount triggers RETRY_LIMIT_EXCEEDED.
        client.sendUserOp(MoshClientOp.Keystroke("z".toByteArray()), clock.nowMillis())
        clock.advanceBy(100L)
        assertNull(client.tick(clock.nowMillis()).failure) // retry 1
        clock.advanceBy(200L)
        assertNull(client.tick(clock.nowMillis()).failure) // retry 2
        clock.advanceBy(400L)
        val failed = client.tick(clock.nowMillis())
        assertEquals(MoshSessionFailureKind.RETRY_LIMIT_EXCEEDED, failed.failure?.kind)
    }

    @Test
    fun sessionPauseResumeAndRoamingRebindWithoutDropping() = runBlocking {
        val clock = VirtualMoshClock(0L)
        val key = MoshKey.fromRaw(ByteArray(16) { 0x42 })
        val (clientSocket, serverSocket) = InMemoryMoshUdpSocket.createLinkedPair(clock)
        serverSocket.open()

        val config = MoshClientConfig(
            sendMinDelayMs = 0L,
            ackIntervalMs = 3_000L,
            ackDelayMs = 100L,
            networkTimeoutMs = 30_000L,
            heartbeatIntervalMs = 3_000L,
        )
        val endpoint = MoshEndpoint(host = "127.0.0.1", port = 60001, key = key)
        val callbackReceived = CountDownLatch(1)
        val callbackOp = AtomicReference<MoshHostOp?>()

        val session = MoshSession(
            endpoint = endpoint,
            config = config,
            clock = clock,
            socketFactory = { _, _, _ -> clientSocket },
            ioDispatcher = Dispatchers.IO,
            onHostOutput = { op ->
                callbackOp.set(op)
                callbackReceived.countDown()
            },
        )

        assertEquals(MoshSessionState.IDLE, session.state.value)
        session.start()
        assertEquals(MoshSessionState.RUNNING, session.state.value)

        // Pause -> 120 seconds of virtual time -> ZERO packets sent and ZERO timeout!
        session.pause()
        assertEquals(MoshSessionState.PAUSED, session.state.value)
        assertNull(session.transportSnapshot().let { if (it.paused) null else 1 })
        repeat(12) {
            clock.advanceBy(10_000L)
        }
        assertTrue(serverSocket.takeSentInbox().isEmpty())
        assertEquals(MoshSessionState.PAUSED, session.state.value)

        // Resume -> immediate probe heartbeat, stays RUNNING without spurious timeout!
        session.resume()
        assertEquals(MoshSessionState.RUNNING, session.state.value)
        val resumePacket = serverSocket.receiveNext(2_000L)
        assertNotNull(resumePacket)
        val resumeDecoded = decodeInstructionFromDatagram(key, resumePacket!!.data)
        assertEquals(resumeDecoded.oldNum, resumeDecoded.newNum)

        // Network change (roaming) -> rebinds UDP socket without dropping session!
        val portBefore = clientSocket.localPort
        session.onNetworkChanged()
        assertEquals(MoshSessionState.RUNNING, session.state.value)
        assertEquals(1, clientSocket.rebindCount)
        assertNotEquals(portBefore, clientSocket.localPort)
        val roamProbe = serverSocket.receiveNext(2_000L)
        assertNotNull(roamProbe)

        // Send user input + resize after roam and verify server receives them in order.
        session.sendInput("ls\n".toByteArray())
        session.resize(cols = 120, rows = 40)
        val pkt1 = serverSocket.receiveNext(2_000L)!!
        val pkt2 = serverSocket.receiveNext(2_000L)!!
        val ins1 = decodeInstructionFromDatagram(key, pkt1.data)
        val ins2 = decodeInstructionFromDatagram(key, pkt2.data)
        assertEquals(1L, ins1.newNum)
        assertEquals(2L, ins2.newNum)
        assertEquals(UserMessage(listOf(UserInstruction.Keystroke("ls\n".toByteArray()))), UserMessage.decode(ins1.diff!!))
        assertEquals(UserMessage(listOf(UserInstruction.Resize(120, 40))), UserMessage.decode(ins2.diff!!))

        // Server sends host output -> received via both Flow and callback!
        val flowDeferred = async(start = CoroutineStart.UNDISPATCHED) {
            withTimeout(2_000L) { session.hostOps.first() }
        }
        val serverTransport = MoshTransport(MoshDirection.TO_CLIENT, key, config, clock)
        serverTransport.start(clock.nowMillis())
        val hostInstruction = TransportInstruction(
            protocolVersion = MoshWire.PROTOCOL_VERSION,
            oldNum = 0L,
            newNum = 1L,
            ackNum = 2L,
            diff = HostMessage(listOf(HostInstruction.HostBytes("hello-mosh".toByteArray()))).encoded(),
        )
        val serverWire = serverTransport.sendRawPayload(MoshCompression().compress(hostInstruction.encoded()), clock.nowMillis())[0]
        serverSocket.send(serverWire)

        assertTrue(callbackReceived.await(2, TimeUnit.SECONDS))
        assertEquals(MoshHostOp.Bytes("hello-mosh".toByteArray()), callbackOp.get())
        assertEquals(MoshHostOp.Bytes("hello-mosh".toByteArray()), flowDeferred.await())

        session.close()
        assertEquals(MoshSessionState.STOPPED, session.state.value)
        serverSocket.close()
    }

    @Test
    fun nioUdpSocketLoopbackEchoRoamingAndZeroMsCloseWakeup() {
        val left = NioUdpMoshSocket(remote = UdpRemoteAddress("127.0.0.1", 1))
        val right = NioUdpMoshSocket(remote = UdpRemoteAddress("127.0.0.1", 1))
        try {
            left.open()
            right.open()
            val leftPort = left.localPort!!
            val rightPort = right.localPort!!
            assertTrue(leftPort > 0 && rightPort > 0)

            left.setRemote(UdpRemoteAddress("127.0.0.1", rightPort))
            right.setRemote(UdpRemoteAddress("127.0.0.1", leftPort))

            // Loopback echo over real NIO DatagramChannel
            left.send(byteArrayOf(0x10, 0x20, 0x30))
            val gotRight = right.receiveNext(2_000L)
            assertNotNull(gotRight)
            assertArrayEquals(byteArrayOf(0x10, 0x20, 0x30), gotRight!!.data)

            // Rebind left socket (roaming) -> new local port, continues bidirectional traffic
            left.rebind()
            val newLeftPort = left.localPort!!
            assertTrue(newLeftPort > 0)
            right.setRemote(UdpRemoteAddress("127.0.0.1", newLeftPort))
            right.send(byteArrayOf(0x40, 0x50))
            val gotLeft = left.receiveNext(2_000L)
            assertNotNull(gotLeft)
            assertArrayEquals(byteArrayOf(0x40, 0x50), gotLeft!!.data)

            // 0ms close() wakeup while blocked in a 30-second Selector.select(30_000)!
            val enteredSelect = CountDownLatch(1)
            val exitException = AtomicReference<Throwable?>()
            val finished = CountDownLatch(1)
            val waiter = Thread {
                enteredSelect.countDown()
                try {
                    left.receiveNext(30_000L)
                } catch (t: Throwable) {
                    exitException.set(t)
                } finally {
                    finished.countDown()
                }
            }
            waiter.start()
            assertTrue(enteredSelect.await(2, TimeUnit.SECONDS))

            val startNs = System.nanoTime()
            left.close()
            assertTrue(finished.await(2, TimeUnit.SECONDS))
            val elapsedMs = (System.nanoTime() - startNs) / 1_000_000L
            assertTrue(exitException.get() is MoshSocketClosedException)
            assertTrue(elapsedMs < 200L, "Expected fast selector wakeup close (<200ms), took ${elapsedMs}ms")
        } finally {
            left.close()
            right.close()
        }
    }

    @Test
    fun nioUdpSocketIpv6LoopbackAndRealSessionRoundTrip() {
        // IPv6 loopback check (skip only if host OS disables IPv6 loopback)
        val ipv6 = NioUdpMoshSocket(remote = UdpRemoteAddress("::1", 1))
        try {
            ipv6.open()
            val port = ipv6.localPort!!
            ipv6.setRemote(UdpRemoteAddress("::1", port))
            ipv6.send(byteArrayOf(42))
            val received = ipv6.receiveNext(2_000L)
            assertNotNull(received)
            assertArrayEquals(byteArrayOf(42), received!!.data)
        } finally {
            ipv6.close()
        }

        // End-to-end MoshSession over real localhost NioUdpMoshSocket!
        val key = MoshKey.generate()
        val serverSock = NioUdpMoshSocket(remote = UdpRemoteAddress("127.0.0.1", 1))
        serverSock.open()
        val serverPort = serverSock.localPort!!

        val gotHostBytes = CountDownLatch(1)
        val observedText = AtomicReference<String>()
        val session = MoshSession(
            endpoint = MoshEndpoint("127.0.0.1", serverPort, key),
            config = MoshClientConfig(sendMinDelayMs = 0L, heartbeatIntervalMs = 5_000L),
            onHostOutput = { op ->
                if (op is MoshHostOp.Bytes) {
                    observedText.set(op.bytes.toString(Charsets.UTF_8))
                    gotHostBytes.countDown()
                }
            },
        )
        try {
            session.start()
            session.sendInput("ping".toByteArray())

            val rxFromClient = serverSock.receiveNext(2_000L)
            assertNotNull(rxFromClient)
            val decoded = decodeInstructionFromDatagram(key, rxFromClient!!.data)
            assertEquals(1L, decoded.newNum)
            assertNotNull(rxFromClient.sender)

            // Echo encrypted HostMessage back over real localhost UDP to the client's bound port!
            serverSock.setRemote(rxFromClient.sender!!)
            val serverTransport = MoshTransport(MoshDirection.TO_CLIENT, key)
            serverTransport.start()
            val reply = TransportInstruction(
                protocolVersion = MoshWire.PROTOCOL_VERSION,
                oldNum = 0L,
                newNum = 1L,
                ackNum = 1L,
                diff = HostMessage(listOf(HostInstruction.HostBytes("pong".toByteArray()))).encoded(),
            )
            serverSock.send(serverTransport.sendRawPayload(MoshCompression().compress(reply.encoded()))[0])
            assertTrue(gotHostBytes.await(2, TimeUnit.SECONDS))
            assertEquals("pong", observedText.get())

            // Verify close() terminates session cleanly in <500ms via 0ms selector.wakeup().
            val closeStartNs = System.nanoTime()
            session.close()
            val closeMs = (System.nanoTime() - closeStartNs) / 1_000_000L
            assertEquals(MoshSessionState.STOPPED, session.state.value)
            assertTrue(closeMs < 500L, "Expected fast MoshSession.close(), took ${closeMs}ms")
        } finally {
            session.close()
            serverSock.close()
            key.clear()
        }
    }

    private fun decodeInstructionFromDatagram(key: MoshKey, datagram: ByteArray): TransportInstruction {
        val packet = MoshDatagramCodec(key).decodePacket(datagram)
        val fragment = MoshFragment.decode(packet.payload)
        val decompressed = MoshCompression().decompress(fragment.contents)
        return TransportInstruction.decode(decompressed)
    }

    @Test
    fun computeThrowawayNumPreservesBaseStateOnPacketDropAndAdvancesMonotonically() {
        val clock = VirtualMoshClock(1_000L)
        val key = MoshKey.fromRaw(ByteArray(16) { 0x22 })
        val config = MoshClientConfig(
            sendMinDelayMs = 0L,
            ackIntervalMs = 10_000L,
            ackDelayMs = 100L,
            heartbeatIntervalMs = 10_000L,
            networkTimeoutMs = 30_000L,
        )
        val client = MoshTransport(MoshDirection.TO_SERVER, key, config, clock)
        val server = MoshTransport(MoshDirection.TO_CLIENT, key, config, clock)
        client.start(clock.nowMillis())
        server.start(clock.nowMillis())

        // Packet 1 (0 -> 1) is sent and dropped in flight.
        val pkt1 = client.sendUserOp(MoshClientOp.Keystroke("a".toByteArray()), clock.nowMillis())[0]
        val ins1 = decodeInstructionFromDatagram(key, pkt1)
        assertEquals(0L, ins1.oldNum)
        assertEquals(1L, ins1.newNum)
        assertEquals(0L, ins1.throwawayNum)

        // Packet 2 (1 -> 2) arrives BEFORE Packet 1: throwawayNum MUST remain 0 (not 1!).
        val pkt2 = client.sendUserOp(MoshClientOp.Keystroke("b".toByteArray()), clock.nowMillis())[0]
        val ins2 = decodeInstructionFromDatagram(key, pkt2)
        assertEquals(1L, ins2.oldNum)
        assertEquals(2L, ins2.newNum)
        assertEquals(0L, ins2.throwawayNum, "Packet 2 must keep base state 0 while 0->1 is unacked")

        // Server receives Packet 2 first (skipped since oldNum=1 > latest=0), then retransmitted Packet 1, then Packet 2.
        assertNull(server.onDatagramReceived(ReceivedDatagram(pkt2, clock.nowMillis())).failure)
        assertNull(server.onDatagramReceived(ReceivedDatagram(pkt1, clock.nowMillis())).failure)
        assertEquals(1L, server.snapshot().latestReceivedStateNum)

        // After server ACKs state 2, client's pendingOutbound empties and throwawayNum advances monotonically to 2L!
        val serverAck = TransportInstruction(
            protocolVersion = MoshWire.PROTOCOL_VERSION,
            oldNum = 0L,
            newNum = 1L,
            ackNum = 2L,
            throwawayNum = 0L,
        )
        val serverAckWire = server.sendRawPayload(MoshCompression().compress(serverAck.encoded()), clock.nowMillis())[0]
        client.onDatagramReceived(ReceivedDatagram(serverAckWire, clock.nowMillis()))
        clock.advanceBy(100L)
        val ackStep = client.tick(clock.nowMillis())
        assertTrue(ackStep.outboundDatagrams.isNotEmpty())
        val clientAckIns = decodeInstructionFromDatagram(key, ackStep.outboundDatagrams[0])
        assertEquals(2L, clientAckIns.throwawayNum, "throwawayNum must advance monotonically to lastSentStateNum after ACK")
    }

    @Test
    fun antiReplaySlidingWindowAllowsReorderingRejectsNonFinalReplayAndCoalescesAcks() {
        val clock = VirtualMoshClock(2_000L)
        val key = MoshKey.fromRaw(ByteArray(16) { 0x77 })
        val config = MoshClientConfig(
            sendMinDelayMs = 0L,
            ackDelayMs = 100L,
            ackIntervalMs = 3_000L,
            heartbeatIntervalMs = 3_000L,
            networkTimeoutMs = 30_000L,
            mtu = 140,
        )
        val client = MoshTransport(MoshDirection.TO_SERVER, key, config, clock)
        val server = MoshTransport(MoshDirection.TO_CLIENT, key, config, clock)
        client.start(clock.nowMillis())
        server.start(clock.nowMillis())

        // Build 2 small host instructions (seq 0 and seq 1) and deliver seq 1 BEFORE seq 0 (1-packet reorder).
        val h1 = TransportInstruction(
            protocolVersion = MoshWire.PROTOCOL_VERSION,
            oldNum = 0L,
            newNum = 1L,
            ackNum = 0L,
            diff = HostMessage(listOf(HostInstruction.HostBytes("first".toByteArray()))).encoded(),
        )
        val h2 = TransportInstruction(
            protocolVersion = MoshWire.PROTOCOL_VERSION,
            oldNum = 1L,
            newNum = 2L,
            ackNum = 0L,
            diff = HostMessage(listOf(HostInstruction.HostBytes("second".toByteArray()))).encoded(),
        )
        val dg0 = server.sendRawPayload(MoshCompression().compress(h1.encoded()), clock.nowMillis())[0]
        val dg1 = server.sendRawPayload(MoshCompression().compress(h2.encoded()), clock.nowMillis())[0]

        // Deliver dg1 first, then dg0 (reordered within 64-packet window).
        val rx1 = client.onDatagramReceived(ReceivedDatagram(dg1, clock.nowMillis()))
        assertNull(rx1.failure)
        val rx0 = client.onDatagramReceived(ReceivedDatagram(dg0, clock.nowMillis()))
        assertNull(rx0.failure)
        assertEquals(listOf(MoshHostOp.Bytes("first".toByteArray())), rx0.hostOps)

        // Coalesced ACKs: onDatagramReceived MUST NOT send immediate synchronous ACK when ackDelayMs == 100ms!
        assertTrue(rx0.outboundDatagrams.isEmpty(), "ACKs must coalesce over ackDelayMs (100ms), not fire 1:1")
        clock.advanceBy(50L)
        assertTrue(client.tick(clock.nowMillis()).outboundDatagrams.isEmpty())
        clock.advanceBy(50L)
        val coalesced = client.tick(clock.nowMillis())
        assertEquals(1, coalesced.outboundDatagrams.size, "Expected single coalesced ACK at 100ms")

        // Non-final fragment replay MUST be rejected immediately before fragment reassembly!
        val bigPayload = ByteArray(300) { (it * 5).toByte() }
        val bigIns = TransportInstruction(
            protocolVersion = MoshWire.PROTOCOL_VERSION,
            oldNum = 1L,
            newNum = 3L,
            ackNum = 0L,
            diff = HostMessage(listOf(HostInstruction.HostBytes(bigPayload))).encoded(),
        )
        val frags = server.sendRawPayload(MoshCompression().compress(bigIns.encoded()), clock.nowMillis())
        assertTrue(frags.size >= 2, "Expected multi-fragment payload")
        val firstFrag = frags[0]
        // First delivery of non-final fragment updates replay window immediately.
        assertNull(client.onDatagramReceived(ReceivedDatagram(firstFrag, clock.nowMillis())).failure)
        val prevRxAt = client.snapshot().lastReceivedAtMs
        clock.advanceBy(10L)
        // Replaying the exact same non-final fragment must be dropped BEFORE updating lastReceivedAtMs/assembly!
        assertNull(client.onDatagramReceived(ReceivedDatagram(firstFrag, clock.nowMillis())).failure)
        assertEquals(prevRxAt, client.snapshot().lastReceivedAtMs, "Non-final fragment replay must be rejected before assembly")
    }

    @Test
    fun sessionSurvivesTransientSendIoExceptionDuringHandover() {
        val clock = VirtualMoshClock(0L)
        val key = MoshKey.fromRaw(ByteArray(16) { 0x88.toByte() })
        val flakySocket = object : MoshUdpSocket {
            var opened = false
            var closed = false
            var failSend = true
            override val localPort: Int? get() = if (opened && !closed) 55555 else null
            override val isOpen: Boolean get() = opened && !closed
            override fun open() { opened = true }
            override fun send(data: ByteArray) {
                if (failSend) throw java.io.IOException("ENETUNREACH")
            }
            override fun receiveNext(timeoutMs: Long): ReceivedDatagram? {
                if (closed) throw MoshSocketClosedException()
                throw MoshSocketClosedException()
            }
            override fun wakeup() = Unit
            override fun rebind(bindAddress: String?, bindPort: Int) = Unit
            override fun setRemote(remote: UdpRemoteAddress) = Unit
            override fun close() { closed = true }
        }
        val session = MoshSession(
            endpoint = MoshEndpoint("127.0.0.1", 60001, key),
            clock = clock,
            socketFactory = { _, _, _ -> flakySocket },
        )
        try {
            session.start()
            // Transient send failure must NOT crash or transition MoshSession to FAILED!
            session.sendInput("offline-key".toByteArray())
            assertNotEquals(MoshSessionState.FAILED, session.state.value)
        } finally {
            session.close()
        }
    }

    @Test
    fun transportRejectsStaleBaseDiffTriggersImmediateAckAndAppliesRebasedAndFullRedraw() {
        val clock = VirtualMoshClock(5_000L)
        val key = MoshKey.fromRaw(ByteArray(16) { 0x99.toByte() })
        val config = MoshClientConfig(
            sendMinDelayMs = 0L,
            ackDelayMs = 100L,
            ackIntervalMs = 3_000L,
            heartbeatIntervalMs = 3_000L,
            networkTimeoutMs = 30_000L,
        )
        val client = MoshTransport(MoshDirection.TO_SERVER, key, config, clock)
        val server = MoshTransport(MoshDirection.TO_CLIENT, key, config, clock)
        client.start(clock.nowMillis())
        server.start(clock.nowMillis())

        fun serverFrame(oldNum: Long, newNum: Long, text: String): ReceivedDatagram {
            val ins = TransportInstruction(
                protocolVersion = MoshWire.PROTOCOL_VERSION,
                oldNum = oldNum,
                newNum = newNum,
                ackNum = 0L,
                diff = HostMessage(listOf(HostInstruction.HostBytes(text.toByteArray()))).encoded(),
            )
            val wire = server.sendRawPayload(MoshCompression().compress(ins.encoded()), clock.nowMillis())[0]
            return ReceivedDatagram(wire, clock.nowMillis())
        }

        // 1. 0 -> 1 applies cleanly (latestReceived = 1).
        val rx1 = client.onDatagramReceived(serverFrame(0L, 1L, "echo LIVE_"))
        assertNull(rx1.failure)
        assertEquals(listOf(MoshHostOp.Bytes("echo LIVE_".toByteArray())), rx1.hostOps)
        assertEquals(1L, client.snapshot().latestReceivedStateNum)

        // 2. 1 -> 2 applies cleanly (latestReceived = 2).
        clock.advanceBy(10L)
        val rx2 = client.onDatagramReceived(serverFrame(1L, 2L, "FIELD_"))
        assertNull(rx2.failure)
        assertEquals(listOf(MoshHostOp.Bytes("FIELD_".toByteArray())), rx2.hostOps)
        assertEquals(2L, client.snapshot().latestReceivedStateNum)
        assertEquals(2, client.snapshot().appliedRemoteStateCount)

        // 3. Stale-base diff 1 -> 3 (server has not yet seen ACK for 2):
        //    MUST NOT emit duplicate HostBytes, MUST NOT advance latestReceived or mark 3 applied,
        //    and MUST emit an immediate ACK-only datagram reporting ackNum = 2!
        clock.advanceBy(10L)
        val rxStale = client.onDatagramReceived(serverFrame(1L, 3L, "FIELD_TEST_OK"))
        assertNull(rxStale.failure)
        assertTrue(rxStale.hostOps.isEmpty(), "Stale-base diff 1->3 must NOT emit duplicate HostBytes")
        assertEquals(2L, client.snapshot().latestReceivedStateNum, "latestReceivedStateNum must stay 2 on stale-base diff")
        assertEquals(2, client.snapshot().appliedRemoteStateCount, "State 3 must NOT be marked applied on stale-base diff")
        assertEquals(1, rxStale.outboundDatagrams.size, "Stale-base diff must trigger immediate ACK for state 2")
        val ackIns = decodeInstructionFromDatagram(key, rxStale.outboundDatagrams[0])
        assertEquals(2L, ackIns.ackNum, "Immediate stale-base ACK must report latestReceivedStateNum = 2")
        assertNull(ackIns.diff, "Immediate stale-base ACK must be ACK-only")

        // 4. Rapid second stale-base diff 1 -> 4 within rate-limit window does NOT emit ops and does NOT flood ACKs.
        clock.advanceBy(5L)
        val rxStaleBurst = client.onDatagramReceived(serverFrame(1L, 4L, "FIELD_TEST_OK\r\n"))
        assertNull(rxStaleBurst.failure)
        assertTrue(rxStaleBurst.hostOps.isEmpty())
        assertEquals(2L, client.snapshot().latestReceivedStateNum)
        assertTrue(rxStaleBurst.outboundDatagrams.isEmpty(), "Stale-base immediate ACK must be rate-limited against bursts")

        // 5. After server rebases onto old_num = 2, 2 -> 3 applies cleanly (latestReceived = 3)!
        clock.advanceBy(20L)
        val rxRebased = client.onDatagramReceived(serverFrame(2L, 3L, "TEST_OK"))
        assertNull(rxRebased.failure)
        assertEquals(listOf(MoshHostOp.Bytes("TEST_OK".toByteArray())), rxRebased.hostOps)
        assertEquals(3L, client.snapshot().latestReceivedStateNum)

        // 6. Full redraw from initial state (old_num = 0 -> 5) still applies seamlessly!
        clock.advanceBy(10L)
        val rxRedraw = client.onDatagramReceived(serverFrame(0L, 5L, "\u001B[2Jredraw"))
        assertNull(rxRedraw.failure)
        assertEquals(listOf(MoshHostOp.Bytes("\u001B[2Jredraw".toByteArray())), rxRedraw.hostOps)
        assertEquals(5L, client.snapshot().latestReceivedStateNum)
    }
}
