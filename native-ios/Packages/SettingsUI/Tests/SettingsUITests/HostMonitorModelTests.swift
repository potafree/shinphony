import Foundation
import XCTest
@testable import SettingsUI

// MARK: - Fixtures

private enum HostMonitorFixtures {
    static func linux(uptime: String, cpu: String, eth0: (UInt64, UInt64), wlan0: (UInt64, UInt64), noise: UInt64) -> String {
        """
        __SHINMON_V1__
        __SHINMON_OS__
        Linux
        __SHINMON_TS__
        1800000000
        __SHINMON_HOST__
        prod-1
        __SHINMON_PLATFORM__
        Linux 6.8.0-45-generic aarch64
        __SHINMON_CORES__
        8
        __SHINMON_UPTIME__
        \(uptime) 9000000.00
        __SHINMON_LOAD__
        1.42 1.18 0.94
        __SHINMON_CPU_LINUX__
        \(cpu)
        __SHINMON_MEM_LINUX__
        MemTotal:       33554432 kB
        MemFree:         2097152 kB
        MemAvailable:   10485760 kB
        Buffers:          524288 kB
        Cached:          8388608 kB
        SwapTotal:       4194304 kB
        SwapFree:        4194304 kB
        __SHINMON_NET_LINUX__
        eth0 \(eth0.0) \(eth0.1)
        lo \(noise) \(noise)
        docker0 \(noise) \(noise)
        veth12ab \(noise) \(noise)
        wlan0 \(wlan0.0) \(wlan0.1)
        __SHINMON_DISK__
        /\t500000000\t350000000\t150000000
        /mnt/data\t1000000000\t100000000\t900000000
        /boot/efi\t524288\t6000\t518288
        /snap/core/123\t100000\t100000\t0
        __SHINMON_PROC__
          4821 deploy   142.0 1887436 claude
         51004 deploy    64.5  626688 vitest
             1 root      0.1   12000 systemd
        __SHINMON_PROCMEM__
          2001 postgres   3.0 4194304 postgres
          4821 deploy   142.0 1887436 claude
        """
    }

    static func darwin(en0: (UInt64, UInt64)) -> String {
        """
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
        { sec = 1799000000, usec = 123456 } Mon Dec  7 10:00:00 2026
        __SHINMON_LOAD__
        2.10 1.80 1.50
        __SHINMON_CPU_DARWIN__
        250.5
        __SHINMON_MEM_DARWIN__
        34359738368
        Mach Virtual Memory Statistics: (page size of 16384 bytes)
        Pages free:                               50000.
        Pages active:                            600000.
        Pages inactive:                          580000.
        Pages speculative:                        10000.
        Pages throttled:                              0.
        Pages wired down:                        250000.
        Pages purgeable:                          20000.
        "Translation faults":                 123456789.
        Pages copy-on-write:                    1234567.
        Anonymous pages:                         890000.
        Pages stored in compressor:              400000.
        Pages occupied by compressor:            150000.
        Swapins:                                      0.
        Swapouts:                                     0.
        total = 2048.00M  used = 1024.50M  free = 1023.50M  (encrypted)
        __SHINMON_NET_DARWIN__
        en0 \(en0.0) \(en0.1)
        lo0 777777 777777
        awdl0 888888 888888
        utun3 999999 999999
        en1 0 0
        ap1 124650574 293939389
        nan0* 0 0
        __SHINMON_DISK__
        /\t971350180\t11000000\t400000000
        /System/Volumes/VM\t971350180\t2097152\t400000000
        /System/Volumes/Preboot\t971350180\t6000000\t400000000
        /System/Volumes/Data\t971350180\t500000000\t400000000
        /Volumes/Recovery\t971350180\t2941576\t400000000
        /Volumes/work\t3906250000\t2000000000\t1906250000
        /private/var/run/com.apple.security.cryptexd/mnt/com.apple.MobileAsset.MetalToolchain\t3221504\t3098920\t109136
        /Volumes/work Passport\t1953125000\t100000000\t1853125000
        __SHINMON_PROC__
          412 alice   98.5 1887436 Google Chrome Helper
          88 _windowserver 40.0  409600 WindowServer
        __SHINMON_PROCMEM__
          977 alice    2.0 6291456 Xcode
          412 alice   98.5 1887436 Google Chrome Helper
        """
    }

