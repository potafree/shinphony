package net.potafree.shinphony.core.notify

import org.junit.jupiter.api.Assertions.assertArrayEquals
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class QuestionParserTest {

    @Test
    fun parsesNumberedOptionsFromDetailsAndCapsAtNine() {
        val body = (1..12).joinToString("\n") { "$it. Choice $it" }
        val question = QuestionParser.parse(
            mapOf(
                "category" to "question",
                "title" to "Pick a target environment",
                "body" to body,
            ),
        )
        assertNotNull(question)
        assertEquals("Pick a target environment", question!!.text)
        assertFalse(question.multiple)
        assertEquals(9, question.options.size)
        assertEquals("Choice 1", question.options.first())
        assertEquals("Choice 9", question.options.last())
    }

    @Test
    fun parsesLetteredChoicesAndYesNoPrompts() {
        val lettered = QuestionParser.parse(
            mapOf(
                "category" to "question",
                "title" to "Select action",
                "body" to "a. Allow\nb. Deny\nc. Skip",
            ),
        )
        assertNotNull(lettered)
        assertEquals(listOf("Allow", "Deny", "Skip"), lettered!!.options)

        val parenLettered = QuestionParser.parse(
            mapOf(
                "category" to "question",
                "title" to "Select mode",
                "body" to "A) Fast\nB) Safe",
            ),
        )
        assertNotNull(parenLettered)
        assertEquals(listOf("Fast", "Safe"), parenLettered!!.options)

        val yesNo = QuestionParser.parse(
            mapOf(
                "category" to "question",
                "title" to "Proceed with migration? [y/N]",
                "body" to "",
            ),
        )
        assertNotNull(yesNo)
        assertEquals(listOf("Yes", "No"), yesNo!!.options)
    }

    @Test
    fun parsesMultiQuestionBodyAsReadOnlyAndRejectsUnsafeOrNonQuestionDetails() {
        val multi = QuestionParser.parse(
            mapOf(
                "category" to "question",
                "title" to "2 questions",
                "body" to "1. Region?\n2. Size?",
            ),
        )
        assertNotNull(multi)
        assertTrue(multi!!.multiple)
        assertTrue(multi.options.isEmpty())
        assertEquals("1. Region?\n2. Size?", multi.body)

        assertNull(QuestionParser.parse(mapOf("category" to "task_complete", "title" to "Done", "body" to "")))
        assertNull(QuestionParser.parse(mapOf("category" to "question", "title" to "", "body" to "")))
        assertNull(QuestionParser.parse(mapOf("category" to "question", "title" to "A".repeat(401), "body" to "")))
        assertNull(QuestionParser.parse(mapOf("category" to "question", "title" to "Bad\u202Etitle", "body" to "")))
        assertNull(
            QuestionParser.fromPushPayload(
                mapOf(
                    "status" to "completed",
                    "details" to mapOf("category" to "question", "title" to "Ignore", "body" to "1. Yes"),
                ),
            ),
        )
        val attentionQ = QuestionParser.fromPushPayload(
            mapOf(
                "status" to "attention",
                "details" to mapOf("category" to "question", "title" to "Deploy?", "body" to "1. Allow\n2. Deny"),
            ),
        )
        assertNotNull(attentionQ)
        assertEquals(listOf("Allow", "Deny"), attentionQ!!.options)
    }

    @Test
    fun liveActivityAnswerBlocksAgentsWithoutAnswerRoute() {
        val basePayload = mapOf(
            "status" to "attention",
            "answer" to 1,
            "details" to mapOf(
                "category" to "question",
                "title" to "Allow?",
                "body" to "1. Allow\n2. Deny",
            ),
        )
        assertEquals(1, QuestionParser.liveActivityAnswer(basePayload))
        assertEquals(
            1,
            QuestionParser.liveActivityAnswer(
                basePayload + ("details" to ((basePayload["details"] as Map<*, *>) + ("agent" to "claude"))),
            ),
        )
        assertNull(
            QuestionParser.liveActivityAnswer(
                basePayload + ("details" to ((basePayload["details"] as Map<*, *>) + ("agent" to "agy"))),
            ),
        )
        assertNull(
            QuestionParser.liveActivityAnswer(
                basePayload + ("details" to ((basePayload["details"] as Map<*, *>) + ("agent" to "rex"))),
            ),
        )
        assertNull(QuestionParser.liveActivityAnswer(basePayload + ("answer" to 5)))
    }

    @Test
    fun buildsTerminalReplyBytesWithEnterAndRejectsControlCharsOrOversizedReplies() {
        val question = AgentQuestion(
            text = "Allow tool call?",
            options = listOf("Allow", "Deny"),
        )
        assertArrayEquals(
            "Allow\r".toByteArray(Charsets.UTF_8),
            QuestionParser.buildReplyBytes(AgentQuestionAnswer.Option(0), question),
        )
        assertArrayEquals(
            "Deny\r".toByteArray(Charsets.UTF_8),
            QuestionParser.buildReplyBytes(AgentQuestionAnswer.Option(1), question),
        )
        assertArrayEquals(
            "use staging\r".toByteArray(Charsets.UTF_8),
            QuestionParser.buildReplyBytes(AgentQuestionAnswer.Text("  use staging  "), question),
        )

        val typed = mutableListOf<String>()
        val pasted = mutableListOf<String>()
        AgentQuestionAnswer.Option(1).typeInto(textInput = { typed += it }, paste = { pasted += it })
        AgentQuestionAnswer.Text("custom").typeInto(textInput = { typed += it }, paste = { pasted += it })
        assertEquals(listOf("2", "\r"), typed)
        assertEquals(listOf("custom"), pasted)

        assertThrows(IllegalArgumentException::class.java) {
            QuestionParser.buildReplyBytes(AgentQuestionAnswer.Option(2), question)
        }
        assertThrows(IllegalArgumentException::class.java) {
            QuestionParser.buildReplyBytes(AgentQuestionAnswer.Text("   "), question)
        }
        assertThrows(IllegalArgumentException::class.java) {
            QuestionParser.buildReplyBytes(AgentQuestionAnswer.Text("evil\nrm -rf /"), question)
        }
        assertThrows(IllegalArgumentException::class.java) {
            QuestionParser.buildReplyBytes(AgentQuestionAnswer.Text("esc\u001B[2J"), question)
        }
        assertThrows(IllegalArgumentException::class.java) {
            QuestionParser.buildReplyBytes(AgentQuestionAnswer.Text("bidi\u202E"), question)
        }
        assertThrows(IllegalArgumentException::class.java) {
            QuestionParser.buildReplyBytes(
                AgentQuestionAnswer.Text("x".repeat(QuestionParser.MAX_REPLY_BYTES + 1)),
                question,
            )
        }
    }

    @Test
    fun decidesQuestionAvailabilityMatchingIosRules() {
        assertEquals(
            QuestionAvailability.ELSEWHERE,
            QuestionParser.decideQuestionAvailability(onPane = false, connected = true, connecting = false, needsUnlock = false),
        )
        assertEquals(
            QuestionAvailability.ANSWERABLE,
            QuestionParser.decideQuestionAvailability(onPane = true, connected = true, connecting = false, needsUnlock = false),
        )
        assertEquals(
            QuestionAvailability.CONNECTING,
            QuestionParser.decideQuestionAvailability(onPane = true, connected = false, connecting = true, needsUnlock = true),
        )
        assertEquals(
            QuestionAvailability.UNLOCK,
            QuestionParser.decideQuestionAvailability(onPane = true, connected = false, connecting = false, needsUnlock = true),
        )
        assertEquals(
            QuestionAvailability.RECONNECT,
            QuestionParser.decideQuestionAvailability(onPane = true, connected = false, connecting = false, needsUnlock = false),
        )
    }
}
