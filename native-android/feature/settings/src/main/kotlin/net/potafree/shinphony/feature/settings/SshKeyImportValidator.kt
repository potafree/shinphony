package net.potafree.shinphony.feature.settings

import java.util.Base64

enum class SshKeyFormat(val label: String) {
    OPENSSH("OpenSSH"),
    PEM_RSA("RSA PEM"),
    PEM_EC("EC PEM"),
    PEM_DSA("DSA PEM"),
    PKCS8("PKCS#8"),
    PKCS8_ENCRYPTED("Encrypted PKCS#8"),
}

enum class SshKeyImportError {
    EMPTY,
    TOO_LARGE,
    BINARY_DATA,
    MISSING_HEADER,
    MISSING_FOOTER,
    MALFORMED_BODY,
    PASSPHRASE_REQUIRED,
}

sealed interface SshKeyImportValidation {
    data class Valid(
        val format: SshKeyFormat,
        val isEncrypted: Boolean,
        val byteSize: Int,
        val requiresPassphrase: Boolean,
    ) : SshKeyImportValidation

    data class Invalid(
        val reason: SshKeyImportError,
    ) : SshKeyImportValidation
}

/**
 * Redacted import request; raw PEM and passphrase are never emitted in logs or toString().
 */
data class SshKeyImportRequest(
    val label: String,
    val pemText: String,
    val passphrase: String? = null,
) {
    override fun toString(): String =
        "SshKeyImportRequest(label=$label, pemLength=${pemText.length}, " +
            "pem=[REDACTED], passphrase=${if (!passphrase.isNullOrEmpty()) "[REDACTED]" else "none"})"
}

/**
 * Pure format validator for imported OpenSSH / PEM private keys.
 * Rejects oversized (>64 KiB) and binary inputs and detects encrypted keys requiring a passphrase.
 */
object SshKeyImportValidator {
    const val MAX_KEY_BYTES: Int = 64 * 1024

    private val OPENSSH_MAGIC: ByteArray = "openssh-key-v1\u0000".toByteArray(Charsets.US_ASCII)

    private data class HeaderSpec(
        val label: String,
        val format: SshKeyFormat,
        val inherentlyEncrypted: Boolean = false,
    )

    private val SUPPORTED_HEADERS = listOf(
        HeaderSpec("OPENSSH PRIVATE KEY", SshKeyFormat.OPENSSH),
        HeaderSpec("RSA PRIVATE KEY", SshKeyFormat.PEM_RSA),
        HeaderSpec("EC PRIVATE KEY", SshKeyFormat.PEM_EC),
        HeaderSpec("DSA PRIVATE KEY", SshKeyFormat.PEM_DSA),
        HeaderSpec("ENCRYPTED PRIVATE KEY", SshKeyFormat.PKCS8_ENCRYPTED, inherentlyEncrypted = true),
        HeaderSpec("PRIVATE KEY", SshKeyFormat.PKCS8),
    )

    fun validateBytes(bytes: ByteArray, passphrase: String? = null): SshKeyImportValidation {
        if (bytes.isEmpty()) return SshKeyImportValidation.Invalid(SshKeyImportError.EMPTY)
        if (bytes.size > MAX_KEY_BYTES) return SshKeyImportValidation.Invalid(SshKeyImportError.TOO_LARGE)
        if (looksBinary(bytes)) return SshKeyImportValidation.Invalid(SshKeyImportError.BINARY_DATA)
        return validate(bytes.toString(Charsets.UTF_8), passphrase = passphrase)
    }

