package net.potafree.shinphony.native.markdown

import net.potafree.shinphony.core.hcformat.*
import org.junit.Assert.*
import org.junit.Test

class NativeHcMessageParityTest {
    @Test fun exactSummariesAndCleanResults() {
        val sources = listOf(
            "<hc from=\"host:worker\" reach=\"reply\">hello &amp; 👋</hc>",
            "plain \u001b[31mred\u001b[0m &lt; \u202e",
            "<hc from=\"worker\">incomplete",
            "`<hc from=\"worker\">code</hc>`",
        )
        for (source in sources) {
            val bytes = source.toByteArray()
            for (opts in listOf(HcFormatOptions.STANDARD, HcFormatOptions.STANDARD + HcFormatOptions.ALLOW_TRUNCATED)) {
                for (cap in listOf(0, 7, 4096)) {
                    assertEquals(KotlinHcMessageBackend.formatSummary(bytes, opts, cap, cap, cap),
                        NativeHcMessageBackend.formatSummary(bytes, opts, cap, cap, cap))
                }
            }
            assertEquals(KotlinHcMessageBackend.cleanText(bytes, 7), NativeHcMessageBackend.cleanText(bytes, 7))
        }
        val invalid = byteArrayOf(0xff.toByte(), 0x00, 0x41)
        assertEquals(KotlinHcMessageBackend.cleanText(invalid), NativeHcMessageBackend.cleanText(invalid))
    }

    @Test fun documentSlicesAndWorkUnits() {
        val text = "before\n" + CoreEngineFixtures.messages(3) + "after"
        assertEquals(KotlinHcMessageBackend.parseDocument(text), NativeHcMessageBackend.parseDocument(text))
        assertEquals(listOf(HcDocumentSegment.Plain(text)), NativeHcMessageBackend.parseDocument(text, maxSegments = 1))
        val bytes = text.toByteArray()
        assertArrayEquals(KotlinHcMessageBackend.scanStats(bytes), NativeHcMessageBackend.scanStats(bytes))
        assertEquals(3, NativeHcMessageBackend.scanStats(bytes)[5])
    }

    @Test fun rawSegmentsAndAttributesRespectAtomicCap() {
        NativeMarkdownBridge.ensureLoaded()
        val source = "a<hc from='t7 review' x='2'>body</hc>z".toByteArray()
        val wire = WireReader(NativeMarkdownBridge.parseHc(source, 0, 3, 2))
        assertEquals(HcStatus.OK.ordinal, wire.int())
        assertEquals(3, wire.int())
        assertEquals(3, wire.int())
        assertEquals(2, wire.int())
        assertEquals(2, wire.int())
        val base = 32 + 104
        assertEquals(0, wire.buffer.getInt(base + 96))
        assertEquals(2, wire.buffer.getInt(base + 100))
        assertEquals("body", String(source, wire.buffer.getInt(base + 24), wire.buffer.getInt(base + 28)))
        assertEquals(2, wire.buffer.getInt(base + 84))
        assertEquals(6, wire.buffer.getInt(base + 92))
        val attr = 32 + 3 * 104 + 16
        assertEquals("x", String(source, wire.buffer.getInt(attr), wire.buffer.getInt(attr + 4)))
        assertEquals("2", String(source, wire.buffer.getInt(attr + 8), wire.buffer.getInt(attr + 12)))
        val short = WireReader(NativeMarkdownBridge.parseHc(source, 0, 3, 1))
        assertEquals(HcStatus.ERR_CAP_EXCEEDED.ordinal, short.int())
        assertEquals(1, short.int())
        assertEquals(3, short.int())
        assertEquals(0, short.int())
        assertEquals(2, short.int())
    }

    @Test fun adversarialScannerWorkRemainsLinear() {
        for (source in listOf("<hc/>".repeat(20_480), "<hc ".repeat(25_600), "<hc>".repeat(25_600),
            "\u001b]" + "x".repeat(102398))) {
            val bytes = source.toByteArray()
            val stats = NativeHcMessageBackend.scanStats(bytes)
            assertEquals(bytes.size, stats[6])
            assertTrue(stats[7] <= 4 * bytes.size)
        }
    }
}
