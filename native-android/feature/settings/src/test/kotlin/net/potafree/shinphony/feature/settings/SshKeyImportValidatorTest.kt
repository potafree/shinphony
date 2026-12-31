package net.potafree.shinphony.feature.settings

import java.io.ByteArrayOutputStream
import java.util.Base64
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SshKeyImportValidatorTest {

    @Test
    fun acceptsValidUnencryptedOpenSshAndPemKeys() {
        val openSshPayload = buildOpenSshEnvelope(cipherName = "none")
        val openSshPem = wrapPem("OPENSSH PRIVATE KEY", openSshPayload)

        val openSshResult = SshKeyImportValidator.validate(openSshPem)
        assertTrue(openSshResult is SshKeyImportValidation.Valid)
        openSshResult as SshKeyImportValidation.Valid
        assertEquals(SshKeyFormat.OPENSSH, openSshResult.format)
        assertFalse(openSshResult.isEncrypted)

        val rsaPayload = Base64.getEncoder().encodeToString(ByteArray(64) { 0x30 })
        val rsaPem = "-----BEGIN RSA PRIVATE KEY-----\n$rsaPayload\n-----END RSA PRIVATE KEY-----\n"
        val rsaResult = SshKeyImportValidator.validate(rsaPem)
        assertTrue(rsaResult is SshKeyImportValidation.Valid)
        rsaResult as SshKeyImportValidation.Valid
        assertEquals(SshKeyFormat.PEM_RSA, rsaResult.format)
        assertFalse(rsaResult.isEncrypted)

        val ecResult = SshKeyImportValidator.validate(
            "-----BEGIN EC PRIVATE KEY-----\n$rsaPayload\n-----END EC PRIVATE KEY-----\n",
        )
        assertTrue(ecResult is SshKeyImportValidation.Valid)
        assertEquals(SshKeyFormat.PEM_EC, (ecResult as SshKeyImportValidation.Valid).format)

        val pkcs8Result = SshKeyImportValidator.validate(
            "-----BEGIN PRIVATE KEY-----\n$rsaPayload\n-----END PRIVATE KEY-----\n",
        )
        assertTrue(pkcs8Result is SshKeyImportValidation.Valid)
        assertEquals(SshKeyFormat.PKCS8, (pkcs8Result as SshKeyImportValidation.Valid).format)
    }

    @Test
    fun rejectsEmptyOversizedBinaryAndMalformedInputs() {
        assertEquals(
            SshKeyImportValidation.Invalid(SshKeyImportError.EMPTY),
            SshKeyImportValidator.validate("   \n\t  "),
        )

        val huge = "-----BEGIN OPENSSH PRIVATE KEY-----\n" +
            "A".repeat(SshKeyImportValidator.MAX_KEY_BYTES + 128) +
            "\n-----END OPENSSH PRIVATE KEY-----"
        assertEquals(
            SshKeyImportValidation.Invalid(SshKeyImportError.TOO_LARGE),
            SshKeyImportValidator.validate(huge),
        )

        assertEquals(
            SshKeyImportValidation.Invalid(SshKeyImportError.BINARY_DATA),
            SshKeyImportValidator.validateBytes(byteArrayOf(0x00, 0x01, 0x02, 0x7F.toByte(), 0xFF.toByte())),
        )

        assertEquals(
            SshKeyImportValidation.Invalid(SshKeyImportError.MISSING_HEADER),
            SshKeyImportValidator.validate("not a valid ssh key at all"),
        )

        assertEquals(
            SshKeyImportValidation.Invalid(SshKeyImportError.MISSING_FOOTER),
            SshKeyImportValidator.validate("-----BEGIN OPENSSH PRIVATE KEY-----\nb3BlbnNzaC1rZXktdjEA"),
        )

        assertEquals(
            SshKeyImportValidation.Invalid(SshKeyImportError.MALFORMED_BODY),
            SshKeyImportValidator.validate(
                "-----BEGIN RSA PRIVATE KEY-----\n***invalid-base64***\n-----END RSA PRIVATE KEY-----",
            ),
        )
    }

    @Test
    fun detectsEncryptedKeysAndRequiresPassphrase() {
        val encryptedOpenSsh = wrapPem("OPENSSH PRIVATE KEY", buildOpenSshEnvelope(cipherName = "aes256-ctr"))
        assertEquals(
            SshKeyImportValidation.Invalid(SshKeyImportError.PASSPHRASE_REQUIRED),
            SshKeyImportValidator.validate(encryptedOpenSsh, passphrase = null),
        )
        val okOpenSsh = SshKeyImportValidator.validate(encryptedOpenSsh, passphrase = "correct-horse-battery")
        assertTrue(okOpenSsh is SshKeyImportValidation.Valid)
        assertTrue((okOpenSsh as SshKeyImportValidation.Valid).isEncrypted)

        val body = Base64.getEncoder().encodeToString(ByteArray(48) { 0x42 })
        val legacyEncrypted = buildString {
            appendLine("-----BEGIN RSA PRIVATE KEY-----")
            appendLine("Proc-Type: 4,ENCRYPTED")
            appendLine("DEK-Info: AES-128-CBC,00112233445566778899AABBCCDDEEFF")
            appendLine()
            appendLine(body)
            appendLine("-----END RSA PRIVATE KEY-----")
        }
        assertEquals(
            SshKeyImportValidation.Invalid(SshKeyImportError.PASSPHRASE_REQUIRED),
            SshKeyImportValidator.validate(legacyEncrypted, passphrase = ""),
        )
        val okLegacy = SshKeyImportValidator.validate(legacyEncrypted, passphrase = "pw")
        assertTrue(okLegacy is SshKeyImportValidation.Valid)
        assertTrue((okLegacy as SshKeyImportValidation.Valid).isEncrypted)

        val pkcs8Encrypted = "-----BEGIN ENCRYPTED PRIVATE KEY-----\n$body\n-----END ENCRYPTED PRIVATE KEY-----"
        assertEquals(
            SshKeyImportValidation.Invalid(SshKeyImportError.PASSPHRASE_REQUIRED),
            SshKeyImportValidator.validate(pkcs8Encrypted, passphrase = null),
        )
        val okPkcs8 = SshKeyImportValidator.validate(pkcs8Encrypted, passphrase = "secret")
        assertTrue(okPkcs8 is SshKeyImportValidation.Valid)
        assertTrue((okPkcs8 as SshKeyImportValidation.Valid).isEncrypted)
    }

    @Test
    fun redactedSummaryNeverIncludesRawPemOrPassphrase() {
        val raw = wrapPem("OPENSSH PRIVATE KEY", buildOpenSshEnvelope(cipherName = "aes256-ctr"))
        val passphrase = "ultra-secret-passphrase-xyz"
        val request = SshKeyImportRequest(label = "Work Laptop", pemText = raw, passphrase = passphrase)
        val text = request.toString()
        assertFalse(text.contains(passphrase))
        assertFalse(text.contains("BEGIN OPENSSH"))
        assertTrue(text.contains("[REDACTED]"))
    }

    private fun buildOpenSshEnvelope(cipherName: String): ByteArray {
        val out = ByteArrayOutputStream()
        out.write("openssh-key-v1\u0000".toByteArray(Charsets.US_ASCII))
        writeSshString(out, cipherName)
        writeSshString(out, if (cipherName == "none") "none" else "bcrypt")
        writeSshString(out, "")
        return out.toByteArray()
    }

    private fun writeSshString(out: ByteArrayOutputStream, value: String) {
        val bytes = value.toByteArray(Charsets.US_ASCII)
        out.write((bytes.size ushr 24) and 0xFF)
        out.write((bytes.size ushr 16) and 0xFF)
        out.write((bytes.size ushr 8) and 0xFF)
        out.write(bytes.size and 0xFF)
        out.write(bytes)
    }

    private fun wrapPem(label: String, bytes: ByteArray): String {
        val b64 = Base64.getEncoder().encodeToString(bytes)
        return "-----BEGIN $label-----\n$b64\n-----END $label-----\n"
    }
}