    fun validate(rawText: String, passphrase: String? = null): SshKeyImportValidation {
        val rawBytes = rawText.toByteArray(Charsets.UTF_8)
        if (rawBytes.size > MAX_KEY_BYTES) {
            return SshKeyImportValidation.Invalid(SshKeyImportError.TOO_LARGE)
        }
        val trimmed = rawText.trim()
        if (trimmed.isEmpty()) {
            return SshKeyImportValidation.Invalid(SshKeyImportError.EMPTY)
        }
        if (looksBinary(rawBytes)) {
            return SshKeyImportValidation.Invalid(SshKeyImportError.BINARY_DATA)
        }

        val lines = trimmed.lines().map { it.trim() }
        val beginIdx = lines.indexOfFirst { it.startsWith("-----BEGIN ") && it.endsWith("-----") }
        if (beginIdx < 0) {
            return SshKeyImportValidation.Invalid(SshKeyImportError.MISSING_HEADER)
        }
        val beginLine = lines[beginIdx]
        val headerLabel = beginLine.removePrefix("-----BEGIN ").removeSuffix("-----").trim()
        val spec = SUPPORTED_HEADERS.firstOrNull { it.label == headerLabel }
            ?: return SshKeyImportValidation.Invalid(SshKeyImportError.MISSING_HEADER)

        val expectedEnd = "-----END ${spec.label}-----"
        val endIdx = lines.indexOfFirst { it == expectedEnd }
        if (endIdx <= beginIdx) {
            return SshKeyImportValidation.Invalid(SshKeyImportError.MISSING_FOOTER)
        }

        val bodyLines = lines.subList(beginIdx + 1, endIdx).filter { it.isNotEmpty() }
        val headerMetaLines = bodyLines.filter { it.contains(":") }
        val b64Payload = bodyLines.filterNot { it.contains(":") }.joinToString("")
        if (b64Payload.isEmpty()) {
            return SshKeyImportValidation.Invalid(SshKeyImportError.MALFORMED_BODY)
        }

        val decoded = runCatching { Base64.getDecoder().decode(b64Payload) }.getOrNull()
            ?: return SshKeyImportValidation.Invalid(SshKeyImportError.MALFORMED_BODY)
        if (decoded.isEmpty()) {
            return SshKeyImportValidation.Invalid(SshKeyImportError.MALFORMED_BODY)
        }

        val legacyEncrypted = headerMetaLines.any { line ->
            line.startsWith("Proc-Type:", ignoreCase = true) && line.contains("ENCRYPTED", ignoreCase = true) ||
                line.startsWith("DEK-Info:", ignoreCase = true)
        }
        val isEncrypted = when {
            spec.inherentlyEncrypted || legacyEncrypted -> true
            spec.format == SshKeyFormat.OPENSSH -> isOpenSshEncrypted(decoded)
            else -> false
        }

        if (isEncrypted && passphrase.isNullOrBlank()) {
            return SshKeyImportValidation.Invalid(SshKeyImportError.PASSPHRASE_REQUIRED)
        }

        return SshKeyImportValidation.Valid(
            format = spec.format,
            isEncrypted = isEncrypted,
            byteSize = rawBytes.size,
            requiresPassphrase = isEncrypted,
        )
    }

    private fun looksBinary(bytes: ByteArray): Boolean {
        var controlCount = 0
        for (b in bytes) {
            val unsigned = b.toInt() and 0xFF
            if (unsigned == 0) return true
            if (unsigned < 0x20 && unsigned != '\n'.code && unsigned != '\r'.code && unsigned != '\t'.code) {
                controlCount++
            }
            if (unsigned == 0x7F) return true
        }
        return controlCount > 0
    }

    private fun isOpenSshEncrypted(decoded: ByteArray): Boolean {
        if (decoded.size <= OPENSSH_MAGIC.size + 4) return false
        for (i in OPENSSH_MAGIC.indices) {
            if (decoded[i] != OPENSSH_MAGIC[i]) return false
        }
        val offset = OPENSSH_MAGIC.size
        val len = ((decoded[offset].toInt() and 0xFF) shl 24) or
            ((decoded[offset + 1].toInt() and 0xFF) shl 16) or
            ((decoded[offset + 2].toInt() and 0xFF) shl 8) or
            (decoded[offset + 3].toInt() and 0xFF)
        if (len < 0 || offset + 4 + len > decoded.size) return false
        val cipherName = decoded.copyOfRange(offset + 4, offset + 4 + len).toString(Charsets.US_ASCII)
        return cipherName != "none"
    }
}
