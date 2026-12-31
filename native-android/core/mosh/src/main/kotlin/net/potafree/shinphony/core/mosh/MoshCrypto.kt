package net.potafree.shinphony.core.mosh

import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Arrays
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.spec.SecretKeySpec

sealed class MoshCryptoException(message: String, cause: Throwable? = null) : RuntimeException(message, cause) {
    class InvalidKeyLength(val length: Int) : MoshCryptoException("Invalid AES-128 key length: $length")
    class InvalidBlockLength(val length: Int) : MoshCryptoException("Invalid AES-128 block length: $length")
    class InvalidNonceLength(val length: Int) : MoshCryptoException("Invalid OCB3 nonce length: $length")
    class InvalidTagLength(val length: Int) : MoshCryptoException("Invalid OCB3 tag length: $length")
    class AuthenticationFailed : MoshCryptoException("OCB3 tag authentication failed")
    class InvalidPrintableKeyLength(val length: Int) : MoshCryptoException("Invalid Mosh key length: $length")
    class InvalidPrintableKeyEncoding : MoshCryptoException("Invalid Mosh Base64 key encoding")
    class HexDecodeError(reason: String) : MoshCryptoException(reason)
}

class MoshKey private constructor(private val rawBytes: ByteArray) : AutoCloseable {
    @Volatile
    var isCleared: Boolean = false
        private set

    fun toRawBytes(): ByteArray {
        check(!isCleared) { "MoshKey has been cleared" }
        return rawBytes.copyOf()
    }

    fun printable(): String {
        check(!isCleared) { "MoshKey has been cleared" }
        return Base64.getEncoder().encodeToString(rawBytes).substring(0, PRINTABLE_KEY_LENGTH)
    }

    fun clear() {
        Arrays.fill(rawBytes, 0.toByte())
        isCleared = true
    }

    override fun close() = clear()

    override fun toString(): String = "MoshKey(REDACTED)"

    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is MoshKey) return false
        if (isCleared || other.isCleared) return false
        return MessageDigest.isEqual(rawBytes, other.rawBytes)
    }

    override fun hashCode(): Int {
        if (isCleared) return 0
        return rawBytes.contentHashCode()
    }

    companion object {
        const val RAW_KEY_BYTES: Int = 16
        const val PRINTABLE_KEY_LENGTH: Int = 22
        private val secureRandom = SecureRandom()

        fun fromRaw(raw: ByteArray): MoshKey {
            if (raw.size != RAW_KEY_BYTES) {
                throw MoshCryptoException.InvalidPrintableKeyLength(raw.size)
            }
            return MoshKey(raw.copyOf())
        }

        fun fromPrintable(printable: String): MoshKey {
            if (printable.length != PRINTABLE_KEY_LENGTH) {
                throw MoshCryptoException.InvalidPrintableKeyLength(printable.length)
            }
            for (ch in printable) {
                val valid = (ch in 'A'..'Z') || (ch in 'a'..'z') || (ch in '0'..'9') || ch == '+' || ch == '/'
                if (!valid) {
                    throw MoshCryptoException.InvalidPrintableKeyEncoding()
                }
            }
            val decoded = try {
                Base64.getDecoder().decode("$printable==")
            } catch (_: IllegalArgumentException) {
                throw MoshCryptoException.InvalidPrintableKeyEncoding()
            }
            if (decoded.size != RAW_KEY_BYTES) {
                throw MoshCryptoException.InvalidPrintableKeyEncoding()
            }
            return MoshKey(decoded)
        }

        fun generate(): MoshKey {
            val bytes = ByteArray(RAW_KEY_BYTES)
            secureRandom.nextBytes(bytes)
            return MoshKey(bytes)
        }
    }
}

class Aes128(key: ByteArray) {
    private val encryptLock = Any()
    private val decryptLock = Any()
    private val encryptCipher: Cipher
    private val decryptCipher: Cipher

    init {
        if (key.size != BLOCK_SIZE) {
            throw MoshCryptoException.InvalidKeyLength(key.size)
        }
        val keyCopy = key.copyOf()
        try {
            val keySpec = SecretKeySpec(keyCopy, "AES")
            encryptCipher = Cipher.getInstance("AES/ECB/NoPadding").apply {
                init(Cipher.ENCRYPT_MODE, keySpec)
            }
            decryptCipher = Cipher.getInstance("AES/ECB/NoPadding").apply {
                init(Cipher.DECRYPT_MODE, keySpec)
            }
        } finally {
            Arrays.fill(keyCopy, 0.toByte())
        }
    }

