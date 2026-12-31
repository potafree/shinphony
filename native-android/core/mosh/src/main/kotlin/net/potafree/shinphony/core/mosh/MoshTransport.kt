package net.potafree.shinphony.core.mosh

import kotlin.math.abs
import kotlin.math.roundToLong

data class MoshClientConfig(
    val sendMinDelayMs: Long = 8L,
    val maxBufferedHostOps: Int = 1024,
    val ackIntervalMs: Long = 3_000L,
    val ackDelayMs: Long = 100L,
    val networkTimeoutMs: Long = 30_000L,
    val maxRetransmitCount: Int = 32,
    val initialRtoMs: Long = 600L,
    val maxRtoMs: Long = 4_000L,
    val heartbeatIntervalMs: Long = 3_000L,
    val mtu: Int = 1200,
    val localPort: Int = 0,
    val useNetworkCrypto: Boolean = true,
) {
    fun normalized(): MoshClientConfig {
        val normInitialRto = maxOf(50L, initialRtoMs)
        return copy(
            sendMinDelayMs = maxOf(0L, sendMinDelayMs),
            maxBufferedHostOps = maxOf(1, maxBufferedHostOps),
            ackIntervalMs = maxOf(0L, ackIntervalMs),
            ackDelayMs = maxOf(0L, ackDelayMs),
            networkTimeoutMs = maxOf(500L, networkTimeoutMs),
            maxRetransmitCount = maxOf(1, maxRetransmitCount),
            initialRtoMs = normInitialRto,
            maxRtoMs = maxOf(normInitialRto, maxRtoMs),
            heartbeatIntervalMs = maxOf(250L, heartbeatIntervalMs),
            mtu = maxOf(128, mtu),
            localPort = localPort.coerceIn(0, 65535),
        )
    }
}

data class MoshTransportSnapshot(
    val nextOutgoingSequence: Long = 0L,
    val expectedIncomingSequence: Long = 0L,
    val nextInstructionId: Long = 0L,
    val lastSentStateNum: Long = 0L,
    val latestReceivedStateNum: Long = 0L,
    val srttMs: Double? = null,
    val rttvarMs: Double? = null,
    val currentRtoMs: Double = 600.0,
    val pendingOutboundCount: Int = 0,
    val appliedRemoteStateCount: Int = 0,
    val paused: Boolean = false,
    val rebindCount: Int = 0,
    val lastSentAtMs: Long? = null,
    val lastReceivedAtMs: Long? = null,
)

data class MoshTransportStepResult(
    val outboundDatagrams: List<ByteArray> = emptyList(),
    val hostOps: List<MoshHostOp> = emptyList(),
    val failure: MoshSessionFailure? = null,
)

private data class DecodedHostResult(
    val hostOps: List<MoshHostOp> = emptyList(),
    val requestImmediateAck: Boolean = false,
)

private data class PendingOutboundInstruction(
    val stateNum: Long,
    val compressedPayload: ByteArray,
    var retryCount: Int,
    var nextRetryAtMs: Long,
)

