package net.potafree.shinphony.platform.push

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import net.potafree.shinphony.core.notify.AgentQuestion
import net.potafree.shinphony.core.notify.AgentQuestionAnswer
import net.potafree.shinphony.core.notify.QuestionAvailability
import net.potafree.shinphony.core.notify.QuestionParser

sealed interface QuestionSendResult {
    data class Sent(val answer: AgentQuestionAnswer, val payloadByteCount: Int) : QuestionSendResult
    data class Rejected(val reason: String) : QuestionSendResult
}

data class QuestionPanelState(
    val question: AgentQuestion,
    val contextText: String?,
    val target: String,
    val eventId: String,
    val availability: QuestionAvailability,
    val selectedOptionIndex: Int?,
    val customReplyDraft: String,
    val sent: Boolean,
    val sentAnswer: AgentQuestionAnswer?,
    val lastError: String?,
) {
    val onPane: Boolean
        get() = availability != QuestionAvailability.ELSEWHERE &&
            availability != QuestionAvailability.SESSION_ENDED

    val isAnswerable: Boolean
        get() = availability == QuestionAvailability.ANSWERABLE && !question.multiple

    val isInteractive: Boolean
        get() = onPane && !question.multiple

    val isSendEnabled: Boolean
        get() = !sent && isAnswerable && customReplyDraft.trim().isNotEmpty()
}

/**
 * Pure-Kotlin state machine for the Quick-Reply question panel (port of iOS `QuestionPanelViewController`).
 * Exposes reactive [StateFlow] so Compose overlays update immediately on async reconnect or session termination.
 * Guarantees an answer is sent at most once and closing/canceling never sends anything.
 */
class QuestionPanelController(
    private val question: AgentQuestion,
    contextText: String? = null,
    target: String,
    private val eventId: String,
    private val availabilityProvider: () -> QuestionAvailability,
    private val onSend: (eventId: String, answer: AgentQuestionAnswer, payloadBytes: ByteArray) -> Unit,
    private val onConnect: (() -> Unit)? = null,
    private val onCancel: (() -> Unit)? = null,
) {
    private val _state = MutableStateFlow(
        QuestionPanelState(
            question = question,
            contextText = contextText,
            target = target,
            eventId = eventId,
            availability = availabilityProvider(),
            selectedOptionIndex = null,
            customReplyDraft = "",
            sent = false,
            sentAnswer = null,
            lastError = null,
        ),
    )

    val state: StateFlow<QuestionPanelState> = _state.asStateFlow()

    fun refreshAvailability(): QuestionAvailability {
        val current = _state.value
        if (current.availability == QuestionAvailability.SESSION_ENDED) {
            return QuestionAvailability.SESSION_ENDED
        }
        val latest = availabilityProvider()
        if (current.availability != latest) {
            _state.update { it.copy(availability = latest, lastError = null) }
        }
        return latest
    }

    fun markSessionEnded() {
        _state.update {
            it.copy(
                availability = QuestionAvailability.SESSION_ENDED,
                sent = false,
                sentAnswer = null,
                lastError = "session_ended",
            )
        }
    }

    fun updateLabels(contextText: String?, target: String) {
        if (_state.value.contextText == contextText && _state.value.target == target) return
        _state.update { it.copy(contextText = contextText, target = target) }
    }

    fun selectOption(index: Int) {
        if (index !in question.options.indices) {
            _state.update { it.copy(lastError = "invalid_option") }
            return
        }
        _state.update { it.copy(selectedOptionIndex = index, lastError = null) }
    }

    fun updateDraft(text: String) {
        _state.update { it.copy(customReplyDraft = text, lastError = null) }
    }

    fun sendOption(index: Int): QuestionSendResult {
        val current = _state.value
        if (current.sent) return reject("already_sent")
        if (!current.isAnswerable) return reject("not_answerable")
        if (index !in question.options.indices) return reject("invalid_option")
        return dispatch(AgentQuestionAnswer.Option(index))
    }

    fun sendCustomReply(): QuestionSendResult {
        val current = _state.value
        if (current.sent) return reject("already_sent")
        if (!current.isAnswerable) return reject("not_answerable")
        val trimmed = current.customReplyDraft.trim()
        if (trimmed.isEmpty()) return reject("blank_reply")
        return dispatch(AgentQuestionAnswer.Text(trimmed))
    }

    fun connect() {
        onConnect?.invoke()
    }

    fun cancel() {
        onCancel?.invoke()
    }

    private fun dispatch(answer: AgentQuestionAnswer): QuestionSendResult {
        val payloadBytes = try {
            QuestionParser.buildReplyBytes(answer, question)
        } catch (_: IllegalArgumentException) {
            return reject("invalid_reply")
        }
        _state.update {
            it.copy(
                sent = true,
                sentAnswer = answer,
                selectedOptionIndex = (answer as? AgentQuestionAnswer.Option)?.index ?: it.selectedOptionIndex,
                lastError = null,
            )
        }
        onSend(eventId, answer, payloadBytes)
        return QuestionSendResult.Sent(answer = answer, payloadByteCount = payloadBytes.size)
    }

    private fun reject(reason: String): QuestionSendResult.Rejected {
        _state.update { it.copy(lastError = reason) }
        return QuestionSendResult.Rejected(reason)
    }
}
