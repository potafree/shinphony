package net.potafree.shinphony.core.screenproto

/**
 * Engine C pacing for slow links (explicit `atMicros` / `nowMs`, zero real timers).
 * Parity with `apple/RemoteScreen/Sources/ShinphonyRemoteScreen/ScreenRate.swift`.
 */
class ScreenRateController(
    minBitsPerSecond: Int = 2_000_000,
    maxBitsPerSecond: Int = 6_000_000,
    startBitsPerSecond: Int = 4_000_000,
    maxFps: Int = 30,
    private var budgetSeconds: Double = 0.25,
) {
    private val defaultMin: Int = minBitsPerSecond
    private val defaultMax: Int = maxBitsPerSecond
    private var minBitsPerSecond: Int = minBitsPerSecond
    private var maxBitsPerSecond: Int = maxOf(minBitsPerSecond, maxBitsPerSecond)
    private var frameIntervalMicros: Long = 1_000_000L / maxOf(1, maxFps)
    private var lastAdmitted: Long? = null
    private var lastChange: Long = 0L
    private var lastBehind: Long? = null

    var bitsPerSecond: Int = startBitsPerSecond.coerceIn(this.minBitsPerSecond, this.maxBitsPerSecond)
        private set

    fun configure(maxBitsPerSecond: Int, maxFps: Int) {
        val ceiling = if (maxBitsPerSecond > 0) maxOf(250_000, maxBitsPerSecond) else defaultMax
        this.maxBitsPerSecond = ceiling
        this.minBitsPerSecond = minOf(defaultMin, ceiling / 4)
        this.bitsPerSecond = this.bitsPerSecond.coerceIn(this.minBitsPerSecond, ceiling)
        this.frameIntervalMicros = 1_000_000L / maxOf(1, if (maxFps > 0) maxFps else 30)
    }

    fun setRoundTrip(millis: Int) {
        budgetSeconds = (2.0 * millis / 1000.0).coerceIn(0.05, 0.25)
    }

    val budgetBytes: Int
        get() = ((bitsPerSecond.toDouble() / 8.0) * budgetSeconds).toInt()

    fun admitAtMillis(nowMs: Long, inFlightBytes: Int): Boolean =
        admit(atMicros = nowMs * 1_000L, inFlightBytes = inFlightBytes)

    fun admit(atMicros: Long, inFlightBytes: Int): Boolean {
        val behind = inFlightBytes > budgetBytes
        adjust(now = atMicros, behind = behind)
        if (behind) return false
        val last = lastAdmitted
        if (last != null && (atMicros - last) + 2_000L < frameIntervalMicros) return false
        lastAdmitted = atMicros
        return true
    }

    private fun adjust(now: Long, behind: Boolean) {
        if (behind) {
            lastBehind = now
            if (now - lastChange >= BACK_OFF_MICROS || lastChange == 0L) {
                bitsPerSecond = maxOf(minBitsPerSecond, (bitsPerSecond * 0.7).toInt())
                lastChange = now
            }
            return
        }
        val calmSince = lastBehind
        if (calmSince != null && now - calmSince < CALM_MICROS) return
        if (bitsPerSecond < maxBitsPerSecond && now - lastChange >= CLIMB_MICROS) {
            bitsPerSecond = minOf(maxBitsPerSecond, (bitsPerSecond * 1.15).toInt())
            lastChange = now
        }
    }

    companion object {
        const val BACK_OFF_MICROS: Long = 500_000L
        const val CALM_MICROS: Long = 2_000_000L
        const val CLIMB_MICROS: Long = 1_000_000L
    }
}

object ScreenCaptureGeometry {
    fun size(widthPoints: Int, heightPoints: Int, maxWidth: Int, maxHeight: Int): Pair<Int, Int> {
        val w = maxOf(2, widthPoints)
        val h = maxOf(2, heightPoints)
        val scaleW = (if (maxWidth > 0) maxWidth else w).toDouble() / w.toDouble()
        val scaleH = (if (maxHeight > 0) maxHeight else h).toDouble() / h.toDouble()
        val scale = minOf(1.0, minOf(scaleW, scaleH))
        return ((w * scale).toInt() and 1.inv()) to ((h * scale).toInt() and 1.inv())
    }
}
