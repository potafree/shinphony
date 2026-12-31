package net.potafree.shinphony.feature.screen

import java.io.IOException
import java.util.concurrent.CopyOnWriteArrayList
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import net.potafree.shinphony.core.screenproto.ScreenCursorState
import net.potafree.shinphony.core.screenproto.ScreenFrameDecoder
import net.potafree.shinphony.core.screenproto.ScreenHostCodec
import net.potafree.shinphony.core.screenproto.ScreenHostMessage
import net.potafree.shinphony.core.screenproto.ScreenHostPlatform
import net.potafree.shinphony.core.screenproto.ScreenUDPOffer
import net.potafree.shinphony.core.screenproto.ScreenViewport
import net.potafree.shinphony.feature.screen.bridge.ScreenExecOutput
import net.potafree.shinphony.feature.screen.bridge.ScreenHostRemoteBridge
import net.potafree.shinphony.feature.screen.bridge.ScreenRenderBridge
import net.potafree.shinphony.feature.screen.bridge.ScreenTcpChannel

class FakeScreenTcpChannel : ScreenTcpChannel {
    private val incoming = Channel<ByteArray?>(Channel.UNLIMITED)
    private val decoder = ScreenFrameDecoder()
    private var pendingBytes: ByteArray = ByteArray(0)
    private var pendingOffset: Int = 0

    val sentMessages = CopyOnWriteArrayList<ScreenHostMessage>()
    val rawWritten = CopyOnWriteArrayList<ByteArray>()

    @Volatile
    var isClosed: Boolean = false
        private set

    fun enqueueFromHost(message: ScreenHostMessage) {
        incoming.trySend(message.encoded())
    }

    fun enqueueRaw(bytes: ByteArray) {
        incoming.trySend(bytes.copyOf())
    }

    fun enqueueEof() {
        incoming.trySend(null)
    }

    override suspend fun read(buffer: ByteArray): Int {
        if (pendingOffset >= pendingBytes.size) {
            val next = incoming.receive() ?: return -1
            pendingBytes = next
            pendingOffset = 0
        }
        val available = pendingBytes.size - pendingOffset
        val count = minOf(available, buffer.size)
        pendingBytes.copyInto(buffer, destinationOffset = 0, startIndex = pendingOffset, endIndex = pendingOffset + count)
        pendingOffset += count
        return count
    }

    override suspend fun write(data: ByteArray) {
        if (isClosed) throw IOException("channel closed")
        val copy = data.copyOf()
        rawWritten.add(copy)
        sentMessages.addAll(decoder.feed(copy))
    }

    override fun close() {
        if (!isClosed) {
            isClosed = true
            incoming.trySend(null)
        }
    }
}

data class RecordedVideoFrame(
    val captureMicros: ULong,
    val keyframe: Boolean,
    val frameSeq: Long?,
    val data: ByteArray,
)

class FakeScreenRenderBridge(
    var openUdpResult: Boolean = true,
) : ScreenRenderBridge {
    private val _eventTick = MutableStateFlow(0)
    val eventTick: StateFlow<Int> = _eventTick.asStateFlow()

    val submittedFormats = CopyOnWriteArrayList<Pair<ScreenHostCodec, List<ByteArray>>>()
    val submittedFrames = CopyOnWriteArrayList<RecordedVideoFrame>()
    val viewports = CopyOnWriteArrayList<Float>()
    val cursors = CopyOnWriteArrayList<ScreenCursorState>()
    val pauseStates = CopyOnWriteArrayList<Boolean>()

    @Volatile
    var openUdpCalls: Int = 0
        private set

    @Volatile
    var closeUdpCalls: Int = 0
        private set

    @Volatile
    var releaseCalls: Int = 0
        private set

    @Volatile
    var lastUdpHost: String? = null
        private set

    @Volatile
    var udpPacketSink: ((ByteArray) -> Unit)? = null
        private set

    val sentUdpDatagrams = CopyOnWriteArrayList<ByteArray>()

    @Volatile
    var onUdpSent: ((ByteArray) -> Unit)? = null

    override fun submitVideoFormat(codec: ScreenHostCodec, parameterSets: List<ByteArray>) {
        submittedFormats.add(codec to parameterSets.map { it.copyOf() })
        _eventTick.value++
    }

    override fun submitVideoFrame(
        captureMicros: ULong,
        keyframe: Boolean,
        frameSeq: Long?,
        data: ByteArray,
    ) {
        submittedFrames.add(RecordedVideoFrame(captureMicros, keyframe, frameSeq, data.copyOf()))
        _eventTick.value++
    }

    override fun updateViewport(viewport: ScreenViewport) {
        viewports.add(viewport.zoom)
        _eventTick.value++
    }

    override fun updateCursor(cursor: ScreenCursorState) {
        cursors.add(cursor)
        _eventTick.value++
    }

    override fun setPaused(paused: Boolean) {
        pauseStates.add(paused)
        _eventTick.value++
    }

    override fun openUdpMedia(
        offer: ScreenUDPOffer,
        remoteHost: String,
        onPacket: (ByteArray) -> Unit,
    ): Boolean {
        openUdpCalls++
        lastUdpHost = remoteHost
        udpPacketSink = onPacket
        _eventTick.value++
        return openUdpResult
    }

    override fun sendUdpMedia(datagram: ByteArray): Boolean {
        val copy = datagram.copyOf()
        sentUdpDatagrams.add(copy)
        onUdpSent?.invoke(copy)
        _eventTick.value++
        return true
    }

    override fun closeUdpMedia() {
        closeUdpCalls++
        udpPacketSink = null
        _eventTick.value++
    }

    override fun release() {
        releaseCalls++
        _eventTick.value++
    }
}

class FakeScreenHostRemoteBridge(
    var platform: ScreenHostPlatform = ScreenHostPlatform.MACOS,
    var hostAddress: String = "host.example.test",
    var skipUdpFastPath: Boolean = false,
    var execHandler: suspend (command: String, stdin: ByteArray?, timeoutMs: Long) -> ScreenExecOutput = { _, _, _ ->
        ScreenExecOutput(stdout = """{"v":1,"installed":true,"version":"1.2.3"}""")
    },
    var openTcpHandler: suspend (port: Int) -> ScreenTcpChannel = {
        FakeScreenTcpChannel()
    },
) : ScreenHostRemoteBridge {
    val recordedCommands = CopyOnWriteArrayList<Pair<String, String?>>()
    val recordedPlatforms = CopyOnWriteArrayList<ScreenHostPlatform>()
    val openedPorts = CopyOnWriteArrayList<Int>()

    override suspend fun exec(command: String, stdin: ByteArray?, timeoutMs: Long): ScreenExecOutput {
        recordedCommands.add(command to stdin?.toString(Charsets.UTF_8))
        return execHandler(command, stdin, timeoutMs)
    }

    override suspend fun openLoopbackTcp(port: Int): ScreenTcpChannel {
        openedPorts.add(port)
        return openTcpHandler(port)
    }

    override fun currentPlatform(): ScreenHostPlatform = platform

    override fun recordPlatform(platform: ScreenHostPlatform) {
        this.platform = platform
        recordedPlatforms.add(platform)
    }

    override fun remoteHostAddress(): String = hostAddress

    override fun shouldSkipUdpFastPath(): Boolean = skipUdpFastPath
}
