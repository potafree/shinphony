package net.potafree.shinphony.core.hcformat

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.DynamicTest
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.TestFactory
import java.io.File

class HcMessageFormatterTest {

    private data class Vector(
        val name: String,
        val input: String,
        val options: Int,
        val isHc: Boolean,
        val sender: String,
        val body: String,
        val reach: String,
        val isTruncated: Boolean,
    )

    private fun locateVectorsFile(): File {
        val candidates = listOf(
            File("../../../native-ios/Packages/ShinHcFormat/testdata/vectors.json"),
            File("../../native-ios/Packages/ShinHcFormat/testdata/vectors.json"),
            File("native-ios/Packages/ShinHcFormat/testdata/vectors.json"),
        )
        return candidates.firstOrNull { it.isFile }
            ?: error("Could not locate native-ios/Packages/ShinHcFormat/testdata/vectors.json from ${File(".").absolutePath}")
    }

    private fun loadVectors(): List<Vector> {
        val json = locateVectorsFile().readText(Charsets.UTF_8)
        val rows = MinimalJsonArrayParser(json).parseVectorArray()
        assertTrue(rows.size >= 36, "Expected at least 36 golden vectors, got ${rows.size}")
        return rows.map { row ->
            Vector(
                name = row[0] as String,
                input = row[1] as String,
                options = (row[2] as Number).toInt(),
                isHc = (row[3] as Number).toInt() != 0,
                sender = row[4] as String,
                body = row[5] as String,
                reach = row[6] as String,
                isTruncated = (row[7] as Number).toInt() != 0,
            )
        }
    }

    @TestFactory
    fun goldenVectorsMatchExactly(): List<DynamicTest> =
        loadVectors().map { v ->
            DynamicTest.dynamicTest("vector: ${v.name}") {
                val summary = HcMessageFormatter.summarize(
                    text = v.input,
                    options = HcFormatOptions(v.options),
                )
                assertEquals(v.isHc, summary.isHc, "[${v.name}] isHc")
                assertEquals(v.sender, summary.sender, "[${v.name}] sender")
                assertEquals(v.body, summary.body, "[${v.name}] body")
                assertEquals(v.reach, summary.reach, "[${v.name}] reach")
                assertEquals(v.isTruncated, summary.isTruncated, "[${v.name}] isTruncated")
            }
        }

    @Test
    fun emptyInputProducesNoMatchEmptySummary() {
        val summary = HcMessageFormatter.summarize("")
        assertFalse(summary.isHc)
        assertEquals("", summary.sender)
        assertEquals("", summary.body)
        assertEquals("", summary.reach)
        assertFalse(summary.isTruncated)
    }

    @Test
    fun controlCharactersAndBidiControlsAreStripped() {
        val raw = "<hc from='t9 a\u0000\u0007\u202eb' reach='\u2066r\u2069'>ok\u0001\u007f\u0085!</hc>"
        val summary = HcMessageFormatter.summarize(raw)
        assertTrue(summary.isHc)
        assertEquals("ab (t9)", summary.sender)
        assertEquals("r", summary.reach)
        assertEquals("ok!", summary.body)
        assertFalse(summary.isTruncated)
    }

    @Test
    fun nestedQuotesAndSingleQuotedAttributes() {
        val raw = "<hc from=\"he said 'hi' > all\" reach='a \"b\" c'>body</hc>"
        val summary = HcMessageFormatter.summarize(raw)
        assertTrue(summary.isHc)
        assertEquals("he said 'hi' > all", summary.sender)
        assertEquals("a \"b\" c", summary.reach)
        assertEquals("body", summary.body)
    }

    @Test
    fun utf8MultibyteAndEmojiSurviveTruncationBoundary() {
        val raw = "<hc>你好🙂world</hc>"
        val full = HcMessageFormatter.summarize(raw)
        assertEquals("你好🙂world", full.body)
        assertFalse(full.isTruncated)

        // 7 bytes fits "你好" (6 bytes) but cannot fit "🙂" (4 bytes) without cutting scalar.
        val truncated = HcMessageFormatter.summarize(raw, maxBodyBytes = 7)
        assertEquals("你好", truncated.body)
        assertTrue(truncated.isTruncated)
    }

