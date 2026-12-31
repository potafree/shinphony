package net.potafree.shinphony.platform.push

import android.content.Context

/**
 * Pure-FOSS runtime push configuration placeholder (zero Firebase / Google Play Services dependencies).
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

    override fun toString(): String =
        "FcmRuntimeConfig(applicationId=$applicationId, apiKey=***, projectId=$projectId, gcmSenderId=$gcmSenderId, appName=${appName ?: "[DEFAULT]"})"
}

enum class FcmBootstrapStatus {
    INITIALIZED,
    ALREADY_INITIALIZED,
    NOT_CONFIGURED,
    UNAVAILABLE,
}

/**
 * Pure-FOSS no-op push bootstrap compiled by default (`shinphony.enableFcm=false`).
 * Avoids linking `com.google.firebase:firebase-messaging` and Google Play Services artifacts.
 */
object FcmBootstrap {
    val isAutoInitEnabled: Boolean = false

    fun initializeIfConfigured(context: Context, config: FcmRuntimeConfig?): FcmBootstrapStatus =
        FcmBootstrapStatus.NOT_CONFIGURED

    suspend fun enableMessagingAndGetToken(): String? = null

    internal fun resetForTesting() = Unit
}
