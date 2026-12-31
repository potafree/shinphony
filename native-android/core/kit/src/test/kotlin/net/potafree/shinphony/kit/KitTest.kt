package net.potafree.shinphony.kit

import kotlinx.coroutines.Dispatchers
import org.junit.jupiter.api.Assertions.*
import org.junit.jupiter.api.Test

class KitTest {
    @Test fun manualClockAdvancesMonotonically() {
        val clock = ManualClock(42)
        assertEquals(42L, clock.nowMillis())
        clock.advanceBy(100)
        assertEquals(142L, clock.nowMillis())
        assertThrows(IllegalArgumentException::class.java) { clock.advanceBy(-1) }
    }

    @Test fun resultMapsSuccessAndPreservesFailure() {
        val error = IllegalStateException("test")
        assertEquals(ShinResult.Success(6), ShinResult.Success(3).map { it * 2 })
        assertEquals(ShinResult.Failure(error), ShinResult.Failure(error).map { 6 })
    }

    @Test fun dispatchersCanBeInjected() {
        val dispatchers = DispatcherProvider(Dispatchers.Unconfined, Dispatchers.Unconfined, Dispatchers.Unconfined)
        assertSame(Dispatchers.Unconfined, dispatchers.io)
        assertSame(Dispatchers.Unconfined, dispatchers.main)
        assertSame(Dispatchers.Unconfined, dispatchers.default)
    }
}
