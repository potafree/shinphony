package net.potafree.shinphony.feature.settings

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import net.potafree.shinphony.core.models.voice.VoiceProviderMode
import net.potafree.shinphony.l10n.ShinStrings
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowSpeechRecognizer

@RunWith(RobolectricTestRunner::class)
class VoiceEffectiveProviderLabelTest {
    @Test
    @Config(sdk = [30])
    fun api30UsesSystemRecognitionLabel() {
        val available = isOnDeviceSpeechAvailable(ApplicationProvider.getApplicationContext<Context>())
        assertFalse(available)
        assertEquals(ShinStrings.SettingsVoiceProviderSystem.resourceId, effectiveVoiceProviderLabelRes(VoiceProviderMode.ON_DEVICE, available))
    }

    @Test
    @Config(sdk = [31])
    fun api31ProbeSelectsLocalOrSystemLabel() {
        assertEquals(ShinStrings.SettingsVoiceProviderDevice.resourceId,
            effectiveVoiceProviderLabelRes(VoiceProviderMode.ON_DEVICE, isOnDeviceSpeechAvailable(31) { true }))
        assertEquals(ShinStrings.SettingsVoiceProviderSystem.resourceId,
            effectiveVoiceProviderLabelRes(VoiceProviderMode.ON_DEVICE, isOnDeviceSpeechAvailable(31) { false }))
        assertFalse(isOnDeviceSpeechAvailable(30) { error("API 30 must not probe API 31") })
    }

    @Test
    @Config(sdk = [35])
    fun localRecognizerAvailabilityDeterminesSharedLabel() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        ShadowSpeechRecognizer.setIsOnDeviceRecognitionAvailable(true)
        assertTrue(isOnDeviceSpeechAvailable(context))
        assertEquals(ShinStrings.SettingsVoiceProviderDevice.resourceId, effectiveVoiceProviderLabelRes(VoiceProviderMode.ON_DEVICE, isOnDeviceSpeechAvailable(context)))
        ShadowSpeechRecognizer.setIsOnDeviceRecognitionAvailable(false)
        assertFalse(isOnDeviceSpeechAvailable(context))
        assertEquals(ShinStrings.SettingsVoiceProviderSystem.resourceId, effectiveVoiceProviderLabelRes(VoiceProviderMode.ON_DEVICE, isOnDeviceSpeechAvailable(context)))
        assertEquals(ShinStrings.SettingsVoiceProviderCloud.resourceId, effectiveVoiceProviderLabelRes(VoiceProviderMode.CLOUD_WHISPER, false))
    }
}
