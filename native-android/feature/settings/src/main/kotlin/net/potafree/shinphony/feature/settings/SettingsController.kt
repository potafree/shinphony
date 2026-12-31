package net.potafree.shinphony.feature.settings

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import net.potafree.shinphony.core.models.notification.NotificationPreviewMode
import net.potafree.shinphony.core.models.terminal.TerminalFrameRateMode
import net.potafree.shinphony.core.models.voice.VoiceCloudConfig
import net.potafree.shinphony.core.models.voice.VoiceProviderMode
import net.potafree.shinphony.core.store.KnownHostStore
import net.potafree.shinphony.core.store.PushRelayBindingRepository
import net.potafree.shinphony.core.store.SecretVault

enum class SettingsSubSheet {
    NONE,
    LANGUAGE_PICKER,
    LICENSES,
    SSH_KEYS,
    PUSH_SETUP,
    NOTIFICATION_PREVIEW,
    KNOWN_HOSTS,
    KEY_DETAIL,
    KEY_IMPORT,
    VOICE_SETTINGS,
    DIAGNOSTICS,
}

data class SettingsUiState(
    val settings: AppSettingsSnapshot = AppSettingsSnapshot(),
    val activeSubSheet: SettingsSubSheet = SettingsSubSheet.NONE,
    val appVersion: String = "",
    val isLoaded: Boolean = false,
    val deviceSshKeys: List<DeviceSshKeyUi> = emptyList(),
    val pushSetup: PushSetupUiState = PushSetupUiState(),
    val knownHosts: List<KnownHostEntryUi> = emptyList(),
    val selectedKeyAlias: String? = null,
    val keyImportDraftLabel: String = "",
    val keyImportDraftPem: String = "",
    val keyImportError: SshKeyImportError? = null,
    val hasVoiceCloudApiKey: Boolean = false,
    val voiceCloudError: String? = null,
    val diagnosticsReport: String = "",
)