    static func windows(mono: String, ethernet: (UInt64, UInt64), chromeCPU: String, defenderCPU: String) -> String {
        """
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
        \(mono)
        __SHINMON_CPU_WINDOWS__
        37
        __SHINMON_MEM_WINDOWS__
        TotalVisibleMemorySize 33554432
        FreePhysicalMemory 8388608
        SizeStoredInPagingFiles 4194304
        FreeSpaceInPagingFiles 3145728
        __SHINMON_NET_WINDOWS__
        Ethernet 2\t\(ethernet.0)\t\(ethernet.1)
        Loopback Pseudo-Interface 1\t100\t100
        vEthernet (WSL)\t500\t500
        __SHINMON_DISK__
        C:\\\t976562500\t500000000\t476562500
        D:\\\t1953125000\t1000000000\t953125000
        __SHINMON_PROC_WINDOWS__
        4321\t\t\(chromeCPU)\t2097152\tchrome
        888\t\t\(defenderCPU)\t1048576\tMsMpEng
        """
    }
}

// MARK: - Virtual clock

/// A clock that only moves when the test advances it. Sleepers resume in deadline order.
final class VirtualHostMonitorClock: HostMonitorClock, @unchecked Sendable {
    private struct Sleeper {
        let id: Int
        let deadline: Double
        let continuation: CheckedContinuation<Void, Error>
    }

    private let lock = NSLock()
    private var current: Double = 0
    private var nextID = 0
    private var sleepers: [Sleeper] = []

    var now: Double { lock.withLock { current } }

    func sleep(seconds: Double) async throws {
        try Task.checkCancellation()
        let id = lock.withLock { () -> Int in nextID += 1; return nextID }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                lock.withLock {
                    sleepers.append(Sleeper(id: id, deadline: current + seconds, continuation: continuation))
                }
            }
        } onCancel: {
            let cancelled = lock.withLock { () -> Sleeper? in
                guard let index = sleepers.firstIndex(where: { $0.id == id }) else { return nil }
                return sleepers.remove(at: index)
            }
            cancelled?.continuation.resume(throwing: CancellationError())
        }
    }

    @MainActor
    func settle() async {
        for _ in 0..<60 { await Task.yield() }
    }

    @MainActor
    func advance(to target: Double) async {
        await settle()
        while true {
            let due = lock.withLock { () -> Sleeper? in
                guard let index = sleepers.indices.filter({ sleepers[$0].deadline <= target })
                    .min(by: { sleepers[$0].deadline < sleepers[$1].deadline }) else { return nil }
                let sleeper = sleepers.remove(at: index)
                current = max(current, sleeper.deadline)
                return sleeper
            }
            guard let due else { break }
            due.continuation.resume()
            await settle()
        }
        lock.withLock { current = max(current, target) }
        await settle()
    }
}

// MARK: - Fake collector

@MainActor
final class TimelineHostMonitorCollector: HostMonitorCollecting {
    let clock: VirtualHostMonitorClock
    var duration: Double = 0
    private(set) var callTimes: [Double] = []
    private(set) var allowAuthorization: [Bool] = []
    private(set) var inFlight = 0
    private(set) var maxInFlight = 0

    init(clock: VirtualHostMonitorClock) {
        self.clock = clock
    }

    var calls: Int { callTimes.count }

    func collectSample(for target: ServerInfoTarget, allowAuthorization: Bool) async throws -> HostMonitorRawSample {
        callTimes.append(clock.now)
        self.allowAuthorization.append(allowAuthorization)
        inFlight += 1
        maxInFlight = max(maxInFlight, inFlight)
        defer { inFlight -= 1 }
        if duration > 0 { try await clock.sleep(seconds: duration) }
        return HostMonitorRawSample(
            platform: .darwin, hostname: "studio.local", platformDescription: "macOS 26.1 (arm64)", cores: 10,
            cpu: .instantPercent(25), receivedAt: clock.now)
    }
}

// MARK: - Tests

