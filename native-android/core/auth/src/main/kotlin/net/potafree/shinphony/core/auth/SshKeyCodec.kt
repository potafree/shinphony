package net.potafree.shinphony.core.auth

import java.io.ByteArrayOutputStream
import java.security.MessageDigest
import java.util.Base64

object SshKeyCodec {
    const val ECDSA_P256_KEY_TYPE: String = "ecdsa-sha2-nistp256"
    const val ECDSA_P256_CURVE_NAME: String = "nistp256"
    private const val P256_COORD_LEN: Int = 32

    fun encodeEcdsaP256PublicKeyBlob(x: ByteArray, y: ByteArray): ByteArray {
        val xFixed = toFixedUnsigned32(x, "x")
        val yFixed = toFixedUnsigned32(y, "y")
        val point = ByteArray(1 + P256_COORD_LEN * 2)
        point[0] = 0x04
        System.arraycopy(xFixed, 0, point, 1, P256_COORD_LEN)
        System.arraycopy(yFixed, 0, point, 1 + P256_COORD_LEN, P256_COORD_LEN)

        val out = ByteArrayOutputStream(104)
        writeSshString(out, ECDSA_P256_KEY_TYPE.toByteArray(Charsets.US_ASCII))
        writeSshString(out, ECDSA_P256_CURVE_NAME.toByteArray(Charsets.US_ASCII))
        writeSshString(out, point)
        return out.toByteArray()
    }

    fun formatOpenSshPublicKey(x: ByteArray, y: ByteArray, comment: String = ""): String {
        val blob = encodeEcdsaP256PublicKeyBlob(x, y)
        val b64 = Base64.getEncoder().encodeToString(blob)
        val cleanComment = comment.trim()
        return if (cleanComment.isEmpty()) {
            "$ECDSA_P256_KEY_TYPE $b64"
        } else {
            "$ECDSA_P256_KEY_TYPE $b64 $cleanComment"
        }
    }

    fun sha256Fingerprint(publicKeyBlob: ByteArray): String {
        val digest = MessageDigest.getInstance("SHA-256").digest(publicKeyBlob)
        val encoded = Base64.getEncoder().withoutPadding().encodeToString(digest)
        return "SHA256:$encoded"
    }

    fun extractRawRfc5656RS(der: ByteArray): Pair<ByteArray, ByteArray> {
        require(der.size >= 8) { "DER signature too short: ${der.size}" }
        require(der[0] == 0x30.toByte()) { "Expected ASN.1 SEQUENCE (0x30)" }

        val (seqLen, seqBodyStart) = readDerLength(der, 1)
        val seqEnd = seqBodyStart + seqLen
        require(seqEnd == der.size) { "DER SEQUENCE length mismatch (expected ${der.size - seqBodyStart}, got $seqLen)" }

        val (rBytes, afterR) = readDerPositiveInteger(der, seqBodyStart, seqEnd)
        val (sBytes, afterS) = readDerPositiveInteger(der, afterR, seqEnd)
        require(afterS == seqEnd) { "Trailing bytes after ASN.1 SEQUENCE (r, s)" }

        return rBytes to sBytes
    }

    fun derSignatureToRfc5656(der: ByteArray): ByteArray {
        val (r, s) = extractRawRfc5656RS(der)
        val inner = ByteArrayOutputStream(r.size + s.size + 10)
        writeMpint(inner, r)
        writeMpint(inner, s)

        val out = ByteArrayOutputStream(32 + inner.size())
        writeSshString(out, ECDSA_P256_KEY_TYPE.toByteArray(Charsets.US_ASCII))
        writeSshString(out, inner.toByteArray())
        return out.toByteArray()
    }

    fun rfc5656SignatureToDer(rfc5656: ByteArray): ByteArray {
        val (algBytes, afterAlg) = readSshString(rfc5656, 0)
        val alg = algBytes.toString(Charsets.US_ASCII)
        require(alg == ECDSA_P256_KEY_TYPE) { "Unexpected SSH signature algorithm: $alg" }
        val (sigBlob, endPos) = readSshString(rfc5656, afterAlg)
        require(endPos == rfc5656.size) { "Trailing bytes after RFC 5656 signature blob" }

        val (mpintR, afterR) = readSshString(sigBlob, 0)
        val (mpintS, blobEnd) = readSshString(sigBlob, afterR)
        require(blobEnd == sigBlob.size) { "Trailing bytes after RFC 5656 (r, s) mpints" }

        val rDerInt = encodeDerInteger(stripLeadingZeros(mpintR))
        val sDerInt = encodeDerInteger(stripLeadingZeros(mpintS))
        val bodyLen = rDerInt.size + sDerInt.size

        val out = ByteArrayOutputStream(bodyLen + 4)
        out.write(0x30)
        writeDerLength(out, bodyLen)
        out.write(rDerInt)
        out.write(sDerInt)
        return out.toByteArray()
    }

