package net.potafree.shinphony.core.mosh

import java.io.IOException
import java.net.Inet6Address
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.StandardProtocolFamily
import java.nio.ByteBuffer
import java.nio.channels.ClosedChannelException
import java.nio.channels.ClosedSelectorException
import java.nio.channels.DatagramChannel
import java.nio.channels.SelectionKey
import java.nio.channels.Selector
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.locks.ReentrantLock
import kotlin.concurrent.withLock

data class UdpRemoteAddress(
    val host: String,
    val port: Int,
)

data class ReceivedDatagram(
    val data: ByteArray,
    val receivedAtMs: Long,
    val sender: UdpRemoteAddress? = null,
) {
    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is ReceivedDatagram) return false
        return receivedAtMs == other.receivedAtMs &&
            sender == other.sender &&
            data.contentEquals(other.data)
    }

    override fun hashCode(): Int {
        var result = data.contentHashCode()
        result = 31 * result + receivedAtMs.hashCode()
        result = 31 * result + (sender?.hashCode() ?: 0)
        return result
    }
}

class MoshSocketClosedException : RuntimeException("Mosh UDP socket closed")

class MoshSocketException(message: String, cause: Throwable? = null) : RuntimeException(message, cause)

interface MoshUdpSocket : AutoCloseable {
    val localPort: Int?
    val isOpen: Boolean

    fun open()
    fun send(data: ByteArray)
    fun receiveNext(timeoutMs: Long): ReceivedDatagram?
    fun wakeup()
    fun rebind(bindAddress: String? = null, bindPort: Int = 0)
    fun setRemote(remote: UdpRemoteAddress)
    override fun close()
}

