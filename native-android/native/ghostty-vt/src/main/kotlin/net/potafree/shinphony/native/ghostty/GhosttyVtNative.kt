package net.potafree.shinphony.native.ghostty

data class GhosttySmokeResult(
    val cols: Int,
    val rows: Int,
    val cursorX: Int,
    val cursorY: Int,
    val text: String,
)

object GhosttyVtNative {
    @Volatile
    private var hostTestLoaded: Boolean = false

    private val loaded: Unit by lazy {
        System.loadLibrary("ghostty-vt")
        System.loadLibrary("shin_ghostty_jni")
    }

    internal fun loadHostLibraryForTest(absolutePath: String) {
        if (!hostTestLoaded) {
            System.load(absolutePath)
            hostTestLoaded = true
        }
    }

    fun ensureLoaded() {
        if (hostTestLoaded) return
        loaded
    }

    fun smokeFeed(
        input: ByteArray,
        cols: Int = 80,
        rows: Int = 24,
    ): GhosttySmokeResult {
        require(cols in 1..1000) { "cols must be in 1..1000, got $cols" }
        require(rows in 1..1000) { "rows must be in 1..1000, got $rows" }
        ensureLoaded()
        val payload = nativeSmokeFeed(input, cols, rows)
            ?: error("libghostty-vt smoke feed failed")
        return parseSmokePayload(payload.toString(Charsets.UTF_8))
    }

    fun smokeFeed(
        input: String,
        cols: Int = 80,
        rows: Int = 24,
    ): GhosttySmokeResult = smokeFeed(input.toByteArray(Charsets.UTF_8), cols, rows)

    internal fun parseSmokePayload(payload: String): GhosttySmokeResult {
        val newline = payload.indexOf('\n')
        require(newline > 0) { "Invalid ghostty smoke payload" }
        val parts = payload.substring(0, newline).split(':')
        require(parts.size == 4) { "Invalid ghostty smoke header" }
        return GhosttySmokeResult(
            cols = parts[0].toInt(),
            rows = parts[1].toInt(),
            cursorX = parts[2].toInt(),
            cursorY = parts[3].toInt(),
            text = payload.substring(newline + 1),
        )
    }

    @JvmStatic
    private external fun nativeSmokeFeed(input: ByteArray, cols: Int, rows: Int): ByteArray?
}
