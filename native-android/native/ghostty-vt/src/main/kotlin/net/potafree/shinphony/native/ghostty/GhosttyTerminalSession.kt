package net.potafree.shinphony.native.ghostty

data class GhosttyViewportState(
    val totalRows: Int,
    val viewportOffset: Int,
    val rows: Int,
    val cols: Int,
    val isAtBottom: Boolean,
)

data class GhosttyModeFlags(
    val isAltScreen: Boolean,
    val bracketedPaste: Boolean,
    val applicationCursorKeys: Boolean,
    val mouseTrackingMode: Int,
    val mouseFormatSgr: Boolean,
    val focusEvents: Boolean,
    val cursorVisible: Boolean,
    val alternateScroll: Boolean = true,
)

enum class GhosttyCursorStyle(val nativeValue: Int) {
    BAR(0),
    BLOCK(1),
    UNDERLINE(2),
    BLOCK_HOLLOW(3);

    companion object {
        fun fromNative(value: Int): GhosttyCursorStyle =
            entries.firstOrNull { it.nativeValue == value } ?: BLOCK
    }
}

data class GhosttyCursorState(
    val col: Int,
    val row: Int,
    val visible: Boolean,
    val style: GhosttyCursorStyle,
)

class GhosttyTerminalSession private constructor(
    initialHandle: Long,
) : AutoCloseable {
    private val handleLock = Any()

    @Volatile
    private var handle: Long = initialHandle

    val isClosed: Boolean
        get() = handle == 0L

    /**
     * Raw native pointer to `ShinGhosttySession` for direct zero-copy rendering in `:native:terminal-gl`.
     * Callers that retain this pointer across threads must use [retainNativeSession] / [releaseNativeSession].
     */
    val nativeSessionPtr: Long
        get() = handle

    fun retainNativeSession(): Long = synchronized(handleLock) {
        val current = handle
        if (current != 0L) {
            nativeRetain(current)
        }
        current
    }

    fun write(bytes: ByteArray, offset: Int = 0, length: Int = bytes.size) {
        validateWriteBounds(bytes, offset, length)
        if (length == 0) return
        synchronized(handleLock) {
            val current = requireOpenHandle()
            nativeWrite(current, bytes, offset, length)
        }
    }

    /**
     * Drains pending VT terminal query responses (DSR, DA1/DA2, XTWINOPS size reports, DECRQM,
     * OSC 10/11/12 color replies) accumulated during [write].
     *
     * Returns `null` with zero native/JNI allocations when no responses are pending or the
     * session has already been closed.
     */
    fun drainPtyResponses(): ByteArray? = synchronized(handleLock) {
        val current = handle
        if (current == 0L) return@synchronized null
        val drained = nativeDrainPtyResponses(current)
        if (drained == null || drained.isEmpty()) null else drained
    }

    fun setDefaultColors(fgArgb: Int, bgArgb: Int, cursorArgb: Int) {
        synchronized(handleLock) {
            val current = handle
            if (current == 0L) return
            nativeSetDefaultColors(current, fgArgb, bgArgb, cursorArgb)
        }
    }

    fun resize(cols: Int, rows: Int, cellWidthPx: Int = 0, cellHeightPx: Int = 0) {
        validateDimensions(cols, rows)
        synchronized(handleLock) {
            val current = requireOpenHandle()
            nativeResize(current, cols, rows, cellWidthPx, cellHeightPx)
        }
    }

    fun scrollViewportDelta(deltaLines: Int) {
        if (deltaLines == 0) return
        synchronized(handleLock) {
            val current = requireOpenHandle()
            nativeScrollViewport(current, SCROLL_MODE_DELTA, deltaLines)
        }
    }

    fun scrollViewportTop() {
        synchronized(handleLock) {
            val current = requireOpenHandle()
            nativeScrollViewport(current, SCROLL_MODE_TOP, 0)
        }
    }

    fun scrollViewportBottom() {
        synchronized(handleLock) {
            val current = requireOpenHandle()
            nativeScrollViewport(current, SCROLL_MODE_BOTTOM, 0)
        }
    }

    fun viewportState(): GhosttyViewportState = synchronized(handleLock) {
        val current = requireOpenHandle()
        val raw = nativeViewportState(current)
            ?: error("Failed to query Ghostty viewport state")
        GhosttyViewportState(
            totalRows = raw[0],
            viewportOffset = raw[1],
            rows = raw[2],
            cols = raw[3],
            isAtBottom = raw[4] != 0,
        )
    }

    fun modeFlags(): GhosttyModeFlags = synchronized(handleLock) {
        val current = requireOpenHandle()
        val raw = nativeModeFlags(current)
            ?: error("Failed to query Ghostty mode flags")
        GhosttyModeFlags(
            isAltScreen = raw[0] != 0,
            bracketedPaste = raw[1] != 0,
            applicationCursorKeys = raw[2] != 0,
            mouseTrackingMode = raw[3],
            mouseFormatSgr = raw[4] != 0,
            focusEvents = raw[5] != 0,
            cursorVisible = raw[6] != 0,
            alternateScroll = if (raw.size > 7) raw[7] != 0 else true,
        )
    }

    fun cursorState(): GhosttyCursorState = synchronized(handleLock) {
        val current = requireOpenHandle()
        val raw = nativeCursorState(current)
            ?: error("Failed to query Ghostty cursor state")
        GhosttyCursorState(
            col = raw[0],
            row = raw[1],
            visible = raw[2] != 0,
            style = GhosttyCursorStyle.fromNative(raw[3]),
        )
    }

    fun extractText(startRow: Int, startCol: Int, endRow: Int, endCol: Int): String {
        validateExtractCoordinates(startRow, startCol, endRow, endCol)
        return synchronized(handleLock) {
            val current = requireOpenHandle()
            val bytes = nativeExtractText(current, startRow, startCol, endRow, endCol)
                ?: ByteArray(0)
            bytes.toString(Charsets.UTF_8)
        }
    }

    fun formatViewportText(): String = synchronized(handleLock) {
        val current = requireOpenHandle()
        val bytes = nativeFormatViewportText(current) ?: ByteArray(0)
        bytes.toString(Charsets.UTF_8)
    }

    override fun close() {
        val toClose = synchronized(handleLock) {
            val current = handle
            handle = 0L
            current
        }
        if (toClose != 0L) {
            nativeClose(toClose)
        }
    }

    private fun requireOpenHandle(): Long {
        val current = handle
        check(current != 0L) { "GhosttyTerminalSession is closed" }
        return current
    }

    companion object {
        const val MAX_PTY_RESPONSE_BYTES: Int = 65_536
        private const val SCROLL_MODE_TOP = 0
        private const val SCROLL_MODE_BOTTOM = 1
        private const val SCROLL_MODE_DELTA = 2

        fun create(
            cols: Int = 80,
            rows: Int = 24,
            maxScrollback: Int = 10_000,
        ): GhosttyTerminalSession {
            validateDimensions(cols, rows)
            require(maxScrollback >= 0) { "maxScrollback must be >= 0, got $maxScrollback" }
            GhosttyVtNative.ensureLoaded()
            val ptr = nativeCreate(cols, rows, maxScrollback)
            check(ptr != 0L) { "Failed to allocate native GhosttyTerminalSession" }
            return GhosttyTerminalSession(ptr)
        }

        fun releaseNativeSession(ptr: Long) {
            if (ptr != 0L) {
                GhosttyVtNative.ensureLoaded()
                nativeRelease(ptr)
            }
        }

        internal fun validateDimensions(cols: Int, rows: Int) {
            require(cols in 1..1000) { "cols must be in 1..1000, got $cols" }
            require(rows in 1..1000) { "rows must be in 1..1000, got $rows" }
        }

        internal fun validateWriteBounds(bytes: ByteArray, offset: Int, length: Int) {
            require(offset >= 0) { "offset must be >= 0, got $offset" }
            require(length >= 0) { "length must be >= 0, got $length" }
            require(offset <= bytes.size - length) {
                "write slice [$offset, ${offset + length}) exceeds buffer size ${bytes.size}"
            }
        }

        internal fun validateExtractCoordinates(
            startRow: Int,
            startCol: Int,
            endRow: Int,
            endCol: Int,
        ) {
            require(startRow >= 0 && startCol >= 0 && endRow >= 0 && endCol >= 0) {
                "selection coordinates must be non-negative: ($startRow,$startCol)-($endRow,$endCol)"
            }
        }

        @JvmStatic
        private external fun nativeCreate(cols: Int, rows: Int, maxScrollback: Int): Long

        @JvmStatic
        private external fun nativeClose(handle: Long)

        @JvmStatic
        private external fun nativeRetain(handle: Long)

        @JvmStatic
        private external fun nativeRelease(handle: Long)

        @JvmStatic
        private external fun nativeWrite(handle: Long, bytes: ByteArray, offset: Int, length: Int)

        @JvmStatic
        private external fun nativeResize(
            handle: Long,
            cols: Int,
            rows: Int,
            cellWidthPx: Int,
            cellHeightPx: Int,
        ): Boolean

        @JvmStatic
        private external fun nativeScrollViewport(handle: Long, mode: Int, delta: Int)

        @JvmStatic
        private external fun nativeViewportState(handle: Long): IntArray?

        @JvmStatic
        private external fun nativeModeFlags(handle: Long): IntArray?

        @JvmStatic
        private external fun nativeCursorState(handle: Long): IntArray?

        @JvmStatic
        private external fun nativeExtractText(
            handle: Long,
            startRow: Int,
            startCol: Int,
            endRow: Int,
            endCol: Int,
        ): ByteArray?

        @JvmStatic
        private external fun nativeFormatViewportText(handle: Long): ByteArray?

        @JvmStatic
        private external fun nativeDrainPtyResponses(handle: Long): ByteArray?

        @JvmStatic
        private external fun nativeSetDefaultColors(
            handle: Long,
            fgArgb: Int,
            bgArgb: Int,
            cursorArgb: Int,
        )
    }
}
