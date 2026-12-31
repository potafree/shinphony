package net.potafree.shinphony.native.screencodec

import java.io.Closeable
import java.io.IOException
import java.util.concurrent.atomic.AtomicLong

/**
 * Thread-safe, non-blocking C++ IPv4/IPv6 UDP media socket backed by atomic refcounting
 * and `wake_pipe[2]` so `recvFrom(timeoutMs = -1)` blocks with 0 idle wakeups/sec and
 * `close()` unblocks any waiting reader in 0 ms without UAF.
 */
class ScreenUdpSocketNative private constructor(
    initialHandle: Long,
) : Closeable {
    private val handleRef = AtomicLong(initialHandle)

    val isClosed: Boolean
        get() = handleRef.get() == 0L

    fun localPort(): Int {
        val handle = handleRef.get()
        if (handle == 0L) return 0
        return ScreenCodecNative.nativeUdpLocalPort(handle)
    }

    fun setPeer(host: String, port: Int): Boolean {
        val normalized = ScreenUdpSocketContract.normalizeHost(host)
        require(normalized.isNotBlank()) { "host must not be blank" }
        require(ScreenUdpSocketContract.isValidPort(port)) { "port must be in 1..65535, got $port" }
        val handle = handleRef.get()
        if (handle == 0L) return false
        return ScreenCodecNative.nativeUdpSetPeer(handle, normalized, port)
    }

    fun sendTo(
        host: String,
        port: Int,
        data: ByteArray,
        offset: Int = 0,
        length: Int = data.size - offset,
    ): Int {
        val normalized = ScreenUdpSocketContract.normalizeHost(host)
        ScreenUdpSocketContract.validateSendArgs(
            host = normalized,
            port = port,
            dataLength = data.size,
            offset = offset,
            length = length,
        )
        val handle = handleRef.get()
        if (handle == 0L) return -1
        return ScreenCodecNative.nativeUdpSendTo(handle, normalized, port, data, offset, length)
    }

    fun recvFrom(maxBytes: Int, timeoutMs: Int = -1): ScreenUdpDatagram? {
        val clampedMax = ScreenUdpSocketContract.validateRecvMaxBytes(maxBytes)
        val handle = handleRef.get()
        if (handle == 0L) return null
        return ScreenCodecNative.nativeUdpRecvFrom(handle, clampedMax, timeoutMs)
    }

    override fun close() {
        val handle = handleRef.getAndSet(0L)
        if (handle != 0L) {
            ScreenCodecNative.nativeUdpClose(handle)
        }
    }

    companion object {
        fun open(bindPort: Int = 0, preferIpv6: Boolean = true): ScreenUdpSocketNative {
            require(ScreenUdpSocketContract.isValidBindPort(bindPort)) {
                "bindPort must be in 0..65535, got $bindPort"
            }
            ScreenCodecNative.ensureLoaded()
            val handle = ScreenCodecNative.nativeUdpOpen(bindPort, preferIpv6)
            if (handle == 0L) {
                throw IOException("Failed to open native UDP socket on port $bindPort")
            }
            return ScreenUdpSocketNative(handle)
        }
    }
}