class SettingsController(
    private val store: AppSettingsStore,
    appVersion: String = "",
    private val secretVault: SecretVault? = null,
    private val knownHostStore: KnownHostStore? = null,
    private val relayBindingRepo: PushRelayBindingRepository? = null,
) {
    private val mutationMutex = Mutex()
    private val _state = MutableStateFlow(SettingsUiState(appVersion = appVersion))
    val state: StateFlow<SettingsUiState> = _state.asStateFlow()

    suspend fun load() {
        mutationMutex.withLock {
            val loaded = store.load()
            val hasApiKey = secretVault?.hasSecret(AppSettingsStore.VOICE_CLOUD_API_KEY_SECRET_ID) ?: false
            val hosts = knownHostStore?.listAll()?.map { it.toUi() } ?: _state.value.knownHosts
            val relayBinding = relayBindingRepo?.load()
            _state.update { current ->
                current.copy(
                    settings = loaded,
                    isLoaded = true,
                    hasVoiceCloudApiKey = hasApiKey,
                    knownHosts = hosts,
                    pushSetup = if (relayBinding != null) {
                        current.pushSetup.copy(
                            relayUrl = relayBinding.relayUrl,
                            relayRegistered = true,
                        )
                    } else {
                        current.pushSetup
                    },
                )
            }
        }
    }

    fun openLanguagePicker() {
        _state.update { it.copy(activeSubSheet = SettingsSubSheet.LANGUAGE_PICKER) }
    }

    suspend fun selectLanguage(tag: String?) {
        val normalized = SupportedAppLanguages.normalize(tag)
        updateSettings(closeSheet = true) { current ->
            current.copy(languageTag = normalized)
        }
    }

    suspend fun setBiometricPolicy(policy: BiometricUnlockPolicy) {
        updateSettings { current ->
            current.copy(biometricPolicy = policy)
        }
    }

    suspend fun setPushPrivateMode(enabled: Boolean) {
        updateSettings { current ->
            val nextPreview = if (enabled) {
                NotificationPreviewMode.PRIVATE
            } else if (current.notificationPreviewMode == NotificationPreviewMode.PRIVATE) {
                NotificationPreviewMode.FULL
            } else {
                current.notificationPreviewMode
            }
            current.copy(
                pushPrivateMode = enabled,
                notificationPreviewMode = nextPreview,
            )
        }
    }

    fun openNotificationPreview() {
        _state.update { it.copy(activeSubSheet = SettingsSubSheet.NOTIFICATION_PREVIEW) }
    }

    suspend fun selectNotificationPreviewMode(mode: NotificationPreviewMode) {
        updateSettings(closeSheet = true) { current ->
            current.copy(
                notificationPreviewMode = mode,
                pushPrivateMode = mode == NotificationPreviewMode.PRIVATE,
            )
        }
    }

    suspend fun setPreferMosh(enabled: Boolean) {
        updateSettings { current ->
            current.copy(preferMosh = enabled)
        }
    }

    suspend fun setVoiceDictationEnabled(enabled: Boolean) {
        updateSettings { current ->
            current.copy(voiceDictationEnabled = enabled)
        }
    }

    fun openVoiceSettings() {
        _state.update { it.copy(activeSubSheet = SettingsSubSheet.VOICE_SETTINGS, voiceCloudError = null) }
    }

    suspend fun setVoiceProviderMode(mode: VoiceProviderMode) {
        updateSettings { current ->
            current.copy(voiceProviderMode = mode)
        }
    }

    suspend fun saveVoiceCloudConfig(
        endpointUrl: String,
        model: String,
        languageHint: String = "",
    ): Boolean {
        val candidate = VoiceCloudConfig(
            endpointUrl = endpointUrl,
            model = model,
            languageHint = languageHint,
        ).normalized()
        if (!candidate.isValidEndpoint()) {
            _state.update { it.copy(voiceCloudError = "invalid_endpoint") }
            return false
        }
        updateSettings { current ->
            current.copy(voiceCloudConfig = candidate.copy(
                rewriteEnabled = current.voiceCloudConfig.rewriteEnabled,
                rewriteModel = current.voiceCloudConfig.rewriteModel,
            ))
        }
        _state.update { it.copy(voiceCloudError = null) }
        return true
    }

    suspend fun configureVoiceRewrite(enabled: Boolean, model: String) {
        updateSettings { current ->
            current.copy(voiceCloudConfig = current.voiceCloudConfig.copy(rewriteEnabled = enabled, rewriteModel = model))
        }
    }

    suspend fun saveVoiceCloudApiKey(apiKey: String): Boolean {
        val vault = secretVault ?: return false
        val trimmed = apiKey.trim()
        if (trimmed.isEmpty()) return false
        vault.putSecretString(AppSettingsStore.VOICE_CLOUD_API_KEY_SECRET_ID, trimmed)
        _state.update { it.copy(hasVoiceCloudApiKey = true) }
        return true
    }

    suspend fun clearVoiceCloudApiKey(): Boolean {
        val vault = secretVault ?: return false
        vault.removeSecret(AppSettingsStore.VOICE_CLOUD_API_KEY_SECRET_ID)
        _state.update { it.copy(hasVoiceCloudApiKey = false) }
        return true
    }

    suspend fun refreshVoiceCloudApiKeyStatus() {
        val hasKey = secretVault?.hasSecret(AppSettingsStore.VOICE_CLOUD_API_KEY_SECRET_ID) ?: false
        _state.update { it.copy(hasVoiceCloudApiKey = hasKey) }
    }

    suspend fun setKeyBarHapticsEnabled(enabled: Boolean) {
        updateSettings { current ->
            current.copy(keyBarHapticsEnabled = enabled)
        }
    }

    suspend fun setFrameRateMode(mode: TerminalFrameRateMode) {
        updateSettings { current ->
            current.copy(terminalFrameRateMode = mode)
        }
    }

    fun openLicenses() {
        _state.update { it.copy(activeSubSheet = SettingsSubSheet.LICENSES) }
    }

    fun openSshKeys() {
        _state.update { it.copy(activeSubSheet = SettingsSubSheet.SSH_KEYS, selectedKeyAlias = null) }
    }

    fun openKeyDetail(alias: String) {
        _state.update {
            it.copy(
                activeSubSheet = SettingsSubSheet.KEY_DETAIL,
                selectedKeyAlias = alias,
            )
        }
    }

    fun openKeyImport() {
        _state.update {
            it.copy(
                activeSubSheet = SettingsSubSheet.KEY_IMPORT,
                keyImportDraftLabel = "",
                keyImportDraftPem = "",
                keyImportError = null,
            )
        }
    }

    fun populateKeyImportDraft(
        label: String,
        pemText: String,
        error: SshKeyImportError? = null,
    ) {
        _state.update {
            it.copy(
                activeSubSheet = SettingsSubSheet.KEY_IMPORT,
                keyImportDraftLabel = label,
                keyImportDraftPem = pemText,
                keyImportError = error,
            )
        }
    }

    fun openPushSetup() {
        _state.update { it.copy(activeSubSheet = SettingsSubSheet.PUSH_SETUP) }
    }

    fun openKnownHosts() {
        _state.update { it.copy(activeSubSheet = SettingsSubSheet.KNOWN_HOSTS) }
    }

    suspend fun refreshKnownHosts() {
        val hosts = knownHostStore?.listAll()?.map { it.toUi() } ?: return
        _state.update { it.copy(knownHosts = hosts) }
    }

    fun updateKnownHosts(hosts: List<KnownHostEntryUi>) {
        _state.update { it.copy(knownHosts = hosts) }
    }

    suspend fun removeKnownHost(canonicalKey: String): Boolean {
        val storeRef = knownHostStore ?: return false
        val removed = storeRef.removeByKey(canonicalKey)
        if (removed) {
            _state.update { it.copy(knownHosts = storeRef.listAll().map { entry -> entry.toUi() }) }
        }
        return removed
    }

    fun openDiagnostics() {
        _state.update { it.copy(activeSubSheet = SettingsSubSheet.DIAGNOSTICS) }
    }

    fun updateDiagnosticsReport(report: String) {
        _state.update { it.copy(diagnosticsReport = SupportDiagnosticsBuilder.scrub(report)) }
    }

    fun updateDeviceSshKeys(keys: List<DeviceSshKeyUi>) {
        _state.update { it.copy(deviceSshKeys = keys) }
    }

    fun updatePushSetup(transform: (PushSetupUiState) -> PushSetupUiState) {
        _state.update { current -> current.copy(pushSetup = transform(current.pushSetup)) }
    }

    fun closeSubSheet() {
        _state.update { current ->
            val nextSheet = when (current.activeSubSheet) {
                SettingsSubSheet.KEY_DETAIL, SettingsSubSheet.KEY_IMPORT -> SettingsSubSheet.SSH_KEYS
                else -> SettingsSubSheet.NONE
            }
            val nextAlias = if (nextSheet == SettingsSubSheet.KEY_DETAIL) current.selectedKeyAlias else null
            current.copy(
                activeSubSheet = nextSheet,
                selectedKeyAlias = nextAlias,
                keyImportDraftLabel = "",
                keyImportDraftPem = "",
                keyImportError = null,
            )
        }
    }

    private suspend fun updateSettings(
        closeSheet: Boolean = false,
        transform: (AppSettingsSnapshot) -> AppSettingsSnapshot,
    ) {
        mutationMutex.withLock {
            val next = store.update(transform)
            _state.update {
                it.copy(
                    settings = next,
                    isLoaded = true,
                    activeSubSheet = if (closeSheet) SettingsSubSheet.NONE else it.activeSubSheet,
                )
            }
        }
    }
}