class MoshTransport(
    val outgoingDirection: MoshDirection = MoshDirection.TO_SERVER,
    key: MoshKey? = null,
    config: MoshClientConfig = MoshClientConfig(),
    private val clock: MoshClock = SystemMoshClock,
) {
    val config: MoshClientConfig = config.normalized()
    private val compression = MoshCompression()
    private val fragmenter = MoshFragmenter()
    private val assembly = MoshFragmentAssembly()
    private val datagramCodec: MoshDatagramCodec? =
        if (this.config.useNetworkCrypto) {
            MoshDatagramCodec(requireNotNull(key) { "MoshKey is required when useNetworkCrypto=true" })
        } else {
            null
        }

    private var nextOutgoingSequence: Long = 0L
    private var hasAcceptedIncomingPacket: Boolean = false
    private var highestAcceptedSequence: Long = 0L
    private var replayWindowMask: Long = 0L
    private var nextInstructionId: Long = 0L

    private var lastSentStateNum: Long = 0L
    private var latestReceivedStateNum: Long = 0L
    private var lastInboundAtMs: Long = 0L
    private var lastOutboundAtMs: Long = 0L
    private var lastSentAtMs: Long? = null
    private var lastReceivedAtMs: Long? = null
    private var ackDirtyAtMs: Long? = null
    private var lastAckSentAtMs: Long = 0L
    private var lastAckReportedNum: Long = 0L
    private var lastStaleBaseAckSentAtMs: Long? = null
    private var pendingTimestampReply: Int = MoshWire.NO_TIMESTAMP_REPLY

    private var srttMs: Double? = null
    private var rttvarMs: Double? = null
    private var currentRtoMs: Double = this.config.initialRtoMs.toDouble()

    private val pendingOutbound = LinkedHashMap<Long, PendingOutboundInstruction>()
    private val appliedRemoteStateNums = HashSet<Long>()

    private var paused: Boolean = false
    private var rebindCount: Int = 0

    fun start(nowMs: Long = clock.nowMillis()) {
        assembly.reset()
        lastInboundAtMs = nowMs
        lastOutboundAtMs = nowMs
        lastAckSentAtMs = nowMs
        ackDirtyAtMs = null
        lastStaleBaseAckSentAtMs = null
        paused = false
        currentRtoMs = config.initialRtoMs.toDouble()
        srttMs = null
        rttvarMs = null
    }

    fun sendUserOp(op: MoshClientOp, nowMs: Long = clock.nowMillis()): List<ByteArray> {
        val diff = encodeUserDiff(op)
        val stateNum = lastSentStateNum + 1L
        val instruction = TransportInstruction(
            protocolVersion = MoshWire.PROTOCOL_VERSION,
            oldNum = lastSentStateNum,
            newNum = stateNum,
            ackNum = latestReceivedStateNum,
            throwawayNum = computeThrowawayNum(),
            diff = diff,
            chaff = ByteArray(0),
        )
        val compressedPayload = compression.compress(instruction.encoded())
        val datagrams = sendRawPayload(compressedPayload, nowMs)
        pendingOutbound[stateNum] = PendingOutboundInstruction(
            stateNum = stateNum,
            compressedPayload = compressedPayload,
            retryCount = 0,
            nextRetryAtMs = nowMs + currentRtoClampedMs(),
        )
        lastSentStateNum = stateNum
        return datagrams
    }

    fun sendRawPayload(
        payload: ByteArray,
        nowMs: Long = clock.nowMillis(),
        timestampReplyOverride: Int? = null,
    ): List<ByteArray> {
        val messageId = nextInstructionId++
        val fragments = fragmenter.makeFragments(
            messageId = messageId,
            encodedInstruction = payload,
            mtu = config.mtu - MoshWire.PACKET_HEADER_BYTES,
        )
        val timestamp = MoshWire.timestamp16(nowMs)
        val tsReply = timestampReplyOverride ?: consumeTimestampReply()

        val datagrams = ArrayList<ByteArray>(fragments.size)
        for (fragment in fragments) {
            val sequence = nextOutgoingSequence++
            val packet = MoshPacket(
                sequence = sequence,
                direction = outgoingDirection,
                timestamp = timestamp,
                timestampReply = tsReply,
                payload = fragment.encoded(),
            )
            val wireBytes = datagramCodec?.encodePacket(packet) ?: MoshPacketCodec.encode(packet)
            datagrams.add(wireBytes)
        }
        lastOutboundAtMs = nowMs
        lastSentAtMs = nowMs
        return datagrams
    }

    fun onDatagramReceived(datagram: ReceivedDatagram): MoshTransportStepResult {
        val expectedDirection = if (outgoingDirection == MoshDirection.TO_SERVER) {
            MoshDirection.TO_CLIENT
        } else {
            MoshDirection.TO_SERVER
        }

        val packet = try {
            datagramCodec?.decodePacket(datagram.data, expectedDirection = expectedDirection)
                ?: MoshPacketCodec.decode(datagram.data)
        } catch (_: MoshWireException) {
            return MoshTransportStepResult()
        } catch (e: MoshCryptoException) {
            return when (e) {
                is MoshCryptoException.AuthenticationFailed,
                is MoshCryptoException.InvalidTagLength,
                -> MoshTransportStepResult()
                else -> MoshTransportStepResult(
                    failure = MoshSessionFailure(
                        MoshSessionFailureKind.AUTHENTICATION_FAILURE,
                        e.message ?: "crypto failure",
                    ),
                )
            }
        }

        if (packet.direction != expectedDirection || isReplaySequence(packet.sequence)) {
            return MoshTransportStepResult()
        }
        // RFC 6479 64-packet anti-replay window: record immediately upon OCB3 authentication
        // BEFORE fragment reassembly so non-final fragment replays are dropped immediately.
        recordAcceptedSequence(packet.sequence)

        val fragment = try {
            MoshFragment.decode(packet.payload)
        } catch (_: MoshWireException) {
            return MoshTransportStepResult()
        }

        lastReceivedAtMs = datagram.receivedAtMs
        if (!assembly.add(fragment)) {
            return MoshTransportStepResult()
        }

        val assembledPayload = try {
            assembly.assembled()
        } catch (e: MoshWireException) {
            return MoshTransportStepResult(
                failure = MoshSessionFailure(
                    MoshSessionFailureKind.PROTOCOL_VIOLATION,
                    e.message ?: "fragment reassembly failed",
                ),
            )
        }

        lastInboundAtMs = datagram.receivedAtMs
        pendingTimestampReply = packet.timestamp
        updateRtt(packet.timestampReply, datagram.receivedAtMs)

        val decoded = try {
            decodeHostOps(assembledPayload, datagram.receivedAtMs)
        } catch (e: MoshSessionFailure) {
            return MoshTransportStepResult(failure = e)
        } catch (e: ProtoLiteException) {
            return MoshTransportStepResult(
                failure = MoshSessionFailure(MoshSessionFailureKind.PROTOCOL_VIOLATION, e.message ?: "proto error"),
            )
        } catch (e: MoshCompressionException) {
            return MoshTransportStepResult(
                failure = MoshSessionFailure(MoshSessionFailureKind.PROTOCOL_VIOLATION, e.message ?: "zlib error"),
            )
        }

        val outbound = ArrayList<ByteArray>()
        if (!paused) {
            val minAckGapMs = maxOf(config.sendMinDelayMs, STALE_BASE_ACK_MIN_INTERVAL_MS)
            val canSendStaleBaseAck = decoded.requestImmediateAck && (
                lastStaleBaseAckSentAtMs == null ||
                    datagram.receivedAtMs - lastStaleBaseAckSentAtMs!! >= minAckGapMs ||
                    latestReceivedStateNum > lastAckReportedNum
                )
            val shouldSendZeroDelayAck = config.ackDelayMs == 0L &&
                ackDirtyAtMs != null &&
                latestReceivedStateNum > lastAckReportedNum
            if (canSendStaleBaseAck) {
                outbound.addAll(buildAckOnlyDatagrams(datagram.receivedAtMs))
                lastStaleBaseAckSentAtMs = datagram.receivedAtMs
            } else if (shouldSendZeroDelayAck) {
                outbound.addAll(buildAckOnlyDatagrams(datagram.receivedAtMs))
            }
        }
        return MoshTransportStepResult(outboundDatagrams = outbound, hostOps = decoded.hostOps)
    }

    private fun isReplaySequence(sequence: Long): Boolean {
        if (!hasAcceptedIncomingPacket) return false
        if (sequence > highestAcceptedSequence) return false
        val diff = highestAcceptedSequence - sequence
        if (diff >= REPLAY_WINDOW_SIZE) return true
        return ((replayWindowMask ushr diff.toInt()) and 1L) != 0L
    }

    private fun recordAcceptedSequence(sequence: Long) {
        if (!hasAcceptedIncomingPacket) {
            hasAcceptedIncomingPacket = true
            highestAcceptedSequence = sequence
            replayWindowMask = 1L
            return
        }
        if (sequence > highestAcceptedSequence) {
            val shift = sequence - highestAcceptedSequence
            replayWindowMask = if (shift >= REPLAY_WINDOW_SIZE) {
                1L
            } else {
                (replayWindowMask shl shift.toInt()) or 1L
            }
            highestAcceptedSequence = sequence
        } else {
            val diff = (highestAcceptedSequence - sequence).toInt()
            replayWindowMask = replayWindowMask or (1L shl diff)
        }
    }

    fun tick(nowMs: Long = clock.nowMillis()): MoshTransportStepResult {
        if (paused) return MoshTransportStepResult()

        if (nowMs > lastInboundAtMs && nowMs - lastInboundAtMs > config.networkTimeoutMs) {
            return MoshTransportStepResult(
                failure = MoshSessionFailure(MoshSessionFailureKind.TIMEOUT, "${config.networkTimeoutMs}ms"),
            )
        }

        val outbound = ArrayList<ByteArray>()

        // 1. Retransmit queue with bounded exponential backoff (zero retry storms).
        for (pending in pendingOutbound.values) {
            if (nowMs < pending.nextRetryAtMs) continue
            if (pending.retryCount >= config.maxRetransmitCount) {
                return MoshTransportStepResult(
                    failure = MoshSessionFailure(
                        MoshSessionFailureKind.RETRY_LIMIT_EXCEEDED,
                        "state ${pending.stateNum} retry ${pending.retryCount}",
                    ),
                )
            }
            outbound.addAll(sendRawPayload(pending.compressedPayload, nowMs))
            pending.retryCount += 1
            val shift = minOf(pending.retryCount, 4)
            val backoffMs = minOf(currentRtoClampedMs() * (1L shl shift), config.maxRtoMs)
            pending.nextRetryAtMs = nowMs + backoffMs
        }

        // 2. Delayed or periodic ACK.
        val dirtyAt = ackDirtyAtMs
        val shouldSendAck = if (dirtyAt != null) {
            (nowMs >= dirtyAt && nowMs - dirtyAt >= config.ackDelayMs) ||
                (nowMs >= lastAckSentAtMs && nowMs - lastAckSentAtMs >= config.ackIntervalMs)
        } else {
            nowMs >= lastAckSentAtMs &&
                nowMs - lastAckSentAtMs >= config.ackIntervalMs &&
                latestReceivedStateNum > lastAckReportedNum
        }
        if (shouldSendAck) {
            outbound.addAll(buildAckOnlyDatagrams(nowMs))
        }

        // 3. Keepalive heartbeat when idle.
        if (nowMs >= lastOutboundAtMs && nowMs - lastOutboundAtMs >= config.heartbeatIntervalMs) {
            outbound.addAll(buildAckOnlyDatagrams(nowMs))
        }

        return MoshTransportStepResult(outboundDatagrams = outbound)
    }

    fun nextDeadlineMs(): Long? {
        if (paused) return null
        var earliest = lastInboundAtMs + config.networkTimeoutMs + 1L
        val retransmitAt = pendingOutbound.values.minOfOrNull { it.nextRetryAtMs }
        if (retransmitAt != null && retransmitAt < earliest) {
            earliest = retransmitAt
        }
        val ackAt = ackDueAtMs()
        if (ackAt != null && ackAt < earliest) {
            earliest = ackAt
        }
        val heartbeatAt = lastOutboundAtMs + config.heartbeatIntervalMs
        if (heartbeatAt < earliest) {
            earliest = heartbeatAt
        }
        return earliest
    }

    fun nextWaitTimeoutMs(nowMs: Long = clock.nowMillis()): Long {
        val deadline = nextDeadlineMs() ?: return -1L
        return maxOf(0L, deadline - nowMs)
    }

    fun pause() {
        paused = true
    }

    fun resume(nowMs: Long = clock.nowMillis()): List<ByteArray> {
        if (!paused) return emptyList()
        paused = false
        lastInboundAtMs = nowMs
        return buildAckOnlyDatagrams(nowMs)
    }

    fun rebindSocket(socket: MoshUdpSocket, nowMs: Long = clock.nowMillis()): List<ByteArray> {
        socket.rebind()
        rebindCount += 1
        lastInboundAtMs = nowMs
        if (paused) return emptyList()
        return buildAckOnlyDatagrams(nowMs)
    }

    fun snapshot(): MoshTransportSnapshot = MoshTransportSnapshot(
        nextOutgoingSequence = nextOutgoingSequence,
        expectedIncomingSequence = if (hasAcceptedIncomingPacket) highestAcceptedSequence + 1L else 0L,
        nextInstructionId = nextInstructionId,
        lastSentStateNum = lastSentStateNum,
        latestReceivedStateNum = latestReceivedStateNum,
        srttMs = srttMs,
        rttvarMs = rttvarMs,
        currentRtoMs = currentRtoMs,
        pendingOutboundCount = pendingOutbound.size,
        appliedRemoteStateCount = appliedRemoteStateNums.size,
        paused = paused,
        rebindCount = rebindCount,
        lastSentAtMs = lastSentAtMs,
        lastReceivedAtMs = lastReceivedAtMs,
    )

    private fun ackDueAtMs(): Long? {
        val intervalAt = lastAckSentAtMs + config.ackIntervalMs
        val dirtyAt = ackDirtyAtMs
        if (dirtyAt != null) {
            return minOf(dirtyAt + config.ackDelayMs, intervalAt)
        }
        return if (latestReceivedStateNum > lastAckReportedNum) intervalAt else null
    }

    private fun buildAckOnlyDatagrams(nowMs: Long): List<ByteArray> {
        val instruction = TransportInstruction(
            protocolVersion = MoshWire.PROTOCOL_VERSION,
            oldNum = lastSentStateNum,
            newNum = lastSentStateNum,
            ackNum = latestReceivedStateNum,
            throwawayNum = computeThrowawayNum(),
            chaff = ByteArray(0),
        )
        val datagrams = sendRawPayload(compression.compress(instruction.encoded()), nowMs)
        lastAckSentAtMs = nowMs
        lastAckReportedNum = latestReceivedStateNum
        ackDirtyAtMs = null
        return datagrams
    }

    private fun decodeHostOps(payload: ByteArray, nowMs: Long): DecodedHostResult {
        if (payload.isEmpty()) return DecodedHostResult()

        val resolvedInstruction = tryDecompress(payload)?.let { decompressed ->
            runCatching { TransportInstruction.decode(decompressed) }
                .getOrNull()
                ?.takeIf(::instructionHasContent)
        }
        val instruction = resolvedInstruction ?: TransportInstruction.decode(payload)

        val version = instruction.protocolVersion
        if (version != null && version != MoshWire.PROTOCOL_VERSION) {
            throw MoshSessionFailure(
                MoshSessionFailureKind.PROTOCOL_VIOLATION,
                "mosh protocol mismatch: got $version",
            )
        }

        instruction.ackNum?.let { ack ->
            val iter = pendingOutbound.keys.iterator()
            while (iter.hasNext()) {
                if (iter.next() <= ack) iter.remove()
            }
        }
        instruction.throwawayNum?.let { throwaway ->
            if (throwaway > 0L) {
                appliedRemoteStateNums.removeIf { it < throwaway }
            }
        }

        val newNum = instruction.newNum
        if (newNum != null) {
            if (appliedRemoteStateNums.contains(newNum)) return DecodedHostResult()
            if (latestReceivedStateNum > 0L && newNum <= latestReceivedStateNum) return DecodedHostResult()
            val oldNum = instruction.oldNum
            if (oldNum != null && oldNum > latestReceivedStateNum) return DecodedHostResult()
            if (oldNum != null && oldNum != 0L && oldNum < latestReceivedStateNum) {
                // Stale-base SSP diff (0 < oldNum < latestReceivedStateNum): do not replay duplicate
                // prefix bytes or mark newNum applied; immediately request a rate-limited ACK so
                // mosh-server rebases onto old_num = latestReceivedStateNum.
                ackDirtyAtMs = nowMs
                return DecodedHostResult(requestImmediateAck = true)
            }
            if (newNum > latestReceivedStateNum) {
                latestReceivedStateNum = newNum
            }
            appliedRemoteStateNums.add(newNum)
            if (appliedRemoteStateNums.size > 4096) {
                val floor = if (latestReceivedStateNum > 2048L) latestReceivedStateNum - 2048L else 0L
                appliedRemoteStateNums.removeIf { it < floor }
            }
            if (ackDirtyAtMs == null) {
                ackDirtyAtMs = nowMs
            }
        }

        val diff = instruction.diff ?: return DecodedHostResult()
        val hostOps = try {
            val hostMessage = HostMessage.decode(diff)
            hostMessage.instructions.map { hostInstruction ->
                when (hostInstruction) {
                    is HostInstruction.HostBytes -> MoshHostOp.Bytes(hostInstruction.bytes)
                    is HostInstruction.Resize -> MoshHostOp.Resize(hostInstruction.width, hostInstruction.height)
                    is HostInstruction.EchoAck -> MoshHostOp.EchoAck(hostInstruction.echoAckNum)
                }
            }
        } catch (_: ProtoLiteException) {
            listOf(MoshHostOp.Bytes(diff))
        }
        return DecodedHostResult(hostOps = hostOps)
    }

    private fun tryDecompress(payload: ByteArray): ByteArray? =
        runCatching { compression.decompress(payload) }.getOrNull()

    private fun instructionHasContent(instruction: TransportInstruction): Boolean =
        instruction.protocolVersion != null ||
            instruction.oldNum != null ||
            instruction.newNum != null ||
            instruction.ackNum != null ||
            instruction.throwawayNum != null ||
            instruction.diff != null ||
            instruction.chaff != null

    private fun updateRtt(timestampReply: Int, nowMs: Long) {
        if (timestampReply == MoshWire.NO_TIMESTAMP_REPLY) return
        val now16 = MoshWire.timestamp16(nowMs)
        val sample = MoshWire.timestampDiff(newer = now16, older = timestampReply).toDouble()
        if (sample <= 0.0 || sample >= 5000.0) return
        val oldSrtt = srttMs
        if (oldSrtt != null) {
            val alpha = 1.0 / 8.0
            val beta = 1.0 / 4.0
            val oldRttvar = rttvarMs ?: (sample / 2.0)
            rttvarMs = ((1.0 - beta) * oldRttvar) + (beta * abs(oldSrtt - sample))
            srttMs = ((1.0 - alpha) * oldSrtt) + (alpha * sample)
        } else {
            srttMs = sample
            rttvarMs = sample / 2.0
        }
        val srtt = srttMs ?: return
        val rttvar = rttvarMs ?: return
        val candidate = srtt + maxOf(10.0, 4.0 * rttvar)
        currentRtoMs = candidate.coerceIn(config.initialRtoMs.toDouble(), config.maxRtoMs.toDouble())
    }

    private fun encodeUserDiff(op: MoshClientOp): ByteArray {
        val instruction = when (op) {
            is MoshClientOp.Keystroke -> UserInstruction.Keystroke(op.bytes)
            is MoshClientOp.Resize -> UserInstruction.Resize(op.cols, op.rows)
        }
        return UserMessage(listOf(instruction)).encoded()
    }

    private fun computeThrowawayNum(): Long =
        (pendingOutbound.keys.firstOrNull()?.minus(1L)?.coerceAtLeast(0L)) ?: lastSentStateNum

    private fun currentRtoClampedMs(): Long =
        currentRtoMs.roundToLong().coerceIn(config.initialRtoMs, config.maxRtoMs)

    private fun consumeTimestampReply(): Int {
        val reply = pendingTimestampReply
        pendingTimestampReply = MoshWire.NO_TIMESTAMP_REPLY
        return reply
    }

    companion object {
        private const val REPLAY_WINDOW_SIZE: Long = 64L
        private const val STALE_BASE_ACK_MIN_INTERVAL_MS: Long = 25L
    }
}
