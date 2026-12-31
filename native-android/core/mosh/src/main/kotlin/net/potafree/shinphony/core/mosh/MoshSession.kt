package net.potafree.shinphony.core.mosh

import java.io.IOException
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.channels.BufferOverflow
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

data class MoshEndpoint(
    val host: String,
    val port: Int,
    val key: MoshKey,
) {
    constructor(host: String, port: Int, keyBase64: String) : this(host, port, MoshKey.fromPrintable(keyBase64))

    override fun toString(): String = "MoshEndpoint(host=$host, port=$port, key=REDACTED)"
}

enum class MoshSessionState {
    IDLE,
    STARTING,
    RUNNING,
    PAUSED,
    STOPPING,
    STOPPED,
    FAILED,
}

enum class MoshSessionFailureKind {
    TIMEOUT,
    PROTOCOL_VIOLATION,
    AUTHENTICATION_FAILURE,
    RETRY_LIMIT_EXCEEDED,
    TRANSPORT_FAILURE,
}

data class MoshSessionFailure(
    val kind: MoshSessionFailureKind,
    override val message: String,
) : RuntimeException("Mosh session failed ($kind): $message")

sealed class MoshSessionException(message: String) : RuntimeException(message) {
    class InvalidEndpoint(reason: String) : MoshSessionException(reason)
    class NotStarted : MoshSessionException("Mosh session is not running")
    class Failed(val failure: MoshSessionFailure?) : MoshSessionException(failure?.message ?: "Mosh session failed")
}

sealed interface MoshClientOp {
    data class Keystroke(val bytes: ByteArray) : MoshClientOp {
        override fun equals(other: Any?): Boolean = other is Keystroke && bytes.contentEquals(other.bytes)
        override fun hashCode(): Int = bytes.contentHashCode()
    }

    data class Resize(val cols: Int, val rows: Int) : MoshClientOp
}

sealed interface MoshHostOp {
    data class Bytes(val bytes: ByteArray) : MoshHostOp {
        override fun equals(other: Any?): Boolean = other is Bytes && bytes.contentEquals(other.bytes)
        override fun hashCode(): Int = bytes.contentHashCode()
    }

    data class Resize(val cols: Int, val rows: Int) : MoshHostOp

    data class EchoAck(val echoAckNum: Long) : MoshHostOp
}

