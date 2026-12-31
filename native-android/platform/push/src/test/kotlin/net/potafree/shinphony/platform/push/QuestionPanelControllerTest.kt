package net.potafree.shinphony.platform.push

import net.potafree.shinphony.core.notify.AgentQuestion
import net.potafree.shinphony.core.notify.AgentQuestionAnswer
import net.potafree.shinphony.core.notify.QuestionAvailability
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class QuestionPanelControllerTest {

    @Test
    fun sendsSelectedOptionOnceAndIgnoresSubsequentSends() {
        var sentCount = 0
        var lastEventId: String? = null
        var lastAnswer: AgentQuestionAnswer? = null
        var lastBytes: ByteArray? = null

        val controller = QuestionPanelController(
            question = AgentQuestion("Allow tool?", listOf("Allow", "Deny")),
            contextText = "Claude Code · alpha",
            target = "alpha",
            eventId = "evt-1",
            availabilityProvider = { QuestionAvailability.ANSWERABLE },
            onSend = { eventId, answer, payloadBytes ->
                sentCount++
                lastEventId = eventId
                lastAnswer = answer
                lastBytes = payloadBytes
            },
        )

        controller.selectOption(1)
        assertEquals(1, controller.state.value.selectedOptionIndex)

        val first = controller.sendOption(1)
        val second = controller.sendOption(0)

        assertTrue(first is QuestionSendResult.Sent)
        assertTrue(second is QuestionSendResult.Rejected)
        assertEquals(1, sentCount)
        assertEquals("evt-1", lastEventId)
        assertEquals(AgentQuestionAnswer.Option(1), lastAnswer)
        assertArrayEquals("Deny\r".toByteArray(Charsets.UTF_8), lastBytes)
        assertTrue(controller.state.value.sent)
    }

    @Test
    fun validatesCustomReplyDraftAvailabilityAndMultiQuestionReadOnly() {
        var availability = QuestionAvailability.CONNECTING
        var lastBytes: ByteArray? = null
        var sentCount = 0

        val controller = QuestionPanelController(
            question = AgentQuestion("Which branch?", listOf("main", "release")),
            target = "pane-1",
            eventId = "evt-2",
            availabilityProvider = { availability },
            onSend = { _, _, bytes ->
                sentCount++
                lastBytes = bytes
            },
        )

        assertFalse(controller.state.value.isAnswerable)
        assertFalse(controller.state.value.isSendEnabled)

        controller.updateDraft("  feature/auth  ")
        assertFalse(controller.state.value.isSendEnabled)
        assertTrue(controller.sendCustomReply() is QuestionSendResult.Rejected)
        assertEquals(0, sentCount)

        availability = QuestionAvailability.ANSWERABLE
        controller.refreshAvailability()
        assertTrue(controller.state.value.isAnswerable)
        assertTrue(controller.state.value.isSendEnabled)

        assertTrue(controller.sendCustomReply() is QuestionSendResult.Sent)
        assertEquals(1, sentCount)
        assertArrayEquals("feature/auth\r".toByteArray(Charsets.UTF_8), lastBytes)

        // Multi-question is never answerable
        val multiController = QuestionPanelController(
            question = AgentQuestion("2 questions", emptyList(), body = "1. A\n2. B"),
            target = "pane-1",
            eventId = "evt-3",
            availabilityProvider = { QuestionAvailability.ANSWERABLE },
            onSend = { _, _, _ -> sentCount++ },
        )
        multiController.updateDraft("answer")
        assertFalse(multiController.state.value.isAnswerable)
        assertFalse(multiController.state.value.isInteractive)
        assertFalse(multiController.state.value.isSendEnabled)
        assertTrue(multiController.sendCustomReply() is QuestionSendResult.Rejected)
        assertEquals(1, sentCount)
    }

    @Test
    fun rejectsUnsafeCustomReplyAndCancelSendsNothing() {
        var sentCount = 0
        var cancelled = false
        val controller = QuestionPanelController(
            question = AgentQuestion("Input?", emptyList()),
            target = "pane-1",
            eventId = "evt-4",
            availabilityProvider = { QuestionAvailability.ANSWERABLE },
            onSend = { _, _, _ -> sentCount++ },
            onCancel = { cancelled = true },
        )
        controller.updateDraft("bad\u001B[31m")
        val res = controller.sendCustomReply()
        assertTrue(res is QuestionSendResult.Rejected)
        assertEquals(0, sentCount)
        assertNull(controller.state.value.sentAnswer)

        controller.cancel()
        assertTrue(cancelled)
        assertEquals(0, sentCount)
    }
}
