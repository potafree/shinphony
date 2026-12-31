package net.potafree.shinphony.core.files

enum class TransferDirection {
    UPLOAD,
    DOWNLOAD,
}

/**
 * Pure JVM descriptor for an Android 14+ User-Initiated Data Transfer Job
 * (`JobInfo.Builder.setUserInitiated(true)`). Wired in `:platform:network`.
 */
@ConsistentCopyVisibility
data class UserInitiatedTransferSpec private constructor(
    val transferId: String,
    val serverId: String,
    val localUri: String,
    val remotePath: String,
    val totalBytes: Long,
    val direction: TransferDirection,
    val displayName: String,
    val requiresUnmeteredNetwork: Boolean,
) {
    init {
        require(transferId.isNotBlank()) { "transferId must not be blank" }
        require(serverId.isNotBlank()) { "serverId must not be blank" }
        require(localUri.isNotBlank()) { "localUri must not be blank" }
        require(totalBytes >= 0L) { "totalBytes must be non-negative" }
        RemotePath.normalize(remotePath)
    }

    companion object {
        operator fun invoke(
            transferId: String,
            serverId: String,
            localUri: String,
            remotePath: String,
            totalBytes: Long,
            direction: TransferDirection,
            displayName: String? = null,
            requiresUnmeteredNetwork: Boolean = false,
        ): UserInitiatedTransferSpec {
            val normalized = RemotePath.normalize(remotePath)
            val resolvedName = displayName?.takeIf { it.isNotBlank() } ?: RemotePath.basename(normalized)
            return UserInitiatedTransferSpec(
                transferId = transferId.trim(),
                serverId = serverId.trim(),
                localUri = localUri.trim(),
                remotePath = normalized,
                totalBytes = totalBytes,
                direction = direction,
                displayName = resolvedName,
                requiresUnmeteredNetwork = requiresUnmeteredNetwork,
            )
        }
    }
}

typealias FileTransferJobSpec = UserInitiatedTransferSpec
