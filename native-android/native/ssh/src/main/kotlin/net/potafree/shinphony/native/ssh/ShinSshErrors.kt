package net.potafree.shinphony.native.ssh

import net.potafree.shinphony.core.auth.SshKeyCodec
import net.potafree.shinphony.core.connect.SshException
import net.potafree.shinphony.core.connect.SshHostKey

object ShinSshNativeErrorCode {
    const val OK: Int = 0
    const val TIMEOUT: Int = -1
    const val UNREACHABLE: Int = -2
    const val HOSTKEY_REJECTED: Int = -3
    const val AUTH_FAILED: Int = -4
    const val CHANNEL_FAILED: Int = -5
    const val IO_ERROR: Int = -6
    const val INVALID_ARG: Int = -7
}

class ShinSshNativeException(
    val code: Int,
    override val message: String,
) : Exception(message)

object ShinSshErrorMapper {
    fun toSshException(
        code: Int,
        message: String,
        hostKey: SshHostKey? = null,
        cause: Throwable? = null,
    ): SshException = when (code) {
        ShinSshNativeErrorCode.TIMEOUT -> SshException.ConnectTimeout(message, cause)
        ShinSshNativeErrorCode.UNREACHABLE -> SshException.Unreachable(message, cause)
        ShinSshNativeErrorCode.HOSTKEY_REJECTED -> {
            val hk = hostKey ?: SshHostKey("", 0, "unknown", "", ByteArray(0))
            SshException.HostKeyRejected(hk, message)
        }
        ShinSshNativeErrorCode.AUTH_FAILED -> SshException.AuthFailed(message, cause)
        ShinSshNativeErrorCode.CHANNEL_FAILED -> SshException.ChannelFailed(message, cause)
        else -> SshException.IoError(message, cause)
    }
}

object SshSignatureUnwrapper {
    private val ECDSA_P256_ALG_BYTES = SshKeyCodec.ECDSA_P256_KEY_TYPE.toByteArray(Charsets.US_ASCII)

    /**
     * `DeviceKeyProvider.sign` returns the complete RFC 5656 wire signature:
     * `string("ecdsa-sha2-nistp256") || string(mpint(r) || mpint(s))`.
     * `libssh2_userauth_publickey` wraps the outer algorithm name itself and expects only the
     * inner algorithm-specific signature blob (`mpint(r) || mpint(s)`).
     */
    fun unwrapForLibssh2(signature: ByteArray): ByteArray {
        if (signature.size < 8 + ECDSA_P256_ALG_BYTES.size) return signature
        val algLen = readUint32(signature, 0)
        if (algLen != ECDSA_P256_ALG_BYTES.size) return signature
        val algEnd = 4 + algLen
        if (algEnd + 4 > signature.size) return signature
        for (i in ECDSA_P256_ALG_BYTES.indices) {
            if (signature[4 + i] != ECDSA_P256_ALG_BYTES[i]) return signature
        }
        val innerLen = readUint32(signature, algEnd)
        val innerStart = algEnd + 4
        if (innerLen < 0 || innerStart + innerLen != signature.size) return signature
        return signature.copyOfRange(innerStart, signature.size)
    }

    private fun readUint32(data: ByteArray, offset: Int): Int =
        ((data[offset].toInt() and 0xFF) shl 24) or
            ((data[offset + 1].toInt() and 0xFF) shl 16) or
            ((data[offset + 2].toInt() and 0xFF) shl 8) or
            (data[offset + 3].toInt() and 0xFF)
}
