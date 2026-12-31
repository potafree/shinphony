package net.potafree.shinphony.feature.onboarding

import net.potafree.shinphony.l10n.ShinStrings

enum class ConnectionFailureCause(val code: String) {
    AUTH_FAILED("auth_failed"),
    HOST_UNREACHABLE("host_unreachable"),
    HOST_KEY_MISMATCH("host_key_mismatch"),
    TIMEOUT("timeout"),
    UNKNOWN("connection_failed"),
}

/**
 * Redacted, safe diagnosis model for SSH and network connection failures.
 * Never retains raw passwords, private keys, or unredacted server error payloads.
 */
data class ConnectionFailureDiagnosis(
    val cause: ConnectionFailureCause,
    val titleRes: ShinStrings = ShinStrings.ServerFailureTitle,
    val messageRes: ShinStrings,
    val detailCode: String,
    val serverName: String = "",
    val offersRetry: Boolean = true,
    val offersEditServer: Boolean = true,
) {
    override fun toString(): String =
        "ConnectionFailureDiagnosis(cause=$cause, detailCode=$detailCode, serverName=$serverName)"
}

object ConnectionFailureClassifier {
    fun classify(
        rawMessage: String?,
        throwable: Throwable? = null,
        serverName: String = "",
    ): ConnectionFailureDiagnosis {
        val combined = buildString {
            rawMessage?.let { append(it).append(' ') }
            throwable?.javaClass?.simpleName?.let { append(it).append(' ') }
            throwable?.message?.let { append(it) }
        }.lowercase()

        val cause = when {
            combined.contains("host key") ||
                combined.contains("host_key") ||
                combined.contains("fingerprint") ||
                combined.contains("mismatch") ||
                combined.contains("known_hosts") ||
                combined.contains("tofu") -> ConnectionFailureCause.HOST_KEY_MISMATCH

            combined.contains("permission denied") ||
                combined.contains("auth") ||
                combined.contains("publickey") ||
                combined.contains("password") ||
                combined.contains("rejected") ||
                combined.contains("credentials") -> ConnectionFailureCause.AUTH_FAILED

            combined.contains("timeout") ||
                combined.contains("timed out") ||
                combined.contains("deadline") ||
                combined.contains("sockettimeout") -> ConnectionFailureCause.TIMEOUT

            combined.contains("unreachable") ||
                combined.contains("refused") ||
                combined.contains("unknown host") ||
                combined.contains("unknownhost") ||
                combined.contains("no route") ||
                combined.contains("dns") ||
                combined.contains("network") ||
                combined.contains("socket") ||
                combined.contains("eof") ||
                combined.contains("reset") ||
                combined.contains("connect") -> ConnectionFailureCause.HOST_UNREACHABLE

            else -> ConnectionFailureCause.UNKNOWN
        }

        val messageRes = when (cause) {
            ConnectionFailureCause.AUTH_FAILED -> ShinStrings.ServerFailureAuth
            ConnectionFailureCause.HOST_KEY_MISMATCH -> ShinStrings.ServerFailureHostKey
            ConnectionFailureCause.TIMEOUT -> ShinStrings.ServerFailureTimeout
            ConnectionFailureCause.HOST_UNREACHABLE -> ShinStrings.ServerFailureUnreachable
            ConnectionFailureCause.UNKNOWN -> ShinStrings.ServerFailureUnreachable
        }

        return ConnectionFailureDiagnosis(
            cause = cause,
            titleRes = ShinStrings.ServerFailureTitle,
            messageRes = messageRes,
            detailCode = cause.code,
            serverName = serverName.trim(),
            offersRetry = true,
            offersEditServer = true,
        )
    }
}
