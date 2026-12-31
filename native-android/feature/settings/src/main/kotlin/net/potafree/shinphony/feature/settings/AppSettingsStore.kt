package net.potafree.shinphony.feature.settings

import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import net.potafree.shinphony.core.auth.CredentialGate
import net.potafree.shinphony.core.models.notification.NotificationPreviewMode
import net.potafree.shinphony.core.models.terminal.TerminalFrameRateMode
import net.potafree.shinphony.core.models.voice.VoiceCloudConfig
import net.potafree.shinphony.core.models.voice.VoiceProviderMode
import net.potafree.shinphony.core.store.KeyValueStore
import net.potafree.shinphony.core.store.VoiceConfigRepository

enum class BiometricUnlockPolicy(val rawValue: String, val windowMs: Long) {
    PER_SIGN("per_sign", 0L),
    BURST_WINDOW_15S("burst_window_15s", CredentialGate.DEFAULT_BURST_WINDOW_MS),
    KEEP_UNLOCKED_1H("keep_unlocked_1h", 3_600_000L),
    ;

    companion object {
        fun byRawValue(raw: String?): BiometricUnlockPolicy =
            raw?.let { value -> entries.firstOrNull { it.rawValue == value } } ?: BURST_WINDOW_15S
    }
}

object SupportedAppLanguages {
    val tags: List<String> = listOf("en", "zh-CN", "zh-TW", "ja", "ko", "de", "fr", "es")

    fun normalize(tag: String?): String? {
        val trimmed = tag?.trim()?.takeIf { it.isNotEmpty() } ?: return null
        return tags.firstOrNull { it.equals(trimmed, ignoreCase = true) }
    }
}

/**
 * Snapshot of non-secret app settings.
 * Voice cloud API keys are NEVER stored here; they live exclusively in SecretVault
 * under [AppSettingsStore.VOICE_CLOUD_API_KEY_SECRET_ID].
 */
data class AppSettingsSnapshot(
    val languageTag: String? = null,
    val biometricPolicy: BiometricUnlockPolicy = BiometricUnlockPolicy.BURST_WINDOW_15S,
    val pushPrivateMode: Boolean = false,
    val preferMosh: Boolean = true,
    val voiceDictationEnabled: Boolean = true,
    val keyBarHapticsEnabled: Boolean = true,
    val terminalFrameRateMode: TerminalFrameRateMode = TerminalFrameRateMode.AUTO,
    val notificationPreviewMode: NotificationPreviewMode =
        if (pushPrivateMode) NotificationPreviewMode.PRIVATE else NotificationPreviewMode.FULL,
    val voiceProviderMode: VoiceProviderMode = VoiceProviderMode.ON_DEVICE,
    val voiceCloudConfig: VoiceCloudConfig = VoiceCloudConfig(),
) {
    fun normalized(): AppSettingsSnapshot {
        val cleanCloud = voiceCloudConfig.normalized().let {
            if (it.isValidEndpoint()) it else VoiceCloudConfig()
        }
        return copy(
            languageTag = SupportedAppLanguages.normalize(languageTag),
            voiceCloudConfig = cleanCloud,
        )
    }
}

