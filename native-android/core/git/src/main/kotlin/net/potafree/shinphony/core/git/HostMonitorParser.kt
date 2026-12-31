package net.potafree.shinphony.core.git

import java.util.Locale

object HostMonitorParser {
    private val WHITESPACE_SPLIT = Regex("""[ \t]+""")
    private val APPLE_PEER_LINK_REGEX = Regex("""^(ap|nan)[0-9]+\*?$""")
    private val VIRTUAL_PREFIXES = listOf(
        "lo", "docker", "veth", "br-", "virbr", "tun", "tap", "awdl", "llw", "utun",
        "gif", "stf", "anpi", "bridge", "vethernet", "isatap", "teredo", "loopback",
    )
    private val SYSTEM_MOUNT_ROOTS = listOf(
        "/boot", "/snap", "/run", "/dev", "/sys", "/proc", "/var/lib/docker", "/var/snap",
    )
    private val MAC_SYSTEM_VOLUMES_PREFIX = listOf("/System/", "Volumes/").joinToString("")
    private val MAC_RECOVERY_MOUNT = listOf("/Vol", "umes/Recovery").joinToString("")

    fun hasProbeMarker(text: String): Boolean =
        text.lineSequence().any { it.trim() == HostMonitorProbe.MARKER }

    fun parse(text: String, receivedAtSeconds: Double): HostMonitorRawSample? {
        val sections = splitSections(text)
        if (!sections.containsKey(HostMonitorProbe.MARKER)) return null
        fun lines(name: String): List<String> = sections["__SHINMON_${name}__"].orEmpty()
        fun first(name: String): String = lines(name).firstOrNull().orEmpty()

        val os = first("OS").lowercase(Locale.ROOT)
        val platform = when {
            os == "linux" || sections.containsKey("__SHINMON_CPU_LINUX__") -> HostMonitorPlatform.LINUX
            os == "darwin" -> HostMonitorPlatform.DARWIN
            os == "windows" -> HostMonitorPlatform.WINDOWS
            else -> HostMonitorPlatform.UNKNOWN
        }

        val timestamp = first("TS").trim().toLongOrNull()
        val cores = (first("CORES").trim().toIntOrNull() ?: 1).coerceAtLeast(1)
        val load = parseLoad(first("LOAD"))
        val disks = parseDisks(lines("DISK"), platform)

        var uptimeSeconds: Double? = null
        var monotonicSeconds: Double? = null
        var cpu: HostMonitorCpuReading? = null
        var memory: HostMonitorMemory? = null
        var interfaces: List<HostMonitorInterfaceCounters> = emptyList()
        var processes: List<HostMonitorProcess> = emptyList()

        when (platform) {
            HostMonitorPlatform.LINUX, HostMonitorPlatform.UNKNOWN -> {
                val uptime = first("UPTIME").trim().split(WHITESPACE_SPLIT).firstOrNull()?.toDoubleOrNull()
                uptimeSeconds = uptime
                monotonicSeconds = uptime
                cpu = parseLinuxCpu(first("CPU_LINUX"))
                memory = parseLinuxMemory(lines("MEM_LINUX"))
                interfaces = parseInterfaces(lines("NET_LINUX"), tabSeparated = false)
                processes = mergeProcesses(parsePosixProcesses(lines("PROC")), parsePosixProcesses(lines("PROCMEM")))
            }
            HostMonitorPlatform.DARWIN -> {
                val boot = parseDarwinBootSeconds(first("UPTIME"))
                if (boot != null && timestamp != null && timestamp >= boot) {
                    uptimeSeconds = (timestamp - boot).toDouble()
                }
                memory = parseDarwinMemory(lines("MEM_DARWIN"))
                interfaces = parseInterfaces(lines("NET_DARWIN"), tabSeparated = false)
                processes = mergeProcesses(parsePosixProcesses(lines("PROC")), parsePosixProcesses(lines("PROCMEM")))
                val sum = first("CPU_DARWIN").trim().toDoubleOrNull()
                    ?: processes.sumOf { it.cpuPercent ?: 0.0 }
                cpu = HostMonitorCpuReading.InstantPercent(clampPercent(sum / cores.toDouble()))
            }
            HostMonitorPlatform.WINDOWS -> {
                uptimeSeconds = first("UPTIME").trim().toDoubleOrNull()
                monotonicSeconds = first("MONO").trim().toDoubleOrNull()
                first("CPU_WINDOWS").trim().toDoubleOrNull()?.let { loadPct ->
                    cpu = HostMonitorCpuReading.InstantPercent(clampPercent(loadPct))
                }
                memory = parseWindowsMemory(lines("MEM_WINDOWS"))
                interfaces = parseInterfaces(lines("NET_WINDOWS"), tabSeparated = true)
                processes = mergeProcesses(
                    parseWindowsProcesses(lines("PROC_WINDOWS")),
                    parseWindowsProcesses(lines("PROCMEM_WINDOWS")),
                )
            }
        }

        return HostMonitorRawSample(
            platform = platform,
            timestamp = timestamp,
            hostname = first("HOST"),
            platformDescription = first("PLATFORM"),
            cores = cores,
            uptimeSeconds = uptimeSeconds,
            monotonicSeconds = monotonicSeconds,
            load = load,
            cpu = cpu,
            memory = memory,
            interfaces = interfaces,
            disks = disks,
            processes = processes,
            receivedAtSeconds = receivedAtSeconds,
        )
    }

