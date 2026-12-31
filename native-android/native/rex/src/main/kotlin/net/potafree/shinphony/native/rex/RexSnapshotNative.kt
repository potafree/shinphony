package net.potafree.shinphony.native.rex

sealed class RexSnapshotResult {
    data class Success(val vtBytes: ByteArray, val consumedBytes: Long) : RexSnapshotResult() {
        val vtText: String get() = vtBytes.toString(Charsets.UTF_8)

        override fun equals(other: Any?): Boolean {
            if (this === other) return true
            if (other !is Success) return false
            return consumedBytes == other.consumedBytes && vtBytes.contentEquals(other.vtBytes)
        }

        override fun hashCode(): Int = 31 * vtBytes.contentHashCode() + consumedBytes.hashCode()
    }

    data class Error(val code: Int, val message: String) : RexSnapshotResult()
}

object RexSnapshotNative {
    private val loaded: Unit by lazy {
        System.loadLibrary("ghostty-vt")
        System.loadLibrary("rex_snapshot")
        System.loadLibrary("shin_rex_jni")
    }

    fun ensureLoaded() {
        loaded
    }

    fun decodeSnapshot(input: ByteArray?): RexSnapshotResult {
        ensureLoaded()
        val outConsumed = LongArray(1)
        val outCode = IntArray(1)
        val output = nativeDecodeSnapshot(input, outConsumed, outCode)
        val code = outCode[0]
        return if (code == 0 && output != null) {
            RexSnapshotResult.Success(vtBytes = output, consumedBytes = outConsumed[0])
        } else {
            RexSnapshotResult.Error(code = code, message = describeError(code))
        }
    }

    internal fun describeError(code: Int): String = when (code) {
        0 -> "OK"
        -1 -> "Invalid or truncated snapshot input"
        else -> "Rex snapshot decode failed (code=$code)"
    }

    @JvmStatic
    private external fun nativeDecodeSnapshot(
        input: ByteArray?,
        outConsumed: LongArray,
        outCode: IntArray,
    ): ByteArray?
}
