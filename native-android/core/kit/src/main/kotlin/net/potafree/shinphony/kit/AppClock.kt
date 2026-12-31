package net.potafree.shinphony.kit

import java.util.concurrent.atomic.AtomicLong

/** Monotonic milliseconds, suitable for elapsed-time measurements. */
fun interface AppClock {
    fun nowMillis(): Long

    companion object {
        val System = AppClock { java.lang.System.nanoTime() / 1_000_000 }
    }
}

class ManualClock(initialMillis: Long = 0) : AppClock {
    private val time = AtomicLong(initialMillis)

    override fun nowMillis(): Long = time.get()

    fun advanceBy(millis: Long) {
        require(millis >= 0)
        time.updateAndGet { Math.addExact(it, millis) }
    }
}