    fun isVirtualInterface(name: String): Boolean {
        val lower = name.lowercase(Locale.ROOT)
        if (VIRTUAL_PREFIXES.any { lower.startsWith(it) }) return true
        if ("loopback" in lower || "pseudo-interface" in lower) return true
        return APPLE_PEER_LINK_REGEX.matches(lower)
    }

    fun isSystemMount(mount: String): Boolean {
        if (mount.startsWith(MAC_SYSTEM_VOLUMES_PREFIX) ||
            mount.startsWith("/private/") ||
            mount == MAC_RECOVERY_MOUNT ||
            mount.startsWith("/Library/Developer/CoreSimulator/")
        ) {
            return true
        }
        return SYSTEM_MOUNT_ROOTS.any { root -> mount == root || mount.startsWith("$root/") }
    }

    private fun splitSections(text: String): Map<String, List<String>> {
        val sections = linkedMapOf<String, MutableList<String>>()
        var current: String? = null
        for (rawLine in text.split('\n')) {
            val line = rawLine.removeSuffix("\r")
            val trimmed = line.trim()
            if (trimmed.startsWith("__SHINMON_") && trimmed.endsWith("__") && trimmed.length > 12 && ' ' !in trimmed) {
                current = trimmed
                sections.putIfAbsent(trimmed, mutableListOf())
                continue
            }
            val key = current ?: continue
            if (trimmed.isEmpty()) continue
            sections.getValue(key).add(line)
        }
        return sections
    }

    private fun fields(line: String): List<String> =
        line.trim().takeIf { it.isNotEmpty() }?.split(WHITESPACE_SPLIT).orEmpty()

    private fun clampPercent(value: Double): Double =
        if (value.isFinite()) value.coerceIn(0.0, 100.0) else 0.0

    private fun parseLoad(line: String): HostMonitorLoad? {
        val values = fields(line).mapNotNull { it.toDoubleOrNull() }
        if (values.size < 3) return null
        return HostMonitorLoad(values[0], values[1], values[2])
    }

    private fun parseLinuxCpu(line: String): HostMonitorCpuReading? {
        val parts = fields(line)
        if (parts.firstOrNull() != "cpu") return null
        val values = parts.drop(1).take(8).mapNotNull { it.toLongOrNull() }
        if (values.size < 4) return null
        val total = values.sum()
        val idle = values[3] + (if (values.size > 4) values[4] else 0L)
        return HostMonitorCpuReading.Counters(active = (total - idle).coerceAtLeast(0L), total = total)
    }

