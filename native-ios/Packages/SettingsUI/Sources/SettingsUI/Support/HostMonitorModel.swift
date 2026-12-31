import Foundation

/// Host Monitor (#884 PR 2A): the plain values one `__SHINMON_V1__` probe yields and the derived snapshot the
/// Host Monitor sheet renders. No UIKit here; the view controller (PR 2B) only reads `HostMonitorSnapshot`.
public enum HostMonitorPlatform: String, Equatable, Sendable {
    case linux
    case darwin
    case windows
    case unknown
}

public struct HostMonitorLoad: Equatable, Sendable {
    public var one: Double
    public var five: Double
    public var fifteen: Double

    public init(one: Double, five: Double, fifteen: Double) {
        self.one = one
        self.five = five
        self.fifteen = fifteen
    }
}

public struct HostMonitorMemory: Equatable, Sendable {
    public var totalBytes: UInt64
    public var usedBytes: UInt64
    public var swapTotalBytes: UInt64?
    public var swapUsedBytes: UInt64?

    public init(totalBytes: UInt64, usedBytes: UInt64, swapTotalBytes: UInt64? = nil, swapUsedBytes: UInt64? = nil) {
        self.totalBytes = totalBytes
        self.usedBytes = usedBytes
        self.swapTotalBytes = swapTotalBytes
        self.swapUsedBytes = swapUsedBytes
    }

    /// `0...1`; `0` when the total is unknown.
    public var usedFraction: Double {
        totalBytes == 0 ? 0 : min(1, Double(usedBytes) / Double(totalBytes))
    }
}

/// Monotonic per-interface byte counters as read from the host.
public struct HostMonitorInterfaceCounters: Equatable, Sendable {
    public var name: String
    public var rxBytes: UInt64
    public var txBytes: UInt64

    public init(name: String, rxBytes: UInt64, txBytes: UInt64) {
        self.name = name
        self.rxBytes = rxBytes
        self.txBytes = txBytes
    }
}

public struct HostMonitorDisk: Equatable, Sendable {
    public var mount: String
    public var totalBytes: UInt64
    public var usedBytes: UInt64
    public var availableBytes: UInt64

    public init(mount: String, totalBytes: UInt64, usedBytes: UInt64, availableBytes: UInt64) {
        self.mount = mount
        self.totalBytes = totalBytes
        self.usedBytes = usedBytes
        self.availableBytes = availableBytes
    }

    /// `df`'s Use%: used / (used + available), so ext4 reserved blocks do not count as free.
    public var usedFraction: Double {
        let denominator = usedBytes + availableBytes
        return denominator == 0 ? 0 : min(1, Double(usedBytes) / Double(denominator))
    }
}

public struct HostMonitorProcess: Equatable, Sendable {
    public var pid: Int
    public var user: String
    public var command: String
    /// `ps` %CPU (per core, may exceed 100). Windows derives it from `cpuSeconds` deltas, so the first tick is `nil`.
    public var cpuPercent: Double?
    public var residentBytes: UInt64
    /// Windows only: cumulative CPU seconds from `Get-Process`.
    public var cpuSeconds: Double?

    public init(
        pid: Int, user: String, command: String, cpuPercent: Double?, residentBytes: UInt64, cpuSeconds: Double? = nil
    ) {
        self.pid = pid
        self.user = user
        self.command = command
        self.cpuPercent = cpuPercent
        self.residentBytes = residentBytes
        self.cpuSeconds = cpuSeconds
    }
}

public enum HostMonitorProcessSort: Equatable, Sendable {
    case cpu
    case memory
}

/// Where total CPU % comes from: Linux `/proc/stat` counters need two samples; macOS (`ps` sum / logical CPUs) and
/// Windows (`Win32_Processor.LoadPercentage`) answer from one.
public enum HostMonitorCPUReading: Equatable, Sendable {
    case counters(active: UInt64, total: UInt64)
    case instantPercent(Double)
}

/// One parsed probe response: counters, not yet rates.
public struct HostMonitorRawSample: Equatable, Sendable {
    public var platform: HostMonitorPlatform
    public var timestamp: Int?
    public var hostname: String
    public var platformDescription: String
    public var cores: Int
    public var uptimeSeconds: Double?
    /// A host-side monotonic clock in seconds (Linux `/proc/uptime`, Windows `Stopwatch`); `nil` on macOS.
    public var monotonicSeconds: Double?
    public var load: HostMonitorLoad?
    public var cpu: HostMonitorCPUReading?
    public var memory: HostMonitorMemory?
    public var interfaces: [HostMonitorInterfaceCounters]
    public var disks: [HostMonitorDisk]
    public var processes: [HostMonitorProcess]
    /// The device's monotonic clock (seconds) when the response arrived; the Δt fallback when the host has no clock.
    public var receivedAt: Double

