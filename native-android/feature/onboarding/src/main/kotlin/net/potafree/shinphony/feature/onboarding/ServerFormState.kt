package net.potafree.shinphony.feature.onboarding

import net.potafree.shinphony.core.models.server.HardwareKeyPolicy
import net.potafree.shinphony.core.models.server.ServerProfile
import net.potafree.shinphony.core.models.server.SshAuthMethod
import net.potafree.shinphony.core.models.server.SshJumpHost
import net.potafree.shinphony.l10n.ShinStrings

enum class ServerFormField {
    NAME,
    HOST,
    PORT,
    USERNAME,
    PRIVATE_KEY,
}

data class ServerFormValidationError(
    val field: ServerFormField,
    val messageRes: ShinStrings,
)

data class M35EndpointChange(
    val hostChanged: Boolean,
    val portChanged: Boolean,
) {
    val requiresInvalidation: Boolean
        get() = hostChanged || portChanged
}

data class SavedServerDraft(
    val profile: ServerProfile,
    val password: String?,
    val privateKeyPem: String?,
    val passphrase: String?,
    val endpointChange: M35EndpointChange,
) {
    override fun toString(): String =
        "SavedServerDraft(profile=$profile, password=${if (password != null) "[REDACTED]" else "null"}, " +
            "privateKeyPem=${if (privateKeyPem != null) "[REDACTED]" else "null"}, " +
            "passphrase=${if (passphrase != null) "[REDACTED]" else "null"}, endpointChange=$endpointChange)"
}

