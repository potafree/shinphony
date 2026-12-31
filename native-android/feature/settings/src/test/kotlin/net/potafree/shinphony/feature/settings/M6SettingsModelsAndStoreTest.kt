package net.potafree.shinphony.feature.settings

import kotlinx.coroutines.test.runTest
import net.potafree.shinphony.core.models.notification.NotificationPreviewMode
import net.potafree.shinphony.core.models.server.KnownHostEntry
import net.potafree.shinphony.core.models.voice.VoiceCloudConfig
import net.potafree.shinphony.core.models.voice.VoiceProviderMode
import net.potafree.shinphony.core.store.InMemoryKeyValueStore
import net.potafree.shinphony.core.store.InMemorySecretVault
import net.potafree.shinphony.core.store.KnownHostStore
import net.potafree.shinphony.core.store.PushRelayBindingRepository
import net.potafree.shinphony.core.store.VoiceConfigRepository
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class M6SettingsModelsAndStoreTest {

    @Test
    fun notificationPreviewModeRoundTripsAndSyncsWithLegacyPushPrivateMode() = runTest {
        val kv = InMemoryKeyValueStore()
        val store = AppSettingsStore(kv)

        store.save(
            AppSettingsSnapshot(
                notificationPreviewMode = NotificationPreviewMode.GENERIC,
                pushPrivateMode = false,
            ),
        )
        val genericLoaded = store.load()
        assertEquals(NotificationPreviewMode.GENERIC, genericLoaded.notificationPreviewMode)
        assertFalse(genericLoaded.pushPrivateMode)

        store.save(
            AppSettingsSnapshot(
                notificationPreviewMode = NotificationPreviewMode.PRIVATE,
                pushPrivateMode = true,
            ),
        )
        val privateLoaded = store.load()
        assertEquals(NotificationPreviewMode.PRIVATE, privateLoaded.notificationPreviewMode)
        assertTrue(privateLoaded.pushPrivateMode)

        // Legacy-only store containing pushPrivateMode = true derives PRIVATE
        val legacyKv = InMemoryKeyValueStore()
        legacyKv.setString(AppSettingsStore.KEY_PUSH_PRIVATE_MODE, "true")
        val legacyLoaded = AppSettingsStore(legacyKv).load()
        assertTrue(legacyLoaded.pushPrivateMode)
        assertEquals(NotificationPreviewMode.PRIVATE, legacyLoaded.notificationPreviewMode)
    }

    @Test
    fun voiceSettingsPersistNonSecretConfigInRepositoryAndApiKeyOnlyInSecretVault() = runTest {
        val kv = InMemoryKeyValueStore()
        val vault = InMemorySecretVault()
        val store = AppSettingsStore(kv)
        val controller = SettingsController(store = store, secretVault = vault, appVersion = "1.5.0 (300)")
        controller.load()

        controller.setVoiceProviderMode(VoiceProviderMode.CLOUD_WHISPER)
        assertEquals(VoiceProviderMode.CLOUD_WHISPER, controller.state.value.settings.voiceProviderMode)

        val savedConfig = controller.saveVoiceCloudConfig(
            endpointUrl = "https://whisper.example.test/v1/audio/transcriptions/",
            model = "whisper-large-v3",
            languageHint = "ja",
        )
        assertTrue(savedConfig)
        assertEquals(
            VoiceCloudConfig(
                endpointUrl = "https://whisper.example.test/v1/audio/transcriptions",
                model = "whisper-large-v3",
                languageHint = "ja",
            ),
            VoiceConfigRepository(kv).loadCloudConfig(),
        )

        val invalidConfig = controller.saveVoiceCloudConfig(
            endpointUrl = "http://public.example.test/v1/audio/transcriptions",
            model = "whisper-1",
        )
        assertFalse(invalidConfig)
        assertEquals("https://whisper.example.test/v1/audio/transcriptions", controller.state.value.settings.voiceCloudConfig.endpointUrl)

        val fakeSecret = "sk-" + "test-secret-value-12345"
        assertTrue(controller.saveVoiceCloudApiKey(fakeSecret))
        assertTrue(controller.state.value.hasVoiceCloudApiKey)
        assertTrue(vault.hasSecret(AppSettingsStore.VOICE_CLOUD_API_KEY_SECRET_ID))
        assertEquals(fakeSecret, vault.getSecretString(AppSettingsStore.VOICE_CLOUD_API_KEY_SECRET_ID))

        // Verify the secret NEVER landed anywhere in KeyValueStore
        for (key in kv.allKeys()) {
            val value = kv.getString(key).orEmpty()
            assertFalse("Secret leaked into KeyValueStore key=$key", value.contains(fakeSecret))
        }

        assertTrue(controller.clearVoiceCloudApiKey())
        assertFalse(controller.state.value.hasVoiceCloudApiKey)
        assertFalse(vault.hasSecret(AppSettingsStore.VOICE_CLOUD_API_KEY_SECRET_ID))
    }

    @Test
    fun controllerManagesNotificationPreviewKnownHostsAndSubSheets() = runTest {
        val kv = InMemoryKeyValueStore()
        val knownHostStore = KnownHostStore(kv)
        val relayRepo = PushRelayBindingRepository(kv)
        knownHostStore.trust(
            KnownHostEntry(
                host = "studio.example.test",
                port = 22,
                keyType = "ssh-ed25519",
                fingerprintSha256 = "SHA256:abcdefghijklmnopqrstuvwxyz0123456789ABCDEFG",
                trustedAtIso = "2026-12-29T00:00:00Z",
            ),
        )
        knownHostStore.trust(
            KnownHostEntry(
                host = "build.example.test",
                port = 2222,
                keyType = "ecdsa-sha2-nistp256",
                fingerprintSha256 = "SHA256:0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefg",
                trustedAtIso = "2026-12-29T01:00:00Z",
            ),
        )

        val controller = SettingsController(
            store = AppSettingsStore(kv),
            knownHostStore = knownHostStore,
            relayBindingRepo = relayRepo,
            appVersion = "1.5.0 (300)",
        )
        controller.load()

        controller.openNotificationPreview()
        assertEquals(SettingsSubSheet.NOTIFICATION_PREVIEW, controller.state.value.activeSubSheet)
        controller.selectNotificationPreviewMode(NotificationPreviewMode.GENERIC)
        assertEquals(NotificationPreviewMode.GENERIC, controller.state.value.settings.notificationPreviewMode)
        assertFalse(controller.state.value.settings.pushPrivateMode)
        assertEquals(SettingsSubSheet.NONE, controller.state.value.activeSubSheet)

        controller.setPushPrivateMode(true)
        assertEquals(NotificationPreviewMode.PRIVATE, controller.state.value.settings.notificationPreviewMode)
        assertTrue(controller.state.value.settings.pushPrivateMode)

        controller.setPushPrivateMode(false)
        assertEquals(NotificationPreviewMode.FULL, controller.state.value.settings.notificationPreviewMode)
        assertFalse(controller.state.value.settings.pushPrivateMode)

        controller.openKnownHosts()
        controller.refreshKnownHosts()
        assertEquals(SettingsSubSheet.KNOWN_HOSTS, controller.state.value.activeSubSheet)
        assertEquals(2, controller.state.value.knownHosts.size)

        val removed = controller.removeKnownHost(KnownHostEntry.canonicalKey("build.example.test", 2222))
        assertTrue(removed)
        assertEquals(1, controller.state.value.knownHosts.size)
        assertEquals("studio.example.test", controller.state.value.knownHosts.single().host)

        controller.openSshKeys()
        controller.openKeyDetail("se-p256:studio")
        assertEquals(SettingsSubSheet.KEY_DETAIL, controller.state.value.activeSubSheet)
        assertEquals("se-p256:studio", controller.state.value.selectedKeyAlias)
        controller.closeSubSheet()
        assertEquals(SettingsSubSheet.SSH_KEYS, controller.state.value.activeSubSheet)
        assertNull(controller.state.value.selectedKeyAlias)

        controller.openKeyImport()
        assertEquals(SettingsSubSheet.KEY_IMPORT, controller.state.value.activeSubSheet)
        controller.closeSubSheet()
        assertEquals(SettingsSubSheet.SSH_KEYS, controller.state.value.activeSubSheet)

        controller.openVoiceSettings()
        assertEquals(SettingsSubSheet.VOICE_SETTINGS, controller.state.value.activeSubSheet)
        controller.closeSubSheet()
        assertEquals(SettingsSubSheet.NONE, controller.state.value.activeSubSheet)

        controller.openDiagnostics()
        assertEquals(SettingsSubSheet.DIAGNOSTICS, controller.state.value.activeSubSheet)
        controller.updateDiagnosticsReport("Shinphony diagnostics report")
        assertEquals("Shinphony diagnostics report", controller.state.value.diagnosticsReport)
        controller.closeSubSheet()
        assertEquals(SettingsSubSheet.NONE, controller.state.value.activeSubSheet)
    }
}
