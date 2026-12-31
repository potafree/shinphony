package net.potafree.shinphony.feature.settings

import net.potafree.shinphony.core.models.notification.NotificationPreviewMode
import net.potafree.shinphony.core.models.voice.VoiceProviderMode

data class SupportDiagnosticsInput(
    val appVersion: String = "",
    val androidSdkInt: Int = 0,
    val abi: String = "unknown",
    val pageSizeKb: Int = 16,
    val hardwareBacking: String = "unknown",
    val fcmAvailable: Boolean = false,
    val networkTransport: String = "unknown",
    val moduleCount: Int = 0,
    val previewMode: NotificationPreviewMode = NotificationPreviewMode.FULL,
    val preferMosh: Boolean = true,
    val voiceProviderMode: VoiceProviderMode = VoiceProviderMode.ON_DEVICE,
    val biometricPolicy: BiometricUnlockPolicy = BiometricUnlockPolicy.BURST_WINDOW_15S,
    val extraNotes: List<String> = emptyList(),
)

/**
 * Builds a plain-text support diagnostics report and enforces a regex scrub guard
 * ensuring zero private IPs, public IPs, emails, keys, tokens, paths, hostnames, or usernames leak.
 */
object SupportDiagnosticsBuilder {
    const val FORMAT_ID: String = "shinphony-support-v1"
    private const val REDACTED: String = "[REDACTED]"

    private val PEM_BLOCK_REGEX = Regex(
        pattern = "-----BEGIN [A-Z0-9 ]+-----[\\s\\S]*?-----END [A-Z0-9 ]+-----",
        option = RegexOption.IGNORE_CASE,
    )
    private val URL_WITH_HOST_REGEX = Regex(
        pattern = "\\bhttps?://[^\\s\"']+",
        option = RegexOption.IGNORE_CASE,
    )
    private val EMAIL_REGEX = Regex(
        pattern = "(?i)\\b[A-Z0-9._%+-]+@[A-Z0-9.-]+\\.[A-Z]{2,}\\b",
    )
    private val IPV4_REGEX = Regex(
        pattern = "(?<![\\d.])(?:\\d{1,3}\\.){3}\\d{1,3}(?![\\d.])",
    )
    private val IPV6_REGEX = Regex(
        pattern = "(?i)(?<![0-9a-f:])(?:(?:[0-9a-f]{1,4}:){2,7}[0-9a-f]{1,4}|(?:[0-9a-f]{1,4}:){1,7}:|:(?::[0-9a-f]{1,4}){1,7}|(?:[0-9a-f]{1,4}:){1,6}:[0-9a-f]{1,4}|(?:[0-9a-f]{1,4}:){1,5}(?::[0-9a-f]{1,4}){1,2}|(?:[0-9a-f]{1,4}:){1,4}(?::[0-9a-f]{1,4}){1,3}|(?:[0-9a-f]{1,4}:){1,3}(?::[0-9a-f]{1,4}){1,4}|(?:[0-9a-f]{1,4}:){1,2}(?::[0-9a-f]{1,4}){1,5}|[0-9a-f]{1,4}:(?::[0-9a-f]{1,4}){1,6})(?![0-9a-f:])",
    )
    private val HOST_PATH_REGEX = Regex(
        pattern = "/(?:Users|Volumes|home)/[^\\s\"']+",
    )
    private val TOKEN_PREFIX_REGEX = Regex(
        pattern = "\\b(?:sk-[A-Za-z0-9_-]{8,}|AIza[0-9A-Za-z_-]{16,}|ghp_[A-Za-z0-9]{16,}|xox[baprs]-[A-Za-z0-9-]{10,})\\b",
    )
    private val SECRET_KV_REGEX = Regex(
        pattern = "(?i)\\b(password|passphrase|token|secret|api[_-]?key|authorization|bearer)\\s*[:=]\\s*[^\\s,;\"']+",
    )
    private val USER_KV_REGEX = Regex(
        pattern = "(?i)\\b(user|username)\\s*[:=]\\s*[^\\s,;\"']+",
    )
    private val HOST_KV_REGEX = Regex(
        pattern = "(?i)\\b(host|hostname|server|tailscale|public)\\s*[:=]\\s*[^\\s,;\"']+",
    )

    fun build(input: SupportDiagnosticsInput): String {
        val raw = buildString {
            appendLine("format=$FORMAT_ID")
            appendLine("platform=android")
            appendLine("app_version=${input.appVersion.ifBlank { "unknown" }}")
            appendLine("android_sdk=${input.androidSdkInt}")
            appendLine("abi=${input.abi.ifBlank { "unknown" }}")
            appendLine("page_size=${input.pageSizeKb} KB")
            appendLine("hardware_backing=${input.hardwareBacking.ifBlank { "unknown" }}")
            appendLine("fcm_available=${input.fcmAvailable}")
            appendLine("network_transport=${input.networkTransport.ifBlank { "unknown" }}")
            appendLine("modules=${input.moduleCount}")
            appendLine("settings.notification_preview=${input.previewMode.rawValue}")
            appendLine("settings.prefer_mosh=${input.preferMosh}")
            appendLine("settings.voice_provider=${input.voiceProviderMode.rawValue}")
            appendLine("settings.biometric_policy=${input.biometricPolicy.rawValue}")
            if (input.extraNotes.isNotEmpty()) {
                appendLine("events:")
                for (note in input.extraNotes.take(12)) {
                    appendLine("  - $note")
                }
            }
        }.trimEnd()
        return scrub(raw)
    }

    fun scrub(raw: String): String {
        var text = raw
        text = PEM_BLOCK_REGEX.replace(text, REDACTED)
        text = URL_WITH_HOST_REGEX.replace(text, REDACTED)
        text = EMAIL_REGEX.replace(text, REDACTED)
        text = HOST_PATH_REGEX.replace(text, REDACTED)
        text = TOKEN_PREFIX_REGEX.replace(text, REDACTED)
        text = SECRET_KV_REGEX.replace(text) { "${it.groupValues[1]}=$REDACTED" }
        text = USER_KV_REGEX.replace(text) { "${it.groupValues[1]}=$REDACTED" }
        text = HOST_KV_REGEX.replace(text) { "${it.groupValues[1]}=$REDACTED" }
        text = IPV4_REGEX.replace(text, REDACTED)
        text = IPV6_REGEX.replace(text, REDACTED)
        return text
    }
}