class NioUdpMoshSocket(
    remote: UdpRemoteAddress,
    private val bindAddress: String? = null,
    private val bindPort: Int = 0,
    private val clock: MoshClock = SystemMoshClock,
) : MoshUdpSocket {
    private val stateLock = Any()
    private val opened = AtomicBoolean(false)
    private val closed = AtomicBoolean(false)

    @Volatile
    private var remoteAddress: UdpRemoteAddress = remote

    @Volatile
    private var resolvedRemote: InetSocketAddress? = null

    @Volatile
    private var selector: Selector? = null

    @Volatile
    private var activeChannel: DatagramChannel? = null

    @Volatile
    private var activeFamily: StandardProtocolFamily? = null

    @Volatile
    private var boundLocalPort: Int? = null

    private val rxBuffer: ByteBuffer = ByteBuffer.allocate(MAX_UDP_DATAGRAM_BYTES)

    override val localPort: Int?
        get() = boundLocalPort

    override val isOpen: Boolean
        get() = opened.get() && !closed.get()

    override fun open() {
        synchronized(stateLock) {
            if (closed.get()) throw MoshSocketClosedException()
            if (opened.get()) return
            val target = resolveRemote(remoteAddress)
            val family = protocolFamilyFor(target)
            val sel = Selector.open()
            try {
                val ch = openBoundChannel(family, bindAddress, bindPort)
                resolvedRemote = target
                activeFamily = family
                selector = sel
                activeChannel = ch
                boundLocalPort = (ch.localAddress as? InetSocketAddress)?.port
                opened.set(true)
            } catch (e: Throwable) {
                runCatching { sel.close() }
                throw MoshSocketException("Failed to open NIO UDP socket: ${e.message}", e)
            }
        }
    }

    override fun send(data: ByteArray) {
        if (closed.get()) throw MoshSocketClosedException()
        val ch = activeChannel ?: throw MoshSocketException("Socket not opened")
        val target = resolvedRemote ?: throw MoshSocketException("Remote address not resolved")
        try {
            ch.send(ByteBuffer.wrap(data), target)
        } catch (_: ClosedChannelException) {
            if (closed.get()) throw MoshSocketClosedException()
            // Channel replaced concurrently during rebind(); treat as dropped UDP packet.
        } catch (_: IOException) {
            if (closed.get()) throw MoshSocketClosedException()
            // Transient ENETUNREACH / EHOSTUNREACH / EADDRNOTAVAIL during Wi-Fi <-> Cellular
            // handover is non-fatal for UDP; SSP retransmission recovers once path stabilizes.
        }
    }

    override fun receiveNext(timeoutMs: Long): ReceivedDatagram? {
        if (closed.get()) throw MoshSocketClosedException()
        val sel = selector ?: throw MoshSocketException("Socket not opened")

        try {
            val currentChannel = ensureRegistered(sel) ?: throw MoshSocketClosedException()
            tryReceiveOnce(currentChannel)?.let { return it }

            when {
                timeoutMs == 0L -> sel.selectNow()
                timeoutMs < 0L -> sel.select()
                else -> sel.select(timeoutMs)
            }
            sel.selectedKeys().clear()

            if (closed.get()) throw MoshSocketClosedException()

            val postChannel = ensureRegistered(sel) ?: throw MoshSocketClosedException()
            return tryReceiveOnce(postChannel)
        } catch (_: ClosedSelectorException) {
            throw MoshSocketClosedException()
        } catch (e: ClosedChannelException) {
            if (closed.get()) throw MoshSocketClosedException()
            // Rebind may have replaced the channel concurrently; try the replacement once.
            val replacement = ensureRegistered(sel) ?: throw MoshSocketClosedException()
            return tryReceiveOnce(replacement)
        } catch (e: IOException) {
            if (closed.get()) throw MoshSocketClosedException()
            throw MoshSocketException("UDP receive failed: ${e.message}", e)
        }
    }

    override fun wakeup() {
        selector?.wakeup()
    }

    override fun rebind(bindAddress: String?, bindPort: Int) {
        synchronized(stateLock) {
            if (closed.get()) throw MoshSocketClosedException()
            if (!opened.get()) throw MoshSocketException("Socket not opened")
            // Best-effort re-resolve remote host across IPv4/IPv6 transitions (e.g. Wi-Fi <-> Cellular);
            // retain previous resolved address if DNS is temporarily unavailable offline.
            val refreshedRemote = runCatching { resolveRemote(remoteAddress) }.getOrNull()
            if (refreshedRemote != null) {
                resolvedRemote = refreshedRemote
            }
            val nextFamily = refreshedRemote?.let(::protocolFamilyFor)
                ?: activeFamily
                ?: StandardProtocolFamily.INET
            val replacement = openBoundChannel(nextFamily, bindAddress ?: this.bindAddress, bindPort)
            val previous = activeChannel
            activeChannel = replacement
            activeFamily = nextFamily
            boundLocalPort = (replacement.localAddress as? InetSocketAddress)?.port
            runCatching { previous?.close() }
        }
        selector?.wakeup()
    }

    override fun setRemote(remote: UdpRemoteAddress) {
        var needsWakeup = false
        synchronized(stateLock) {
            remoteAddress = remote
            if (!opened.get() || closed.get()) {
                resolvedRemote = null
                return
            }
            val target = resolveRemote(remote)
            val nextFamily = protocolFamilyFor(target)
            resolvedRemote = target
            if (activeFamily != nextFamily) {
                val replacement = openBoundChannel(nextFamily, null, 0)
                val previous = activeChannel
                activeChannel = replacement
                activeFamily = nextFamily
                boundLocalPort = (replacement.localAddress as? InetSocketAddress)?.port
                runCatching { previous?.close() }
                needsWakeup = true
            }
        }
        if (needsWakeup) {
            selector?.wakeup()
        }
    }

    override fun close() {
        if (!closed.compareAndSet(false, true)) return
        val sel = selector
        val ch = activeChannel
        sel?.wakeup()
        synchronized(stateLock) {
            activeChannel = null
            selector = null
            boundLocalPort = null
        }
        runCatching { ch?.close() }
        runCatching { sel?.close() }
    }

    private fun ensureRegistered(sel: Selector): DatagramChannel? {
        if (closed.get()) return null
        val ch = activeChannel ?: return null
        if (!ch.isOpen) return null
        if (ch.keyFor(sel) == null) {
            try {
                ch.register(sel, SelectionKey.OP_READ)
            } catch (_: ClosedChannelException) {
                if (closed.get()) return null
                val next = activeChannel ?: return null
                if (next.isOpen && next.keyFor(sel) == null) {
                    next.register(sel, SelectionKey.OP_READ)
                }
                return next
            }
        }
        return ch
    }

    private fun tryReceiveOnce(channel: DatagramChannel): ReceivedDatagram? {
        rxBuffer.clear()
        val senderSockAddr = channel.receive(rxBuffer) ?: return null
        rxBuffer.flip()
        val bytes = ByteArray(rxBuffer.remaining())
        rxBuffer.get(bytes)
        val sender = (senderSockAddr as? InetSocketAddress)?.let {
            UdpRemoteAddress(it.address.hostAddress, it.port)
        }
        return ReceivedDatagram(
            data = bytes,
            receivedAtMs = clock.nowMillis(),
            sender = sender,
        )
    }

    private fun openBoundChannel(
        family: StandardProtocolFamily,
        bindHost: String?,
        port: Int,
    ): DatagramChannel {
        val channel = DatagramChannel.open(family)
        try {
            channel.configureBlocking(false)
            val localAddr = when {
                bindHost != null -> InetSocketAddress(bindHost, port)
                family == StandardProtocolFamily.INET6 -> InetSocketAddress("::", port)
                else -> InetSocketAddress("0.0.0.0", port)
            }
            channel.bind(localAddr)
            return channel
        } catch (e: Throwable) {
            runCatching { channel.close() }
            throw e
        }
    }

    private fun resolveRemote(remote: UdpRemoteAddress): InetSocketAddress {
        try {
            val addr = InetAddress.getByName(remote.host)
            return InetSocketAddress(addr, remote.port)
        } catch (e: IOException) {
            throw MoshSocketException("Failed to resolve ${remote.host}:${remote.port}: ${e.message}", e)
        }
    }

    private fun protocolFamilyFor(address: InetSocketAddress): StandardProtocolFamily =
        if (address.address is Inet6Address) StandardProtocolFamily.INET6 else StandardProtocolFamily.INET

    companion object {
        private const val MAX_UDP_DATAGRAM_BYTES: Int = 65_536
    }
}