@MainActor
final class HostMonitorModelTests: XCTestCase {
    func testWindowsParserHandlesUnavailableProcessCpuAndEmptySwapGracefully() throws {
        let output = HostMonitorFixtures.windows(mono: "100", ethernet: (0, 0), chromeCPU: "", defenderCPU: "")
            .replacingOccurrences(of: "SizeStoredInPagingFiles 4194304", with: "")
            .replacingOccurrences(of: "FreeSpaceInPagingFiles 3145728", with: "") + "\n4\t\t\t1024\tSystem"
        var engine = HostMonitorDeltaEngine()
        let sample = try XCTUnwrap(HostMonitorParser.parse(output, receivedAt: 100))
        let process = try XCTUnwrap(engine.ingest(sample).processes.first { $0.pid == 4 })
        XCTAssertNil(process.cpuPercent)
        XCTAssertEqual(process.residentBytes, 1024 * 1024)
    }

    func testFirstTickProbeCompletesUnder10sTimeoutBudgetWhenPosixFallbackRunsBeforeWindows() async {
        let clock = VirtualHostMonitorClock()
        let collector = TimelineHostMonitorCollector(clock: clock)
        collector.duration = 6.2
        let poller = HostMonitorPoller(target: ServerInfoTarget(id: "s", name: "PC", address: "example"), collector: collector, clock: clock)
        poller.start()
        await clock.advance(to: 6.2)
        XCTAssertNotNil(poller.snapshot)
        XCTAssertNil(poller.lastError)
        XCTAssertEqual(poller.completedTicks, 1)
        poller.stop()
    }


    private let gib: Double = 1024 * 1024 * 1024

    func testLinuxProcParserComputesExactCpuPercentMemAvailableNetRatesDisksAndProcesses() throws {
        let first = HostMonitorFixtures.linux(
            uptime: "1234567.50", cpu: "cpu  1000 50 300 8000 100 10 20 5 0 0",
            eth0: (1_000_000, 500_000), wlan0: (2_000, 1_000), noise: 1_000_000_000)
        // Δt = 2.0 s by /proc/uptime; Δactive = 380 of Δtotal = 1000 (user +250, system +130, idle +620).
        let second = HostMonitorFixtures.linux(
            uptime: "1234569.50", cpu: "cpu  1250 50 430 8620 100 10 20 5 0 0",
            eth0: (1_000_000 + 12_400_000, 500_000 + 1_800_000), wlan0: (2_000 + 600, 1_000 + 200),
            noise: 9_000_000_000)

        XCTAssertTrue(HostMonitorParser.hasProbeMarker(first))
        let raw1 = try XCTUnwrap(HostMonitorParser.parse(first, receivedAt: 10))
        let raw2 = try XCTUnwrap(HostMonitorParser.parse(second, receivedAt: 12.7))
        XCTAssertEqual(raw1.platform, .linux)
        XCTAssertEqual(raw1.cpu, .counters(active: 1385, total: 9485))
        XCTAssertEqual(raw1.monotonicSeconds, 1234567.50)
        XCTAssertEqual(raw1.interfaces.map(\.name), ["eth0", "wlan0"], "lo, docker0 and veth* are virtual")

        var engine = HostMonitorDeltaEngine()
        let tick0 = engine.ingest(raw1)
        XCTAssertEqual(tick0.hostname, "prod-1")
        XCTAssertEqual(tick0.platformDescription, "Linux 6.8.0-45-generic aarch64")
        XCTAssertEqual(tick0.cores, 8)
        XCTAssertEqual(tick0.uptimeSeconds, 1234567.50)
        XCTAssertEqual(tick0.load, HostMonitorLoad(one: 1.42, five: 1.18, fifteen: 0.94))
        XCTAssertNil(tick0.cpuPercent, "Linux CPU % needs a second sample")
        XCTAssertNil(tick0.network.rxBytesPerSecond)
        XCTAssertNil(tick0.network.txBytesPerSecond)

        let memory = try XCTUnwrap(tick0.memory)
        XCTAssertEqual(memory.totalBytes, 33_554_432 * 1024)
        XCTAssertEqual(memory.usedBytes, (33_554_432 - 10_485_760) * 1024, "MemTotal - MemAvailable")
        XCTAssertEqual(Double(memory.usedBytes) / gib, 22.0, accuracy: 0.0001)
        XCTAssertEqual(memory.swapTotalBytes, 4_194_304 * 1024)
        XCTAssertEqual(memory.swapUsedBytes, 0)

        XCTAssertEqual(tick0.disks.map(\.mount), ["/", "/mnt/data"], "/boot/efi and /snap are not user disks")
        XCTAssertEqual(tick0.disks[0].totalBytes, 500_000_000 * 1024)
        XCTAssertEqual(tick0.disks[0].usedBytes, 350_000_000 * 1024)
        XCTAssertEqual(tick0.disks[0].availableBytes, 150_000_000 * 1024)
        XCTAssertEqual(tick0.disks[0].usedFraction, 0.7, accuracy: 0.0001)

        XCTAssertEqual(tick0.topProcesses(sortedBy: .cpu).map(\.pid), [4821, 51004, 2001, 1])
        XCTAssertEqual(tick0.topProcesses(sortedBy: .memory).map(\.pid), [2001, 4821, 51004, 1])
        XCTAssertEqual(tick0.topProcesses(sortedBy: .cpu, limit: 2).map(\.command), ["claude", "vitest"])
        let claude = try XCTUnwrap(tick0.processes.first { $0.pid == 4821 })
        XCTAssertEqual(claude.user, "deploy")
        XCTAssertEqual(claude.cpuPercent, 142.0)
        XCTAssertEqual(claude.residentBytes, 1_887_436 * 1024)
        XCTAssertEqual(tick0.processes.filter { $0.pid == 4821 }.count, 1, "CPU and memory lists merge by PID")

        let tick1 = engine.ingest(raw2)
        XCTAssertEqual(try XCTUnwrap(tick1.cpuPercent), 38.0, accuracy: 0.0001, "Δactive / Δtotal")
        XCTAssertEqual(try XCTUnwrap(tick1.network.rxBytesPerSecond), Double(12_400_600) / 2.0, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(tick1.network.txBytesPerSecond), Double(1_800_200) / 2.0, accuracy: 0.001)
        XCTAssertEqual(tick1.network.interfaceName, "eth0")
    }

