package net.potafree.shinphony.core.mosh

import java.io.ByteArrayOutputStream
import java.util.zip.DataFormatException
import java.util.zip.Deflater
import java.util.zip.Inflater

sealed class MoshCompressionException(message: String, cause: Throwable? = null) : RuntimeException(message, cause) {
    class InvalidCompressedData(cause: Throwable? = null) : MoshCompressionException("Invalid zlib stream", cause)
    class DecompressedSizeLimitExceeded(val maxBytes: Int) :
        MoshCompressionException("Decompressed payload exceeded limit of $maxBytes bytes")
}

class MoshCompression(
    val maxDecompressedBytes: Int = MAX_DECOMPRESSED_BYTES,
) {
    init {
        require(maxDecompressedBytes > 0) { "maxDecompressedBytes must be positive" }
    }

    fun compress(data: ByteArray): ByteArray {
        if (data.isEmpty()) return ByteArray(0)
        val deflater = Deflater(Deflater.DEFAULT_COMPRESSION, false)
        try {
            deflater.setInput(data)
            deflater.finish()
            val out = ByteArrayOutputStream(minOf(data.size, CHUNK_SIZE))
            val buffer = ByteArray(CHUNK_SIZE)
            while (!deflater.finished()) {
                val count = deflater.deflate(buffer)
                if (count > 0) {
                    out.write(buffer, 0, count)
                } else if (deflater.needsInput()) {
                    throw MoshCompressionException.InvalidCompressedData()
                }
            }
            return out.toByteArray()
        } finally {
            deflater.end()
        }
    }

    fun decompress(data: ByteArray): ByteArray {
        if (data.isEmpty()) return ByteArray(0)
        if (data.size < 6) {
            throw MoshCompressionException.InvalidCompressedData()
        }
        val cmf = data[0].toInt() and 0xFF
        val flg = data[1].toInt() and 0xFF
        if ((cmf and 0x0F) != 8 || (cmf ushr 4) > 7 || (((cmf shl 8) or flg) % 31) != 0 || (flg and 0x20) != 0) {
            throw MoshCompressionException.InvalidCompressedData()
        }

        val inflater = Inflater(false)
        try {
            inflater.setInput(data)
            val out = ByteArrayOutputStream(minOf(data.size * 2, CHUNK_SIZE))
            val buffer = ByteArray(CHUNK_SIZE)
            var total = 0
            while (!inflater.finished()) {
                val maxRead = minOf(buffer.size, maxDecompressedBytes - total + 1)
                val produced = try {
                    inflater.inflate(buffer, 0, maxRead)
                } catch (e: DataFormatException) {
                    throw MoshCompressionException.InvalidCompressedData(e)
                }
                if (produced > 0) {
                    if (total + produced > maxDecompressedBytes) {
                        throw MoshCompressionException.DecompressedSizeLimitExceeded(maxDecompressedBytes)
                    }
                    out.write(buffer, 0, produced)
                    total += produced
                } else {
                    if (inflater.finished()) break
                    if (inflater.needsDictionary() || inflater.needsInput()) {
                        throw MoshCompressionException.InvalidCompressedData()
                    }
                }
            }
            if (!inflater.finished() || inflater.remaining != 0 || total == 0) {
                throw MoshCompressionException.InvalidCompressedData()
            }
            return out.toByteArray()
        } finally {
            inflater.end()
        }
    }

    fun uncompress(data: ByteArray): ByteArray = decompress(data)

    companion object {
        const val MAX_DECOMPRESSED_BYTES: Int = 4 * 1024 * 1024
        private const val CHUNK_SIZE: Int = 64 * 1024
    }
}
