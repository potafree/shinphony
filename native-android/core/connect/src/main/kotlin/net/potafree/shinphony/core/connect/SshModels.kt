package net.potafree.shinphony.core.connect

import net.potafree.shinphony.core.auth.AuthMode
import net.potafree.shinphony.core.models.server.HardwareKeyPolicy
import net.potafree.shinphony.core.models.server.KnownHostEntry

sealed interface SshAuthSpec {
    data class Password(val password: String) : SshAuthSpec {
        override fun toString(): String = "Password(password=[REDACTED])"
    }

    data class PrivateKeyPem(
        val pem: String,
        val passphrase: String? = null,
    ) : SshAuthSpec {
        override fun toString(): String =
            "PrivateKeyPem(pem=[REDACTED], passphrase=${if (passphrase != null) "[REDACTED]" else "null"})"
    }

    data class HardwareDeviceKey(
        val keyAlias: String,
        val policy: HardwareKeyPolicy = HardwareKeyPolicy.BIOMETRIC_BURST,
        val authMode: AuthMode = AuthMode.INTERACTIVE,
        val promptReason: String = "",
    ) : SshAuthSpec
}

data class SshHostKey(
    val host: String,
    val port: Int,
    val keyType: String,
    val fingerprintSha256: String,
    val rawKeyBytes: ByteArray,
) {
    override fun equals(other: Any?): Boolean =
        other is SshHostKey &&
            host == other.host &&
            port == other.port &&
            keyType == other.keyType &&
            fingerprintSha256 == other.fingerprintSha256 &&
            rawKeyBytes.contentEquals(other.rawKeyBytes)

    override fun hashCode(): Int {
        var result = host.hashCode()
        result = 31 * result + port
        result = 31 * result + keyType.hashCode()
        result = 31 * result + fingerprintSha256.hashCode()
        result = 31 * result + rawKeyBytes.contentHashCode()
        return result
    }
}

enum class HostKeyDecision {
    ACCEPT,
    REJECT,
}

fun interface SshHostKeyVerifier {
    suspend fun verify(hostKey: SshHostKey): HostKeyDecision
}

data class SshConnectConfig(
    val serverId: String,
    val host: String,
    val port: Int = 22,
    val username: String,
    val auth: SshAuthSpec,
    val jumpHosts: List<SshConnectConfig> = emptyList(),
    val connectTimeoutMs: Long = DEFAULT_CONNECT_TIMEOUT_MS,
    val hostKeyVerifier: SshHostKeyVerifier,
) {
    companion object {
        const val DEFAULT_CONNECT_TIMEOUT_MS: Long = 15_000L
    }
}

data class SshExecResult(
    val exitCode: Int,
    val stdout: ByteArray,
    val stderr: ByteArray,
) {
    val stdoutText: String get() = stdout.toString(Charsets.UTF_8)
    val stderrText: String get() = stderr.toString(Charsets.UTF_8)

    override fun equals(other: Any?): Boolean =
        other is SshExecResult &&
            exitCode == other.exitCode &&
            stdout.contentEquals(other.stdout) &&
            stderr.contentEquals(other.stderr)

    override fun hashCode(): Int {
        var result = exitCode
        result = 31 * result + stdout.contentHashCode()
        result = 31 * result + stderr.contentHashCode()
        return result
    }
}

data class SshSftpEntry(
    val name: String,
    val size: Long,
    val isDirectory: Boolean,
    val permissions: Int,
    val modifiedEpochSeconds: Long,
)

sealed class SshException(
    message: String,
    cause: Throwable? = null,
) : Exception(message, cause) {
    class ConnectTimeout(message: String, cause: Throwable? = null) : SshException(message, cause)
    class Unreachable(message: String, cause: Throwable? = null) : SshException(message, cause)
    class HostKeyRejected(
        val hostKey: SshHostKey,
        message: String = "Host key rejected for ${hostKey.host}:${hostKey.port}",
    ) : SshException(message)

    class HostKeyMismatch(
        val hostKey: SshHostKey,
        val expected: KnownHostEntry? = null,
        message: String = "Host key mismatch for ${hostKey.host}:${hostKey.port}",
    ) : SshException(message)

    class AuthFailed(message: String, cause: Throwable? = null) : SshException(message, cause)
    class AuthRequired(
        val keyAlias: String? = null,
        message: String = "Authentication required",
    ) : SshException(message)

    class ChannelFailed(message: String, cause: Throwable? = null) : SshException(message, cause)
    class IoError(message: String, cause: Throwable? = null) : SshException(message, cause)
}