    fun encryptBlock(block: ByteArray): ByteArray {
        if (block.size != BLOCK_SIZE) {
            throw MoshCryptoException.InvalidBlockLength(block.size)
        }
        return synchronized(encryptLock) {
            encryptCipher.doFinal(block)
        }
    }

    fun decryptBlock(block: ByteArray): ByteArray {
        if (block.size != BLOCK_SIZE) {
            throw MoshCryptoException.InvalidBlockLength(block.size)
        }
        return synchronized(decryptLock) {
            decryptCipher.doFinal(block)
        }
    }

    companion object {
        const val BLOCK_SIZE: Int = 16
    }
}

data class OcbSealedBox(
    val ciphertext: ByteArray,
    val tag: ByteArray,
) {
    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is OcbSealedBox) return false
        return ciphertext.contentEquals(other.ciphertext) && tag.contentEquals(other.tag)
    }

    override fun hashCode(): Int = 31 * ciphertext.contentHashCode() + tag.contentHashCode()

    override fun toString(): String = "OcbSealedBox(ciphertext=${ciphertext.size}B, tag=${tag.size}B)"
}

object OcbNonce {
    const val RECOMMENDED_LENGTH: Int = 12
    private val secureRandom = SecureRandom()

    fun random(length: Int = RECOMMENDED_LENGTH): ByteArray {
        if (length !in 1..15) {
            throw MoshCryptoException.InvalidNonceLength(length)
        }
        val bytes = ByteArray(length)
        secureRandom.nextBytes(bytes)
        return bytes
    }

    fun from(messageId: Int, sequence: Long): ByteArray = byteArrayOf(
        ((messageId ushr 24) and 0xFF).toByte(),
        ((messageId ushr 16) and 0xFF).toByte(),
        ((messageId ushr 8) and 0xFF).toByte(),
        (messageId and 0xFF).toByte(),
        ((sequence ushr 56) and 0xFFL).toByte(),
        ((sequence ushr 48) and 0xFFL).toByte(),
        ((sequence ushr 40) and 0xFFL).toByte(),
        ((sequence ushr 32) and 0xFFL).toByte(),
        ((sequence ushr 24) and 0xFFL).toByte(),
        ((sequence ushr 16) and 0xFFL).toByte(),
        ((sequence ushr 8) and 0xFFL).toByte(),
        (sequence and 0xFFL).toByte(),
    )

    fun validate(nonce: ByteArray) {
        if (nonce.size !in 1..15) {
            throw MoshCryptoException.InvalidNonceLength(nonce.size)
        }
    }
}