class InMemoryMoshUdpSocket(
    private val clock: MoshClock = SystemMoshClock,
    initialLocalPort: Int = 50000,
) : MoshUdpSocket {
    private val lock = ReentrantLock()
    private val ready = lock.newCondition()
    private val inbox = ArrayDeque<ReceivedDatagram>()
    private val rebinds = AtomicInteger(0)

    @Volatile
    private var peer: InMemoryMoshUdpSocket? = null

    @Volatile
    private var started: Boolean = false

    @Volatile
    private var closed: Boolean = false

    @Volatile
    private var woken: Boolean = false

    @Volatile
    private var currentLocalPort: Int = initialLocalPort

    override val localPort: Int?
        get() = if (started && !closed) currentLocalPort else null

    override val isOpen: Boolean
        get() = started && !closed

    val rebindCount: Int
        get() = rebinds.get()

    fun link(peer: InMemoryMoshUdpSocket) {
        this.peer = peer
    }

    fun inject(datagram: ReceivedDatagram) {
        lock.withLock {
            if (closed) return
            inbox.addLast(datagram)
            ready.signalAll()
        }
    }

    fun takeSentInbox(): List<ReceivedDatagram> = lock.withLock {
        val result = ArrayList<ReceivedDatagram>(inbox.size)
        while (inbox.isNotEmpty()) {
            result.add(inbox.removeFirst())
        }
        result
    }

    override fun open() {
        lock.withLock {
            if (closed) throw MoshSocketClosedException()
            started = true
        }
    }

    override fun send(data: ByteArray) {
        if (closed) throw MoshSocketClosedException()
        if (!started) throw MoshSocketException("Socket not opened")
        val target = peer ?: throw MoshSocketException("No linked peer")
        target.inject(
            ReceivedDatagram(
                data = data.copyOf(),
                receivedAtMs = clock.nowMillis(),
                sender = UdpRemoteAddress("127.0.0.1", currentLocalPort),
            ),
        )
    }

    override fun receiveNext(timeoutMs: Long): ReceivedDatagram? {
        val virtualClock = clock as? VirtualMoshClock
        val listenerHandle = virtualClock?.addAdvanceListener {
            lock.withLock { ready.signalAll() }
        }
        try {
            lock.withLock {
                if (closed) throw MoshSocketClosedException()
                if (!started) throw MoshSocketException("Socket not opened")
                if (inbox.isNotEmpty()) return inbox.removeFirst()
                if (woken) {
                    woken = false
                    return null
                }
                if (timeoutMs == 0L) return null

                if (virtualClock != null) {
                    val deadline = if (timeoutMs < 0L) Long.MAX_VALUE else virtualClock.nowMillis() + timeoutMs
                    while (!closed && inbox.isEmpty() && !woken && virtualClock.nowMillis() < deadline) {
                        ready.await()
                    }
                } else if (timeoutMs < 0L) {
                    while (!closed && inbox.isEmpty() && !woken) {
                        ready.await()
                    }
                } else {
                    var remainingNs = TimeUnit.MILLISECONDS.toNanos(timeoutMs)
                    while (!closed && inbox.isEmpty() && !woken && remainingNs > 0L) {
                        remainingNs = ready.awaitNanos(remainingNs)
                    }
                }

                if (closed) throw MoshSocketClosedException()
                if (inbox.isNotEmpty()) return inbox.removeFirst()
                woken = false
                return null
            }
        } catch (_: InterruptedException) {
            Thread.currentThread().interrupt()
            throw MoshSocketClosedException()
        } finally {
            listenerHandle?.close()
        }
    }

    override fun wakeup() {
        lock.withLock {
            woken = true
            ready.signalAll()
        }
    }

    override fun rebind(bindAddress: String?, bindPort: Int) {
        lock.withLock {
            if (closed) throw MoshSocketClosedException()
            if (!started) throw MoshSocketException("Socket not opened")
            currentLocalPort = if (bindPort > 0) bindPort else currentLocalPort + 1
            rebinds.incrementAndGet()
            woken = true
            ready.signalAll()
        }
    }

    override fun setRemote(remote: UdpRemoteAddress) {
        // No-op for linked in-memory socket pair.
    }

    override fun close() {
        lock.withLock {
            closed = true
            started = false
            inbox.clear()
            ready.signalAll()
        }
    }

    companion object {
        fun createLinkedPair(clock: MoshClock = SystemMoshClock): Pair<InMemoryMoshUdpSocket, InMemoryMoshUdpSocket> {
            val left = InMemoryMoshUdpSocket(clock = clock, initialLocalPort = 50001)
            val right = InMemoryMoshUdpSocket(clock = clock, initialLocalPort = 60001)
            left.link(right)
            right.link(left)
            return left to right
        }
    }
}
