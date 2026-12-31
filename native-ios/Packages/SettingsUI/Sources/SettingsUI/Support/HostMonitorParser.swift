import Foundation

/// The Host Monitor probes (#884 PR 2A §3.4). One exec per tick: no PTY, no shell history, one response of
/// `__SHINMON_*__`-marked sections.
public enum HostMonitorProbe {
    /// Linux (`/proc`) and macOS (`sysctl`, `vm_stat`, `netstat`, APFS `df`, `ps`) in one POSIX batch. No `\\` anywhere:
    /// fish collapses it inside single quotes, and `posixCommand` single-quotes the whole script.
    public static let posixScript = #"""
    printf '__SHINMON_V1__\n'
    UNAME="$(uname -s 2>/dev/null || echo Unknown)"
    printf '__SHINMON_OS__\n%s\n' "$UNAME"
    printf '__SHINMON_TS__\n'; date +%s 2>/dev/null || true
    printf '__SHINMON_HOST__\n'; hostname 2>/dev/null || uname -n
    if [ "$UNAME" = "Darwin" ]; then
      printf '__SHINMON_PLATFORM__\n'; printf '%s %s (%s)\n' "$(sw_vers -productName 2>/dev/null)" "$(sw_vers -productVersion 2>/dev/null)" "$(uname -m)"
      printf '__SHINMON_CORES__\n'; sysctl -n hw.logicalcpu 2>/dev/null || echo 1
      printf '__SHINMON_UPTIME__\n'; sysctl -n kern.boottime 2>/dev/null
      printf '__SHINMON_LOAD__\n'; sysctl -n vm.loadavg 2>/dev/null | tr -d '{}' | awk '{print $1" "$2" "$3}'
      printf '__SHINMON_CPU_DARWIN__\n'; ps -Ao pcpu= 2>/dev/null | awk '{s+=$1} END {print s+0}'
      printf '__SHINMON_MEM_DARWIN__\n'; sysctl -n hw.memsize 2>/dev/null; vm_stat 2>/dev/null | grep -E 'page size|Pages (active|wired down|occupied by compressor)'; sysctl -n vm.swapusage 2>/dev/null
      printf '__SHINMON_NET_DARWIN__\n'; netstat -ibn 2>/dev/null | awk '/<Link#/ && $1 !~ /^(lo|gif|stf|anpi|llw|awdl|bridge|utun|ap[0-9]|nan[0-9])/ {print $1, $7, $10}'
      printf '__SHINMON_DISK__\n'; df -Pk 2>/dev/null | awk 'NR>1 && $1 ~ /^\/dev\// {m=$6; for (i=7; i<=NF; i++) m=m" "$i; if (m !~ /^\/(System\/Volumes|private)\// && m != "/Volumes/Recovery") print m"\t"$2"\t"$3"\t"$4}'
      printf '__SHINMON_PROC__\n'; LC_ALL=C ps -Arco pid=,user=,pcpu=,rss=,comm= 2>/dev/null | head -n 8
      printf '__SHINMON_PROCMEM__\n'; LC_ALL=C ps -Amco pid=,user=,pcpu=,rss=,comm= 2>/dev/null | head -n 8
    else
      printf '__SHINMON_PLATFORM__\n'; uname -smr 2>/dev/null
      printf '__SHINMON_CORES__\n'; nproc 2>/dev/null || grep -c '^processor' /proc/cpuinfo 2>/dev/null || echo 1
      printf '__SHINMON_UPTIME__\n'; cat /proc/uptime 2>/dev/null
      printf '__SHINMON_LOAD__\n'; awk '{print $1" "$2" "$3}' /proc/loadavg 2>/dev/null
      printf '__SHINMON_CPU_LINUX__\n'; head -n 1 /proc/stat 2>/dev/null
      printf '__SHINMON_MEM_LINUX__\n'; grep -E '^(MemTotal|MemAvailable|MemFree|Buffers|Cached|SwapTotal|SwapFree):' /proc/meminfo 2>/dev/null
      printf '__SHINMON_NET_LINUX__\n'; awk 'NR>2 {sub(/^ +/, ""); split($0, a, /[: ]+/); if (a[1] !~ /^(lo|docker|veth|br-|virbr|tun|tap)/) print a[1], a[2], a[10]}' /proc/net/dev 2>/dev/null
      printf '__SHINMON_DISK__\n'; { df -Pk -x tmpfs -x devtmpfs -x squashfs -x overlay -x efivarfs 2>/dev/null || df -Pk 2>/dev/null; } | awk 'NR>1 && $2 > 0 {m=$6; for (i=7; i<=NF; i++) m=m" "$i; print m"\t"$2"\t"$3"\t"$4}'
      printf '__SHINMON_PROC__\n'; LC_ALL=C ps -eo pid=,user=,pcpu=,rss=,comm= --sort=-pcpu 2>/dev/null | head -n 8
      printf '__SHINMON_PROCMEM__\n'; LC_ALL=C ps -eo pid=,user=,pcpu=,rss=,comm= --sort=-rss 2>/dev/null | head -n 8
    fi
    """#

    /// Runs the batch under `/bin/sh` whatever the login shell is (fish, csh, PowerShell). On Windows the POSIX shell
    /// is missing, the reply has no marker, and the collector falls back to `windowsCommand`.
    public static var posixCommand: String {
        "/bin/sh -c '" + posixScript.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }

    /// Projected WMI and .NET BCL probe with invariant-culture numbers.
    public static let windowsScript = #"""
    $ErrorActionPreference='SilentlyContinue'
    $ProgressPreference='SilentlyContinue'
    [Console]::OutputEncoding=[Text.UTF8Encoding]::new($false)
    $env:PSModulePath="$PSHOME\Modules"
    $c=[Globalization.CultureInfo]::InvariantCulture
    function Wmi($s){$q=[wmisearcher]$s;try{foreach($x in $q.Get()){return $x}}catch{}finally{$q.Dispose()}}
    $o=Wmi 'SELECT Caption,Version,LastBootUpTime,TotalVisibleMemorySize,FreePhysicalMemory,SizeStoredInPagingFiles,FreeSpaceInPagingFiles FROM Win32_OperatingSystem'
    $cpu=(Wmi "SELECT PercentProcessorTime FROM Win32_PerfFormattedData_PerfOS_Processor WHERE Name='_Total'").PercentProcessorTime
    $arch=if($env:PROCESSOR_ARCHITEW6432){$env:PROCESSOR_ARCHITEW6432}else{$env:PROCESSOR_ARCHITECTURE}
    $mono=[Diagnostics.Stopwatch]::GetTimestamp()/[Diagnostics.Stopwatch]::Frequency
    '__SHINMON_V1__'
    '__SHINMON_OS__';'Windows'
    '__SHINMON_TS__';[DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    '__SHINMON_HOST__';[Environment]::MachineName
    '__SHINMON_PLATFORM__';if($o){"$($o.Caption) $($o.Version) ($arch)"}else{"Windows $([Environment]::OSVersion.Version) ($arch)"}
    '__SHINMON_CORES__';[Environment]::ProcessorCount
    '__SHINMON_UPTIME__';if($o.LastBootUpTime){[math]::Floor(([DateTime]::Now-[Management.ManagementDateTimeConverter]::ToDateTime($o.LastBootUpTime)).TotalSeconds)}else{[math]::Floor($mono)}
    '__SHINMON_MONO__';$mono.ToString('F3',$c)
    '__SHINMON_CPU_WINDOWS__';$cpu
    '__SHINMON_MEM_WINDOWS__'
    if($o){foreach($k in @('TotalVisibleMemorySize','FreePhysicalMemory','SizeStoredInPagingFiles','FreeSpaceInPagingFiles')){"$k $($o[$k])"}}
    '__SHINMON_NET_WINDOWS__'
    foreach($n in [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()){if($n.NetworkInterfaceType -notin @('Loopback','Tunnel')){try{$z=$n.GetIPStatistics();"$($n.Name)`t$($z.BytesReceived)`t$($z.BytesSent)"}catch{}}}
    '__SHINMON_DISK__'
    foreach($d in [IO.DriveInfo]::GetDrives()){if($d.DriveType -eq 'Fixed' -and $d.IsReady){try{$t=$d.TotalSize;$f=$d.AvailableFreeSpace;"$($d.Name)`t$([math]::Floor($t/1KB))`t$([math]::Floor(($t-$f)/1KB))`t$([math]::Floor($f/1KB))"}catch{}}}
    $l=[Collections.Generic.List[object]]::new()
    foreach($p in [Diagnostics.Process]::GetProcesses()){try{$i=$p.Id;if($i -gt 0){$t=$null;if($i -gt 4){try{$t=$p.TotalProcessorTime.TotalSeconds}catch{}};$cs=if($null -ne $t){[double]$t}else{-1.0};$m=[long][math]::Floor($p.WorkingSet64/1KB);$l.Add(@($i,$t,$cs,$m,$p.ProcessName))}}catch{}finally{$p.Dispose()}}
    function F($r){"$($r[0])`t`t$(if($null -ne $r[1]){$r[1].ToString('F2',$c)})`t$($r[3])`t$($r[4])"}
    function Top($s){$l.Sort($s);for($i=0;$i -lt [math]::Min(8,$l.Count);$i++){F $l[$i]}}
    '__SHINMON_PROC_WINDOWS__'
    Top ([Comparison[object]]{param($a,$b) $r=([double]$b[2]).CompareTo([double]$a[2]);if($r -ne 0){return $r};([long]$b[3]).CompareTo([long]$a[3])})
    '__SHINMON_PROCMEM_WINDOWS__'
    Top ([Comparison[object]]{param($a,$b) $r=([long]$b[3]).CompareTo([long]$a[3]);if($r -ne 0){return $r};([double]$b[2]).CompareTo([double]$a[2])})
    """#

    public static var windowsCommand: String {
        let encoded = (windowsScript.data(using: .utf16LittleEndian) ?? Data()).base64EncodedString()
        return "powershell.exe -NoLogo -NoProfile -NonInteractive -EncodedCommand " + encoded
    }
}

/// Turns one probe response into a `HostMonitorRawSample`. Unknown or missing sections leave their field empty.
public enum HostMonitorParser {
    static let marker = "__SHINMON_V1__"

    public static func hasProbeMarker(_ text: String) -> Bool {
        text.split(whereSeparator: \.isNewline).contains { $0.trimmingCharacters(in: .whitespaces) == marker }
    }

    public static func parse(_ text: String, receivedAt: Double) -> HostMonitorRawSample? {
        let sections = split(text)
        guard sections[marker] != nil else { return nil }
        func lines(_ name: String) -> [String] { sections["__SHINMON_\(name)__"] ?? [] }
        func first(_ name: String) -> String { lines(name).first ?? "" }

        let os = first("OS").lowercased()
        let platform: HostMonitorPlatform
        if os == "linux" || sections["__SHINMON_CPU_LINUX__"] != nil {
            platform = .linux
        } else if os == "darwin" {
            platform = .darwin
        } else if os == "windows" {
            platform = .windows
        } else {
            platform = .unknown
        }

        let timestamp = Int(first("TS"))
        let cores = max(1, Int(first("CORES")) ?? 1)
        var sample = HostMonitorRawSample(
            platform: platform, timestamp: timestamp, hostname: first("HOST"),
            platformDescription: first("PLATFORM"), cores: cores, receivedAt: receivedAt)
        sample.load = load(first("LOAD"))
        sample.disks = disks(lines("DISK"), platform: platform)

        switch platform {
        case .linux, .unknown:
            let uptime = Double(first("UPTIME").split(separator: " ").first ?? "")
            sample.uptimeSeconds = uptime
            sample.monotonicSeconds = uptime
            sample.cpu = linuxCPU(first("CPU_LINUX"))
            sample.memory = linuxMemory(lines("MEM_LINUX"))
            sample.interfaces = interfaces(lines("NET_LINUX"), separator: " ")
            sample.processes = merge(posixProcesses(lines("PROC")), posixProcesses(lines("PROCMEM")))
        case .darwin:
            if let boot = darwinBootSeconds(first("UPTIME")), let timestamp, timestamp >= boot {
                sample.uptimeSeconds = Double(timestamp - boot)
            }
            sample.memory = darwinMemory(lines("MEM_DARWIN"))
            sample.interfaces = interfaces(lines("NET_DARWIN"), separator: " ")
            sample.processes = merge(posixProcesses(lines("PROC")), posixProcesses(lines("PROCMEM")))
            let sum = Double(first("CPU_DARWIN")) ?? sample.processes.reduce(0) { $0 + ($1.cpuPercent ?? 0) }
            sample.cpu = .instantPercent(clampPercent(sum / Double(cores)))
        case .windows:
            sample.uptimeSeconds = Double(first("UPTIME"))
            sample.monotonicSeconds = Double(first("MONO"))
            if let load = Double(first("CPU_WINDOWS")) { sample.cpu = .instantPercent(clampPercent(load)) }
            sample.memory = windowsMemory(lines("MEM_WINDOWS"))
            sample.interfaces = interfaces(lines("NET_WINDOWS"), separator: "\t")
            sample.processes = merge(windowsProcesses(lines("PROC_WINDOWS")), windowsProcesses(lines("PROCMEM_WINDOWS")))
        }
        return sample
    }

    /// Loopback, container, VPN and Apple peer-to-peer links: never counted as host throughput.
    public static func isVirtualInterface(_ name: String) -> Bool {
        let lower = name.lowercased()
        let prefixes = ["lo", "docker", "veth", "br-", "virbr", "tun", "tap", "awdl", "llw", "utun", "gif", "stf",
                        "anpi", "bridge", "vethernet", "isatap", "teredo", "loopback"]
        if prefixes.contains(where: { lower.hasPrefix($0) }) { return true }
        if lower.contains("loopback") || lower.contains("pseudo-interface") { return true }
        // macOS Wi-Fi sharing (`ap1`) and Wi-Fi Aware (`nan0`) links.
        return lower.range(of: #"^(ap|nan)[0-9]+\*?$"#, options: .regularExpression) != nil
    }

    /// Mounts that are not user storage: APFS system volumes, boot/EFI, snaps, kernel and runtime filesystems.
    static func isSystemMount(_ mount: String) -> Bool {
        // macOS: APFS system volumes, Recovery, and cryptex/simulator runtime mounts under /private and CoreSimulator.
        if mount.hasPrefix("/System/Volumes/") || mount.hasPrefix("/private/") || mount == "/Volumes/Recovery"
            || mount.hasPrefix("/Library/Developer/CoreSimulator/") { return true }
        let roots = ["/boot", "/snap", "/run", "/dev", "/sys", "/proc", "/var/lib/docker", "/var/snap"]
        return roots.contains { mount == $0 || mount.hasPrefix($0 + "/") }
    }

    // MARK: Sections

    private static func split(_ text: String) -> [String: [String]] {
        var sections: [String: [String]] = [:]
        var current: String?
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("__SHINMON_"), trimmed.hasSuffix("__"), trimmed.count > 12, !trimmed.contains(" ") {
                current = trimmed
                if sections[trimmed] == nil { sections[trimmed] = [] }
                continue
            }
            guard let current, !trimmed.isEmpty else { continue }
            sections[current, default: []].append(line)
        }
        return sections
    }

    private static func fields(_ line: String) -> [Substring] {
        line.split(whereSeparator: { $0 == " " || $0 == "\t" })
    }

    private static func clampPercent(_ value: Double) -> Double {
        value.isFinite ? min(100, max(0, value)) : 0
    }

    // MARK: Values

    private static func load(_ line: String) -> HostMonitorLoad? {
        let values = fields(line).compactMap { Double($0) }
        guard values.count >= 3 else { return nil }
        return HostMonitorLoad(one: values[0], five: values[1], fifteen: values[2])
    }

    /// `/proc/stat` "cpu" line: total = user..steal (guest time is already inside user); idle = idle + iowait.
    private static func linuxCPU(_ line: String) -> HostMonitorCPUReading? {
        let parts = fields(line)
        guard parts.first == "cpu" else { return nil }
        let values = parts.dropFirst().prefix(8).compactMap { UInt64($0) }
        guard values.count >= 4 else { return nil }
        let total = values.reduce(0, +)
        let idle = values[3] + (values.count > 4 ? values[4] : 0)
        return .counters(active: total - idle, total: total)
    }

    private static func keyed(_ lines: [String]) -> [String: UInt64] {
        var values: [String: UInt64] = [:]
        for line in lines {
            let parts = fields(line)
            guard parts.count >= 2 else { continue }
            let key = parts[0].hasSuffix(":") ? String(parts[0].dropLast()) : String(parts[0])
            if let value = UInt64(parts[1]) { values[key] = value }
        }
        return values
    }

    private static func linuxMemory(_ lines: [String]) -> HostMonitorMemory? {
        let kb = keyed(lines)
        guard let total = kb["MemTotal"], total > 0 else { return nil }
        let available = kb["MemAvailable"]
            ?? ((kb["MemFree"] ?? 0) + (kb["Buffers"] ?? 0) + (kb["Cached"] ?? 0))
        let used = total > available ? total - available : 0
        var memory = HostMonitorMemory(totalBytes: total * 1024, usedBytes: used * 1024)
        if let swapTotal = kb["SwapTotal"] {
            let swapFree = min(kb["SwapFree"] ?? swapTotal, swapTotal)
            memory.swapTotalBytes = swapTotal * 1024
            memory.swapUsedBytes = (swapTotal - swapFree) * 1024
        }
        return memory
    }

    /// `hw.memsize` bytes, then `vm_stat` pages (used = active + wired + compressor, as Activity Monitor), then
    /// `vm.swapusage` ("total = 2048.00M  used = 1024.50M …").
    private static func darwinMemory(_ lines: [String]) -> HostMonitorMemory? {
        guard let total = lines.lazy.compactMap({ UInt64($0.trimmingCharacters(in: .whitespaces)) }).first,
              total > 0 else { return nil }
        var pageSize: UInt64 = 4096
        var pages: [String: UInt64] = [:]
        var swapTotal: UInt64?
        var swapUsed: UInt64?
        for line in lines {
            if let range = line.range(of: "page size of ") {
                pageSize = UInt64(line[range.upperBound...].prefix { $0.isNumber }) ?? pageSize
            } else if line.contains("total =") {
                swapTotal = swapMegabytes(line, key: "total")
                swapUsed = swapMegabytes(line, key: "used")
            } else if let colon = line.firstIndex(of: ":") {
                let key = line[..<colon].trimmingCharacters(in: .whitespaces)
                let digits = line[line.index(after: colon)...].trimmingCharacters(in: CharacterSet(charactersIn: " ."))
                if let value = UInt64(digits) { pages[key] = value }
            }
        }
        let usedPages = (pages["Pages active"] ?? 0) + (pages["Pages wired down"] ?? 0)
            + (pages["Pages occupied by compressor"] ?? 0)
        return HostMonitorMemory(
            totalBytes: total, usedBytes: min(total, usedPages * pageSize),
            swapTotalBytes: swapTotal, swapUsedBytes: swapUsed)
    }

    private static func swapMegabytes(_ line: String, key: String) -> UInt64? {
        guard let range = line.range(of: key + " = ") else { return nil }
        let token = line[range.upperBound...].prefix { !$0.isWhitespace }
        guard let unit = token.last, let value = Double(token.dropLast()) else { return nil }
        let scale: Double
        switch unit {
        case "K": scale = 1024
        case "M": scale = 1_048_576
        case "G": scale = 1_073_741_824
        default: return nil
        }
        return UInt64(value * scale)
    }

    private static func windowsMemory(_ lines: [String]) -> HostMonitorMemory? {
        let kb = keyed(lines)
        guard let total = kb["TotalVisibleMemorySize"], total > 0 else { return nil }
        let free = min(kb["FreePhysicalMemory"] ?? 0, total)
        var memory = HostMonitorMemory(totalBytes: total * 1024, usedBytes: (total - free) * 1024)
        if let swapTotal = kb["SizeStoredInPagingFiles"] {
            let swapFree = min(kb["FreeSpaceInPagingFiles"] ?? swapTotal, swapTotal)
            memory.swapTotalBytes = swapTotal * 1024
            memory.swapUsedBytes = (swapTotal - swapFree) * 1024
        }
        return memory
    }

    /// `{ sec = 1799000000, usec = 123456 } …`
    private static func darwinBootSeconds(_ line: String) -> Int? {
        guard let range = line.range(of: "sec = ") else { return nil }
        return Int(line[range.upperBound...].prefix { $0.isNumber })
    }

    /// "name rx tx" (POSIX) or "name\trx\ttx" (Windows names have spaces). Virtual links are dropped; a name seen
    /// twice keeps its first row.
    private static func interfaces(_ lines: [String], separator: Character) -> [HostMonitorInterfaceCounters] {
        var seen = Set<String>()
        var result: [HostMonitorInterfaceCounters] = []
        for line in lines {
            let parts: [Substring]
            if separator == "\t" {
                parts = line.split(separator: "\t", omittingEmptySubsequences: false)
            } else {
                parts = fields(line)
            }
            guard parts.count >= 3 else { continue }
            let name = parts[0].trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, !isVirtualInterface(name), !seen.contains(name),
                  let rx = UInt64(parts[1].trimmingCharacters(in: .whitespaces)),
                  let tx = UInt64(parts[2].trimmingCharacters(in: .whitespaces)) else { continue }
            seen.insert(name)
            result.append(HostMonitorInterfaceCounters(name: name, rxBytes: rx, txBytes: tx))
        }
        return result
    }

    /// "mount\ttotalKB\tusedKB\tavailKB". On macOS every APFS volume reports the whole container as its size, so
    /// used is container used (total - available).
    private static func disks(_ lines: [String], platform: HostMonitorPlatform) -> [HostMonitorDisk] {
        var seen = Set<String>()
        var result: [HostMonitorDisk] = []
        for line in lines {
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard parts.count >= 4,
                  let total = UInt64(parts[1].trimmingCharacters(in: .whitespaces)),
                  var used = UInt64(parts[2].trimmingCharacters(in: .whitespaces)),
                  let available = UInt64(parts[3].trimmingCharacters(in: .whitespaces)), total > 0 else { continue }
            let mount = String(parts[0])
            guard !mount.isEmpty, !isSystemMount(mount), !seen.contains(mount) else { continue }
            if platform == .darwin { used = total > available ? total - available : 0 }
            seen.insert(mount)
            result.append(HostMonitorDisk(
                mount: mount, totalBytes: total * 1024, usedBytes: used * 1024, availableBytes: available * 1024))
        }
        return result
    }

    /// "pid user pcpu rssKB command…" (the command may contain spaces).
    private static func posixProcesses(_ lines: [String]) -> [HostMonitorProcess] {
        lines.compactMap { line in
            let parts = line.split(maxSplits: 4, omittingEmptySubsequences: true, whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count == 5, let pid = Int(parts[0]), let rss = UInt64(parts[3]) else { return nil }
            let command = parts[4].trimmingCharacters(in: .whitespaces)
            guard !command.isEmpty else { return nil }
            return HostMonitorProcess(
                pid: pid, user: String(parts[1]), command: command, cpuPercent: Double(parts[2]), residentBytes: rss * 1024)
        }
    }

    /// "pid\tuser\tcpuSeconds\tworkingSetKB\tname"; %CPU comes from the delta engine.
    private static func windowsProcesses(_ lines: [String]) -> [HostMonitorProcess] {
        lines.compactMap { line in
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard parts.count >= 5, let pid = Int(parts[0].trimmingCharacters(in: .whitespaces)) else { return nil }
            let command = parts[4...].joined(separator: "\t").trimmingCharacters(in: .whitespaces)
            guard !command.isEmpty else { return nil }
            return HostMonitorProcess(
                pid: pid, user: String(parts[1]), command: command, cpuPercent: nil,
                residentBytes: (UInt64(parts[3].trimmingCharacters(in: .whitespaces)) ?? 0) * 1024,
                cpuSeconds: Double(parts[2].trimmingCharacters(in: .whitespaces)))
        }
    }

    private static func merge(_ primary: [HostMonitorProcess], _ secondary: [HostMonitorProcess]) -> [HostMonitorProcess] {
        var seen = Set<Int>()
        return (primary + secondary).filter { seen.insert($0.pid).inserted }
    }
}

/// Turns consecutive samples into rates. Any counter that went backwards, a CPU total that did not grow, or
/// Δt <= 0.2 s (reboot, interface reset, clock jump) discards that one delta and reports `nil`, never a negative
/// value or a `UInt64` underflow spike.
public struct HostMonitorDeltaEngine: Sendable {
    public static let minimumInterval: Double = 0.2
    private var previous: HostMonitorRawSample?

    public init() {}

    public mutating func reset() {
        previous = nil
    }

    public mutating func ingest(_ sample: HostMonitorRawSample) -> HostMonitorSnapshot {
        defer { previous = sample }
        let prior = previous
        let interval = prior.flatMap { Self.interval(from: $0, to: sample) }

        var cpuPercent: Double?
        switch sample.cpu {
        case let .instantPercent(value):
            cpuPercent = value
        case let .counters(active, total):
            if case let .counters(oldActive, oldTotal)? = prior?.cpu, interval != nil,
               total > oldTotal, active >= oldActive {
                let deltaActive = active - oldActive
                cpuPercent = min(100, Double(deltaActive) / Double(total - oldTotal) * 100)
            }
        case nil:
            cpuPercent = nil
        }

        var network = HostMonitorNetwork(
            interfaceName: sample.interfaces.max { ($0.rxBytes &+ $0.txBytes) < ($1.rxBytes &+ $1.txBytes) }?.name)
        if let prior, let interval {
            let old = Dictionary(prior.interfaces.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
            var rx: UInt64 = 0
            var tx: UInt64 = 0
            var valid = true
            for counters in sample.interfaces {
                guard let before = old[counters.name] else { continue }
                guard counters.rxBytes >= before.rxBytes, counters.txBytes >= before.txBytes else {
                    valid = false
                    break
                }
                rx += counters.rxBytes - before.rxBytes
                tx += counters.txBytes - before.txBytes
            }
            if valid {
                network.rxBytesPerSecond = Double(rx) / interval
                network.txBytesPerSecond = Double(tx) / interval
            }
        }

        var processes = sample.processes
        if sample.platform == .windows {
            let old = Dictionary(
                (prior?.processes ?? []).map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
            for index in processes.indices {
                processes[index].cpuPercent = nil
                guard let interval, let now = processes[index].cpuSeconds,
                      let before = old[processes[index].pid]?.cpuSeconds, now >= before else { continue }
                processes[index].cpuPercent = (now - before) / interval * 100
            }
        }

        return HostMonitorSnapshot(
            platform: sample.platform, hostname: sample.hostname, platformDescription: sample.platformDescription,
            cores: sample.cores, uptimeSeconds: sample.uptimeSeconds, load: sample.load, cpuPercent: cpuPercent,
            memory: sample.memory, network: network, disks: sample.disks, processes: processes)
    }

    /// The host's monotonic clock when both samples carry it (it also catches reboots), else the device's.
    private static func interval(from old: HostMonitorRawSample, to new: HostMonitorRawSample) -> Double? {
        let delta: Double
        if let before = old.monotonicSeconds, let now = new.monotonicSeconds {
            delta = now - before
        } else {
            delta = new.receivedAt - old.receivedAt
        }
        guard delta.isFinite, delta > minimumInterval else { return nil }
        return delta
    }
}