class OcbCipher private constructor(
    private val aes: Aes128,
    val tagLength: Int,
) {
    init {
        if (tagLength !in 1..16) {
            throw MoshCryptoException.InvalidTagLength(tagLength)
        }
    }

    constructor(key: ByteArray, tagLength: Int = 16) : this(Aes128(key), tagLength)

    constructor(key: MoshKey, tagLength: Int = 16) : this(createAesFromKeyAndZero(key), tagLength)

    fun seal(
        plaintext: ByteArray,
        nonce: ByteArray,
        associatedData: ByteArray = ByteArray(0),
    ): OcbSealedBox {
        OcbNonce.validate(nonce)
        val lStar = aes.encryptBlock(ByteArray(16))
        val lDollar = doubleBlock(lStar)
        val lValues = ArrayList<ByteArray>(8).apply { add(doubleBlock(lDollar)) }
        var offset = initialOffset(nonce)
        val adHash = hashAssociatedData(associatedData, lStar, lValues)

        var checksum = ByteArray(16)
        val ciphertext = ByteArray(plaintext.size)
        val fullBlocks = plaintext.size / 16

        for (blockNumber in 1..fullBlocks) {
            val start = (blockNumber - 1) * 16
            val plainBlock = plaintext.copyOfRange(start, start + 16)
            offset = xorBlock(offset, lValue(Integer.numberOfTrailingZeros(blockNumber), lValues))
            val encrypted = aes.encryptBlock(xorBlock(plainBlock, offset))
            val cipherBlock = xorBlock(encrypted, offset)
            System.arraycopy(cipherBlock, 0, ciphertext, start, 16)
            checksum = xorBlock(checksum, plainBlock)
        }

        val remainder = plaintext.size % 16
        if (remainder > 0) {
            offset = xorBlock(offset, lStar)
            val pad = aes.encryptBlock(offset)
            val start = fullBlocks * 16
            val partialPlaintext = plaintext.copyOfRange(start, start + remainder)
            val partialCipher = xorPrefix(partialPlaintext, pad)
            System.arraycopy(partialCipher, 0, ciphertext, start, remainder)
            checksum = xorBlock(checksum, pad10Star(partialPlaintext))
        }

        val tagInput = xorBlock(xorBlock(checksum, offset), lDollar)
        val fullTag = xorBlock(aes.encryptBlock(tagInput), adHash)
        return OcbSealedBox(
            ciphertext = ciphertext,
            tag = fullTag.copyOf(tagLength),
        )
    }

    fun open(
        ciphertext: ByteArray,
        nonce: ByteArray,
        tag: ByteArray,
        associatedData: ByteArray = ByteArray(0),
    ): ByteArray {
        OcbNonce.validate(nonce)
        if (tag.size != tagLength) {
            throw MoshCryptoException.InvalidTagLength(tag.size)
        }
        val lStar = aes.encryptBlock(ByteArray(16))
        val lDollar = doubleBlock(lStar)
        val lValues = ArrayList<ByteArray>(8).apply { add(doubleBlock(lDollar)) }
        var offset = initialOffset(nonce)
        val adHash = hashAssociatedData(associatedData, lStar, lValues)

        var checksum = ByteArray(16)
        val plaintext = ByteArray(ciphertext.size)
        val fullBlocks = ciphertext.size / 16

        for (blockNumber in 1..fullBlocks) {
            val start = (blockNumber - 1) * 16
            val cipherBlock = ciphertext.copyOfRange(start, start + 16)
            offset = xorBlock(offset, lValue(Integer.numberOfTrailingZeros(blockNumber), lValues))
            val decrypted = aes.decryptBlock(xorBlock(cipherBlock, offset))
            val plainBlock = xorBlock(decrypted, offset)
            System.arraycopy(plainBlock, 0, plaintext, start, 16)
            checksum = xorBlock(checksum, plainBlock)
        }

        val remainder = ciphertext.size % 16
        if (remainder > 0) {
            offset = xorBlock(offset, lStar)
            val pad = aes.encryptBlock(offset)
            val start = fullBlocks * 16
            val partialCiphertext = ciphertext.copyOfRange(start, start + remainder)
            val partialPlaintext = xorPrefix(partialCiphertext, pad)
            System.arraycopy(partialPlaintext, 0, plaintext, start, remainder)
            checksum = xorBlock(checksum, pad10Star(partialPlaintext))
        }

        val tagInput = xorBlock(xorBlock(checksum, offset), lDollar)
        val fullTag = xorBlock(aes.encryptBlock(tagInput), adHash)
        val expectedTag = fullTag.copyOf(tagLength)
        if (!MessageDigest.isEqual(tag, expectedTag)) {
            Arrays.fill(plaintext, 0.toByte())
            throw MoshCryptoException.AuthenticationFailed()
        }

        return plaintext
    }

    private fun initialOffset(nonce: ByteArray): ByteArray {
        val nonceBlock = ByteArray(16)
        nonceBlock[0] = (((tagLength * 8) % 128) shl 1).toByte()
        val start = 16 - nonce.size
        nonceBlock[start - 1] = ((nonceBlock[start - 1].toInt() and 0xFF) or 0x01).toByte()
        System.arraycopy(nonce, 0, nonceBlock, start, nonce.size)

        val bottom = nonceBlock[15].toInt() and 0x3F
        nonceBlock[15] = (nonceBlock[15].toInt() and 0xC0).toByte()
        val kTop = aes.encryptBlock(nonceBlock)
        val stretch = ByteArray(24)
        System.arraycopy(kTop, 0, stretch, 0, 16)
        for (i in 0 until 8) {
            stretch[16 + i] = ((kTop[i].toInt() and 0xFF) xor (kTop[i + 1].toInt() and 0xFF)).toByte()
        }

        val byteShift = bottom / 8
        val bitShift = bottom % 8
        val offset = ByteArray(16)
        for (i in 0 until 16) {
            val first = stretch[byteShift + i].toInt() and 0xFF
            offset[i] = if (bitShift == 0) {
                first.toByte()
            } else {
                val second = stretch[byteShift + i + 1].toInt() and 0xFF
                (((first shl bitShift) and 0xFF) or (second ushr (8 - bitShift))).toByte()
            }
        }
        return offset
    }

    private fun hashAssociatedData(
        associatedData: ByteArray,
        lStar: ByteArray,
        lValues: MutableList<ByteArray>,
    ): ByteArray {
        var sum = ByteArray(16)
        var offset = ByteArray(16)
        val fullBlocks = associatedData.size / 16

        for (blockNumber in 1..fullBlocks) {
            val start = (blockNumber - 1) * 16
            val block = associatedData.copyOfRange(start, start + 16)
            offset = xorBlock(offset, lValue(Integer.numberOfTrailingZeros(blockNumber), lValues))
            val encrypted = aes.encryptBlock(xorBlock(block, offset))
            sum = xorBlock(sum, encrypted)
        }

        val remainder = associatedData.size % 16
        if (remainder > 0) {
            val start = fullBlocks * 16
            val partial = associatedData.copyOfRange(start, start + remainder)
            offset = xorBlock(offset, lStar)
            val encrypted = aes.encryptBlock(xorBlock(pad10Star(partial), offset))
            sum = xorBlock(sum, encrypted)
        }
        return sum
    }

    private fun lValue(ntz: Int, lValues: MutableList<ByteArray>): ByteArray {
        while (lValues.size <= ntz) {
            lValues.add(doubleBlock(lValues[lValues.size - 1]))
        }
        return lValues[ntz]
    }

    private fun xorBlock(lhs: ByteArray, rhs: ByteArray): ByteArray {
        val out = ByteArray(16)
        for (i in 0 until 16) {
            out[i] = ((lhs[i].toInt() and 0xFF) xor (rhs[i].toInt() and 0xFF)).toByte()
        }
        return out
    }

    private fun xorPrefix(lhs: ByteArray, rhs: ByteArray): ByteArray {
        val out = ByteArray(lhs.size)
        for (i in lhs.indices) {
            out[i] = ((lhs[i].toInt() and 0xFF) xor (rhs[i].toInt() and 0xFF)).toByte()
        }
        return out
    }

    private fun doubleBlock(block: ByteArray): ByteArray {
        val out = ByteArray(16)
        var carry = 0
        for (i in 15 downTo 0) {
            val value = block[i].toInt() and 0xFF
            out[i] = (((value shl 1) and 0xFF) or carry).toByte()
            carry = (value ushr 7) and 1
        }
        if (carry != 0) {
            out[15] = ((out[15].toInt() and 0xFF) xor 0x87).toByte()
        }
        return out
    }

    private fun pad10Star(bytes: ByteArray): ByteArray {
        val out = ByteArray(16)
        System.arraycopy(bytes, 0, out, 0, bytes.size)
        if (bytes.size < 16) {
            out[bytes.size] = 0x80.toByte()
        }
        return out
    }

    companion object {
        private fun createAesFromKeyAndZero(key: MoshKey): Aes128 {
            val raw = key.toRawBytes()
            return try {
                Aes128(raw)
            } finally {
                Arrays.fill(raw, 0.toByte())
            }
        }
    }
}

