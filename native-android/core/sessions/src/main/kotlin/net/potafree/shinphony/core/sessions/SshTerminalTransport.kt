package net.potafree.shinphony.core.sessions

import java.io.IOException
import java.util.concurrent.atomic.AtomicBoolean
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.yield
import net.potafree.shinphony.core.connect.SshShellChannel

enum class TerminalTransportState {
    IDLE,
    RUNNING,
    CLOSED,
}

/**
 * Bridges [SshShellChannel] into an event-driven coroutine stream with zero polling timers.
 * Stops cleanly on EOF, coroutine cancellation, or [close].
 */
class SshTerminalTransport(
    private val channel: SshShellChannel,
    private val readDispatcher: CoroutineDispatcher = Dispatchers.IO,
    private val readChunkSize: Int = SshShellChannel.DEFAULT_READ_BYTES,
    private val readTimeoutMs: Long = BLOCKING_READ_TIMEOUT_MS,
) : AutoCloseable {
    private val _output = MutableSharedFlow<ByteArray>(extraBufferCapacity = 64)
    val output: SharedFlow<ByteArray> = _output.asSharedFlow()

    private val _state = MutableStateFlow(TerminalTransportState.IDLE)
    val state: StateFlow<TerminalTransportState> = _state.asStateFlow()

    private val started = AtomicBoolean(false)
    private val closed = AtomicBoolean(false)

    @Volatile
    private var readerJob: Job? = null

    fun start(scope: CoroutineScope) {
        if (closed.get() || !started.compareAndSet(false, true)) return
        _state.value = TerminalTransportState.RUNNING
        readerJob = scope.launch(readDispatcher) {
            try {
                while (isActive && !closed.get()) {
                    val chunk = channel.read(readChunkSize, readTimeoutMs)
                    if (chunk.isNotEmpty()) {
                        _output.emit(chunk)
                    } else if (channel.isEof) {
                        break
                    } else {
                        yield()
                    }
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Throwable) {
                // Channel closed or errored; transition cleanly to CLOSED below.
            } finally {
                _state.value = TerminalTransportState.CLOSED
            }
        }
    }

    suspend fun send(bytes: ByteArray) {
        if (bytes.isEmpty()) return
        if (closed.get()) throw IOException("Terminal transport is closed")
        var offset = 0
        while (offset < bytes.size) {
            val slice = if (offset == 0) bytes else bytes.copyOfRange(offset, bytes.size)
            val written = channel.write(slice)
            if (written <= 0) {
                throw IOException("SSH shell channel accepted 0 bytes")
            }
            offset += written
        }
    }

    suspend fun resize(cols: Int, rows: Int) {
        if (closed.get()) return
        channel.resize(cols, rows)
    }

    override fun close() {
        if (!closed.compareAndSet(false, true)) return
        readerJob?.cancel()
        readerJob = null
        runCatching { channel.close() }
        _state.value = TerminalTransportState.CLOSED
    }

    companion object {
        const val BLOCKING_READ_TIMEOUT_MS: Long = -1L
    }
}