    func testDarwinParserComputesVmStatUsedMemoryPsNormalizedCpuAndFiltersSystemVolumes() throws {
        let text = HostMonitorFixtures.darwin(en0: (5_000_000_000, 400_000_000))
        let raw = try XCTUnwrap(HostMonitorParser.parse(text, receivedAt: 100))
        XCTAssertEqual(raw.platform, .darwin)
        XCTAssertNil(raw.monotonicSeconds)
        XCTAssertEqual(raw.interfaces.map(\.name), ["en0", "en1"], "lo0, awdl0, utun*, ap1 and nan0 are virtual")

        var engine = HostMonitorDeltaEngine()
        let snapshot = engine.ingest(raw)
        XCTAssertEqual(snapshot.hostname, "studio.local")
        XCTAssertEqual(snapshot.platformDescription, "macOS 26.1 (arm64)")
        XCTAssertEqual(snapshot.cores, 10)
        XCTAssertEqual(snapshot.uptimeSeconds, 1_000_000, "TS - kern.boottime sec")
        XCTAssertEqual(snapshot.load, HostMonitorLoad(one: 2.10, five: 1.80, fifteen: 1.50))
        XCTAssertEqual(try XCTUnwrap(snapshot.cpuPercent), 25.05, accuracy: 0.0001, "Σ ps %cpu / hw.logicalcpu")

        let memory = try XCTUnwrap(snapshot.memory)
        XCTAssertEqual(memory.totalBytes, 34_359_738_368)
        XCTAssertEqual(memory.usedBytes, (600_000 + 250_000 + 150_000) * 16_384, "active + wired + compressor pages")
        XCTAssertEqual(memory.swapTotalBytes, 2048 * 1_048_576)
        XCTAssertEqual(memory.swapUsedBytes, UInt64(1024.5 * 1_048_576))

        XCTAssertEqual(snapshot.disks.map(\.mount), ["/", "/Volumes/work", "/Volumes/work Passport"],
                       "/System/Volumes/*, Recovery and /private cryptex mounts are not user disks")
        XCTAssertEqual(snapshot.disks[0].usedBytes, (971_350_180 - 400_000_000) * 1024, "APFS: container used")
        XCTAssertEqual(snapshot.disks[1].availableBytes, 1_906_250_000 * 1024)

        XCTAssertEqual(snapshot.topProcesses(sortedBy: .cpu).map(\.command),
                       ["Google Chrome Helper", "WindowServer", "Xcode"])
        XCTAssertEqual(snapshot.topProcesses(sortedBy: .memory).map(\.pid), [977, 412, 88])
        XCTAssertEqual(snapshot.processes.first { $0.pid == 88 }?.user, "_windowserver")

        // 0 blank "-" fields.
        let texts = [snapshot.hostname, snapshot.platformDescription]
            + snapshot.processes.flatMap { [$0.user, $0.command] } + snapshot.disks.map(\.mount)
        XCTAssertEqual(texts.filter { $0.isEmpty || $0 == "-" }.count, 0)
        XCTAssertNotNil(snapshot.network.interfaceName)
        XCTAssertEqual(snapshot.network.interfaceName, "en0")

        // Network Δt falls back to the device clock on macOS.
        let next = try XCTUnwrap(HostMonitorParser.parse(
            HostMonitorFixtures.darwin(en0: (5_000_000_000 + 3_000_000, 400_000_000 + 600_000)), receivedAt: 103))
        let tick1 = engine.ingest(next)
        XCTAssertEqual(try XCTUnwrap(tick1.network.rxBytesPerSecond), 1_000_000, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(tick1.network.txBytesPerSecond), 200_000, accuracy: 0.001)

        // Server info's one-shot command also reads macOS memory (no more "-").
        XCTAssertTrue(HardwareStatusSnapshot.command.contains("vm_stat"))
        XCTAssertTrue(HardwareStatusSnapshot.command.contains("free -h"))

        // The probe covers both POSIX families in one batch and survives fish/csh login shells.
        let script = HostMonitorProbe.posixScript
        for marker in ["__SHINMON_V1__", "hw.memsize", "vm_stat", "netstat -ibn", "df -Pk", "ps -Arco", "/proc/stat",
                       "/proc/meminfo", "/proc/net/dev", "/proc/uptime"] {
            XCTAssertTrue(script.contains(marker), marker)
        }
        XCTAssertFalse(script.contains("\\\\"), "no double backslash: fish collapses it inside single quotes")
        XCTAssertTrue(HostMonitorProbe.posixCommand.hasPrefix("/bin/sh -c '"))
    }

