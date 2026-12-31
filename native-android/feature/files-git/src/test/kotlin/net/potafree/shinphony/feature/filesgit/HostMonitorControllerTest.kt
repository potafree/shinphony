package net.potafree.shinphony.feature.filesgit

import kotlinx.coroutines.test.runTest
import net.potafree.shinphony.core.connect.SshExecResult
import net.potafree.shinphony.core.git.HostMonitorCollector
import net.potafree.shinphony.core.git.HostMonitorProcessSort
import net.potafree.shinphony.kit.ManualClock
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class HostMonitorControllerTest {

    private val linuxSample1 = """
        __SHINMON_V1__
        __SHINMON_OS__
        Linux
        __SHINMON_TS__
        1800000010
        __SHINMON_HOST__
        build-box
        __SHINMON_PLATFORM__
        Ubuntu 24.04 LTS (x86_64)
        __SHINMON_CORES__
        8
        __SHINMON_UPTIME__
        86400.00 691200.00
        __SHINMON_LOAD__
        1.42 1.18 0.94
        __SHINMON_CPU_LINUX__
        cpu  1000 50 300 8000 100 10 20 5 0 0
        __SHINMON_MEM_LINUX__
        MemTotal:       33554432 kB
        MemAvailable:   10485760 kB
        SwapTotal:       4194304 kB
        SwapFree:        3145728 kB
        __SHINMON_NET_LINUX__
        eth0 1000000 500000
        __SHINMON_DISK__
        /	500000000	350000000	150000000
        __SHINMON_PROC__
          4821 deploy   142.0 1887436 worker
        __SHINMON_PROCMEM__
          2001 postgres   3.0 4194304 postgres
    """.trimIndent()

    private val linuxSample2 = linuxSample1
        .replace("1800000010", "1800000012")
        .replace("86400.00 691200.00", "86402.00 691216.00")
        .replace("cpu  1000 50 300 8000 100 10 20 5 0 0", "cpu  1250 50 430 8620 100 10 20 5 0 0")
        .replace("eth0 1000000 500000", "eth0 13000000 2500000")

    @Test
    fun refreshCollectsSnapshotOnDemandAndComputesDeltasOnSecondRefresh() = runTest {
        val clock = ManualClock(10_000L)
        val payloads = ArrayDeque(listOf(linuxSample1, linuxSample2))
        var execCount = 0
        val collector = HostMonitorCollector(
            clock = clock,
            exec = { _, _ ->
                execCount += 1
                SshExecResult(0, payloads.removeFirst().toByteArray(), ByteArray(0))
            },
        )
        val controller = HostMonitorController(collector)

        // Purely on-demand: constructing the controller performs zero execs.
        assertEquals(0, execCount)
        assertNull(controller.state.value.snapshot)

        controller.refresh()
        assertEquals(1, execCount)
        val first = requireNotNull(controller.state.value.snapshot)
        assertEquals("build-box", first.hostname)
        assertEquals(8, first.cores)
        assertNull(first.cpuPercent)

        clock.advanceBy(2_000L)
        controller.refresh()
        assertEquals(2, execCount)
        val second = requireNotNull(controller.state.value.snapshot)
        assertEquals(38.0, second.cpuPercent!!, 0.01)
        assertEquals(6_000_000.0, second.network.rxBytesPerSecond!!, 0.1)
        assertEquals(1_000_000.0, second.network.txBytesPerSecond!!, 0.1)
        assertFalse(controller.state.value.isLoading)
    }

    @Test
    fun toggleProcessSortReordersByCpuAndMemory() = runTest {
        val collector = HostMonitorCollector(
            clock = ManualClock(10_000L),
            exec = { _, _ -> SshExecResult(0, linuxSample1.toByteArray(), ByteArray(0)) },
        )
        val controller = HostMonitorController(collector)
        controller.refresh()

        assertEquals(HostMonitorProcessSort.CPU, controller.state.value.processSort)
        assertEquals(listOf(4821, 2001), controller.state.value.displayedProcesses.map { it.pid })

        controller.setProcessSort(HostMonitorProcessSort.MEMORY)
        assertEquals(HostMonitorProcessSort.MEMORY, controller.state.value.processSort)
        assertEquals(listOf(2001, 4821), controller.state.value.displayedProcesses.map { it.pid })
    }

    @Test
    fun requestAndConfirmKillProcessInvokesCallbackAndClearsPendingState() = runTest {
        val killedPids = mutableListOf<Int>()
        val collector = HostMonitorCollector(
            clock = ManualClock(10_000L),
            exec = { _, _ -> SshExecResult(0, linuxSample1.toByteArray(), ByteArray(0)) },
        )
        val controller = HostMonitorController(
            collector = collector,
            onKillProcess = { pid -> killedPids += pid },
        )
        controller.refresh()
        val process = controller.state.value.displayedProcesses.first()

        controller.requestKillProcess(process)
        assertEquals(process, controller.state.value.pendingKillProcess)

        controller.cancelKillProcess()
        assertNull(controller.state.value.pendingKillProcess)
        assertTrue(killedPids.isEmpty())

        controller.requestKillProcess(process)
        controller.confirmKillProcess()
        assertNull(controller.state.value.pendingKillProcess)
        assertEquals(listOf(process.pid), killedPids)
    }

    @Test
    fun transportFailureSurfacesErrorMessageWithoutCrash() = runTest {
        val collector = HostMonitorCollector(
            clock = ManualClock(10_000L),
            exec = { _, _ -> throw IllegalStateException("ssh channel closed") },
        )
        val controller = HostMonitorController(collector)

        controller.refresh()

        assertFalse(controller.state.value.isLoading)
        assertNotNull(controller.state.value.errorMessage)
        assertTrue(controller.state.value.errorMessage!!.contains("ssh channel closed"))
    }
}
