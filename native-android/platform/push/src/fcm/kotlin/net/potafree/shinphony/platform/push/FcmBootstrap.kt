package net.potafree.shinphony.platform.push

import android.content.Context
import com.google.firebase.FirebaseApp
import com.google.firebase.FirebaseOptions
import com.google.firebase.messaging.FirebaseMessaging
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlin.coroutines.resume

/**
 * Runtime FCM configuration loaded from untracked build/runtime config (zero `google-services.json` in git).
 * [toString] always redacts [apiKey].
 */
data class FcmRuntimeConfig(
    val applicationId: String,
    val apiKey: String,
    val projectId: String,
    val gcmSenderId: String,
    val appName: String? = null,
) {
    fun isComplete(): Boolean =
        applicationId.isNotBlank() &&
            apiKey.isNotBlank() &&
            projectId.isNotBlank() &&
            gcmSenderId.isNotBlank()

    fun toFirebaseOptions(): FirebaseOptions = FirebaseOptions.Builder()
        .setApplicationId(applicationId)
        .setApiKey(apiKey)
        .setProjectId(projectId)
        .setGcmSenderId(gcmSenderId)
        .build()

    override fun toString(): String =
        "FcmRuntimeConfig(applicationId=$applicationId, apiKey=***, projectId=$projectId, gcmSenderId=$gcmSenderId, appName=${appName ?: FirebaseApp.DEFAULT_APP_NAME})"
}

enum class FcmBootstrapStatus {
    INITIALIZED,
    ALREADY_INITIALIZED,
    NOT_CONFIGURED,
    UNAVAILABLE,
}

/**
 * Programmatic Firebase bootstrap with automatic `FirebaseInitProvider` removed from the manifest.
 * Degrades cleanly on unconfigured builds and de-Googled devices without Play Services.
 */
object FcmBootstrap {
    @Volatile
    internal var initializerOverride: ((Context, FirebaseOptions, String) -> FirebaseApp?)? = null

    @Volatile
    internal var existingAppNamesOverride: ((Context) -> Set<String>)? = null

    val isAutoInitEnabled: Boolean
        get() = try {
            FirebaseMessaging.getInstance().isAutoInitEnabled
        } catch (_: RuntimeException) {
            false
        } catch (_: NoClassDefFoundError) {
            false
        }

    fun initializeIfConfigured(context: Context, config: FcmRuntimeConfig?): FcmBootstrapStatus {
        if (config == null || !config.isComplete()) {
            return FcmBootstrapStatus.NOT_CONFIGURED
        }
        val targetName = config.appName?.takeIf { it.isNotBlank() } ?: FirebaseApp.DEFAULT_APP_NAME
        return try {
            val existingNames = existingAppNamesOverride?.invoke(context)
                ?: FirebaseApp.getApps(context).map { it.name }.toSet()
            if (targetName in existingNames) {
                return FcmBootstrapStatus.ALREADY_INITIALIZED
            }
            val options = config.toFirebaseOptions()
            val override = initializerOverride
            if (override != null) {
                override(context, options, targetName)
            } else {
                FirebaseApp.initializeApp(context, options, targetName)
            }
            FcmBootstrapStatus.INITIALIZED
        } catch (_: IllegalStateException) {
            FcmBootstrapStatus.UNAVAILABLE
        } catch (_: IllegalArgumentException) {
            FcmBootstrapStatus.UNAVAILABLE
        } catch (_: SecurityException) {
            FcmBootstrapStatus.UNAVAILABLE
        } catch (_: NoClassDefFoundError) {
            FcmBootstrapStatus.UNAVAILABLE
        } catch (_: UnsatisfiedLinkError) {
            FcmBootstrapStatus.UNAVAILABLE
        } catch (_: RuntimeException) {
            FcmBootstrapStatus.UNAVAILABLE
        }
    }

    /** Called exclusively by registration or restoration of an opted-in relay binding. */
    suspend fun enableMessagingAndGetToken(): String? = try {
        val messaging = FirebaseMessaging.getInstance()
        messaging.isAutoInitEnabled = true
        suspendCancellableCoroutine { continuation ->
            messaging.token.addOnCompleteListener { task ->
                continuation.resume(if (task.isSuccessful) task.result else null)
            }
        }
    } catch (cancelled: CancellationException) {
        throw cancelled
    } catch (_: RuntimeException) {
        null
    } catch (_: NoClassDefFoundError) {
        null
    }

    internal fun resetForTesting() {
        initializerOverride = null
        existingAppNamesOverride = null
    }
}
