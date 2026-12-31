package net.potafree.shinphony.platform.push

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import com.google.firebase.FirebaseApp
import com.google.firebase.FirebaseOptions
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class FcmBootstrapTest {

    @After
    fun tearDown() {
        FcmBootstrap.resetForTesting()
    }

    @Test
    fun runtimeConfigRedactsApiKeyInToString() {
        val secretApiKey = "test-only-placeholder-key-9876"
        val config = FcmRuntimeConfig(
            applicationId = "1:123456789:android:abcdef0123456789",
            apiKey = secretApiKey,
            projectId = "shinphony-test-project",
            gcmSenderId = "123456789",
        )
        val rendered = config.toString()
        assertFalse("apiKey must never appear in toString()", rendered.contains(secretApiKey))
        assertTrue(rendered.contains("***"))
        assertTrue(config.isComplete())
    }

    @Test
    fun incompleteOrNullConfigReturnsNotConfiguredWithoutInitializingFirebase() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        var calls = 0
        FcmBootstrap.initializerOverride = { _, _, _ ->
            calls++
            null
        }

        assertEquals(FcmBootstrapStatus.NOT_CONFIGURED, FcmBootstrap.initializeIfConfigured(context, null))
        assertEquals(
            FcmBootstrapStatus.NOT_CONFIGURED,
            FcmBootstrap.initializeIfConfigured(
                context,
                FcmRuntimeConfig(applicationId = "", apiKey = "k", projectId = "p", gcmSenderId = "1"),
            ),
        )
        assertEquals(
            FcmBootstrapStatus.NOT_CONFIGURED,
            FcmBootstrap.initializeIfConfigured(
                context,
                FcmRuntimeConfig(applicationId = "a", apiKey = "  ", projectId = "p", gcmSenderId = "1"),
            ),
        )
        assertEquals(
            FcmBootstrapStatus.NOT_CONFIGURED,
            FcmBootstrap.initializeIfConfigured(
                context,
                FcmRuntimeConfig(applicationId = "a", apiKey = "k", projectId = "", gcmSenderId = "1"),
            ),
        )
        assertEquals(
            FcmBootstrapStatus.NOT_CONFIGURED,
            FcmBootstrap.initializeIfConfigured(
                context,
                FcmRuntimeConfig(applicationId = "a", apiKey = "k", projectId = "p", gcmSenderId = " "),
            ),
        )
        assertEquals(0, calls)
    }

    @Test
    fun initializesDefaultAndNamedFirebaseAppWithExpectedOptionsAndDetectsDuplicate() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val initialized = mutableListOf<Triple<String, String, String>>()
        val existingApps = mutableSetOf<String>()

        FcmBootstrap.existingAppNamesOverride = { existingApps.toSet() }
        FcmBootstrap.initializerOverride = { _, options: FirebaseOptions, appName: String ->
            initialized += Triple(appName, options.applicationId, options.projectId ?: "")
            existingApps += appName
            null
        }

        val defaultConfig = FcmRuntimeConfig(
            applicationId = "1:111:android:aaa",
            apiKey = "placeholder-key-default",
            projectId = "proj-default",
            gcmSenderId = "111",
        )
        assertEquals(FcmBootstrapStatus.INITIALIZED, FcmBootstrap.initializeIfConfigured(context, defaultConfig))
        assertEquals(FcmBootstrapStatus.ALREADY_INITIALIZED, FcmBootstrap.initializeIfConfigured(context, defaultConfig))

        val namedConfig = defaultConfig.copy(appName = "shinphony-relay", projectId = "proj-named")
        assertEquals(FcmBootstrapStatus.INITIALIZED, FcmBootstrap.initializeIfConfigured(context, namedConfig))
        assertEquals(FcmBootstrapStatus.ALREADY_INITIALIZED, FcmBootstrap.initializeIfConfigured(context, namedConfig))

        assertEquals(
            listOf(
                Triple(FirebaseApp.DEFAULT_APP_NAME, "1:111:android:aaa", "proj-default"),
                Triple("shinphony-relay", "1:111:android:aaa", "proj-named"),
            ),
            initialized,
        )
    }

    @Test
    fun returnsUnavailableWhenFirebaseOrPlayServicesThrowsIllegalState() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        FcmBootstrap.existingAppNamesOverride = { emptySet() }
        FcmBootstrap.initializerOverride = { _, _, _ ->
            throw IllegalStateException("Play services unavailable")
        }

        val config = FcmRuntimeConfig(
            applicationId = "1:222:android:bbb",
            apiKey = "placeholder-key-degoogled",
            projectId = "proj-degoogled",
            gcmSenderId = "222",
        )
        assertEquals(FcmBootstrapStatus.UNAVAILABLE, FcmBootstrap.initializeIfConfigured(context, config))
    }

    @Test
    fun realFirebaseOptionsBuilderPopulatesAllFields() {
        val config = FcmRuntimeConfig(
            applicationId = "1:333:android:ccc",
            apiKey = "placeholder-key-real-options",
            projectId = "proj-options",
            gcmSenderId = "333",
        )
        val options = config.toFirebaseOptions()
        assertEquals("1:333:android:ccc", options.applicationId)
        assertEquals("placeholder-key-real-options", options.apiKey)
        assertEquals("proj-options", options.projectId)
        assertEquals("333", options.gcmSenderId)
    }
}
