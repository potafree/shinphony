package net.potafree.shinphony.core.models.server

enum class SshAuthMethod(val rawValue: String) {
    PASSWORD("password"),
    PRIVATE_KEY("privateKey"),
    DEVICE_KEY("deviceKey"),
    ;

    companion object {
        fun byName(raw: String?): SshAuthMethod = when (raw?.trim()) {
            "password" -> PASSWORD
            "privateKey", "sshKey" -> PRIVATE_KEY
            "deviceKey" -> DEVICE_KEY
            else -> PASSWORD
        }
    }
}

enum class HardwareKeyPolicy(val rawValue: String) {
    BIOMETRIC_BURST("biometricBurst"),
    SESSION_CACHED_TINK("sessionCachedTink"),
    ;

    companion object {
        fun byName(raw: String?): HardwareKeyPolicy =
            raw?.trim()?.let { value -> entries.firstOrNull { it.rawValue == value } } ?: BIOMETRIC_BURST
    }
}

enum class ServerPlatform(val rawValue: String) {
    DARWIN("Darwin"),
    LINUX("Linux"),
    WINDOWS("Windows"),
    UNKNOWN("Unknown"),
    ;

    companion object {
        fun byRawValue(raw: String?): ServerPlatform? =
            raw?.trim()?.let { value -> entries.firstOrNull { it.rawValue.equals(value, ignoreCase = true) } }
    }
}

object ServerPlatformNormalizer {
    private val VALID_TOKEN = Regex("^[A-Za-z][A-Za-z0-9_.-]{0,31}$")

    fun normalize(raw: String?): ServerPlatform? {
        if (raw == null) return null
        val token = raw.split('\r', '\n')
            .map { it.trim() }
            .firstOrNull { it.isNotEmpty() }
            ?: return null
        if (!VALID_TOKEN.matches(token)) return null
        val lower = token.lowercase()
        return when {
            lower == "darwin" || lower == "macos" -> ServerPlatform.DARWIN
            lower == "linux" -> ServerPlatform.LINUX
            lower == "windows" ||
                lower.startsWith("mingw") ||
                lower.startsWith("msys") ||
                lower.startsWith("cygwin") -> ServerPlatform.WINDOWS
            else -> ServerPlatform.UNKNOWN
        }
    }
}

data class SshJumpHost(
    val id: String,
    val name: String? = null,
    val host: String,
    val port: Int = 22,
    val username: String? = null,
    val authMethod: SshAuthMethod? = null,
    val identityKeyId: String? = null,
    val linkedServerId: String? = null,
    val inheritIdentity: Boolean = true,
) {
    fun normalized(): SshJumpHost = copy(
        name = name?.trim()?.takeIf { it.isNotEmpty() },
        host = host.trim(),
        port = port.coerceIn(1, 65535),
        username = username?.trim()?.takeIf { it.isNotEmpty() },
        identityKeyId = identityKeyId?.trim()?.takeIf { it.isNotEmpty() },
        linkedServerId = linkedServerId?.trim()?.takeIf { it.isNotEmpty() },
    )
}

data class ServerProfile(
    val id: String,
    val name: String,
    val host: String,
    val port: Int = 22,
    val username: String,
    val authMethod: SshAuthMethod = SshAuthMethod.PASSWORD,
    val identityKeyId: String? = null,
    val hardwareKeyPolicy: HardwareKeyPolicy = HardwareKeyPolicy.BIOMETRIC_BURST,
    val workspacePath: String? = null,
    val jumpChain: List<SshJumpHost> = emptyList(),
    val tmuxPrefix: String? = null,
    val colorTag: String = "automatic",
) {
    val address: String
        get() {
            val formattedHost = formatHostForAddress(host.trim())
            val trimmedUser = username.trim()
            val userPrefix = if (trimmedUser.isEmpty()) "" else "$trimmedUser@"
            val clampedPort = port.coerceIn(1, 65535)
            return if (clampedPort == 22) "$userPrefix$formattedHost" else "$userPrefix$formattedHost:$clampedPort"
        }

    fun normalized(): ServerProfile = copy(
        name = name.trim(),
        host = host.trim(),
        port = port.coerceIn(1, 65535),
        username = username.trim(),
        identityKeyId = identityKeyId?.trim()?.takeIf { it.isNotEmpty() },
        workspacePath = workspacePath?.trim()?.takeIf { it.isNotEmpty() },
        jumpChain = jumpChain.map { it.normalized() }.filter { it.host.isNotEmpty() },
        tmuxPrefix = tmuxPrefix?.trim()?.takeIf { it.isNotEmpty() },
        colorTag = colorTag.trim().ifEmpty { "automatic" },
    )
}

data class KnownHostEntry(
    val host: String,
    val port: Int = 22,
    val keyType: String,
    val fingerprintSha256: String,
    val trustedAtIso: String,
) {
    val canonicalHostKey: String
        get() = canonicalKey(host, port)

    companion object {
        fun canonicalKey(host: String, port: Int = 22): String {
            val normalizedHost = formatHostForAddress(host.trim().lowercase())
            val clampedPort = port.coerceIn(1, 65535)
            return "$normalizedHost:$clampedPort"
        }
    }
}

sealed interface HostKeyTrustResult {
    data object MATCHED : HostKeyTrustResult
    data object UNKNOWN : HostKeyTrustResult
    data class MISMATCHED(
        val expected: KnownHostEntry,
        val actual: KnownHostEntry,
    ) : HostKeyTrustResult
}

private fun formatHostForAddress(host: String): String {
    val unwrapped = if (host.startsWith("[") && host.endsWith("]") && host.length >= 2) {
        host.substring(1, host.length - 1)
    } else {
        host
    }
    return if (unwrapped.contains(':')) "[$unwrapped]" else unwrapped
}
