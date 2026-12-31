package net.potafree.shinphony

import android.util.Log
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import net.potafree.shinphony.core.hcformat.KotlinHcMessageBackend
import net.potafree.shinphony.core.markdown.*
import net.potafree.shinphony.core.mosh.OcbCipher
import net.potafree.shinphony.core.mosh.OcbNonce
import net.potafree.shinphony.core.screenproto.*
import net.potafree.shinphony.native.ghostty.GhosttyTerminalSession
import net.potafree.shinphony.native.markdown.*
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class CoreEngineDeviceBenchmarkTest {
    @Test fun markdown() {
        for ((name, fixture) in listOf(
            "guide" to CoreEngineFixtures.guideFixture(150 * 1024),
            "dense" to CoreEngineFixtures.denseFixture(150 * 1024),
        )) {
            val (kotlin, native) = compare(20, false,
                { KotlinMarkdownParserBackend.parse(fixture).blocks.isNotEmpty() },
                { NativeMarkdownBackend.parse(fixture).blocks.isNotEmpty() },
            )
            report("markdown_$name bytes=${fixture.toByteArray().size} kotlin_mean_ms=$kotlin native_mean_ms=$native")
        }
    }

    @Test fun mermaid() {
        for ((nodes, runs) in listOf(120 to 31, 600 to 15)) {
            val fixture = CoreEngineFixtures.flowchart(nodes)
            val options = MermaidLayoutOptions()
            val (kotlin, native) = compare(runs, true,
                { (KotlinMermaidLayoutBackend.layoutWithSharedLimits(fixture, options) as MermaidResult.Success).drawList.nodeCount == nodes },
                { (NativeMermaidBackend.layout(fixture, options) as MermaidResult.Success).drawList.nodeCount == nodes },
            )
            report("mermaid_$nodes kotlin_median_ms=$kotlin native_median_ms=$native")
        }
    }

    @Test fun hcMessages() {
        val source = CoreEngineFixtures.messages(2000).toByteArray()
        val (kotlin, native) = compare(20, false,
            { KotlinHcMessageBackend.scanStats(source)[5] == 2000 },
            { NativeHcMessageBackend.scanStats(source)[5] == 2000 },
        )
        report("hc_2000 bytes=${source.size} kotlin_mean_ms=$kotlin native_mean_ms=$native")
        val malformed = CoreEngineFixtures.malformed(50_000).toByteArray()
        val stats = NativeHcMessageBackend.scanStats(malformed)
        assertEquals(malformed.size, stats[6])
        assertTrue(stats[7] <= 4 * malformed.size)
        val (kotlinStress, nativeStress) = compare(20, false,
            { KotlinHcMessageBackend.scanStats(malformed)[7] <= 4 * malformed.size },
            { NativeHcMessageBackend.scanStats(malformed)[7] <= 4 * malformed.size },
        )
        report("hc_bounded bytes=${malformed.size} scanned=${stats[6]} work_units=${stats[7]} kotlin_mean_ms=$kotlinStress native_mean_ms=$nativeStress")
    }

    @Test fun ghostty() {
        val line = "\u001b[1;32mShinphony terminal \u001b[0mhello\r\n".toByteArray()
        val source = ByteArray(4 * 1024 * 1024) { line[it % line.size] }
        val ms = measure(5, false) {
            GhosttyTerminalSession.create(cols = 80, rows = 24).use {
                it.write(source)
                it.viewportState().cols == 80
            }
        }
        report("ghostty bytes=${source.size} mean_ms=$ms mib_s=${4.0 / (ms / 1000.0)}")
    }

    @Test fun moshOcb() {
        val count = 10_000
        val payload = ByteArray(128) { it.toByte() }
        val cipher = OcbCipher(ByteArray(16) { it.toByte() })
        val start = System.nanoTime()
        repeat(count) { i ->
            val nonce = OcbNonce.from(messageId = 0, sequence = i.toLong())
            val sealed = cipher.seal(payload, nonce)
            assertArrayEquals(payload, cipher.open(sealed.ciphertext, nonce, sealed.tag))
        }
        val elapsed = System.nanoTime() - start
        report("mosh_ocb packets=$count bytes_per_packet=${payload.size} packets_s=${count * 1e9 / elapsed} us_pkt=${elapsed / 1e3 / count}")
    }

    @Test fun screenUdpFec() {
        val count = 100
        val frame = ByteArray(64 * 1024) { (it * 13).toByte() }
        val sessionId = 42uL
        val keys = ScreenUDPSessionKeys(ByteArray(32) { it.toByte() }, sessionId)
        val host = ScreenUDPSecureChannel(keys, sessionId, ScreenUDPSecureChannel.Side.HOST)
        val client = ScreenUDPSecureChannel(keys, sessionId, ScreenUDPSecureChannel.Side.CLIENT)
        val reassembler = ScreenUDPReassembler()
        val start = System.nanoTime()
        repeat(count) { i ->
            val packets = ScreenUDPSharder.packetize(
                ScreenUDPFrameInfo(frameSeq = i.toLong() + 1, flags = ScreenUDPWire.FLAG_KEYFRAME),
                frame, ScreenUDPFecParams(maxK = 16, m = 1),
            )
            for (packet in packets) {
                val sealed = requireNotNull(host.seal(packet.type, packet.inner))
                val opened = client.openDetailed(sealed) as ScreenUDPSecureChannel.Opened.Ok
                // Drop one data shard per block after authenticating to exercise parity recovery.
                if (packet.header.shardIdx != 0) reassembler.onShard(opened.inner, nowUs = i * 1000L)
            }
            assertArrayEquals(frame, reassembler.takeCompleted().single().envelope)
        }
        val elapsed = System.nanoTime() - start
        val bytes = count * frame.size
        report("screen_udp_fec frames=$count bytes=$bytes mib_s=${bytes / 1048576.0 * 1e9 / elapsed} us_frame=${elapsed / 1e3 / count}")
        host.wipe()
        client.wipe()
        keys.wipe()
    }

    private fun compare(runs: Int, median: Boolean, kotlin: () -> Boolean, native: () -> Boolean): Pair<Double, Double> {
        repeat(10) {
            assertTrue(kotlin())
            assertTrue(native())
        }
        val before = DoubleArray(runs)
        val after = DoubleArray(runs)
        repeat(runs) { i ->
            if (i % 2 == 0) {
                before[i] = sample(kotlin)
                after[i] = sample(native)
            } else {
                after[i] = sample(native)
                before[i] = sample(kotlin)
            }
        }
        fun aggregate(values: DoubleArray) = if (median) values.sorted()[runs / 2] else values.average()
        return aggregate(before) to aggregate(after)
    }

    private fun sample(run: () -> Boolean): Double {
        val start = System.nanoTime()
        val valid = run()
        val elapsed = System.nanoTime() - start
        assertTrue(valid)
        return elapsed / 1e6
    }

    private fun measure(runs: Int, median: Boolean, block: () -> Boolean): Double {
        repeat(10) { assertTrue(block()) }
        val samples = List(runs) {
            val start = System.nanoTime()
            val valid = block()
            val elapsed = System.nanoTime() - start
            assertTrue(valid)
            elapsed / 1e6
        }
        return if (median) samples.sorted()[runs / 2] else samples.average()
    }

    private fun report(message: String) {
        val line = "CORE_BENCH: $message"
        Log.i("CORE_BENCH", line)
        InstrumentationRegistry.getInstrumentation().sendStatus(0, android.os.Bundle().apply {
            putString("stream", "$line\n")
        })
    }
}
