package net.potafree.shinphony.core.auth

import org.junit.jupiter.api.Assertions.assertArrayEquals
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import java.security.KeyPairGenerator
import java.security.Signature
import java.security.interfaces.ECPublicKey
import java.security.spec.ECGenParameterSpec
import java.util.Base64

class SshKeyCodecTest {

    @Test
    fun encodesEcdsaP256PublicKeyBlobOpenSshStringAndSha256Fingerprint() {
        val kpg = KeyPairGenerator.getInstance("EC")
        kpg.initialize(ECGenParameterSpec("secp256r1"))
        val kp = kpg.generateKeyPair()
        val pub = kp.public as ECPublicKey
        val x = pub.w.affineX.toByteArray()
        val y = pub.w.affineY.toByteArray()

        val blob = SshKeyCodec.encodeEcdsaP256PublicKeyBlob(x, y)
        // Verify RFC 5656 wire layout: string("ecdsa-sha2-nistp256") || string("nistp256") || string(0x04 || X(32) || Y(32))
        // Length = (4+19) + (4+8) + (4+65) = 104 bytes
        assertEquals(104, blob.size)
        assertEquals("ecdsa-sha2-nistp256", readSshString(blob, 0).first.toString(Charsets.US_ASCII))
        assertEquals("nistp256", readSshString(blob, 23).first.toString(Charsets.US_ASCII))
        val q = readSshString(blob, 35).first
        assertEquals(65, q.size)
        assertEquals(0x04.toByte(), q[0])

        val openSsh = SshKeyCodec.formatOpenSshPublicKey(x, y, comment = "shinphony-android")
        val parts = openSsh.split(" ")
        assertEquals(3, parts.size)
        assertEquals("ecdsa-sha2-nistp256", parts[0])
        assertArrayEquals(blob, Base64.getDecoder().decode(parts[1]))
        assertEquals("shinphony-android", parts[2])

        val noComment = SshKeyCodec.formatOpenSshPublicKey(x, y)
        assertEquals(2, noComment.split(" ").size)

        val fp = SshKeyCodec.sha256Fingerprint(blob)
        assertTrue(fp.startsWith("SHA256:"))
        assertEquals(43, fp.removePrefix("SHA256:").length) // 32 bytes base64 unpadded = 43 chars
        assertTrue(!fp.endsWith("="))
    }

    @Test
    fun padsShortCoordinatesAndStripsLeadingSignZeroOnPublicKeyCoordinates() {
        val shortX = byteArrayOf(0x01, 0x02) // 2 bytes -> left padded to 32
        val signPaddedY = ByteArray(33).apply {
            this[0] = 0x00
            this[1] = 0x80.toByte()
            this[32] = 0x7F
        }
        val blob = SshKeyCodec.encodeEcdsaP256PublicKeyBlob(shortX, signPaddedY)
        assertEquals(104, blob.size)
        val q = readSshString(blob, 35).first
        assertEquals(0x04.toByte(), q[0])
        assertEquals(0x00.toByte(), q[1])
        assertEquals(0x01.toByte(), q[31])
        assertEquals(0x02.toByte(), q[32])
        assertEquals(0x80.toByte(), q[33])
        assertEquals(0x7F.toByte(), q[64])
    }

    @Test
    fun convertsRealJvmEcdsaDerSignaturesToRfc5656AndRoundTripsVerification() {
        val kpg = KeyPairGenerator.getInstance("EC")
        kpg.initialize(ECGenParameterSpec("secp256r1"))
        val kp = kpg.generateKeyPair()

        // Run 32 signatures to exercise both MSB >= 0x80 (mpint 0x00 prefix) and MSB < 0x80 cases
        var sawMsbSet = false
        var sawMsbClear = false
        for (i in 0 until 32) {
            val payload = "shinphony-challenge-$i".toByteArray(Charsets.UTF_8)
            val signer = Signature.getInstance("SHA256withECDSA")
            signer.initSign(kp.private)
            signer.update(payload)
            val der = signer.sign()

            val (r, s) = SshKeyCodec.extractRawRfc5656RS(der)
            assertTrue(r.isNotEmpty() && r.size <= 32)
            assertTrue(s.isNotEmpty() && s.size <= 32)
            if ((r[0].toInt() and 0x80) != 0 || (s[0].toInt() and 0x80) != 0) sawMsbSet = true
            if ((r[0].toInt() and 0x80) == 0 || (s[0].toInt() and 0x80) == 0) sawMsbClear = true

            val rfc5656 = SshKeyCodec.derSignatureToRfc5656(der)
            val (alg, nextOffset) = readSshString(rfc5656, 0)
            assertEquals("ecdsa-sha2-nistp256", alg.toString(Charsets.US_ASCII))
            val (sigBlob, endOffset) = readSshString(rfc5656, nextOffset)
            assertEquals(rfc5656.size, endOffset)

            // Verify mpint encoding rules: MSB of first byte of each mpint must be 0
            val (mpintR, sOff) = readSshString(sigBlob, 0)
            val (mpintS, blobEnd) = readSshString(sigBlob, sOff)
            assertEquals(sigBlob.size, blobEnd)
            assertEquals(0, mpintR[0].toInt() and 0x80)
            assertEquals(0, mpintS[0].toInt() and 0x80)

            // Round-trip back to DER and verify with JVM Signature
            val roundTrippedDer = SshKeyCodec.rfc5656SignatureToDer(rfc5656)
            val verifier = Signature.getInstance("SHA256withECDSA")
            verifier.initVerify(kp.public)
            verifier.update(payload)
            assertTrue(verifier.verify(roundTrippedDer), "Round-trip signature #$i failed verification")
        }
        assertTrue(sawMsbSet, "Expected at least one signature component with MSB >= 0x80")
        assertTrue(sawMsbClear, "Expected at least one signature component with MSB < 0x80")
    }