    func testWindowsPowerShellParserAndCounterWrapGuard() throws {
        let raw1 = try XCTUnwrap(HostMonitorParser.parse(HostMonitorFixtures.windows(
            mono: "5000.250", ethernet: (9_000_000, 3_000_000), chromeCPU: "120.50", defenderCPU: "30.00"),
            receivedAt: 1))
        XCTAssertEqual(raw1.platform, .windows)
        XCTAssertEqual(raw1.interfaces.map(\.name), ["Ethernet 2"], "loopback and vEthernet are virtual")

        var engine = HostMonitorDeltaEngine()
        let tick0 = engine.ingest(raw1)
        XCTAssertEqual(tick0.hostname, "WIN-BUILD")
        XCTAssertEqual(tick0.platformDescription, "Microsoft Windows 11 Pro 10.0.26100 (AMD64)")
        XCTAssertEqual(tick0.cores, 16)
        XCTAssertEqual(tick0.uptimeSeconds, 86_400)
        XCTAssertNil(tick0.load, "Windows has no load average")
        XCTAssertEqual(tick0.cpuPercent, 37)
        let memory = try XCTUnwrap(tick0.memory)
        XCTAssertEqual(memory.totalBytes, 33_554_432 * 1024)
        XCTAssertEqual(memory.usedBytes, (33_554_432 - 8_388_608) * 1024)
        XCTAssertEqual(memory.swapTotalBytes, 4_194_304 * 1024)
        XCTAssertEqual(memory.swapUsedBytes, (4_194_304 - 3_145_728) * 1024)
        XCTAssertEqual(tick0.disks.map(\.mount), ["C:\\", "D:\\"])
        XCTAssertEqual(tick0.disks[0].usedBytes, 500_000_000 * 1024)
        XCTAssertEqual(tick0.processes.map(\.command), ["chrome", "MsMpEng"])
        XCTAssertEqual(tick0.processes.map(\.cpuPercent), [nil, nil], "Windows process % needs a delta")
        XCTAssertEqual(tick0.processes[0].residentBytes, 2_097_152 * 1024)
        XCTAssertNil(tick0.network.rxBytesPerSecond)

        let raw2 = try XCTUnwrap(HostMonitorParser.parse(HostMonitorFixtures.windows(
            mono: "5002.250", ethernet: (11_000_000, 3_400_000), chromeCPU: "121.50", defenderCPU: "30.50"),
            receivedAt: 3.5))
        let tick1 = engine.ingest(raw2)
        XCTAssertEqual(try XCTUnwrap(tick1.network.rxBytesPerSecond), 1_000_000, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(tick1.network.txBytesPerSecond), 200_000, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(tick1.processes.first { $0.pid == 4321 }?.cpuPercent), 50, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(tick1.processes.first { $0.pid == 888 }?.cpuPercent), 25, accuracy: 0.001)
        XCTAssertEqual(tick1.topProcesses(sortedBy: .cpu).map(\.pid), [4321, 888])

        // Interface reset: rx₂ < rx₁ → nil, never a negative or UInt64-underflow spike.
        let reset = try XCTUnwrap(HostMonitorParser.parse(HostMonitorFixtures.windows(
            mono: "5005.250", ethernet: (1_000, 500), chromeCPU: "122.00", defenderCPU: "31.00"), receivedAt: 6.5))
        let tick2 = engine.ingest(reset)
        XCTAssertNil(tick2.network.rxBytesPerSecond)
        XCTAssertNil(tick2.network.txBytesPerSecond)

        // Clock jump: Δt <= 0.2 s → nil even though counters grew.
        let jump = try XCTUnwrap(HostMonitorParser.parse(HostMonitorFixtures.windows(
            mono: "5005.300", ethernet: (900_000_000, 90_000_000), chromeCPU: "130.00", defenderCPU: "31.00"),
            receivedAt: 6.55))
        let tick3 = engine.ingest(jump)
        XCTAssertNil(tick3.network.rxBytesPerSecond)
        XCTAssertNil(tick3.network.txBytesPerSecond)
        XCTAssertNil(tick3.processes.first { $0.pid == 4321 }?.cpuPercent)

        // After the guard, the next sane delta reports again.
        let recovered = try XCTUnwrap(HostMonitorParser.parse(HostMonitorFixtures.windows(
            mono: "5008.300", ethernet: (903_000_000, 90_300_000), chromeCPU: "130.00", defenderCPU: "31.00"),
            receivedAt: 9.6))
        XCTAssertEqual(try XCTUnwrap(engine.ingest(recovered).network.rxBytesPerSecond), 1_000_000, accuracy: 0.001)

        // Linux CPU counters going backwards (reboot) or standing still → nil, never negative.
        var linux = HostMonitorDeltaEngine()
        func sample(_ cpu: HostMonitorCPUReading, _ mono: Double) -> HostMonitorRawSample {
            HostMonitorRawSample(platform: .linux, hostname: "h", platformDescription: "Linux", cores: 4,
                                 monotonicSeconds: mono, cpu: cpu, receivedAt: mono)
        }
        _ = linux.ingest(sample(.counters(active: 500, total: 1000), 100))
        XCTAssertNil(linux.ingest(sample(.counters(active: 10, total: 20), 102)).cpuPercent)
        XCTAssertNil(linux.ingest(sample(.counters(active: 10, total: 20), 105)).cpuPercent, "Δtotal == 0")
        XCTAssertEqual(linux.ingest(sample(.counters(active: 60, total: 120), 108)).cpuPercent ?? -1, 50, accuracy: 0.001)

        // The PowerShell probe is sent as -EncodedCommand (UTF-16LE base64) with the same markers.
        let command = HostMonitorProbe.windowsCommand
        XCTAssertTrue(command.hasPrefix("powershell.exe -NoLogo -NoProfile -NonInteractive -EncodedCommand "))
        let encoded = String(command.split(separator: " ").last ?? "")
        let decoded = try XCTUnwrap(Data(base64Encoded: encoded).flatMap { String(data: $0, encoding: .utf16LittleEndian) })
        XCTAssertEqual(decoded, HostMonitorProbe.windowsScript)
        for marker in ["__SHINMON_V1__", "Win32_OperatingSystem", "Win32_PerfFormattedData_PerfOS_Processor",
                       "NetworkInterface", "DriveInfo", "Diagnostics.Process", #"$env:PSModulePath="$PSHOME\Modules""#] {
            XCTAssertTrue(decoded.contains(marker), marker)
        }
        for forbidden in ["Win32_Processor", "Get-CimInstance", "Get-NetAdapterStatistics", "Get-PSDrive", "Get-Process", "Sort-Object"] {
            XCTAssertFalse(decoded.contains(forbidden), forbidden)
        }
        XCTAssertLessThan(command.count, 8_000, "cmd.exe command-line limit is 8191")
    }

