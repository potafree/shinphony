package net.potafree.shinphony.feature.settings

import kotlinx.coroutines.test.runTest
import net.potafree.shinphony.core.models.terminal.TerminalFrameRateMode
import net.potafree.shinphony.core.store.InMemoryKeyValueStore
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SettingsControllerTest {

    @Test
    fun loadHydratesStateFromStore() = runTest {
        val kv = InMemoryKeyValueStore()
        val store = AppSettingsStore(kv)
        store.save(
            AppSettingsSnapshot(
                languageTag = "fr",
                biometricPolicy = BiometricUnlockPolicy.PER_SIGN,
                pushPrivateMode = true,
                preferMosh = false,
                voiceDictationEnabled = false,
                keyBarHapticsEnabled = false,
                terminalFrameRateMode = TerminalFrameRateMode.HZ_60,
            ),
        )
        val controller = SettingsController(store, appVersion = "1.4.0 (270)")

        assertFalse(controller.state.value.isLoaded)
        controller.load()

        val state = controller.state.value
        assertTrue(state.isLoaded)
        assertEquals("1.4.0 (270)", state.appVersion)
        assertEquals("fr", state.settings.languageTag)
        assertEquals(BiometricUnlockPolicy.PER_SIGN, state.settings.biometricPolicy)
        assertTrue(state.settings.pushPrivateMode)
        assertFalse(state.settings.preferMosh)
        assertFalse(state.settings.voiceDictationEnabled)
        assertFalse(state.settings.keyBarHapticsEnabled)
        assertEquals(TerminalFrameRateMode.HZ_60, state.settings.terminalFrameRateMode)
        assertEquals(SettingsSubSheet.NONE, state.activeSubSheet)
    }

    @Test
    fun languagePickerOpensSelectsAndClosesSubSheet() = runTest {
        val store = AppSettingsStore(InMemoryKeyValueStore())
        val controller = SettingsController(store)
        controller.load()

        controller.openLanguagePicker()
        assertEquals(SettingsSubSheet.LANGUAGE_PICKER, controller.state.value.activeSubSheet)

        controller.selectLanguage("zh-TW")
        assertEquals("zh-TW", controller.state.value.settings.languageTag)
        assertEquals("zh-TW", store.load().languageTag)
        assertEquals(SettingsSubSheet.NONE, controller.state.value.activeSubSheet)

        controller.openLanguagePicker()
        controller.selectLanguage(null)
        assertNull(controller.state.value.settings.languageTag)
        assertNull(store.load().languageTag)
        assertEquals(SettingsSubSheet.NONE, controller.state.value.activeSubSheet)
    }

    @Test
    fun mutatorsPersistEverySettingAndUpdateStateFlow() = runTest {
        val store = AppSettingsStore(InMemoryKeyValueStore())
        val controller = SettingsController(store)
        controller.load()

        controller.setBiometricPolicy(BiometricUnlockPolicy.KEEP_UNLOCKED_1H)
        controller.setPushPrivateMode(true)
        controller.setPreferMosh(false)
        controller.setVoiceDictationEnabled(false)
        controller.setKeyBarHapticsEnabled(false)
        controller.setFrameRateMode(TerminalFrameRateMode.HZ_120)

        val expected = AppSettingsSnapshot(
            languageTag = null,
            biometricPolicy = BiometricUnlockPolicy.KEEP_UNLOCKED_1H,
            pushPrivateMode = true,
            preferMosh = false,
            voiceDictationEnabled = false,
            keyBarHapticsEnabled = false,
            terminalFrameRateMode = TerminalFrameRateMode.HZ_120,
        )
        assertEquals(expected, controller.state.value.settings)
        assertEquals(expected, store.load())
    }

    @Test
    fun licensesSheetOpensAndClosesInline() = runTest {
        val controller = SettingsController(AppSettingsStore(InMemoryKeyValueStore()))
        controller.load()

        controller.openLicenses()
        assertEquals(SettingsSubSheet.LICENSES, controller.state.value.activeSubSheet)

        controller.closeSubSheet()
        assertEquals(SettingsSubSheet.NONE, controller.state.value.activeSubSheet)
    }

    @Test
    fun selectLanguageIgnoresUnsupportedTagsAndNormalizesCase() = runTest {
        val store = AppSettingsStore(InMemoryKeyValueStore())
        val controller = SettingsController(store)
        controller.load()

        controller.selectLanguage("ko")
        assertEquals("ko", controller.state.value.settings.languageTag)

        controller.selectLanguage("ES")
        assertEquals("es", controller.state.value.settings.languageTag)

        controller.selectLanguage("unknown-lang")
        assertNull(controller.state.value.settings.languageTag)
    }

    @Test
    fun sshKeysAndPushSetupSubSheetsOpenUpdateAndCloseInline() = runTest {
        val controller = SettingsController(AppSettingsStore(InMemoryKeyValueStore()))
        controller.load()

        val key = DeviceSshKeyUi(
            alias = "se-p256:studio-mac",
            algorithm = "ecdsa-sha2-nistp256",
            openSshPublicKey = "ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTY= shinphony",
            fingerprintSha256 = "SHA256:AbCdEf1234567890",
            hardwareBackingLabel = "StrongBox",
            serverNames = listOf("Studio Mac"),
        )
        controller.updateDeviceSshKeys(listOf(key))
        controller.openSshKeys()
        assertEquals(SettingsSubSheet.SSH_KEYS, controller.state.value.activeSubSheet)
        assertEquals(listOf(key), controller.state.value.deviceSshKeys)

        val pushState = PushSetupUiState(
            fcmConfigured = false,
            fcmTokenPreview = null,
            servers = listOf(
                PushServerStatusUi(
                    serverId = "srv-1",
                    serverName = "Studio Mac",
                    isRegistered = true,
                    statusDetail = "Synced",
                ),
            ),
            lastActionMessage = "Test notification delivered",
            isBusy = false,
        )
        controller.updatePushSetup { pushState }
        controller.openPushSetup()
        assertEquals(SettingsSubSheet.PUSH_SETUP, controller.state.value.activeSubSheet)
        assertEquals(pushState, controller.state.value.pushSetup)

        controller.closeSubSheet()
        assertEquals(SettingsSubSheet.NONE, controller.state.value.activeSubSheet)
    }
}