    @Test
    fun derParserSupportsLongFormLengthAndRejectsMalformedInput() {
        // Construct synthetic DER with 0x81 long-form sequence length
        val rBytes = ByteArray(33).apply { this[0] = 0x00; this[1] = 0xAA.toByte(); this[32] = 0x01 }
        val sBytes = ByteArray(32).apply { this[0] = 0x55; this[31] = 0x02 }
        val inner = byteArrayOf(0x02, rBytes.size.toByte()) + rBytes +
            byteArrayOf(0x02, sBytes.size.toByte()) + sBytes
        // Short-form DER
        val shortDer = byteArrayOf(0x30, inner.size.toByte()) + inner
        val (r1, s1) = SshKeyCodec.extractRawRfc5656RS(shortDer)
        assertEquals(32, r1.size)
        assertEquals(0xAA.toByte(), r1[0])
        assertEquals(32, s1.size)
        assertEquals(0x55.toByte(), s1[0])

        // Canonical 0x81 long-form DER sequence length (>= 128 bytes)
        val longR = ByteArray(66).apply { this[0] = 0x01; this[65] = 0x0A }
        val longS = ByteArray(66).apply { this[0] = 0x02; this[65] = 0x0B }
        val longInner = byteArrayOf(0x02, longR.size.toByte()) + longR +
            byteArrayOf(0x02, longS.size.toByte()) + longS
        val longDer = byteArrayOf(0x30, 0x81.toByte(), longInner.size.toByte()) + longInner
        val (lr, ls) = SshKeyCodec.extractRawRfc5656RS(longDer)
        assertArrayEquals(longR, lr)
        assertArrayEquals(longS, ls)

        // Non-canonical overlong DER length (0x81 for length < 128) rejected
        val nonCanonical = byteArrayOf(0x30, 0x81.toByte(), inner.size.toByte()) + inner
        assertThrows(IllegalArgumentException::class.java) { SshKeyCodec.derSignatureToRfc5656(nonCanonical) }

        // Reject malformed inputs
        assertThrows(IllegalArgumentException::class.java) { SshKeyCodec.derSignatureToRfc5656(byteArrayOf()) }
        assertThrows(IllegalArgumentException::class.java) { SshKeyCodec.derSignatureToRfc5656(shortDer + byteArrayOf(0x00)) }
        assertThrows(IllegalArgumentException::class.java) { SshKeyCodec.derSignatureToRfc5656(shortDer.copyOf(shortDer.size - 1)) }
        assertThrows(IllegalArgumentException::class.java) { SshKeyCodec.derSignatureToRfc5656(byteArrayOf(0x31, 0x00)) }
        // Indefinite length 0x80 rejected
        assertThrows(IllegalArgumentException::class.java) { SshKeyCodec.derSignatureToRfc5656(byteArrayOf(0x30, 0x80.toByte(), 0x00, 0x00)) }
    }

    private fun readSshString(data: ByteArray, offset: Int): Pair<ByteArray, Int> {
        val len = ((data[offset].toInt() and 0xFF) shl 24) or
            ((data[offset + 1].toInt() and 0xFF) shl 16) or
            ((data[offset + 2].toInt() and 0xFF) shl 8) or
            (data[offset + 3].toInt() and 0xFF)
        val start = offset + 4
        return data.copyOfRange(start, start + len) to (start + len)
    }
}
