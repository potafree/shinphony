package net.potafree.shinphony.native.screencodec

import android.view.Surface

internal object ScreenCodecNative {
    private val loaded: Unit by lazy {
        System.loadLibrary("shin_screen_codec")
    }

    fun ensureLoaded() {
        loaded
    }

    @JvmStatic
    fun createDatagram(data: ByteArray, hostAsciiBytes: ByteArray, port: Int): ScreenUdpDatagram =
        ScreenUdpDatagram(
            data = data,
            host = String(hostAsciiBytes, Charsets.US_ASCII),
            port = port,
        )

    @JvmStatic
    external fun nativeGlCreate(): Long

    @JvmStatic
    external fun nativeGlDestroy(handle: Long)

    @JvmStatic
    external fun nativeGlSurfaceCreated(handle: Long, surface: Surface, width: Int, height: Int): Int

    @JvmStatic
    external fun nativeGlSurfaceChanged(handle: Long, width: Int, height: Int)

    @JvmStatic
    external fun nativeGlSurfaceDestroyed(handle: Long)

    @JvmStatic
    external fun nativeGlUpdateCursorTexture(
        handle: Long,
        rgbaBytes: ByteArray?,
        width: Int,
        height: Int,
    ): Boolean

    @JvmStatic
    external fun nativeGlRenderFrame(
        handle: Long,
        texMatrix: FloatArray,
        hasVideoFrame: Boolean,
        frameX: Float,
        frameY: Float,
        frameW: Float,
        frameH: Float,
        cursorVisible: Boolean,
        cursorX: Float,
        cursorY: Float,
        cursorW: Float,
        cursorH: Float,
    ): Boolean

    @JvmStatic
    external fun nativeGlReadStats(handle: Long): LongArray?

    @JvmStatic
    external fun nativeUdpOpen(bindPort: Int, preferIpv6: Boolean): Long

    @JvmStatic
    external fun nativeUdpLocalPort(handle: Long): Int

    @JvmStatic
    external fun nativeUdpSetPeer(handle: Long, host: String, port: Int): Boolean

    @JvmStatic
    external fun nativeUdpSendTo(
        handle: Long,
        host: String,
        port: Int,
        data: ByteArray,
        offset: Int,
        length: Int,
    ): Int

    @JvmStatic
    external fun nativeUdpRecvFrom(handle: Long, maxBytes: Int, timeoutMs: Int): ScreenUdpDatagram?

    @JvmStatic
    external fun nativeUdpClose(handle: Long)
}
