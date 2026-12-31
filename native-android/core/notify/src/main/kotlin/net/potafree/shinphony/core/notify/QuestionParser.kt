package net.potafree.shinphony.core.notify

/**
 * Pure parser and reply-payload builder for agent questions.
 * 1:1 port of iOS `NotifyUI/Question.swift`, extended with lettered choices, `[y/N]` prompts,
 * and bounded terminal reply byte construction.
 */
object QuestionParser {
    const val MAX_TITLE_CHARS: Int = 400
    const val MAX_OPTIONS: Int = 9
    const val MAX_REPLY_BYTES: Int = 1_024

    /** Agents whose questions remain readable but have no verified answer route. */
    val AGENTS_WITHOUT_ANSWER_ROUTE: Set<String> = setOf("agy", "rex")

    private val MULTI_QUESTION_REGEX = Regex("^\\d+ questions$")
    private val YES_NO_PROMPT_REGEX = Regex("(\\[[yY]/[nN]]|\\([yY]/[nN]\\))\\s*$")

    fun parse(details: Map<String, Any?>?): AgentQuestion? {
        if (details == null || details["category"] as? String != "question") return null
        val titleRaw = details["title"] as? String ?: return null
        val bodyValue = details["body"] ?: ""
        val bodyRaw = bodyValue as? String ?: return null
        val text = titleRaw.trim()
        if (text.isEmpty() || text.length > MAX_TITLE_CHARS || isUnsafe(text)) return null

        if (MULTI_QUESTION_REGEX.matches(text)) {
            return AgentQuestion(
                text = text,
                options = emptyList(),
                body = bodyRaw.trim(),
            )
        }

        val numbered = parseNumberedOptions(bodyRaw)
        if (numbered.isNotEmpty()) {
            return AgentQuestion(text = text, options = numbered.take(MAX_OPTIONS))
        }

        val lettered = parseLetteredOptions(bodyRaw)
        if (lettered.isNotEmpty()) {
            return AgentQuestion(text = text, options = lettered.take(MAX_OPTIONS))
        }

        if (YES_NO_PROMPT_REGEX.containsMatchIn(text)) {
            return AgentQuestion(text = text, options = listOf("Yes", "No"))
        }

        return AgentQuestion(text = text, options = emptyList())
    }

    fun fromPushPayload(payload: Map<String, Any?>): AgentQuestion? {
        if (payload["status"] as? String != "attention") return null
        @Suppress("UNCHECKED_CAST")
        val details = payload["details"] as? Map<String, Any?>
        return parse(details)
    }

    fun fromDeliveredPush(push: DeliveredPush): AgentQuestion? {
        if (push.lane != PushLane.NEEDS_YOU || push.category != "question") return null
        return parse(
            mapOf(
                "category" to push.category,
                "title" to push.title,
                "body" to push.body,
            ),
        )
    }

    fun liveActivityAnswer(payload: Map<String, Any?>): Int? {
        @Suppress("UNCHECKED_CAST")
        val details = payload["details"] as? Map<String, Any?>
        val agent = details?.get("agent") as? String
        if (agent != null && agent in AGENTS_WITHOUT_ANSWER_ROUTE) return null
        val question = fromPushPayload(payload) ?: return null
        val answer = (payload["answer"] as? Number)?.toInt() ?: return null
        return if (answer in 1..question.options.size) answer else null
    }

    /**
     * Builds exact terminal reply bytes (choice text + `\r`, or trimmed custom reply + `\r`).
     * Rejects out-of-range options, blank text, control/bidi characters, and oversized payloads.
     */
    fun buildReplyBytes(
        answer: AgentQuestionAnswer,
        question: AgentQuestion,
        maxReplyBytes: Int = MAX_REPLY_BYTES,
    ): ByteArray {
        require(!question.multiple) { "Multi-question prompts cannot be answered from quick reply" }
        val payloadText = when (answer) {
            is AgentQuestionAnswer.Option -> {
                require(answer.index in question.options.indices) {
                    "Option index out of bounds"
                }
                question.options[answer.index].trim()
            }
            is AgentQuestionAnswer.Text -> answer.text.trim()
        }
        require(payloadText.isNotEmpty()) { "Reply cannot be blank" }
        require(!isUnsafeForReply(payloadText)) { "Reply contains disallowed control characters" }
        val bytes = "$payloadText\r".toByteArray(Charsets.UTF_8)
        require(bytes.size <= maxReplyBytes) { "Reply exceeds maximum allowed byte length" }
        return bytes
    }

    fun decideQuestionAvailability(
        onPane: Boolean,
        connected: Boolean,
        connecting: Boolean,
        needsUnlock: Boolean,
    ): QuestionAvailability {
        if (!onPane) return QuestionAvailability.ELSEWHERE
        if (connected) return QuestionAvailability.ANSWERABLE
        if (connecting) return QuestionAvailability.CONNECTING
        return if (needsUnlock) QuestionAvailability.UNLOCK else QuestionAvailability.RECONNECT
    }

    fun isUnsafe(value: String): Boolean {
        var i = 0
        while (i < value.length) {
            val cp = value.codePointAt(i)
            if (cp in 0x00..0x08 ||
                cp in 0x0B..0x1F ||
                cp == 0x7F ||
                cp in 0x202A..0x202E ||
                cp in 0x2066..0x2069
            ) {
                return true
            }
            i += Character.charCount(cp)
        }
        return false
    }

    fun isUnsafeForReply(value: String): Boolean {
        var i = 0
        while (i < value.length) {
            val cp = value.codePointAt(i)
            if (cp in 0x00..0x1F ||
                cp == 0x7F ||
                cp in 0x80..0x9F ||
                cp in 0x202A..0x202E ||
                cp in 0x2066..0x2069
            ) {
                return true
            }
            i += Character.charCount(cp)
        }
        return false
    }

    private fun parseNumberedOptions(body: String): List<String> {
        val options = mutableListOf<String>()
        for (rawLine in body.split('\n')) {
            val line = rawLine.trim()
            val digits = line.takeWhile { it in '0'..'9' }
            if (digits.length !in 1..2) break
            val number = digits.toIntOrNull() ?: break
            val rest = line.substring(digits.length)
            if (!rest.startsWith(". ") || number != options.size + 1) break
            val label = rest.substring(2).trim()
            if (label.isEmpty() || isUnsafe(label)) break
            options += label
        }
        return options
    }

    private fun parseLetteredOptions(body: String): List<String> {
        val options = mutableListOf<String>()
        for (rawLine in body.split('\n')) {
            val line = rawLine.trim()
            if (line.length < 4) break
            val marker = line[0]
            val expectedLower = ('a'.code + options.size).toChar()
            val expectedUpper = ('A'.code + options.size).toChar()
            if (marker != expectedLower && marker != expectedUpper) break
            val sep = line[1]
            if ((sep != '.' && sep != ')') || line[2] != ' ') break
            val label = line.substring(3).trim()
            if (label.isEmpty() || isUnsafe(label)) break
            options += label
        }
        return options
    }
}
