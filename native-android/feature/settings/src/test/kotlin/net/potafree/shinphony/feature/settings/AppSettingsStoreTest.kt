package net.potafree.shinphony.feature.settings

import kotlinx.coroutines.flow.first
import kotlinx.coroutines.test.runTest
import net.potafree.shinphony.core.auth.CredentialGate
import net.potafree.shinphony.core.models.terminal.TerminalFrameRateMode
import net.potafree.shinphony.core.store.InMemoryKeyValueStore
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AppSettingsStoreTest {

    @Test
    fun loadReturnsDefaultsWhenStoreIsEmpty() = runTest {
        val kv = InMemoryKeyValueStore()
        val store = AppSettingsStore(kv)

        val snapshot = store.load()

        assertNull(snapshot.languageTag)
        assertEquals(BiometricUnlockPolicy.BURST_WINDOW_15S, snapshot.biometricPolicy)
        assertEquals(false, snapshot.pushPrivateMode)
        assertEquals(true, snapshot.preferMosh)
        assertEquals(true, snapshot.voiceDictationEnabled)
        assertEquals(true, snapshot.keyBarHapticsEnabled)
        assertEquals(TerminalFrameRateMode.AUTO, snapshot.terminalFrameRateMode)
    }

    @Test
    fun saveAndLoadRoundTripAllSettings() = runTest {
        val kv = InMemoryKeyValueStore()
        val store = AppSettingsStore(kv)
        val expected = AppSettingsSnapshot(
            languageTag = "ja",
            biometricPolicy = BiometricUnlockPolicy.KEEP_UNLOCKED_1H,
            pushPrivateMode = true,
            preferMosh = false,
            voiceDictationEnabled = false,
            keyBarHapticsEnabled = false,
            terminalFrameRateMode = TerminalFrameRateMode.HZ_120,
        )

        store.save(expected)
        val reloaded = AppSettingsStore(kv).load()

        assertEquals(expected, reloaded)
    }

    @Test
    fun savingNullLanguageTagClearsStoredValue() = runTest {
        val kv = InMemoryKeyValueStore()
        val store = AppSettingsStore(kv)

        store.save(AppSettingsSnapshot(languageTag = "zh-CN"))
        assertEquals("zh-CN", store.load().languageTag)

        store.save(AppSettingsSnapshot(languageTag = null))
        assertNull(store.load().languageTag)
        assertNull(kv.getString(AppSettingsStore.KEY_LANGUAGE_TAG))
    }

    @Test
    fun corruptOrUnsupportedValuesFallBackToSafeDefaults() = runTest {
        val kv = InMemoryKeyValueStore()
        kv.setString(AppSettingsStore.KEY_LANGUAGE_TAG, "xx-INVALID")
        kv.setString(AppSettingsStore.KEY_BIOMETRIC_POLICY, "never_ask")
        kv.setString(AppSettingsStore.KEY_FRAME_RATE_MODE, "hz999")
        kv.setString(AppSettingsStore.KEY_PUSH_PRIVATE_MODE, "not-a-bool")
        kv.setString(AppSettingsStore.KEY_PREFER_MOSH, "maybe")
        kv.setString(AppSettingsStore.KEY_VOICE_DICTATION, "??")
        kv.setString(AppSettingsStore.KEY_KEYBAR_HAPTICS, "")

        val loaded = AppSettingsStore(kv).load()

        assertNull(loaded.languageTag)
        assertEquals(BiometricUnlockPolicy.BURST_WINDOW_15S, loaded.biometricPolicy)
        assertEquals(TerminalFrameRateMode.AUTO, loaded.terminalFrameRateMode)
        assertEquals(false, loaded.pushPrivateMode)
        assertEquals(true, loaded.preferMosh)
        assertEquals(true, loaded.voiceDictationEnabled)
        assertEquals(true, loaded.keyBarHapticsEnabled)
    }

    @Test
    fun observeEmitsUpdatedSnapshotsAndSkipsNoOpWrites() = runTest {
        val kv = InMemoryKeyValueStore()
        val store = AppSettingsStore(kv)

        val initial = AppSettingsSnapshot(
            languageTag = "de",
            biometricPolicy = BiometricUnlockPolicy.PER_SIGN,
            pushPrivateMode = true,
            preferMosh = true,
            voiceDictationEnabled = false,
            keyBarHapticsEnabled = true,
            terminalFrameRateMode = TerminalFrameRateMode.HZ_60,
        )
        store.save(initial)
        val writesAfterFirstSave = kv.writeCount

        store.save(initial)
        assertEquals(writesAfterFirstSave, kv.writeCount)

        val observed = store.observe().first()
        assertEquals(initial, observed)
    }

    @Test
    fun biometricPolicyMapsBurstWindowToCredentialGateDefault() {
        assertEquals(0L, BiometricUnlockPolicy.PER_SIGN.windowMs)
        assertEquals(CredentialGate.DEFAULT_BURST_WINDOW_MS, BiometricUnlockPolicy.BURST_WINDOW_15S.windowMs)
        assertEquals(3_600_000L, BiometricUnlockPolicy.KEEP_UNLOCKED_1H.windowMs)
        assertEquals(
            listOf("en", "zh-CN", "zh-TW", "ja", "ko", "de", "fr", "es"),
            SupportedAppLanguages.tags,
        )
        assertTrue(SupportedAppLanguages.normalize("zh-tw") == "zh-TW")
        assertNull(SupportedAppLanguages.normalize("pt-BR"))
    }
}
