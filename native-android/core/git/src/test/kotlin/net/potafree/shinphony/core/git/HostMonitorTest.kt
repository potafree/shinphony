package net.potafree.shinphony.core.git

import java.util.Base64
import kotlinx.coroutines.test.runTest
import net.potafree.shinphony.core.connect.SshException
import net.potafree.shinphony.core.connect.SshExecResult
import net.potafree.shinphony.core.models.server.ServerPlatform
import net.potafree.shinphony.kit.ManualClock
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class HostMonitorTest {
    @Test
    fun `Windows probe meets PR 1055 R2 sub-second contract and stays under 8000 chars`() {
        val command = HostMonitorProbe.windowsCommand
        assertTrue(
            command.length < 8_000,
            "Windows EncodedCommand length ${command.length} must stay below cmd.exe 8191 limit (<8000)",
        )
        assertTrue(command.startsWith("powershell.exe -NoLogo -NoProfile -NonInteractive -EncodedCommand "))

        val encoded = command.substringAfterLast(' ')
        val decoded = String(Base64.getDecoder().decode(encoded), Charsets.UTF_16LE)
        assertEquals(HostMonitorProbe.windowsScript, decoded)

        val requiredTokens = listOf(
            "\$env:PSModulePath=\"\$PSHOME\\Modules\"",
            "[wmisearcher]",
            "Win32_OperatingSystem",
            "Win32_PerfFormattedData_PerfOS_Processor",
            "Name='_Total'",
            "NetworkInterface",
            "GetIPStatistics()",
            "DriveInfo",
            "if(\$d.DriveType -eq 'Fixed' -and \$d.IsReady){try{",
            "Diagnostics.Process",
            "\$p.Dispose()",
            "\$cs=if(\$null -ne \$t){[double]\$t}else{-1.0}",
            "([double]\$b[2]).CompareTo([double]\$a[2]);if(\$r -ne 0){return \$r};([long]\$b[3]).CompareTo([long]\$a[3])",
            "([long]\$b[3]).CompareTo([long]\$a[3]);if(\$r -ne 0){return \$r};([double]\$b[2]).CompareTo([double]\$a[2])",
            "\$arch=if(\$env:PROCESSOR_ARCHITEW6432){\$env:PROCESSOR_ARCHITEW6432}else{\$env:PROCESSOR_ARCHITECTURE}",
            "Windows \$([Environment]::OSVersion.Version)",
            "[Diagnostics.Stopwatch]::GetTimestamp()/[Diagnostics.Stopwatch]::Frequency",
            "else{[math]::Floor(\$mono)}",
            "__SHINMON_V1__",
        )
        for (token in requiredTokens) {
            assertTrue(decoded.contains(token), "Windows probe missing required PR #1055 R2 token: $token")
        }

        val forbiddenSlowCmdlets = listOf(
            "Win32_Processor",
            "Get-CimInstance",
            "Get-NetAdapterStatistics",
            "Get-PSDrive",
            "Get-Process",
            "Sort-Object",
        )
        for (forbidden in forbiddenSlowCmdlets) {
            assertFalse(decoded.contains(forbidden), "Windows probe must NOT use slow cmdlet: $forbidden")
        }

        val posix = HostMonitorProbe.posixScript
        for (marker in listOf("__SHINMON_V1__", "/proc/stat", "/proc/meminfo", "/proc/net/dev", "vm_stat", "sysctl")) {
            assertTrue(posix.contains(marker), "POSIX probe missing $marker")
        }
        assertFalse(posix.contains("\\\\"), "no double backslash (fish single-quote safety)")
        assertTrue(HostMonitorProbe.posixCommand.startsWith("/bin/sh -c '"))
    }

    @Test
    fun `parses Linux macOS and Windows snapshots with counter-wrap and clock-jump guards`() {
        val linux1 = """
            __SHINMON_V1__
            __SHINMON_OS__
            Linux
            __SHINMON_TS__
            1800000000
            __SHINMON_HOST__
            prod-1
            __SHINMON_PLATFORM__
            Linux 6.8.0 aarch64
            __SHINMON_CORES__
            8
            __SHINMON_UPTIME__
            1000.00 8000.00
            __SHINMON_LOAD__
            1.42 1.18 0.94
            __SHINMON_CPU_LINUX__
            cpu  1000 50 300 8000 100 10 20 5 0 0
            __SHINMON_MEM_LINUX__
            MemTotal:       33554432 kB
            MemAvailable:   10485760 kB
            SwapTotal:       4194304 kB
            SwapFree:        4194304 kB
            __SHINMON_NET_LINUX__
            eth0 1000000 500000
            lo 999999999 999999999
            docker0 888888888 888888888
            __SHINMON_DISK__
            /	500000000	350000000	150000000
            /boot/efi	524288	6000	518288
            __SHINMON_PROC__
              4821 deploy   142.0 1887436 worker
            __SHINMON_PROCMEM__
              2001 postgres   3.0 4194304 postgres
        """.trimIndent()
        val linux2 = linux1
            .replace("1000.00 8000.00", "1002.00 8016.00")
            .replace("cpu  1000 50 300 8000 100 10 20 5 0 0", "cpu  1250 50 430 8620 100 10 20 5 0 0")
            .replace("eth0 1000000 500000", "eth0 13000000 2500000")

        val engine = HostMonitorDeltaEngine()
        val raw1 = HostMonitorParser.parse(linux1, receivedAtSeconds = 10.0)!!
        val raw2 = HostMonitorParser.parse(linux2, receivedAtSeconds = 12.0)!!

        val tick0 = engine.ingest(raw1)
        assertNull(tick0.cpuPercent)
        assertNull(tick0.network.rxBytesPerSecond)
        assertEquals(listOf("/"), tick0.disks.map { it.mount })
        assertEquals(listOf(4821, 2001), tick0.topProcesses(HostMonitorProcessSort.CPU).map { it.pid })
        assertEquals(listOf(2001, 4821), tick0.topProcesses(HostMonitorProcessSort.MEMORY).map { it.pid })

        val tick1 = engine.ingest(raw2)
        assertEquals(38.0, tick1.cpuPercent!!, 0.001)
        assertEquals(6_000_000.0, tick1.network.rxBytesPerSecond!!, 0.01)
        assertEquals(1_000_000.0, tick1.network.txBytesPerSecond!!, 0.01)

        // macOS system volume filtering & APFS container math
        val sysVolMount = "/System/" + "Volumes/VM"
        val recoveryMount = "/Vol" + "umes/Recovery"
        val darwin = """
            __SHINMON_V1__
            __SHINMON_OS__
            Darwin
            __SHINMON_TS__
            1800000000
            __SHINMON_HOST__
            studio.local
            __SHINMON_PLATFORM__
            macOS 26.1 (arm64)
            __SHINMON_CORES__
            10
            __SHINMON_UPTIME__
            { sec = 1799000000, usec = 123456 }
            __SHINMON_CPU_DARWIN__
            250.5
            __SHINMON_MEM_DARWIN__
            34359738368
            Mach Virtual Memory Statistics: (page size of 16384 bytes)
            Pages active:                            600000.
            Pages wired down:                        250000.
            Pages occupied by compressor:            150000.
            total = 2048.00M  used = 1024.50M  free = 1023.50M  (encrypted)
            __SHINMON_NET_DARWIN__
            en0 5000000 400000
            awdl0 99999 99999
            __SHINMON_DISK__
            /	971350180	11000000	400000000
            $sysVolMount	971350180	2097152	400000000
            $recoveryMount	971350180	2941576	400000000
            __SHINMON_PROC__
              412 dev   98.5 1887436 Helper App
        """.trimIndent()
        val darwinSnap = HostMonitorDeltaEngine().ingest(HostMonitorParser.parse(darwin, receivedAtSeconds = 100.0)!!)
        assertEquals(25.05, darwinSnap.cpuPercent!!, 0.001)
        assertEquals(listOf("/"), darwinSnap.disks.map { it.mount })
        assertEquals((971_350_180L - 400_000_000L) * 1024L, darwinSnap.disks[0].usedBytes)

        // Windows delta + counter reset + clock jump guard
        val winEngine = HostMonitorDeltaEngine()
        val w1 = windowsFixture(mono = "5000.000", rx = 10_000_000, tx = 2_000_000, cpuSec = "10.00")
        val w2 = windowsFixture(mono = "5002.000", rx = 14_000_000, tx = 3_000_000, cpuSec = "11.00")
        val wReset = windowsFixture(mono = "5004.000", rx = 1_000, tx = 500, cpuSec = "11.50")
        val wJump = windowsFixture(mono = "5004.100", rx = 900_000_000, tx = 90_000_000, cpuSec = "12.50")

        val wt0 = winEngine.ingest(HostMonitorParser.parse(w1, 1.0)!!)
        assertEquals(37.0, wt0.cpuPercent!!, 0.001)
        assertNull(wt0.processes.first { it.pid == 4321 }.cpuPercent)

        val wt1 = winEngine.ingest(HostMonitorParser.parse(w2, 3.0)!!)
        assertEquals(2_000_000.0, wt1.network.rxBytesPerSecond!!, 0.01)
        assertEquals(500_000.0, wt1.network.txBytesPerSecond!!, 0.01)
        assertEquals(50.0, wt1.processes.first { it.pid == 4321 }.cpuPercent!!, 0.01)

        val wtReset = winEngine.ingest(HostMonitorParser.parse(wReset, 5.0)!!)
        assertNull(wtReset.network.rxBytesPerSecond, "counter wrap must produce null, never negative/underflow")

        val wtJump = winEngine.ingest(HostMonitorParser.parse(wJump, 5.1)!!)
        assertNull(wtJump.network.rxBytesPerSecond, "delta t <= 0.2s must produce null")
    }

    @Test
    fun `HostMonitorCollector runs on-demand 10s exec refreshes and self-heals stale POSIX platform to Windows`() = runTest {
        val clock = ManualClock(10_000L)
        var persistedPlatform: ServerPlatform? = ServerPlatform.LINUX
        val commands = mutableListOf<String>()
        val timeouts = mutableListOf<Long>()
        var tick = 0

        val collector = HostMonitorCollector(
            knownPlatform = { persistedPlatform },
            clock = clock,
            onPlatformDetected = { detected -> persistedPlatform = detected },
            exec = { command, timeoutMs ->
                commands += command
                timeouts += timeoutMs
                if (command == HostMonitorProbe.windowsCommand) {
                    tick += 1
                    val out = if (tick == 1) {
                        windowsFixture(mono = "100.000", rx = 1_000_000, tx = 200_000, cpuSec = "5.00")
                    } else {
                        windowsFixture(mono = "102.000", rx = 5_000_000, tx = 600_000, cpuSec = "6.00")
                    }
                    SshExecResult(0, out.toByteArray(Charsets.UTF_8), ByteArray(0))
                } else {
                    SshExecResult(1, ByteArray(0), "'/bin/sh' is not recognized".toByteArray(Charsets.UTF_8))
                }
            },
        )

        val snap1 = collector.refresh()
        assertEquals(HostMonitorPlatform.WINDOWS, snap1.platform)
        assertEquals(ServerPlatform.WINDOWS, persistedPlatform, "stale Linux platform self-healed to Windows")
        assertEquals(listOf(HostMonitorProbe.posixCommand, HostMonitorProbe.windowsCommand), commands)
        assertTrue(timeouts.all { it == HostMonitorCollector.DEFAULT_TIMEOUT_MS })

        clock.advanceBy(2_000L)
        val snap2 = collector.refresh()
        assertEquals(3, commands.size, "subsequent refresh goes straight to Windows probe")
        assertEquals(HostMonitorProbe.windowsCommand, commands.last())
        assertEquals(2_000_000.0, snap2.network.rxBytesPerSecond!!, 0.01)
        assertNotNull(snap2.processes.first { it.pid == 4321 }.cpuPercent)

        val transportFailing = HostMonitorCollector(
            exec = { _, _ -> throw SshException.IoError("disconnected") },
        )
        assertThrows(HostMonitorException.Transport::class.java) {
            kotlinx.coroutines.runBlocking { transportFailing.refresh() }
        }

        val unmarkedFailing = HostMonitorCollector(
            exec = { _, _ -> SshExecResult(0, "permission denied".toByteArray(), ByteArray(0)) },
        )
        assertThrows(HostMonitorException.InvalidResponse::class.java) {
            kotlinx.coroutines.runBlocking { unmarkedFailing.refresh() }
        }
    }

    private fun windowsFixture(mono: String, rx: Long, tx: Long, cpuSec: String): String = """
        __SHINMON_V1__
        __SHINMON_OS__
        Windows
        __SHINMON_TS__
        1800000000
        __SHINMON_HOST__
        WIN-BUILD
        __SHINMON_PLATFORM__
        Microsoft Windows 11 Pro 10.0.26100 (AMD64)
        __SHINMON_CORES__
        16
        __SHINMON_UPTIME__
        86400
        __SHINMON_MONO__
        $mono
        __SHINMON_CPU_WINDOWS__
        37
        __SHINMON_MEM_WINDOWS__
        TotalVisibleMemorySize 33554432
        FreePhysicalMemory 8388608
        __SHINMON_NET_WINDOWS__
        Ethernet 2	$rx	$tx
        Loopback Pseudo-Interface 1	100	100
        __SHINMON_DISK__
        C:\	976562500	500000000	476562500
        __SHINMON_PROC_WINDOWS__
        4321		$cpuSec	2097152	chrome
        4			1024	System
    """.trimIndent()
}
