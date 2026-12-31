package net.potafree.shinphony.platform.push

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class FcmBootstrapFossTest {

    @Test
    fun fossBootstrapAlwaysReturnsNotConfiguredAndAutoInitDisabled() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val config = FcmRuntimeConfig(
            applicationId = "1:123456789:android:abcdef0123456789",
            apiKey = "test-only-placeholder-key-9876",
            projectId = "shinphony-test-project",
            gcmSenderId = "123456789",
        )
        assertTrue(config.isComplete())
        assertFalse(config.toString().contains("test-only-placeholder-key-9876"))
        assertTrue(config.toString().contains("***"))
        assertFalse(FcmBootstrap.isAutoInitEnabled)
        assertEquals(FcmBootstrapStatus.NOT_CONFIGURED, FcmBootstrap.initializeIfConfigured(context, null))
        assertEquals(FcmBootstrapStatus.NOT_CONFIGURED, FcmBootstrap.initializeIfConfigured(context, config))
        assertNull(runBlocking { FcmBootstrap.enableMessagingAndGetToken() })
    }

    @Test
    fun fossBuildExcludesFirebaseMessagingServiceClass() {
        val loaded = try {
            Class.forName("net.potafree.shinphony.platform.push.ShinphonyFirebaseMessagingService")
            true
        } catch (_: ClassNotFoundException) {
            false
        }
        assertFalse("FOSS build must not compile ShinphonyFirebaseMessagingService", loaded)
    }
}
