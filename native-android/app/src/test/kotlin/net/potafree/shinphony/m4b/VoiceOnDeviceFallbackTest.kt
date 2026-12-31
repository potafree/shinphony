package net.potafree.shinphony.m4b

import android.content.Context
import android.content.pm.PackageManager
import androidx.test.core.app.ApplicationProvider
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowSpeechRecognizer

@RunWith(RobolectricTestRunner::class)
class VoiceOnDeviceFallbackTest {
    @Test
    @Config(sdk = [30])
    fun android30NeverClaimsOnDeviceRecognition() {
        val client = AndroidSpeechRecognizerClient(ApplicationProvider.getApplicationContext<Context>())
        assertFalse(client.isOnDeviceRecognitionAvailable())
    }

    @Test
    @Config(sdk = [35])
    fun availableOnDeviceRecognizerRequiresMicrophoneAndReflectsPlatformCapability() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val microphone = shadowOf(context.packageManager)
        microphone.setSystemFeature(PackageManager.FEATURE_MICROPHONE, true)
        ShadowSpeechRecognizer.setIsOnDeviceRecognitionAvailable(true)
        val client = AndroidSpeechRecognizerClient(context)
        assertTrue(client.isOnDeviceRecognitionAvailable())
        assertTrue(client.isRecognitionAvailable())
        microphone.setSystemFeature(PackageManager.FEATURE_MICROPHONE, false)
        assertFalse(client.isRecognitionAvailable())
        ShadowSpeechRecognizer.setIsOnDeviceRecognitionAvailable(false)
        assertFalse(client.isOnDeviceRecognitionAvailable())
    }
}