    private fun parseKeyedLongs(lines: List<String>): Map<String, Long> {
        val map = linkedMapOf<String, Long>()
        for (line in lines) {
            val parts = fields(line)
            if (parts.size < 2) continue
            val key = parts[0].removeSuffix(":")
            parts[1].toLongOrNull()?.let { map[key] = it }
        }
        return map
    }

    private fun parseLinuxMemory(lines: List<String>): HostMonitorMemory? {
        val kb = parseKeyedLongs(lines)
        val total = kb["MemTotal"]?.takeIf { it > 0L } ?: return null
        val available = kb["MemAvailable"]
            ?: ((kb["MemFree"] ?: 0L) + (kb["Buffers"] ?: 0L) + (kb["Cached"] ?: 0L))
        val used = (total - available).coerceAtLeast(0L)
        val swapTotal = kb["SwapTotal"]
        val swapUsed = swapTotal?.let { st ->
            val sf = (kb["SwapFree"] ?: st).coerceAtMost(st)
            (st - sf).coerceAtLeast(0L) * 1024L
        }
        return HostMonitorMemory(
            totalBytes = total * 1024L,
            usedBytes = used * 1024L,
            swapTotalBytes = swapTotal?.times(1024L),
            swapUsedBytes = swapUsed,
        )
    }

    private fun parseDarwinMemory(lines: List<String>): HostMonitorMemory? {
        val total = lines.firstNotNullOfOrNull { it.trim().toLongOrNull() }?.takeIf { it > 0L } ?: return null
        var pageSize = 4096L
        val pages = linkedMapOf<String, Long>()
        var swapTotal: Long? = null
        var swapUsed: Long? = null
        for (line in lines) {
            val pageSizeIdx = line.indexOf("page size of ")
            if (pageSizeIdx >= 0) {
                val digits = line.substring(pageSizeIdx + "page size of ".length).takeWhile { it.isDigit() }
                digits.toLongOrNull()?.let { pageSize = it }
            } else if ("total =" in line) {
                swapTotal = parseSwapSize(line, "total")
                swapUsed = parseSwapSize(line, "used")
            } else {
                val colon = line.indexOf(':')
                if (colon >= 0) {
                    val key = line.substring(0, colon).trim()
                    val digits = line.substring(colon + 1).trim(' ', '.')
                    digits.toLongOrNull()?.let { pages[key] = it }
                }
            }
        }
        val usedPages = (pages["Pages active"] ?: 0L) +
            (pages["Pages wired down"] ?: 0L) +
            (pages["Pages occupied by compressor"] ?: 0L)
        return HostMonitorMemory(
            totalBytes = total,
            usedBytes = (usedPages * pageSize).coerceAtMost(total),
            swapTotalBytes = swapTotal,
            swapUsedBytes = swapUsed,
        )
    }

    private fun parseSwapSize(line: String, key: String): Long? {
        val marker = "$key = "
        val idx = line.indexOf(marker)
        if (idx < 0) return null
        val token = line.substring(idx + marker.length).takeWhile { !it.isWhitespace() }
        if (token.length < 2) return null
        val unit = token.last()
        val value = token.dropLast(1).toDoubleOrNull() ?: return null
        val scale = when (unit) {
            'K' -> 1024.0
            'M' -> 1_048_576.0
            'G' -> 1_073_741_824.0
            else -> return null
        }
        return (value * scale).toLong()
    }

    private fun parseWindowsMemory(lines: List<String>): HostMonitorMemory? {
        val kb = parseKeyedLongs(lines)
        val total = kb["TotalVisibleMemorySize"]?.takeIf { it > 0L } ?: return null
        val free = (kb["FreePhysicalMemory"] ?: 0L).coerceAtMost(total)
        val swapTotal = kb["SizeStoredInPagingFiles"]
        val swapUsed = swapTotal?.let { st ->
            val sf = (kb["FreeSpaceInPagingFiles"] ?: st).coerceAtMost(st)
            (st - sf).coerceAtLeast(0L) * 1024L
        }
        return HostMonitorMemory(
            totalBytes = total * 1024L,
            usedBytes = (total - free).coerceAtLeast(0L) * 1024L,
            swapTotalBytes = swapTotal?.times(1024L),
            swapUsedBytes = swapUsed,
        )
    }