    private fun toFixedUnsigned32(coord: ByteArray, label: String): ByteArray {
        val unsigned = stripLeadingZeros(coord)
        require(unsigned.size <= P256_COORD_LEN) { "P-256 $label coordinate exceeds 32 bytes (${unsigned.size})" }
        val fixed = ByteArray(P256_COORD_LEN)
        System.arraycopy(unsigned, 0, fixed, P256_COORD_LEN - unsigned.size, unsigned.size)
        return fixed
    }

    private fun stripLeadingZeros(bytes: ByteArray): ByteArray {
        var idx = 0
        while (idx < bytes.size && bytes[idx] == 0x00.toByte()) idx++
        return if (idx == 0) bytes else bytes.copyOfRange(idx, bytes.size)
    }

    private fun readDerLength(data: ByteArray, offset: Int): Pair<Int, Int> {
        require(offset < data.size) { "Truncated DER length" }
        val first = data[offset].toInt() and 0xFF
        if (first < 0x80) {
            return first to (offset + 1)
        }
        require(first != 0x80) { "Indefinite DER length is forbidden" }
        val numBytes = first and 0x7F
        require(numBytes in 1..2) { "Unsupported DER length octets: $numBytes" }
        require(offset + 1 + numBytes <= data.size) { "Truncated long-form DER length" }
        var length = 0
        for (i in 0 until numBytes) {
            length = (length shl 8) or (data[offset + 1 + i].toInt() and 0xFF)
        }
        require(length >= 0x80) { "Non-canonical long-form DER length: $length" }
        require(numBytes == 1 || length > 0xFF) { "Overlong DER length encoding" }
        return length to (offset + 1 + numBytes)
    }

    private fun readDerPositiveInteger(data: ByteArray, offset: Int, limit: Int): Pair<ByteArray, Int> {
        require(offset < limit && data[offset] == 0x02.toByte()) { "Expected ASN.1 INTEGER (0x02)" }
        val (len, bodyStart) = readDerLength(data, offset + 1)
        val bodyEnd = bodyStart + len
        require(len > 0 && bodyEnd <= limit) { "Invalid DER INTEGER length: $len" }
        val raw = data.copyOfRange(bodyStart, bodyEnd)
        require((raw[0].toInt() and 0x80) == 0) { "DER ECDSA signature integer cannot be negative" }
        if (raw.size > 1 && raw[0] == 0x00.toByte()) {
            require((raw[1].toInt() and 0x80) != 0) { "Non-minimal DER INTEGER leading zero" }
        }
        val unsigned = stripLeadingZeros(raw)
        require(unsigned.isNotEmpty()) { "ECDSA signature component cannot be zero" }
        return unsigned to bodyEnd
    }

    private fun writeMpint(out: ByteArrayOutputStream, unsignedBigEndian: ByteArray) {
        val stripped = stripLeadingZeros(unsignedBigEndian)
        if (stripped.isEmpty()) {
            writeUint32(out, 0)
            return
        }
        val needsZeroPrefix = (stripped[0].toInt() and 0x80) != 0
        writeUint32(out, stripped.size + if (needsZeroPrefix) 1 else 0)
        if (needsZeroPrefix) out.write(0x00)
        out.write(stripped)
    }

    private fun writeSshString(out: ByteArrayOutputStream, bytes: ByteArray) {
        writeUint32(out, bytes.size)
        out.write(bytes)
    }

    private fun writeUint32(out: ByteArrayOutputStream, value: Int) {
        out.write((value ushr 24) and 0xFF)
        out.write((value ushr 16) and 0xFF)
        out.write((value ushr 8) and 0xFF)
        out.write(value and 0xFF)
    }

    private fun readSshString(data: ByteArray, offset: Int): Pair<ByteArray, Int> {
        require(offset + 4 <= data.size) { "Truncated SSH string length" }
        val len = ((data[offset].toInt() and 0xFF) shl 24) or
            ((data[offset + 1].toInt() and 0xFF) shl 16) or
            ((data[offset + 2].toInt() and 0xFF) shl 8) or
            (data[offset + 3].toInt() and 0xFF)
        require(len >= 0 && offset + 4 + len <= data.size) { "Invalid SSH string length: $len" }
        val start = offset + 4
        return data.copyOfRange(start, start + len) to (start + len)
    }

    private fun encodeDerInteger(unsigned: ByteArray): ByteArray {
        require(unsigned.isNotEmpty()) { "Empty ECDSA integer" }
        val needsZero = (unsigned[0].toInt() and 0x80) != 0
        val bodyLen = unsigned.size + if (needsZero) 1 else 0
        val out = ByteArrayOutputStream(bodyLen + 3)
        out.write(0x02)
        writeDerLength(out, bodyLen)
        if (needsZero) out.write(0x00)
        out.write(unsigned)
        return out.toByteArray()
    }

    private fun writeDerLength(out: ByteArrayOutputStream, length: Int) {
        when {
            length < 0x80 -> out.write(length)
            length <= 0xFF -> {
                out.write(0x81)
                out.write(length)
            }
            else -> {
                out.write(0x82)
                out.write((length ushr 8) and 0xFF)
                out.write(length and 0xFF)
            }
        }
    }
}
