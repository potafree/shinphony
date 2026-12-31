package net.potafree.shinphony.platform.network

import android.os.PersistableBundle

/**
 * Localized notification strings supplied by `:app` from `:platform:l10n`, keeping
 * `:platform:network` free of any `:platform:l10n` dependency.
 */
data class TransferNotificationCopy(
    val channelName: String = "File transfers",
    val uploadingTitle: String = "Uploading",
    val downloadingTitle: String = "Downloading",
    val completedTitle: String = "Transfer complete",
    val failedTitle: String = "Transfer failed",
)

/**
 * Immutable descriptor for a User-Initiated Data Transfer Job (`JobScheduler`).
 *
 * Mapped by `:app` from `:core:files`'s `UserInitiatedTransferSpec` so `:platform:network`
 * only depends on `:core:connect` and `:core:sessions`.
 */
data class UserInitiatedTransferRequest(
    val transferId: String,
    val serverId: String,
    val localUri: String,
    val remotePath: String,
    val totalBytes: Long,
    val isUpload: Boolean,
    val displayName: String,
    val requiresUnmeteredNetwork: Boolean = false,
) {
    init {
        require(transferId.isNotBlank()) { "transferId must not be blank" }
        require(serverId.isNotBlank()) { "serverId must not be blank" }
        require(localUri.isNotBlank()) { "localUri must not be blank" }
        require(remotePath.isNotBlank()) { "remotePath must not be blank" }
        require(totalBytes >= 0L) { "totalBytes must be non-negative" }
        require(displayName.isNotBlank()) { "displayName must not be blank" }
    }

    val jobId: Int
        get() = jobIdFor(transferId)

    val estimatedUploadBytes: Long
        get() = if (isUpload) maxOf(totalBytes, MIN_ESTIMATED_NETWORK_BYTES) else 0L

    val estimatedDownloadBytes: Long
        get() = if (isUpload) 0L else maxOf(totalBytes, MIN_ESTIMATED_NETWORK_BYTES)

    fun toPersistableBundle(): PersistableBundle = PersistableBundle().apply {
        putString(KEY_TRANSFER_ID, transferId)
        putString(KEY_SERVER_ID, serverId)
        putString(KEY_LOCAL_URI, localUri)
        putString(KEY_REMOTE_PATH, remotePath)
        putLong(KEY_TOTAL_BYTES, totalBytes)
        putBoolean(KEY_IS_UPLOAD, isUpload)
        putString(KEY_DISPLAY_NAME, displayName)
        putBoolean(KEY_REQUIRES_UNMETERED_NETWORK, requiresUnmeteredNetwork)
    }

    companion object {
        const val JOB_ID_PREFIX: Int = 0x53480000
        const val JOB_ID_MASK: Int = 0x0000FFFF
        const val MIN_ESTIMATED_NETWORK_BYTES: Long = 1024L

        internal const val KEY_TRANSFER_ID: String = "transfer_id"
        internal const val KEY_SERVER_ID: String = "server_id"
        internal const val KEY_LOCAL_URI: String = "local_uri"
        internal const val KEY_REMOTE_PATH: String = "remote_path"
        internal const val KEY_TOTAL_BYTES: String = "total_bytes"
        internal const val KEY_IS_UPLOAD: String = "is_upload"
        internal const val KEY_DISPLAY_NAME: String = "display_name"
        internal const val KEY_REQUIRES_UNMETERED_NETWORK: String = "requires_unmetered_network"

        /**
         * Stable positive job ID in the dedicated `0x53480000..0x5348FFFF` range using FNV-1a 32-bit.
         */
        fun jobIdFor(transferId: String): Int {
            require(transferId.isNotBlank()) { "transferId must not be blank" }
            var hash = 0x811c9dc5.toInt()
            for (b in transferId.toByteArray(Charsets.UTF_8)) {
                hash = (hash xor (b.toInt() and 0xFF)) * 0x01000193
            }
            return JOB_ID_PREFIX or (hash and JOB_ID_MASK)
        }

        fun fromPersistableBundle(bundle: PersistableBundle?): UserInitiatedTransferRequest? {
            if (bundle == null) return null
            val requiredKeys = arrayOf(
                KEY_TRANSFER_ID,
                KEY_SERVER_ID,
                KEY_LOCAL_URI,
                KEY_REMOTE_PATH,
                KEY_TOTAL_BYTES,
                KEY_IS_UPLOAD,
                KEY_DISPLAY_NAME,
            )
            if (requiredKeys.any { !bundle.containsKey(it) }) return null

            val transferId = bundle.getString(KEY_TRANSFER_ID) ?: return null
            val serverId = bundle.getString(KEY_SERVER_ID) ?: return null
            val localUri = bundle.getString(KEY_LOCAL_URI) ?: return null
            val remotePath = bundle.getString(KEY_REMOTE_PATH) ?: return null
            val totalBytes = bundle.getLong(KEY_TOTAL_BYTES, -1L)
            val isUpload = bundle.getBoolean(KEY_IS_UPLOAD, false)
            val displayName = bundle.getString(KEY_DISPLAY_NAME) ?: return null
            val requiresUnmetered = bundle.getBoolean(KEY_REQUIRES_UNMETERED_NETWORK, false)

            return try {
                UserInitiatedTransferRequest(
                    transferId = transferId,
                    serverId = serverId,
                    localUri = localUri,
                    remotePath = remotePath,
                    totalBytes = totalBytes,
                    isUpload = isUpload,
                    displayName = displayName,
                    requiresUnmeteredNetwork = requiresUnmetered,
                )
            } catch (_: IllegalArgumentException) {
                null
            }
        }
    }
}
