import Darwin
import Foundation
import os

/// #716: launch milestones as signpost events (Instruments › os_signpost, subsystem `net.potafree.shinphony`,
/// category `launch`) and as log lines with the milliseconds since the process started, so a cold and a warm launch
/// can be read from `log stream --predicate 'subsystem == "net.potafree.shinphony" AND category == "launch"'`.
public enum LaunchTiming {
    static let signposter = OSSignposter(subsystem: "net.potafree.shinphony", category: "launch")
    static let log = Logger(subsystem: "net.potafree.shinphony", category: "launch")

    public static func mark(_ step: StaticString, _ detail: String = "") {
        let ms = millisecondsSinceProcessStart()
        signposter.emitEvent(step, "t=\(ms)ms \(detail, privacy: .public)")
        log.info("launch \(step, privacy: .public) t=\(ms)ms \(detail, privacy: .public)")
    }

    /// Wall time since the kernel started this process; -1 when it cannot be read.
    public static func millisecondsSinceProcessStart(now: Date = Date()) -> Int {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&name, u_int(name.count), &info, &size, nil, 0) == 0 else { return -1 }
        let start = info.kp_proc.p_starttime
        let started = Double(start.tv_sec) + Double(start.tv_usec) / 1_000_000
        return Int((now.timeIntervalSince1970 - started) * 1000)
    }
}