    private fun parseDarwinBootSeconds(line: String): Long? {
        val marker = "sec = "
        val idx = line.indexOf(marker)
        if (idx < 0) return null
        return line.substring(idx + marker.length).takeWhile { it.isDigit() }.toLongOrNull()
    }

    private fun parseInterfaces(lines: List<String>, tabSeparated: Boolean): List<HostMonitorInterfaceCounters> {
        val seen = linkedSetOf<String>()
        val result = mutableListOf<HostMonitorInterfaceCounters>()
        for (line in lines) {
            val parts = if (tabSeparated) line.split('\t') else fields(line)
            if (parts.size < 3) continue
            val name = parts[0].trim()
            if (name.isEmpty() || isVirtualInterface(name) || name in seen) continue
            val rx = parts[1].trim().toLongOrNull() ?: continue
            val tx = parts[2].trim().toLongOrNull() ?: continue
            seen += name
            result += HostMonitorInterfaceCounters(name = name, rxBytes = rx, txBytes = tx)
        }
        return result
    }

    private fun parseDisks(lines: List<String>, platform: HostMonitorPlatform): List<HostMonitorDisk> {
        val seen = linkedSetOf<String>()
        val result = mutableListOf<HostMonitorDisk>()
        for (line in lines) {
            val parts = line.split('\t')
            if (parts.size < 4) continue
            val mount = parts[0]
            val total = parts[1].trim().toLongOrNull()?.takeIf { it > 0L } ?: continue
            var used = parts[2].trim().toLongOrNull() ?: continue
            val available = parts[3].trim().toLongOrNull() ?: continue
            if (mount.isEmpty() || isSystemMount(mount) || mount in seen) continue
            if (platform == HostMonitorPlatform.DARWIN) {
                used = (total - available).coerceAtLeast(0L)
            }
            seen += mount
            result += HostMonitorDisk(
                mount = mount,
                totalBytes = total * 1024L,
                usedBytes = used * 1024L,
                availableBytes = available * 1024L,
            )
        }
        return result
    }

    private fun parsePosixProcesses(lines: List<String>): List<HostMonitorProcess> =
        lines.mapNotNull { line ->
            val trimmed = line.trim()
            if (trimmed.isEmpty()) return@mapNotNull null
            val parts = trimmed.split(WHITESPACE_SPLIT, limit = 5)
            if (parts.size < 5) return@mapNotNull null
            val pid = parts[0].toIntOrNull() ?: return@mapNotNull null
            val rssKb = parts[3].toLongOrNull() ?: return@mapNotNull null
            val command = parts[4].trim()
            if (command.isEmpty()) return@mapNotNull null
            HostMonitorProcess(
                pid = pid,
                user = parts[1],
                command = command,
                cpuPercent = parts[2].toDoubleOrNull(),
                residentBytes = rssKb * 1024L,
            )
        }

    private fun parseWindowsProcesses(lines: List<String>): List<HostMonitorProcess> =
        lines.mapNotNull { line ->
            val parts = line.split('\t')
            if (parts.size < 5) return@mapNotNull null
            val pid = parts[0].trim().toIntOrNull() ?: return@mapNotNull null
            val command = parts.drop(4).joinToString("\t").trim()
            if (command.isEmpty()) return@mapNotNull null
            val workingSetKb = parts[3].trim().toLongOrNull() ?: 0L
            HostMonitorProcess(
                pid = pid,
                user = parts[1],
                command = command,
                cpuPercent = null,
                residentBytes = workingSetKb * 1024L,
                cpuSeconds = parts[2].trim().toDoubleOrNull(),
            )
        }

    private fun mergeProcesses(
        primary: List<HostMonitorProcess>,
        secondary: List<HostMonitorProcess>,
    ): List<HostMonitorProcess> {
        val seen = linkedSetOf<Int>()
        return (primary + secondary).filter { seen.add(it.pid) }
    }
}

