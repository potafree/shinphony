package net.potafree.shinphony.core.models.voice

import java.net.URI

enum class VoiceProviderMode(val rawValue: String) {
    ON_DEVICE("on_device"),
    CLOUD_WHISPER("cloud_whisper"),
    ;

    companion object {
        fun byRawValue(raw: String?): VoiceProviderMode {
            val normalized = raw?.trim()?.lowercase() ?: return ON_DEVICE
            return entries.firstOrNull { it.rawValue == normalized } ?: ON_DEVICE
        }
    }
}

/**
 * Non-secret configuration for cloud Whisper transcription.
 * API keys are NEVER stored here; they live exclusively in SecretVault.
 */
data class VoiceCloudConfig(
    val endpointUrl: String = DEFAULT_ENDPOINT_URL,
    val model: String = DEFAULT_MODEL,
    val languageHint: String = "",
    val rewriteEnabled: Boolean = false,
    val rewriteModel: String = DEFAULT_REWRITE_MODEL,
) {
    fun normalized(): VoiceCloudConfig = copy(
        endpointUrl = endpointUrl.trim().trimEnd('/'),
        model = model.trim().ifEmpty { DEFAULT_MODEL },
        languageHint = languageHint.trim(),
        rewriteModel = rewriteModel.trim().ifEmpty { DEFAULT_REWRITE_MODEL },
    )

    fun isValidEndpoint(): Boolean {
        val candidate = endpointUrl.trim().trimEnd('/')
        if (candidate.isEmpty() || candidate.any { it.isWhitespace() }) return false
        val uri = runCatching { URI(candidate) }.getOrNull() ?: return false
        if (uri.userInfo != null) return false
        val scheme = uri.scheme?.lowercase() ?: return false
        val host = uri.host?.lowercase()?.takeIf { it.isNotEmpty() } ?: return false
        val port = uri.port
        if (port != -1 && port !in 1..65535) return false
        return when (scheme) {
            "https" -> true
            "http" -> isLoopbackHost(host)
            else -> false
        }
    }

    companion object {
        const val DEFAULT_ENDPOINT_URL: String = "https://api.openai.com/v1/audio/transcriptions"
        const val DEFAULT_MODEL: String = "whisper-1"
        const val DEFAULT_REWRITE_MODEL: String = "gpt-4o-mini"

        private fun isLoopbackHost(host: String): Boolean {
            val bare = if (host.startsWith("[") && host.endsWith("]") && host.length >= 2) {
                host.substring(1, host.length - 1)
            } else {
                host
            }
            return bare == "localhost" || bare == "127.0.0.1" || bare == "::1"
        }
    }
}
