package net.potafree.shinphony.core.sessions

import java.util.concurrent.atomic.AtomicBoolean
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.runTest
import net.potafree.shinphony.core.connect.SshShellChannel
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

@OptIn(ExperimentalCoroutinesApi::class)
class SshTerminalTransportTest {

    @Test
    fun `streams channel output chunks in order and stops cleanly on EOF`() = runTest {
        val dispatcher = UnconfinedTestDispatcher(testScheduler)
        val fake = FakeShellChannel()
        val transport = SshTerminalTransport(fake, readDispatcher = dispatcher)
        val received = mutableListOf<String>()

        val collector = launch(dispatcher) {
            transport.output.collect { bytes ->
                received += bytes.toString(Charsets.UTF_8)
            }
        }

        transport.start(this)
        assertEquals(TerminalTransportState.RUNNING, transport.state.value)

        fake.push("hello ".toByteArray())
        fake.push("world\r\n".toByteArray())
        fake.markEof()
        testScheduler.advanceUntilIdle()

        assertEquals(listOf("hello ", "world\r\n"), received)
        assertEquals(TerminalTransportState.CLOSED, transport.state.value)

        collector.cancel()
        transport.close()
        assertTrue(fake.closed.get())
    }

    @Test
    fun `forwards full send payload across partial writes and delegates resize`() = runTest {
        val dispatcher = UnconfinedTestDispatcher(testScheduler)
        val fake = FakeShellChannel(maxWritePerCall = 3)
        val transport = SshTerminalTransport(fake, readDispatcher = dispatcher)

        transport.send("ls -la\n".toByteArray())
        transport.resize(132, 43)
        transport.close()
        transport.close() // idempotent

        assertEquals("ls -la\n", fake.written.toString(Charsets.UTF_8))
        assertEquals(listOf(132 to 43), fake.resizes)
        assertTrue(fake.closed.get())
        assertEquals(TerminalTransportState.CLOSED, transport.state.value)
    }

    @Test
    fun `uses blocking read timeout -1L instead of 100ms polling loop`() = runTest {
        val dispatcher = UnconfinedTestDispatcher(testScheduler)
        val fake = FakeShellChannel()
        val transport = SshTerminalTransport(fake, readDispatcher = dispatcher)

        transport.start(this)
        fake.push("ready".toByteArray())
        fake.markEof()
        testScheduler.advanceUntilIdle()
        transport.close()

        assertTrue(fake.readTimeouts.isNotEmpty())
        assertTrue(
            fake.readTimeouts.all { it == SshTerminalTransport.BLOCKING_READ_TIMEOUT_MS && it == -1L },
            "SshTerminalTransport must use blocking read (timeoutMs = -1L), saw ${fake.readTimeouts}",
        )
    }

    private class FakeShellChannel(
        private val maxWritePerCall: Int = Int.MAX_VALUE,
    ) : SshShellChannel {
        private val incoming = Channel<ByteArray?>(Channel.UNLIMITED)
        private val eof = AtomicBoolean(false)
        val closed = AtomicBoolean(false)
        val resizes = mutableListOf<Pair<Int, Int>>()
        val readTimeouts = mutableListOf<Long>()
        private val writtenBuf = mutableListOf<Byte>()
        val written: ByteArray get() = writtenBuf.toByteArray()

        override val isEof: Boolean get() = eof.get()

        fun push(bytes: ByteArray) {
            incoming.trySend(bytes)
        }

        fun markEof() {
            eof.set(true)
            incoming.trySend(null)
            incoming.close()
        }

        override suspend fun read(maxBytes: Int, timeoutMs: Long): ByteArray {
            readTimeouts += timeoutMs
            val next = incoming.receiveCatching().getOrNull() ?: return ByteArray(0)
            return next
        }

        override suspend fun write(data: ByteArray): Int {
            val count = minOf(data.size, maxWritePerCall)
            for (i in 0 until count) writtenBuf.add(data[i])
            return count
        }

        override suspend fun resize(cols: Int, rows: Int) {
            resizes += cols to rows
        }

        override suspend fun sendEof() {
            markEof()
        }

        override fun close() {
            closed.set(true)
            markEof()
        }
    }
}