class AppSettingsStore(
    private val store: KeyValueStore,
) {
    private val mutex = Mutex()
    private val voiceRepo = VoiceConfigRepository(store)

    suspend fun load(): AppSettingsSnapshot = mutex.withLock {
        readSnapshot()
    }

    suspend fun save(snapshot: AppSettingsSnapshot): AppSettingsSnapshot {
        val normalized = snapshot.normalized()
        mutex.withLock {
            writeOptionalString(KEY_LANGUAGE_TAG, normalized.languageTag)
            writeIfChanged(KEY_BIOMETRIC_POLICY, normalized.biometricPolicy.rawValue)
            writeIfChanged(KEY_PUSH_PRIVATE_MODE, normalized.pushPrivateMode.toString())
            writeIfChanged(KEY_NOTIFICATION_PREVIEW_MODE, normalized.notificationPreviewMode.rawValue)
            writeIfChanged(KEY_PREFER_MOSH, normalized.preferMosh.toString())
            writeIfChanged(KEY_VOICE_DICTATION, normalized.voiceDictationEnabled.toString())
            writeIfChanged(KEY_KEYBAR_HAPTICS, normalized.keyBarHapticsEnabled.toString())
            writeIfChanged(KEY_FRAME_RATE_MODE, normalized.terminalFrameRateMode.rawValue)
            voiceRepo.saveProviderMode(normalized.voiceProviderMode)
            voiceRepo.saveCloudConfig(normalized.voiceCloudConfig)
        }
        return normalized
    }

    suspend fun update(transform: (AppSettingsSnapshot) -> AppSettingsSnapshot): AppSettingsSnapshot {
        return mutex.withLock {
            val current = readSnapshot()
            val next = transform(current).normalized()
            writeOptionalString(KEY_LANGUAGE_TAG, next.languageTag)
            writeIfChanged(KEY_BIOMETRIC_POLICY, next.biometricPolicy.rawValue)
            writeIfChanged(KEY_PUSH_PRIVATE_MODE, next.pushPrivateMode.toString())
            writeIfChanged(KEY_NOTIFICATION_PREVIEW_MODE, next.notificationPreviewMode.rawValue)
            writeIfChanged(KEY_PREFER_MOSH, next.preferMosh.toString())
            writeIfChanged(KEY_VOICE_DICTATION, next.voiceDictationEnabled.toString())
            writeIfChanged(KEY_KEYBAR_HAPTICS, next.keyBarHapticsEnabled.toString())
            writeIfChanged(KEY_FRAME_RATE_MODE, next.terminalFrameRateMode.rawValue)
            voiceRepo.saveProviderMode(next.voiceProviderMode)
            voiceRepo.saveCloudConfig(next.voiceCloudConfig)
            next
        }
    }

    fun observe(): Flow<AppSettingsSnapshot> {
        val identityFlow = combine(
            store.observeString(KEY_LANGUAGE_TAG),
            store.observeString(KEY_BIOMETRIC_POLICY),
            store.observeString(KEY_PUSH_PRIVATE_MODE),
            store.observeString(KEY_NOTIFICATION_PREVIEW_MODE),
        ) { lang, bio, pushPrivate, previewMode ->
            arrayOf(lang, bio, pushPrivate, previewMode)
        }
        val behaviorFlow = combine(
            store.observeString(KEY_PREFER_MOSH),
            store.observeString(KEY_VOICE_DICTATION),
            store.observeString(KEY_KEYBAR_HAPTICS),
            store.observeString(KEY_FRAME_RATE_MODE),
        ) { preferMosh, voice, haptics, frameRate ->
            arrayOf(preferMosh, voice, haptics, frameRate)
        }
        val voiceFlow = combine(
            voiceRepo.observeProviderMode(),
            voiceRepo.observeCloudConfig(),
        ) { providerMode, cloudConfig ->
            providerMode to cloudConfig
        }
        return combine(identityFlow, behaviorFlow, voiceFlow) { identity, behavior, (providerMode, cloudConfig) ->
            decode(
                languageTag = identity[0],
                biometricPolicy = identity[1],
                pushPrivateMode = identity[2],
                notificationPreviewMode = identity[3],
                preferMosh = behavior[0],
                voiceDictation = behavior[1],
                keyBarHaptics = behavior[2],
                frameRateMode = behavior[3],
                voiceProviderMode = providerMode,
                voiceCloudConfig = cloudConfig,
            )
        }
    }

    private suspend fun readSnapshot(): AppSettingsSnapshot = decode(
        languageTag = store.getString(KEY_LANGUAGE_TAG),
        biometricPolicy = store.getString(KEY_BIOMETRIC_POLICY),
        pushPrivateMode = store.getString(KEY_PUSH_PRIVATE_MODE),
        notificationPreviewMode = store.getString(KEY_NOTIFICATION_PREVIEW_MODE),
        preferMosh = store.getString(KEY_PREFER_MOSH),
        voiceDictation = store.getString(KEY_VOICE_DICTATION),
        keyBarHaptics = store.getString(KEY_KEYBAR_HAPTICS),
        frameRateMode = store.getString(KEY_FRAME_RATE_MODE),
        voiceProviderMode = voiceRepo.loadProviderMode(),
        voiceCloudConfig = voiceRepo.loadCloudConfig(),
    )

    private suspend fun writeOptionalString(key: String, value: String?) {
        val current = store.getString(key)
        if (value == null) {
            if (current != null) store.remove(key)
        } else if (current != value) {
            store.setString(key, value)
        }
    }

    private suspend fun writeIfChanged(key: String, value: String) {
        if (store.getString(key) != value) {
            store.setString(key, value)
        }
    }

    private fun decode(
        languageTag: String?,
        biometricPolicy: String?,
        pushPrivateMode: String?,
        notificationPreviewMode: String?,
        preferMosh: String?,
        voiceDictation: String?,
        keyBarHaptics: String?,
        frameRateMode: String?,
        voiceProviderMode: VoiceProviderMode,
        voiceCloudConfig: VoiceCloudConfig,
    ): AppSettingsSnapshot {
        val legacyPrivate = decodeBoolean(pushPrivateMode, default = false)
        val normalizedPreviewRaw = notificationPreviewMode?.trim()?.lowercase()
        val parsedPreview = NotificationPreviewMode.entries.firstOrNull { it.rawValue == normalizedPreviewRaw }
        val resolvedPreview = parsedPreview
            ?: if (legacyPrivate) NotificationPreviewMode.PRIVATE else NotificationPreviewMode.FULL
        val resolvedPrivate = if (parsedPreview != null) {
            resolvedPreview == NotificationPreviewMode.PRIVATE || legacyPrivate
        } else {
            legacyPrivate
        }
        return AppSettingsSnapshot(
            languageTag = SupportedAppLanguages.normalize(languageTag),
            biometricPolicy = BiometricUnlockPolicy.byRawValue(biometricPolicy),
            pushPrivateMode = resolvedPrivate,
            preferMosh = decodeBoolean(preferMosh, default = true),
            voiceDictationEnabled = decodeBoolean(voiceDictation, default = true),
            keyBarHapticsEnabled = decodeBoolean(keyBarHaptics, default = true),
            terminalFrameRateMode = frameRateMode?.let { raw ->
                TerminalFrameRateMode.entries.firstOrNull { it.rawValue == raw }
            } ?: TerminalFrameRateMode.AUTO,
            notificationPreviewMode = resolvedPreview,
            voiceProviderMode = voiceProviderMode,
            voiceCloudConfig = voiceCloudConfig.normalized().let {
                if (it.isValidEndpoint()) it else VoiceCloudConfig()
            },
        )
    }

    private fun decodeBoolean(raw: String?, default: Boolean): Boolean = when (raw) {
        "true" -> true
        "false" -> false
        else -> default
    }

    companion object {
        const val KEY_LANGUAGE_TAG: String = "shinphony.settings.v1.languageTag"
        const val KEY_BIOMETRIC_POLICY: String = "shinphony.settings.v1.biometricPolicy"
        const val KEY_PUSH_PRIVATE_MODE: String = "shinphony.settings.v1.pushPrivateMode"
        const val KEY_NOTIFICATION_PREVIEW_MODE: String = "shinphony.settings.v1.notificationPreviewMode"
        const val KEY_PREFER_MOSH: String = "shinphony.settings.v1.preferMosh"
        const val KEY_VOICE_DICTATION: String = "shinphony.settings.v1.voiceDictationEnabled"
        const val KEY_KEYBAR_HAPTICS: String = "shinphony.settings.v1.keyBarHapticsEnabled"
        const val KEY_FRAME_RATE_MODE: String = "shinphony.settings.v1.terminalFrameRateMode"
        const val KEY_VOICE_PROVIDER_MODE: String = VoiceConfigRepository.PROVIDER_MODE_KEY
        const val KEY_VOICE_CLOUD_CONFIG: String = VoiceConfigRepository.CLOUD_CONFIG_KEY
        const val VOICE_CLOUD_API_KEY_SECRET_ID: String = "shinphony.voice.v1.cloudApiKey"
    }
}
