package net.potafree.shinphony.core.mosh

import java.util.concurrent.CopyOnWriteArrayList
import net.potafree.shinphony.kit.AppClock
import net.potafree.shinphony.kit.ManualClock

interface MoshClock : AppClock

object SystemMoshClock : MoshClock {
    override fun nowMillis(): Long = AppClock.System.nowMillis()
}

class AppClockMoshAdapter(private val appClock: AppClock) : MoshClock {
    override fun nowMillis(): Long = appClock.nowMillis()
}

class VirtualMoshClock(initialMillis: Long = 0L) : MoshClock {
    private val delegate = ManualClock(initialMillis)
    private val listeners = CopyOnWriteArrayList<() -> Unit>()

    override fun nowMillis(): Long = delegate.nowMillis()

    fun advanceBy(millis: Long) {
        delegate.advanceBy(millis)
        for (listener in listeners) {
            listener()
        }
    }

    internal fun addAdvanceListener(listener: () -> Unit): AutoCloseable {
        listeners.add(listener)
        return AutoCloseable { listeners.remove(listener) }
    }
}