class MoshSession(
    val endpoint: MoshEndpoint,
    config: MoshClientConfig = MoshClientConfig(),
    private val clock: MoshClock = SystemMoshClock,
    private val socketFactory: (MoshEndpoint, MoshClientConfig, MoshClock) -> MoshUdpSocket = { ep, cfg, clk ->
        NioUdpMoshSocket(
            remote = UdpRemoteAddress(ep.host, ep.port),
            bindPort = cfg.localPort,
            clock = clk,
        )
    },
    private val ioDispatcher: CoroutineDispatcher = Dispatchers.IO,
    private val onHostOutput: ((MoshHostOp) -> Unit)? = null,
) : AutoCloseable {
    val config: MoshClientConfig = config.normalized()

    private val stateLock = Any()
    private val _state = MutableStateFlow(MoshSessionState.IDLE)
    private val _failure = MutableStateFlow<MoshSessionFailure?>(null)
    private val _hostOps = MutableSharedFlow<MoshHostOp>(
        replay = 0,
        extraBufferCapacity = this.config.maxBufferedHostOps,
        onBufferOverflow = BufferOverflow.DROP_OLDEST,
    )
    private val bufferedHostOps = ArrayDeque<MoshHostOp>()
    private val wakeups = AtomicLong(0L)

    private val transport = MoshTransport(
        outgoingDirection = MoshDirection.TO_SERVER,
        key = if (this.config.useNetworkCrypto) endpoint.key else null,
        config = this.config,
        clock = clock,
    )

    private var scope: CoroutineScope? = null
    private var ioJob: Job? = null
    private var ioFinishedLatch: CountDownLatch? = null
    private val firstInboundFlag = AtomicBoolean(false)
    private val firstInboundDeferred = CompletableDeferred<Boolean>()

    @Volatile
    private var ioThread: Thread? = null

    @Volatile
    private var activeSocket: MoshUdpSocket? = null

    val state: StateFlow<MoshSessionState> = _state.asStateFlow()
    val failure: StateFlow<MoshSessionFailure?> = _failure.asStateFlow()
    val hostOps: Flow<MoshHostOp> = _hostOps.asSharedFlow()
    val wakeupCount: Long
        get() = wakeups.get()

    fun start() {
        val socketToStart: MoshUdpSocket
        val latch: CountDownLatch
        val sessionScope: CoroutineScope
        synchronized(stateLock) {
            val current = _state.value
            if (current == MoshSessionState.RUNNING || current == MoshSessionState.STARTING) return
            if (current == MoshSessionState.FAILED) throw MoshSessionException.Failed(_failure.value)
            if (endpoint.host.isBlank() || endpoint.port !in 1..65535) {
                throw MoshSessionException.InvalidEndpoint("Invalid endpoint ${endpoint.host}:${endpoint.port}")
            }

            _state.value = MoshSessionState.STARTING
            _failure.value = null
            try {
                socketToStart = socketFactory(endpoint, config, clock)
                socketToStart.open()
                transport.start(clock.nowMillis())
                activeSocket = socketToStart
                latch = CountDownLatch(1)
                ioFinishedLatch = latch
                sessionScope = CoroutineScope(SupervisorJob() + ioDispatcher)
                scope = sessionScope
                _state.value = MoshSessionState.RUNNING
            } catch (e: Throwable) {
                _state.value = MoshSessionState.IDLE
                throw e
            }
        }
        ioJob = sessionScope.launch {
            runIoLoop(socketToStart, latch)
        }
    }

    fun sendInput(bytes: ByteArray) = enqueue(MoshClientOp.Keystroke(bytes.copyOf()))

    fun resize(cols: Int, rows: Int) = enqueue(MoshClientOp.Resize(cols, rows))

    fun enqueue(op: MoshClientOp) {
        val sock: MoshUdpSocket
        val datagrams: List<ByteArray>
        synchronized(stateLock) {
            val current = _state.value
            if (current == MoshSessionState.FAILED) throw MoshSessionException.Failed(_failure.value)
            if (current != MoshSessionState.RUNNING && current != MoshSessionState.PAUSED) {
                throw MoshSessionException.NotStarted()
            }
            sock = activeSocket ?: throw MoshSessionException.NotStarted()
            datagrams = transport.sendUserOp(op, clock.nowMillis())
        }
        sendAll(sock, datagrams)
        sock.wakeup()
    }

    fun onNetworkChanged() {
        val sock: MoshUdpSocket
        val datagrams: List<ByteArray>
        synchronized(stateLock) {
            val current = _state.value
            if (current != MoshSessionState.RUNNING && current != MoshSessionState.PAUSED) return
            sock = activeSocket ?: return
            datagrams = try {
                transport.rebindSocket(sock, clock.nowMillis())
            } catch (e: Throwable) {
                failLocked(
                    MoshSessionFailure(
                        MoshSessionFailureKind.TRANSPORT_FAILURE,
                        e.message ?: "socket rebind failed",
                    ),
                )
                return
            }
        }
        sendAll(sock, datagrams)
        sock.wakeup()
    }

    fun pause() {
        val sock: MoshUdpSocket?
        synchronized(stateLock) {
            if (_state.value != MoshSessionState.RUNNING) return
            transport.pause()
            _state.value = MoshSessionState.PAUSED
            sock = activeSocket
        }
        sock?.wakeup()
    }

    fun resume() {
        val sock: MoshUdpSocket
        val datagrams: List<ByteArray>
        synchronized(stateLock) {
            if (_state.value != MoshSessionState.PAUSED) return
            sock = activeSocket ?: return
            datagrams = transport.resume(clock.nowMillis())
            _state.value = MoshSessionState.RUNNING
        }
        sendAll(sock, datagrams)
        sock.wakeup()
    }

    fun drainHostOps(): List<MoshHostOp> = synchronized(stateLock) {
        val drained = ArrayList<MoshHostOp>(bufferedHostOps.size)
        while (bufferedHostOps.isNotEmpty()) {
            drained.add(bufferedHostOps.removeFirst())
        }
        drained
    }

    fun transportSnapshot(): MoshTransportSnapshot = synchronized(stateLock) {
        transport.snapshot()
    }

    /**
     * Suspends until the first authenticated inbound Mosh datagram arrives from the server
     * (proving UDP reachability), or returns `false` on timeout / close / failure.
     */
    suspend fun awaitFirstInbound(timeoutMs: Long): Boolean {
        if (firstInboundFlag.get()) return true
        if (timeoutMs <= 0L) return false
        return withContext(ioDispatcher) {
            withTimeoutOrNull(timeoutMs) {
                firstInboundDeferred.await()
            } == true
        }
    }

    override fun close() {
        firstInboundDeferred.complete(false)
        val sock: MoshUdpSocket?
        val job: Job?
        val activeScope: CoroutineScope?
        val latch: CountDownLatch?
        synchronized(stateLock) {
            if (_state.value == MoshSessionState.STOPPED) return
            if (_state.value != MoshSessionState.FAILED) {
                _state.value = MoshSessionState.STOPPING
            }
            sock = activeSocket
            activeSocket = null
            job = ioJob
            ioJob = null
            activeScope = scope
            scope = null
            latch = ioFinishedLatch
            ioFinishedLatch = null
        }

        // Closing the socket wakes NioUdpMoshSocket's Selector.select() in 0ms.
        runCatching { sock?.close() }
        job?.cancel()
        activeScope?.cancel()
        if (latch != null && Thread.currentThread() != ioThread) {
            latch.await(1, TimeUnit.SECONDS)
        }

        synchronized(stateLock) {
            if (_state.value != MoshSessionState.FAILED) {
                _state.value = MoshSessionState.STOPPED
            }
        }
    }

    private fun runIoLoop(socket: MoshUdpSocket, finishedLatch: CountDownLatch) {
        ioThread = Thread.currentThread()
        try {
            while (isActiveState()) {
                wakeups.incrementAndGet()

                val tickResult = synchronized(stateLock) {
                    if (!isActiveState()) return
                    transport.tick(clock.nowMillis())
                }
                if (!handleStepResult(socket, tickResult)) break

                val timeoutMs = synchronized(stateLock) {
                    if (!isActiveState()) return
                    transport.nextWaitTimeoutMs(clock.nowMillis())
                }

                val datagram = try {
                    socket.receiveNext(timeoutMs)
                } catch (_: MoshSocketClosedException) {
                    break
                } catch (e: Throwable) {
                    if (!isActiveState()) break
                    fail(
                        MoshSessionFailure(
                            MoshSessionFailureKind.TRANSPORT_FAILURE,
                            e.message ?: "UDP receive error",
                        ),
                    )
                    break
                }

                if (datagram != null) {
                    var receivedAuthenticated = false
                    val rxResult = synchronized(stateLock) {
                        if (!isActiveState()) return
                        val prevRxAt = transport.snapshot().lastReceivedAtMs
                        val res = transport.onDatagramReceived(datagram)
                        val nextRxAt = transport.snapshot().lastReceivedAtMs
                        if (res.failure == null && nextRxAt != null && (prevRxAt == null || nextRxAt != prevRxAt)) {
                            receivedAuthenticated = true
                        }
                        res
                    }
                    if (receivedAuthenticated) {
                        firstInboundFlag.set(true)
                        firstInboundDeferred.complete(true)
                    }
                    if (!handleStepResult(socket, rxResult)) break
                }
            }
        } finally {
            ioThread = null
            finishedLatch.countDown()
        }
    }

    private fun handleStepResult(socket: MoshUdpSocket, result: MoshTransportStepResult): Boolean {
        val failure = result.failure
        if (failure != null) {
            fail(failure)
            return false
        }
        if (result.outboundDatagrams.isNotEmpty()) {
            try {
                sendAll(socket, result.outboundDatagrams)
            } catch (e: Throwable) {
                if (isActiveState()) {
                    fail(
                        MoshSessionFailure(
                            MoshSessionFailureKind.TRANSPORT_FAILURE,
                            e.message ?: "UDP send error",
                        ),
                    )
                }
                return false
            }
        }
        if (result.hostOps.isNotEmpty()) {
            publishHostOps(result.hostOps)
        }
        return true
    }

    private fun sendAll(socket: MoshUdpSocket, datagrams: List<ByteArray>) {
        for (datagram in datagrams) {
            try {
                socket.send(datagram)
            } catch (_: MoshSocketClosedException) {
                return
            } catch (_: IOException) {
                // Non-fatal transient UDP send error (e.g. ENETUNREACH during handover);
                // SSP retransmission handles recovery once the path comes back.
            }
        }
    }

    private fun publishHostOps(ops: List<MoshHostOp>) {
        synchronized(stateLock) {
            for (op in ops) {
                bufferedHostOps.addLast(op)
                while (bufferedHostOps.size > config.maxBufferedHostOps) {
                    bufferedHostOps.removeFirst()
                }
            }
        }
        for (op in ops) {
            _hostOps.tryEmit(op)
            onHostOutput?.invoke(op)
        }
    }

    private fun isActiveState(): Boolean {
        val s = _state.value
        return s == MoshSessionState.RUNNING || s == MoshSessionState.PAUSED
    }

    private fun fail(sessionFailure: MoshSessionFailure) {
        firstInboundDeferred.complete(false)
        val sock: MoshUdpSocket?
        synchronized(stateLock) {
            sock = failLocked(sessionFailure)
        }
        runCatching { sock?.close() }
    }

    private fun failLocked(sessionFailure: MoshSessionFailure): MoshUdpSocket? {
        if (_state.value == MoshSessionState.FAILED || _state.value == MoshSessionState.STOPPED) {
            return null
        }
        _failure.value = sessionFailure
        _state.value = MoshSessionState.FAILED
        val sock = activeSocket
        activeSocket = null
        return sock
    }
}
