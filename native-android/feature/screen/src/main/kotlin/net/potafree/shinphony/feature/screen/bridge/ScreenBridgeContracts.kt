package net.potafree.shinphony.feature.screen.bridge

import java.io.Closeable
import net.potafree.shinphony.core.screenproto.ScreenCursorState
import net.potafree.shinphony.core.screenproto.ScreenHostCodec
import net.potafree.shinphony.core.screenproto.ScreenHostPlatform
import net.potafree.shinphony.core.screenproto.ScreenUDPOffer
import net.potafree.shinphony.core.screenproto.ScreenViewport

/**
 * Output of executing a remote Hook CLI command over SSH.
 */
data class ScreenExecOutput(
    val stdout: String,
    val stderr: String = "",
    val exitCode: Int = 0,
)

/**
 * Blocking/suspending bidirectional loopback TCP channel carrying Engine C wire frames.
 * Implementations must suspend or block on [read] with zero polling sleeps.
 */
interface ScreenTcpChannel : Closeable {
    /**
     * Reads up to [buffer.size] bytes into [buffer].
     * Returns the number of bytes read, or `-1` on EOF.
     */
    suspend fun read(buffer: ByteArray): Int

    /**
     * Writes all [data] bytes to the remote Engine C loopback socket.
     */
    suspend fun write(data: ByteArray)

    override fun close()
}

/**
 * Rendering and UDP media transport seam implemented by `:native:screen-codec` in `:app` (Wave 3.3).
 * `:feature:screen` has zero direct dependencies on `:native:*`.
 */
interface ScreenRenderBridge {
    fun submitVideoFormat(codec: ScreenHostCodec, parameterSets: List<ByteArray>) {}

    fun submitVideoFrame(
        captureMicros: ULong,
        keyframe: Boolean,
        frameSeq: Long?,
        data: ByteArray,
    )

    fun updateViewport(viewport: ScreenViewport)

    fun updateCursor(cursor: ScreenCursorState)

    fun setPaused(paused: Boolean)

    /**
     * Opens the optional UDP Media v1 path using [offer] and forwards received datagrams to [onPacket].
     * Returns `true` when the UDP socket opened cleanly, or `false` to stay on SSH TCP fallback.
     */
    fun openUdpMedia(
        offer: ScreenUDPOffer,
        remoteHost: String,
        onPacket: (ByteArray) -> Unit,
    ): Boolean

    fun sendUdpMedia(datagram: ByteArray): Boolean = false

    fun closeUdpMedia()

    fun release()
}

/**
 * Remote SSH command, loopback port-forward, and host platform seam used by `ScreenSessionController`.
 * `currentPlatform` / `recordPlatform` keep `ServerPlatformStore` synchronized on both success and error paths
 * (PR #1068 parity).
 */
interface ScreenHostRemoteBridge {
    suspend fun exec(
        command: String,
        stdin: ByteArray? = null,
        timeoutMs: Long = 15_000L,
    ): ScreenExecOutput

    suspend fun openLoopbackTcp(port: Int): ScreenTcpChannel

    fun currentPlatform(): ScreenHostPlatform

    fun recordPlatform(platform: ScreenHostPlatform)

    fun remoteHostAddress(): String = "127.0.0.1"

    fun shouldSkipUdpFastPath(): Boolean = false
}
