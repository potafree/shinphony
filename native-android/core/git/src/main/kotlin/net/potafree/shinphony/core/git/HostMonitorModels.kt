package net.potafree.shinphony.core.git

import net.potafree.shinphony.core.models.server.ServerPlatform

enum class HostMonitorPlatform {
    LINUX,
    DARWIN,
    WINDOWS,
    UNKNOWN,
    ;

    fun toServerPlatform(): ServerPlatform = when (this) {
        LINUX -> ServerPlatform.LINUX
        DARWIN -> ServerPlatform.DARWIN
        WINDOWS -> ServerPlatform.WINDOWS
        UNKNOWN -> ServerPlatform.UNKNOWN
    }
}

data class HostMonitorLoad(
    val one: Double,
    val five: Double,
    val fifteen: Double,
)

data class HostMonitorMemory(
    val totalBytes: Long,
    val usedBytes: Long,
    val swapTotalBytes: Long? = null,
    val swapUsedBytes: Long? = null,
) {
    val usedFraction: Double
        get() = if (totalBytes <= 0L) 0.0 else (usedBytes.toDouble() / totalBytes.toDouble()).coerceIn(0.0, 1.0)
}

data class HostMonitorInterfaceCounters(
    val name: String,
    val rxBytes: Long,
    val txBytes: Long,
)

data class HostMonitorDisk(
    val mount: String,
    val totalBytes: Long,
    val usedBytes: Long,
    val availableBytes: Long,
) {
    val usedFraction: Double
        get() {
            val denom = usedBytes + availableBytes
            return if (denom <= 0L) 0.0 else (usedBytes.toDouble() / denom.toDouble()).coerceIn(0.0, 1.0)
        }
}

data class HostMonitorProcess(
    val pid: Int,
    val user: String,
    val command: String,
    val cpuPercent: Double?,
    val residentBytes: Long,
    val cpuSeconds: Double? = null,
)

enum class HostMonitorProcessSort {
    CPU,
    MEMORY,
}

sealed interface HostMonitorCpuReading {
    data class Counters(val active: Long, val total: Long) : HostMonitorCpuReading
    data class InstantPercent(val percent: Double) : HostMonitorCpuReading
}

data class HostMonitorRawSample(
    val platform: HostMonitorPlatform,
    val timestamp: Long? = null,
    val hostname: String,
    val platformDescription: String,
    val cores: Int,
    val uptimeSeconds: Double? = null,
    val monotonicSeconds: Double? = null,
    val load: HostMonitorLoad? = null,
    val cpu: HostMonitorCpuReading? = null,
    val memory: HostMonitorMemory? = null,
    val interfaces: List<HostMonitorInterfaceCounters> = emptyList(),
    val disks: List<HostMonitorDisk> = emptyList(),
    val processes: List<HostMonitorProcess> = emptyList(),
    val receivedAtSeconds: Double,
)

data class HostMonitorNetwork(
    val interfaceName: String? = null,
    val rxBytesPerSecond: Double? = null,
    val txBytesPerSecond: Double? = null,
)

data class HostMonitorSnapshot(
    val platform: HostMonitorPlatform,
    val hostname: String,
    val platformDescription: String,
    val cores: Int,
    val uptimeSeconds: Double?,
    val load: HostMonitorLoad?,
    val cpuPercent: Double?,
    val memory: HostMonitorMemory?,
    val network: HostMonitorNetwork,
    val disks: List<HostMonitorDisk>,
    val processes: List<HostMonitorProcess>,
) {
    fun topProcesses(sort: HostMonitorProcessSort, limit: Int = 8): List<HostMonitorProcess> {
        val sorted = processes.sortedWith { lhs, rhs ->
            val lc = lhs.cpuPercent ?: -1.0
            val rc = rhs.cpuPercent ?: -1.0
            when (sort) {
                HostMonitorProcessSort.CPU -> {
                    val c = rc.compareTo(lc)
                    if (c != 0) return@sortedWith c
                    val m = rhs.residentBytes.compareTo(lhs.residentBytes)
                    if (m != 0) return@sortedWith m
                }
                HostMonitorProcessSort.MEMORY -> {
                    val m = rhs.residentBytes.compareTo(lhs.residentBytes)
                    if (m != 0) return@sortedWith m
                    val c = rc.compareTo(lc)
                    if (c != 0) return@sortedWith c
                }
            }
            lhs.pid.compareTo(rhs.pid)
        }
        return sorted.take(limit.coerceAtLeast(0))
    }
}