    func testWindowsProbeSortsReadableCPUFirstAndBreaksTiesByOtherMetric() {
        let script = HostMonitorProbe.windowsScript
        XCTAssertTrue(script.contains("$cs=if($null -ne $t){[double]$t}else{-1.0}"))
        XCTAssertTrue(script.contains("$l.Add(@($i,$t,$cs,$m,$p.ProcessName))"))
        XCTAssertTrue(script.contains("([double]$b[2]).CompareTo([double]$a[2]);if($r -ne 0){return $r};([long]$b[3]).CompareTo([long]$a[3])"))
        XCTAssertTrue(script.contains("([long]$b[3]).CompareTo([long]$a[3]);if($r -ne 0){return $r};([double]$b[2]).CompareTo([double]$a[2])"))
        XCTAssertLessThan(HostMonitorProbe.windowsCommand.count, 8_000)
    }

    func testWindowsProbeIsolatesDriveFailuresAndFallsBackWhenWMIUnavailable() {
        let script = HostMonitorProbe.windowsScript
        XCTAssertTrue(script.contains("if($d.DriveType -eq 'Fixed' -and $d.IsReady){try{$t=$d.TotalSize;$f=$d.AvailableFreeSpace;"))
        XCTAssertTrue(script.contains("Floor($f/1KB))\"}catch{}"))
        XCTAssertTrue(script.contains("$arch=if($env:PROCESSOR_ARCHITEW6432){$env:PROCESSOR_ARCHITEW6432}else{$env:PROCESSOR_ARCHITECTURE}"))
        XCTAssertTrue(script.contains(#"if($o){"$($o.Caption) $($o.Version) ($arch)"}else{"Windows $([Environment]::OSVersion.Version) ($arch)"}"#))
        XCTAssertTrue(script.contains("$mono=[Diagnostics.Stopwatch]::GetTimestamp()/[Diagnostics.Stopwatch]::Frequency"))
        XCTAssertTrue(script.contains("else{[math]::Floor($mono)}"))
        XCTAssertLessThan(HostMonitorProbe.windowsCommand.count, 8_000)
    }

    func testPollerRunsFastFirstDeltaThen3sNonOverlappingAndStopsWithZeroCallsOnHideOrInactive() async {
        let target = ServerInfoTarget(id: "s1", name: "Studio", address: "me@studio.example")

        // 1. Cadence: Tick 0 at t=0, Tick 1 at t=+1 s, then +3 s after each probe returns.
        do {
            let clock = VirtualHostMonitorClock()
            let collector = TimelineHostMonitorCollector(clock: clock)
            let poller = HostMonitorPoller(target: target, collector: collector, clock: clock)
            var changes = 0
            _ = poller.addChangeObserver { changes += 1 }
            poller.start(allowAuthorization: true)
            await clock.settle()
            XCTAssertTrue(poller.isRunning)
            XCTAssertEqual(collector.callTimes, [0])
            XCTAssertNotNil(poller.snapshot)
            await clock.advance(to: 7)
            XCTAssertEqual(collector.callTimes, [0, 1, 4, 7])
            XCTAssertEqual(collector.allowAuthorization, [true, false, false, false], "only the tap tick may prompt")
            XCTAssertEqual(poller.completedTicks, 4)
            XCTAssertGreaterThanOrEqual(changes, 4)
            poller.stop()
        }

        // 2. A 2.5 s collector never overlaps: the sleep starts after the probe returns.
        do {
            let clock = VirtualHostMonitorClock()
            let collector = TimelineHostMonitorCollector(clock: clock)
            collector.duration = 2.5
            let poller = HostMonitorPoller(target: target, collector: collector, clock: clock)
            poller.start()
            await clock.advance(to: 20)
            XCTAssertEqual(collector.callTimes, [0, 3.5, 9, 14.5, 20])
            XCTAssertEqual(collector.maxInFlight, 1)
            poller.stop()
        }

        do {
            let clock = VirtualHostMonitorClock()
            let collector = TimelineHostMonitorCollector(clock: clock)
            collector.duration = 30
            let poller = HostMonitorPoller(target: target, collector: collector, clock: clock)
            poller.start()
            await clock.advance(to: 10)
            XCTAssertEqual(poller.lastError, .timeout)
            XCTAssertNil(poller.snapshot)
            await clock.advance(to: 11.5)
            XCTAssertEqual(collector.callTimes, [0, 11], "next tick 1 s after the timeout")
            XCTAssertEqual(collector.maxInFlight, 1)
            poller.stop()
        }

        // 4. Idle auto-pause after 200 ticks without interaction; 0 calls while paused; Resume restarts.
        do {
            let clock = VirtualHostMonitorClock()
            let collector = TimelineHostMonitorCollector(clock: clock)
            let poller = HostMonitorPoller(target: target, collector: collector, clock: clock)
            poller.start()
            await clock.advance(to: 300)
            poller.noteInteraction()
            await clock.advance(to: 1 + 3 * 198 + 300)
            XCTAssertTrue(poller.isRunning, "interaction reset the idle count")
            await clock.advance(to: 3_000)
            XCTAssertEqual(poller.state, .paused(.idleTimeout))
            XCTAssertFalse(poller.isRunning)
            let paused = collector.calls
            await clock.advance(to: 6_000)
            XCTAssertEqual(collector.calls, paused, "0 calls while paused")
            let ticksAtPause = poller.completedTicks
            poller.resume()
            await clock.settle()
            XCTAssertEqual(collector.calls, paused + 1)
            XCTAssertEqual(poller.completedTicks, ticksAtPause + 1)
            poller.stop()
        }
        do {
            let clock = VirtualHostMonitorClock()
            let collector = TimelineHostMonitorCollector(clock: clock)
            let poller = HostMonitorPoller(target: target, collector: collector, clock: clock)
            poller.start()
            await clock.advance(to: 1 + 3 * 198)
            XCTAssertEqual(collector.calls, 200)
            XCTAssertEqual(poller.state, .paused(.idleTimeout), "auto-pause exactly at tick 200")
            await clock.advance(to: 2_000)
            XCTAssertEqual(collector.calls, 200)
        }

        // 5. stop() → exactly 0 further calls, even with a probe in flight.
        do {
            let clock = VirtualHostMonitorClock()
            let collector = TimelineHostMonitorCollector(clock: clock)
            collector.duration = 2
            let poller = HostMonitorPoller(target: target, collector: collector, clock: clock)
            poller.start()
            await clock.settle()
            XCTAssertEqual(collector.calls, 1)
            poller.stop()
            XCTAssertEqual(poller.state, .stopped)
            XCTAssertFalse(poller.isRunning)
            await clock.advance(to: 100)
            XCTAssertEqual(collector.calls, 1)
            XCTAssertNil(poller.snapshot, "a cancelled in-flight probe never lands")
        }

        // 6. Lifecycle .inactive / .background → 0 calls; start() while not active does nothing; .active resumes.
        for phase in [HostMonitorLifecyclePhase.inactive, .background] {
            let clock = VirtualHostMonitorClock()
            let collector = TimelineHostMonitorCollector(clock: clock)
            let poller = HostMonitorPoller(target: target, collector: collector, clock: clock)
            poller.start()
            await clock.advance(to: 1)
            XCTAssertEqual(collector.calls, 2)
            poller.setLifecycle(phase)
            XCTAssertEqual(poller.state, .paused(.lifecycle))
            XCTAssertFalse(poller.isRunning)
            await clock.advance(to: 100)
            XCTAssertEqual(collector.calls, 2, "0 calls while \(phase)")
            poller.start()
            await clock.advance(to: 200)
            XCTAssertEqual(collector.calls, 2, "start() while \(phase) stays paused")
            poller.setLifecycle(.active)
            await clock.settle()
            XCTAssertTrue(poller.isRunning)
            XCTAssertEqual(collector.calls, 3)
            XCTAssertEqual(collector.allowAuthorization.last, false, "a lifecycle resume never prompts")
            poller.stop()
            await clock.advance(to: 400)
            XCTAssertEqual(collector.calls, 3)
        }
    }
}