    @Test
    fun invalidUtf8BytesBecomeReplacementCharacter() {
        val invalid = byteArrayOf('A'.code.toByte(), 0xFF.toByte(), 'B'.code.toByte())
        val cleaned = HcMessageFormatter.cleanText(invalid)
        assertEquals(HcStatus.OK, cleaned.status)
        assertEquals("A\uFFFDB", cleaned.text)
    }

    @Test
    fun parseDocumentSplitsPlainAndHcMessages() {
        val doc = "before <hc from='t3 bot'>hi</hc> mid <hc>two</hc> after"
        val segments = HcMessageFormatter.parseDocument(doc)
        assertEquals(5, segments.size)
        assertEquals(HcDocumentSegment.Plain("before "), segments[0])
        val first = (segments[1] as HcDocumentSegment.HcMessage).message
        assertEquals("bot (t3)", first.sender)
        assertEquals("hi", first.body)
        assertEquals(HcDocumentSegment.Plain(" mid "), segments[2])
        val second = (segments[3] as HcDocumentSegment.HcMessage).message
        assertEquals("", second.sender)
        assertEquals("two", second.body)
        assertEquals(HcDocumentSegment.Plain(" after"), segments[4])
    }

    @Test
    fun parseDocumentFallsBackToSinglePlainSpanOnIncompleteOrMalformed() {
        val incomplete = "lead <hc>partial"
        assertEquals(listOf(HcDocumentSegment.Plain(incomplete)), HcMessageFormatter.parseDocument(incomplete))
        val plain = "just plain text"
        assertEquals(listOf(HcDocumentSegment.Plain(plain)), HcMessageFormatter.parseDocument(plain))
    }

    private class MinimalJsonArrayParser(private val src: String) {
        private var i = 0

        fun parseVectorArray(): List<List<Any>> {
            skipWs()
            expect('[')
            val outer = mutableListOf<List<Any>>()
            skipWs()
            if (peek() == ']') {
                i++
                return outer
            }
            while (true) {
                skipWs()
                outer.add(parseRow())
                skipWs()
                when (val c = next()) {
                    ',' -> continue
                    ']' -> return outer
                    else -> error("Expected ',' or ']' at $i, got '$c'")
                }
            }
        }

        private fun parseRow(): List<Any> {
            expect('[')
            val row = mutableListOf<Any>()
            skipWs()
            if (peek() == ']') {
                i++
                return row
            }
            while (true) {
                skipWs()
                row.add(if (peek() == '"') parseString() else parseInt())
                skipWs()
                when (val c = next()) {
                    ',' -> continue
                    ']' -> return row
                    else -> error("Expected ',' or ']' at $i, got '$c'")
                }
            }
        }

        private fun parseString(): String {
            expect('"')
            val sb = StringBuilder()
            while (true) {
                val c = next()
                when (c) {
                    '"' -> return sb.toString()
                    '\\' -> {
                        when (val esc = next()) {
                            '"' -> sb.append('"')
                            '\\' -> sb.append('\\')
                            '/' -> sb.append('/')
                            'b' -> sb.append('\b')
                            'f' -> sb.append('\u000C')
                            'n' -> sb.append('\n')
                            'r' -> sb.append('\r')
                            't' -> sb.append('\t')
                            'u' -> {
                                val hex = src.substring(i, i + 4)
                                i += 4
                                sb.append(hex.toInt(16).toChar())
                            }
                            else -> error("Unknown escape '\\$esc' at $i")
                        }
                    }
                    else -> sb.append(c)
                }
            }
        }

        private fun parseInt(): Int {
            val start = i
            if (peek() == '-') i++
            while (i < src.length && src[i].isDigit()) i++
            return src.substring(start, i).toInt()
        }

        private fun skipWs() {
            while (i < src.length && src[i].isWhitespace()) i++
        }

        private fun peek(): Char = src[i]
        private fun next(): Char = src[i++]
        private fun expect(ch: Char) {
            val actual = next()
            require(actual == ch) { "Expected '$ch' at ${i - 1}, got '$actual'" }
        }
    }
}