/**
 * Computes CPU, network RX/TX, and Windows process CPU rates across consecutive
 * samples. Discards any delta where a counter wrapped backwards, total did not
 * advance, or `Δt <= 0.2s` (never emitting negative values or wrap spikes).
 */
class HostMonitorDeltaEngine {
    private val lock = Any()
    private var previous: HostMonitorRawSample? = null

    fun reset() {
        synchronized(lock) {
            previous = null
        }
    }

    fun ingest(sample: HostMonitorRawSample): HostMonitorSnapshot {
        val prior = synchronized(lock) {
            val prev = previous
            previous = sample
            prev
        }
        val interval = prior?.let { computeInterval(it, sample) }

        val cpuPercent: Double? = when (val reading = sample.cpu) {
            is HostMonitorCpuReading.InstantPercent -> reading.percent
            is HostMonitorCpuReading.Counters -> {
                val old = prior?.cpu as? HostMonitorCpuReading.Counters
                if (old != null && interval != null && reading.total > old.total && reading.active >= old.active) {
                    val deltaActive = reading.active - old.active
                    val deltaTotal = reading.total - old.total
                    ((deltaActive.toDouble() / deltaTotal.toDouble()) * 100.0).coerceAtMost(100.0)
                } else {
                    null
                }
            }
            null -> null
        }

        val busiestInterface = sample.interfaces.maxByOrNull { it.rxBytes + it.txBytes }?.name
        var rxRate: Double? = null
        var txRate: Double? = null
        if (prior != null && interval != null) {
            val oldMap = LinkedHashMap<String, HostMonitorInterfaceCounters>()
            for (iface in prior.interfaces) {
                oldMap.putIfAbsent(iface.name, iface)
            }
            var rxDelta = 0L
            var txDelta = 0L
            var valid = true
            for (counters in sample.interfaces) {
                val before = oldMap[counters.name] ?: continue
                if (counters.rxBytes < before.rxBytes || counters.txBytes < before.txBytes) {
                    valid = false
                    break
                }
                rxDelta += counters.rxBytes - before.rxBytes
                txDelta += counters.txBytes - before.txBytes
            }
            if (valid) {
                rxRate = rxDelta.toDouble() / interval
                txRate = txDelta.toDouble() / interval
            }
        }

        val processes = if (sample.platform == HostMonitorPlatform.WINDOWS) {
            val oldByPid = LinkedHashMap<Int, HostMonitorProcess>()
            for (proc in prior?.processes.orEmpty()) {
                oldByPid.putIfAbsent(proc.pid, proc)
            }
            sample.processes.map { proc ->
                val beforeCpu = oldByPid[proc.pid]?.cpuSeconds
                val nowCpu = proc.cpuSeconds
                val pct = if (interval != null && nowCpu != null && beforeCpu != null && nowCpu >= beforeCpu) {
                    ((nowCpu - beforeCpu) / interval) * 100.0
                } else {
                    null
                }
                proc.copy(cpuPercent = pct)
            }
        } else {
            sample.processes
        }

        return HostMonitorSnapshot(
            platform = sample.platform,
            hostname = sample.hostname,
            platformDescription = sample.platformDescription,
            cores = sample.cores,
            uptimeSeconds = sample.uptimeSeconds,
            load = sample.load,
            cpuPercent = cpuPercent,
            memory = sample.memory,
            network = HostMonitorNetwork(
                interfaceName = busiestInterface,
                rxBytesPerSecond = rxRate,
                txBytesPerSecond = txRate,
            ),
            disks = sample.disks,
            processes = processes,
        )
    }

    private fun computeInterval(old: HostMonitorRawSample, current: HostMonitorRawSample): Double? {
        val delta = if (old.monotonicSeconds != null && current.monotonicSeconds != null) {
            current.monotonicSeconds - old.monotonicSeconds
        } else {
            current.receivedAtSeconds - old.receivedAtSeconds
        }
        return if (delta.isFinite() && delta > MINIMUM_INTERVAL_SECONDS) delta else null
    }

    companion object {
        const val MINIMUM_INTERVAL_SECONDS: Double = 0.2
    }
}
