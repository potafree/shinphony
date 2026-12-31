package net.potafree.shinphony.core.notify

/**
 * A structured question asked by an agent (Codex `request_user_input`, Claude `AskUserQuestion`).
 * Port of iOS `NotifyUI/Question.swift` (`TaskQuestion`).
 */
data class AgentQuestion(
    val text: String,
    val options: List<String>,
    /** Populated only for multi-question pushes (read-only list shown as-is). */
    val body: String = "",
) {
    val multiple: Boolean
        get() = body.isNotEmpty()
}

/**
 * An answer to an [AgentQuestion]: either a 0-based option index or free text.
 * Port of iOS `NotifyUI/Question.swift` (`TaskQuestionAnswer`).
 */
sealed interface AgentQuestionAnswer {
    data class Option(val index: Int) : AgentQuestionAnswer
    data class Text(val text: String) : AgentQuestionAnswer

    /**
     * Port of iOS `TaskQuestionAnswer.typeInto`:
     * picks an option with its 1-based digit, or pastes free text followed by Enter (`\r`).
     */
    fun typeInto(textInput: (String) -> Unit, paste: (String) -> Unit) {
        when (this) {
            is Option -> textInput("${index + 1}")
            is Text -> {
                paste(text)
                textInput("\r")
            }
        }
    }
}

/**
 * Whether the quick-reply panel can type an answer into the agent's pane right now.
 * Port of iOS `NotifyUI/Question.swift` (`QuestionAvailability`).
 */
enum class QuestionAvailability {
    ANSWERABLE,
    CONNECTING,
    UNLOCK,
    RECONNECT,
    ELSEWHERE,
    SESSION_ENDED,
}
