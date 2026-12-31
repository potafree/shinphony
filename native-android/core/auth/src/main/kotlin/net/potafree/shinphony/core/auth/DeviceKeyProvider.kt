package net.potafree.shinphony.core.auth

import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import net.potafree.shinphony.core.models.server.HardwareKeyPolicy
import java.security.KeyPair
import java.security.KeyPairGenerator
import java.security.Signature
import java.security.interfaces.ECPublicKey
import java.security.spec.ECGenParameterSpec

data class DeviceKeyInfo(
    val alias: String,
    val keyType: String,
    val publicKeyBlob: ByteArray,
    val openSshPublicKey: String,
    val fingerprintSha256: String,
    val isHardwareBacked: Boolean,
    val isStrongBoxBacked: Boolean,
    val policy: HardwareKeyPolicy,
) {
    override fun equals(other: Any?): Boolean =
        other is DeviceKeyInfo &&
            alias == other.alias &&
            keyType == other.keyType &&
            publicKeyBlob.contentEquals(other.publicKeyBlob) &&
            openSshPublicKey == other.openSshPublicKey &&
            fingerprintSha256 == other.fingerprintSha256 &&
            isHardwareBacked == other.isHardwareBacked &&
            isStrongBoxBacked == other.isStrongBoxBacked &&
            policy == other.policy

    override fun hashCode(): Int {
        var result = alias.hashCode()
        result = 31 * result + keyType.hashCode()
        result = 31 * result + publicKeyBlob.contentHashCode()
        result = 31 * result + openSshPublicKey.hashCode()
        result = 31 * result + fingerprintSha256.hashCode()
        result = 31 * result + isHardwareBacked.hashCode()
        result = 31 * result + isStrongBoxBacked.hashCode()
        result = 31 * result + policy.hashCode()
        return result
    }
}

sealed interface DeviceKeyError {
    data class AuthenticationRequired(val alias: String) : DeviceKeyError
    data class KeyPermanentlyInvalidated(val alias: String) : DeviceKeyError
    data class KeyNotFound(val alias: String) : DeviceKeyError
    data class HardwareFailure(val message: String, val cause: Throwable? = null) : DeviceKeyError
}

sealed interface DeviceKeyResult<out T> {
    data class Success<T>(val value: T) : DeviceKeyResult<T>
    data class Error(val error: DeviceKeyError) : DeviceKeyResult<Nothing>
}

interface DeviceKeyProvider {
    suspend fun ensureKey(
        alias: String,
        policy: HardwareKeyPolicy = HardwareKeyPolicy.BIOMETRIC_BURST,
        requireBiometricAuth: Boolean = true,
        burstWindowSeconds: Int = DEFAULT_BURST_WINDOW_SECONDS,
        comment: String = "",
    ): DeviceKeyResult<DeviceKeyInfo>

    suspend fun publicKeyInfo(alias: String): DeviceKeyResult<DeviceKeyInfo>

    suspend fun sign(alias: String, payload: ByteArray): DeviceKeyResult<ByteArray>

    suspend fun deleteKey(alias: String): Boolean

    suspend fun isHardwareBacked(alias: String): Boolean

    suspend fun listKeyAliases(): List<String> = emptyList()

    companion object {
        const val DEFAULT_BURST_WINDOW_SECONDS: Int = 15
    }
}

class InMemoryDeviceKeyProvider : DeviceKeyProvider {
    private data class StoredKey(
        val keyPair: KeyPair,
        val info: DeviceKeyInfo,
    )

    private val mutex = Mutex()
    private val keys = LinkedHashMap<String, StoredKey>()

    override suspend fun ensureKey(
        alias: String,
        policy: HardwareKeyPolicy,
        requireBiometricAuth: Boolean,
        burstWindowSeconds: Int,
        comment: String,
    ): DeviceKeyResult<DeviceKeyInfo> = mutex.withLock {
        keys[alias]?.let { return@withLock DeviceKeyResult.Success(it.info) }
        runCatching {
            val kpg = KeyPairGenerator.getInstance("EC")
            kpg.initialize(ECGenParameterSpec("secp256r1"))
            val kp = kpg.generateKeyPair()
            val pub = kp.public as ECPublicKey
            val x = pub.w.affineX.toByteArray()
            val y = pub.w.affineY.toByteArray()
            val blob = SshKeyCodec.encodeEcdsaP256PublicKeyBlob(x, y)
            val info = DeviceKeyInfo(
                alias = alias,
                keyType = SshKeyCodec.ECDSA_P256_KEY_TYPE,
                publicKeyBlob = blob,
                openSshPublicKey = SshKeyCodec.formatOpenSshPublicKey(x, y, comment),
                fingerprintSha256 = SshKeyCodec.sha256Fingerprint(blob),
                isHardwareBacked = false,
                isStrongBoxBacked = false,
                policy = policy,
            )
            keys[alias] = StoredKey(kp, info)
            DeviceKeyResult.Success(info)
        }.getOrElse { err ->
            DeviceKeyResult.Error(DeviceKeyError.HardwareFailure("In-memory EC key generation failed", err))
        }
    }

    override suspend fun publicKeyInfo(alias: String): DeviceKeyResult<DeviceKeyInfo> = mutex.withLock {
        keys[alias]?.let { DeviceKeyResult.Success(it.info) }
            ?: DeviceKeyResult.Error(DeviceKeyError.KeyNotFound(alias))
    }

    override suspend fun sign(alias: String, payload: ByteArray): DeviceKeyResult<ByteArray> = mutex.withLock {
        val stored = keys[alias] ?: return@withLock DeviceKeyResult.Error(DeviceKeyError.KeyNotFound(alias))
        runCatching {
            val signer = Signature.getInstance("SHA256withECDSA")
            signer.initSign(stored.keyPair.private)
            signer.update(payload)
            val der = signer.sign()
            DeviceKeyResult.Success(SshKeyCodec.derSignatureToRfc5656(der))
        }.getOrElse { err ->
            DeviceKeyResult.Error(DeviceKeyError.HardwareFailure("In-memory EC sign failed", err))
        }
    }

    override suspend fun deleteKey(alias: String): Boolean = mutex.withLock {
        keys.remove(alias) != null
    }

    override suspend fun isHardwareBacked(alias: String): Boolean = false

    override suspend fun listKeyAliases(): List<String> = mutex.withLock {
        keys.keys.toList()
    }
}