    public init(
        platform: HostMonitorPlatform, timestamp: Int? = nil, hostname: String, platformDescription: String,
        cores: Int, uptimeSeconds: Double? = nil, monotonicSeconds: Double? = nil, load: HostMonitorLoad? = nil,
        cpu: HostMonitorCPUReading? = nil, memory: HostMonitorMemory? = nil,
        interfaces: [HostMonitorInterfaceCounters] = [], disks: [HostMonitorDisk] = [],
        processes: [HostMonitorProcess] = [], receivedAt: Double
    ) {
        self.platform = platform
        self.timestamp = timestamp
        self.hostname = hostname
        self.platformDescription = platformDescription
        self.cores = cores
        self.uptimeSeconds = uptimeSeconds
        self.monotonicSeconds = monotonicSeconds
        self.load = load
        self.cpu = cpu
        self.memory = memory
        self.interfaces = interfaces
        self.disks = disks
        self.processes = processes
        self.receivedAt = receivedAt
    }
}

public struct HostMonitorNetwork: Equatable, Sendable {
    /// The busiest physical interface (most bytes since boot), for the card's caption.
    public var interfaceName: String?
    /// Sum over physical interfaces; `nil` on the first tick and after a counter reset or clock jump.
    public var rxBytesPerSecond: Double?
    public var txBytesPerSecond: Double?

    public init(interfaceName: String? = nil, rxBytesPerSecond: Double? = nil, txBytesPerSecond: Double? = nil) {
        self.interfaceName = interfaceName
        self.rxBytesPerSecond = rxBytesPerSecond
        self.txBytesPerSecond = txBytesPerSecond
    }
}

/// What the Host Monitor sheet shows after one tick.
public struct HostMonitorSnapshot: Equatable, Sendable {
    public var platform: HostMonitorPlatform
    public var hostname: String
    public var platformDescription: String
    public var cores: Int
    public var uptimeSeconds: Double?
    public var load: HostMonitorLoad?
    /// `0...100`; `nil` while the first Linux delta is pending ("…") or after a counter reset.
    public var cpuPercent: Double?
    public var memory: HostMonitorMemory?
    public var network: HostMonitorNetwork
    public var disks: [HostMonitorDisk]
    public var processes: [HostMonitorProcess]

    public init(
        platform: HostMonitorPlatform, hostname: String, platformDescription: String, cores: Int,
        uptimeSeconds: Double?, load: HostMonitorLoad?, cpuPercent: Double?, memory: HostMonitorMemory?,
        network: HostMonitorNetwork, disks: [HostMonitorDisk], processes: [HostMonitorProcess]
    ) {
        self.platform = platform
        self.hostname = hostname
        self.platformDescription = platformDescription
        self.cores = cores
        self.uptimeSeconds = uptimeSeconds
        self.load = load
        self.cpuPercent = cpuPercent
        self.memory = memory
        self.network = network
        self.disks = disks
        self.processes = processes
    }

    /// The Top Processes list: CPU sorts by %CPU then memory; Memory sorts by resident bytes then %CPU; PID breaks ties.
    public func topProcesses(sortedBy sort: HostMonitorProcessSort, limit: Int = 8) -> [HostMonitorProcess] {
        let sorted = processes.sorted { lhs, rhs in
            let lc = lhs.cpuPercent ?? -1
            let rc = rhs.cpuPercent ?? -1
            switch sort {
            case .cpu:
                if lc != rc { return lc > rc }
                if lhs.residentBytes != rhs.residentBytes { return lhs.residentBytes > rhs.residentBytes }
            case .memory:
                if lhs.residentBytes != rhs.residentBytes { return lhs.residentBytes > rhs.residentBytes }
                if lc != rc { return lc > rc }
            }
            return lhs.pid < rhs.pid
        }
        return Array(sorted.prefix(max(0, limit)))
    }
}

/// The app lifecycle as the poller sees it. The app maps its `LifecyclePhase` onto this (NR05: never
/// `UIApplication.applicationState` from a package).
public enum HostMonitorLifecyclePhase: Equatable, Sendable {
    case active
    case inactive
    case background
}

/// Runs one probe on the host and parses it. The app implements it over the pooled `ChainConnection`.
@MainActor
public protocol HostMonitorCollecting: AnyObject {
    func collectSample(for target: ServerInfoTarget, allowAuthorization: Bool) async throws -> HostMonitorRawSample
}