object MoshCrypto {
    fun createCipher(key: MoshKey, tagLength: Int = 16): OcbCipher = OcbCipher(key, tagLength)

    fun decodeKey(printable: String): MoshKey = MoshKey.fromPrintable(printable)

    fun constantTimeEquals(lhs: ByteArray, rhs: ByteArray): Boolean = MessageDigest.isEqual(lhs, rhs)

    fun hexToBytes(hex: String): ByteArray {
        val cleaned = hex.replace(" ", "")
        if (cleaned.length % 2 != 0) {
            throw MoshCryptoException.HexDecodeError("Odd hex string length: ${cleaned.length}")
        }
        val out = ByteArray(cleaned.length / 2)
        for (i in out.indices) {
            val hi = Character.digit(cleaned[i * 2], 16)
            val lo = Character.digit(cleaned[i * 2 + 1], 16)
            if (hi < 0 || lo < 0) {
                throw MoshCryptoException.HexDecodeError("Invalid hex byte: ${cleaned.substring(i * 2, i * 2 + 2)}")
            }
            out[i] = ((hi shl 4) or lo).toByte()
        }
        return out
    }

    fun bytesToHex(bytes: ByteArray): String =
        bytes.joinToString("") { "%02X".format(it.toInt() and 0xFF) }
}