data class ServerFormState(
    val editingServerId: String? = null,
    val originalHost: String? = null,
    val originalPort: Int? = null,
    val name: String = "",
    val host: String = "",
    val portText: String = "22",
    val username: String = "",
    val authMethod: SshAuthMethod = SshAuthMethod.PASSWORD,
    val password: String = "",
    val privateKeyPem: String = "",
    val passphrase: String = "",
    val identityKeyId: String? = null,
    val devicePublicKeyOpenSsh: String? = null,
    val hardwareKeyPolicy: HardwareKeyPolicy = HardwareKeyPolicy.BIOMETRIC_BURST,
    val workspacePath: String? = null,
    val tmuxPrefix: String? = null,
    val colorTag: String = "automatic",
    val selectedJumpHostId: String? = null,
    val jumpChainTail: List<SshJumpHost> = emptyList(),
    val availableJumpHosts: List<SshJumpHost> = emptyList(),
    val showValidationErrors: Boolean = false,
) {
    override fun toString(): String =
        "ServerFormState(editingServerId=$editingServerId, name=$name, host=$host, portText=$portText, " +
            "username=$username, authMethod=$authMethod, " +
            "password=${if (password.isNotEmpty()) "[REDACTED]" else ""}, " +
            "privateKeyPem=${if (privateKeyPem.isNotEmpty()) "[REDACTED]" else ""}, " +
            "passphrase=${if (passphrase.isNotEmpty()) "[REDACTED]" else ""}, " +
            "identityKeyId=$identityKeyId, selectedJumpHostId=$selectedJumpHostId)"
    val isEditing: Boolean
        get() = editingServerId != null

    fun parsedPort(): Int? {
        val trimmed = portText.trim()
        if (trimmed.isEmpty()) return null
        val parsed = trimmed.toIntOrNull() ?: return null
        return parsed.takeIf { it in MIN_PORT..MAX_PORT }
    }

    fun endpointChange(): M35EndpointChange {
        if (!isEditing) return M35EndpointChange(hostChanged = false, portChanged = false)
        val hostChanged = originalHost != null &&
            !originalHost.trim().equals(host.trim(), ignoreCase = true)
        val currentPort = parsedPort()
        val portChanged = originalPort != null && currentPort != null && currentPort != originalPort
        return M35EndpointChange(hostChanged = hostChanged, portChanged = portChanged)
    }

    fun validate(): List<ServerFormValidationError> {
        val errors = mutableListOf<ServerFormValidationError>()
        if (name.trim().isEmpty()) {
            errors += ServerFormValidationError(
                field = ServerFormField.NAME,
                messageRes = ShinStrings.ServerValidationNameRequired,
            )
        }
        val trimmedHost = host.trim()
        if (trimmedHost.isEmpty() || INVALID_HOST_REGEX.containsMatchIn(trimmedHost)) {
            errors += ServerFormValidationError(
                field = ServerFormField.HOST,
                messageRes = ShinStrings.ServerValidationHostRequired,
            )
        }
        if (parsedPort() == null) {
            errors += ServerFormValidationError(
                field = ServerFormField.PORT,
                messageRes = ShinStrings.ServerValidationPortRange,
            )
        }
        if (username.trim().isEmpty()) {
            errors += ServerFormValidationError(
                field = ServerFormField.USERNAME,
                messageRes = ShinStrings.ServerValidationUsernameRequired,
            )
        }
        if (authMethod == SshAuthMethod.PRIVATE_KEY &&
            privateKeyPem.trim().isEmpty() &&
            (!isEditing || identityKeyId.isNullOrBlank())
        ) {
            errors += ServerFormValidationError(
                field = ServerFormField.PRIVATE_KEY,
                messageRes = ShinStrings.ServerValidationPrivateKeyRequired,
            )
        }
        return errors
    }

    fun toSavedDraft(idGenerator: () -> String = { java.util.UUID.randomUUID().toString() }): SavedServerDraft? {
        if (validate().isNotEmpty()) return null
        val port = parsedPort() ?: return null
        val selectedJump = selectedJumpHostId?.let { id ->
            availableJumpHosts.firstOrNull { it.id == id }
        }
        val jumpChain = if (selectedJump != null) {
            listOf(selectedJump) + jumpChainTail
        } else {
            emptyList()
        }
        val profile = ServerProfile(
            id = editingServerId ?: idGenerator(),
            name = name,
            host = host,
            port = port,
            username = username,
            authMethod = authMethod,
            identityKeyId = identityKeyId,
            hardwareKeyPolicy = hardwareKeyPolicy,
            workspacePath = workspacePath,
            jumpChain = jumpChain,
            tmuxPrefix = tmuxPrefix,
            colorTag = colorTag,
        ).normalized()
        return SavedServerDraft(
            profile = profile,
            password = if (authMethod == SshAuthMethod.PASSWORD) password.takeIf { it.isNotEmpty() } else null,
            privateKeyPem = if (authMethod == SshAuthMethod.PRIVATE_KEY) privateKeyPem.trim().takeIf { it.isNotEmpty() } else null,
            passphrase = if (authMethod == SshAuthMethod.PRIVATE_KEY) passphrase.takeIf { it.isNotEmpty() } else null,
            endpointChange = endpointChange(),
        )
    }

    companion object {
        const val DEFAULT_PORT: Int = 22
        const val MIN_PORT: Int = 1
        const val MAX_PORT: Int = 65_535
        private val INVALID_HOST_REGEX = Regex("[\\s/@]")

        fun fromServerProfile(
            profile: ServerProfile,
            availableJumpHosts: List<SshJumpHost> = emptyList(),
            devicePublicKeyOpenSsh: String? = null,
        ): ServerFormState {
            val normalized = profile.normalized()
            val mergedAvailable = if (normalized.jumpChain.isNotEmpty() &&
                availableJumpHosts.none { it.id == normalized.jumpChain.first().id }
            ) {
                listOf(normalized.jumpChain.first()) + availableJumpHosts
            } else {
                availableJumpHosts
            }
            return ServerFormState(
                editingServerId = normalized.id,
                originalHost = normalized.host,
                originalPort = normalized.port,
                name = normalized.name,
                host = normalized.host,
                portText = normalized.port.toString(),
                username = normalized.username,
                authMethod = normalized.authMethod,
                identityKeyId = normalized.identityKeyId,
                devicePublicKeyOpenSsh = devicePublicKeyOpenSsh,
                hardwareKeyPolicy = normalized.hardwareKeyPolicy,
                workspacePath = normalized.workspacePath,
                tmuxPrefix = normalized.tmuxPrefix,
                colorTag = normalized.colorTag,
                selectedJumpHostId = normalized.jumpChain.firstOrNull()?.id,
                jumpChainTail = normalized.jumpChain.drop(1),
                availableJumpHosts = mergedAvailable,
            )
        }
    }
}
