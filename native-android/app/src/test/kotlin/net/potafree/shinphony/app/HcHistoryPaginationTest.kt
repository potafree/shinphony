package net.potafree.shinphony.app

import net.potafree.shinphony.feature.filesgit.parseHcHistoryChunk
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class HcHistoryPaginationTest {
    private fun message(id: Int) = "<hc from=\"a\" to=\"b\" kind=\"task\">Message $id</hc>"
    private fun chunk(lines: Int, vararg ids: Int): String =
        (List((lines - ids.size).coerceAtLeast(0)) { "terminal output" } + ids.map(::message)).joinToString("\n")

    @Test fun threeSuccessivePagesDeduplicateAndContinueAcrossSparseMessages() {
        var entries = parseHcHistoryChunk(chunk(200, 3, 4))
        assertEquals(listOf("Message 4", "Message 3"), entries.map { it.cleanedText })
        var next = mergeHcHistoryPage(entries, chunk(400, 2, 3, 4), 400)
        assertEquals(listOf("Message 4", "Message 3", "Message 2"), next.entries.map { it.cleanedText })
        assertTrue(next.hasMore)
        entries = next.entries
        next = mergeHcHistoryPage(entries, chunk(600, 2, 3, 4), 600)
        assertEquals(listOf("Message 4", "Message 3", "Message 2"), next.entries.map { it.cleanedText })
        assertTrue("Sparse page filled the requested line window", next.hasMore)
        next = mergeHcHistoryPage(next.entries, chunk(800, 1, 2, 3, 4), 800)
        assertEquals(listOf("Message 4", "Message 3", "Message 2", "Message 1"), next.entries.map { it.cleanedText })
        assertTrue(next.hasMore)
        next = mergeHcHistoryPage(next.entries, chunk(1200, 0, 1, 2, 3, 4), 1200)
        assertEquals(listOf("Message 4", "Message 3", "Message 2", "Message 1", "Message 0"), next.entries.map { it.cleanedText })
        assertFalse("The line cap must terminate pagination", next.hasMore)
    }

    @Test fun partialPageWithNoNewMessagesTerminatesPagination() {
        val entries = parseHcHistoryChunk(chunk(200, 1))
        assertFalse(mergeHcHistoryPage(entries, chunk(200, 1), 400).hasMore)
    }
}
