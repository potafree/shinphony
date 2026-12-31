import Foundation

extension L10n.Settings {
    /// Host Monitor page and cards (#906 PR 2).
    public enum HostMonitor {
        public static var title: String { ShinL10n.tr("settings.hostMonitor.title", fallback: "Host Monitor") }
        public static var critical: String { ShinL10n.tr("settings.hostMonitor.critical", fallback: "Critical") }
        public static var high: String { ShinL10n.tr("settings.hostMonitor.high", fallback: "High") }
        public static var full: String { ShinL10n.tr("settings.hostMonitor.full", fallback: "Full") }
        public static var memory: String { ShinL10n.tr("settings.hostMonitor.memory", fallback: "Memory") }
        public static var network: String { ShinL10n.tr("settings.hostMonitor.network", fallback: "Network") }
        public static var disk: String { ShinL10n.tr("settings.hostMonitor.disk", fallback: "Disk") }
        public static var resume: String { ShinL10n.tr("settings.hostMonitor.resume", fallback: "Resume") }
        public static var connecting: String { ShinL10n.tr("settings.hostMonitor.connecting", fallback: "Connecting…") }
        public static var copiesAddress: String {
            ShinL10n.tr("settings.hostMonitor.copiesAddress", fallback: "Copies the address")
        }
        public static var online: String { ShinL10n.tr("settings.hostMonitor.online", fallback: "Online") }
        public static func cores(_ count: Int) -> String {
            ShinL10n.trFormat("settings.hostMonitor.cores", fallback: "%lld cores", count)
        }
        public static var oneCore: String { ShinL10n.tr("settings.hostMonitor.core", fallback: "1 core") }
        public static func identitySpoken(_ status: String, _ cores: Int, _ address: String, _ platform: String) -> String {
            ShinL10n.trFormat("settings.hostMonitor.identitySpoken", fallback: "%1$@, %2$lld cores, %3$@ %4$@. Copies the address", status, cores, address, platform)
        }
        public static func load(_ one: Double, _ five: Double, _ fifteen: Double) -> String {
            ShinL10n.trFormat("settings.hostMonitor.load", fallback: "Load %1$.2f · %2$.2f · %3$.2f", one, five, fifteen)
        }
        public static func swap(_ value: String) -> String {
            ShinL10n.trFormat("settings.hostMonitor.swap", fallback: "Sw %@", value)
        }
        public static func diskDetail(_ used: String, _ total: String, _ free: String) -> String {
            ShinL10n.trFormat("settings.hostMonitor.diskDetail", fallback: "%1$@ / %2$@ (%3$@ free)", used, total, free)
        }
        public static func extraDisk(_ mount: String, _ percent: String, _ total: String) -> String {
            ShinL10n.trFormat("settings.hostMonitor.extraDisk", fallback: "\n%1$@ · %2$@ of %3$@", mount, percent, total)
        }
        public static func diskMount(_ mount: String) -> String {
            ShinL10n.trFormat("settings.hostMonitor.diskMount", fallback: "Disk · %@", mount)
        }
        public static func uptimeDays(_ days: Int, _ hours: Int, _ minutes: Int) -> String {
            ShinL10n.trFormat("settings.hostMonitor.uptimeDays", fallback: "up %1$lldd %2$02lld:%3$02lld", days, hours, minutes)
        }
        public static func uptime(_ hours: Int, _ minutes: Int) -> String {
            ShinL10n.trFormat("settings.hostMonitor.uptime", fallback: "up %1$02lld:%2$02lld", hours, minutes)
        }
        public static var sortBy: String {
            ShinL10n.tr("settings.hostMonitor.sortBy", fallback: "Sort top processes by")
        }
        public static var paused: String { ShinL10n.tr("settings.hostMonitor.paused", fallback: "Paused") }
        public static var live: String { ShinL10n.tr("settings.hostMonitor.live", fallback: "Live · 3s") }
        public static var waiting: String { ShinL10n.tr("settings.hostMonitor.waiting", fallback: "Waiting") }
        public static var stopped: String { ShinL10n.tr("settings.hostMonitor.stopped", fallback: "Stopped") }
        public static var firstReading: String {
            ShinL10n.tr("settings.hostMonitor.firstReading", fallback: "Waiting for the first reading…")
        }
        public static var noProcesses: String {
            ShinL10n.tr("settings.hostMonitor.noProcesses", fallback: "No process data from this computer.")
        }
        public static var openTop: String {
            ShinL10n.tr("settings.hostMonitor.openTop", fallback: "Open top in Terminal")
        }
        public static func liveActivityOther(_ other: String) -> String {
            ShinL10n.trFormat("settings.hostMonitor.liveOther", fallback: "Live Activity %@", other)
        }
        public static var connectionDetails: String {
            ShinL10n.tr("settings.hostMonitor.connectionDetails", fallback: "Connection Details")
        }
        public static var hookSetup: String { ShinL10n.tr("settings.hostMonitor.hookSetup", fallback: "Hook Setup") }
        public static var showLiveAuto: String {
            ShinL10n.tr("settings.hostMonitor.showLiveAuto", fallback: "Show Live Activity automatically")
        }
        public static var topProcesses: String {
            ShinL10n.tr("settings.hostMonitor.topProcesses", fallback: "Top Processes")
        }
        public static var footerTitle: String {
            ShinL10n.tr("settings.hostMonitor.footerTitle", fallback: "Host & Live Activity")
        }
        public static func pidUser(_ pid: Int, _ user: String) -> String {
            ShinL10n.trFormat("settings.hostMonitor.pid", fallback: "PID %1$lld · %2$@", pid, user)
        }
        public static func processSpoken(_ command: String, _ cpu: String, _ memory: String, _ pid: Int, _ user: String) -> String {
            ShinL10n.trFormat("settings.hostMonitor.processSpoken", fallback: "%1$@, %2$@ CPU, %3$@, PID %4$lld, %5$@", command, cpu, memory, pid, user)
        }
    }
}

extension L10n.Settings {
    /// Live Activity controls (#906 PR 2).
    public enum LiveActivity {
        public static func startsAuto(_ host: String) -> String {
            ShinL10n.trFormat("settings.live.startsAuto", fallback: "Starts automatically for %@.", host)
        }
        public static func startAuto(_ host: String) -> String {
            ShinL10n.trFormat("settings.live.startAuto", fallback: "Start automatically for %@.", host)
        }
        public static func following(_ host: String) -> String {
            ShinL10n.trFormat("settings.live.following", fallback: "Following %@", host)
        }
        public static var liveActivity: String { ShinL10n.tr("settings.liveActivity", fallback: "Live Activity") }
        public static var turnOnFirst: String {
            ShinL10n.tr("settings.live.turnOn", fallback: "Turn on Live Activities for Shinphony in iOS Settings first.")
        }
        public static var stoppedConnecting: String {
            ShinL10n.tr("settings.live.stoppedConnecting", fallback: "Updates stopped connecting. Stop, then try again.")
        }
        public static var connecting: String { ShinL10n.tr("settings.live.connecting", fallback: "Connecting…") }
        public static var goHome: String {
            ShinL10n.tr("settings.live.goHome", fallback: "Go to your Home Screen: it appears in the Dynamic Island, and on your Lock Screen.")
        }
        public static var shown: String {
            ShinL10n.tr("settings.live.shown", fallback: "Shown in the Dynamic Island and on your Lock Screen.")
        }
        public static func seeWhat(_ host: String) -> String {
            ShinL10n.trFormat("settings.live.seeWhat", fallback: "See what %@ is doing in the Dynamic Island and on your Lock Screen.", host)
        }
        public static func followingOther(_ host: String) -> String {
            ShinL10n.trFormat("settings.live.followingOther", fallback: "following %@", host)
        }
        public static var anotherHost: String { ShinL10n.tr("settings.live.anotherHost", fallback: "another host") }
        public static var switchAction: String { ShinL10n.tr("settings.live.switch", fallback: "Switch") }
        public static var pleaseWait: String { ShinL10n.tr("settings.live.wait", fallback: "Please wait…") }
        public static var stop: String { ShinL10n.tr("settings.live.stop", fallback: "Stop") }
        public static var openIOSSettings: String {
            ShinL10n.tr("settings.live.openSettings", fallback: "Open iOS Settings")
        }
        public static var showOnLockScreen: String {
            ShinL10n.tr("settings.live.showLock", fallback: "Show on Lock Screen")
        }
        public static var showAutomatically: String {
            ShinL10n.tr("settings.live.showAuto", fallback: "Show automatically")
        }
        public static var notReady: String {
            ShinL10n.tr("settings.live.notReady", fallback: "Not ready yet. Try again in a moment.")
        }
        public static var changeFailed: String {
            ShinL10n.tr("settings.live.changeFailed", fallback: "Could not change this. Check your connection and try again.")
        }
        public static var stopFailed: String {
            ShinL10n.tr("settings.live.stopFailed", fallback: "Could not stop. Try again.")
        }
        public static var startFailed: String {
            ShinL10n.tr("settings.live.startFailed", fallback: "Could not start. Check your connection and try again.")
        }
    }
}

extension L10n.Settings {
    /// Server info page (#906 PR 2).
    public enum ServerInfo {
        public static var unknownHost: String { ShinL10n.tr("settings.server.unknownHost", fallback: "Unknown host") }
        public static var unknownOS: String { ShinL10n.tr("settings.server.unknownOS", fallback: "Unknown OS") }
        public static var unknownUptime: String {
            ShinL10n.tr("settings.server.unknownUptime", fallback: "Unknown uptime")
        }
        public static var timeout: String { ShinL10n.tr("settings.server.timeout", fallback: "Connection timed out.") }
        public static var unreachable: String {
            ShinL10n.tr("settings.server.unreachable", fallback: "Could not reach this computer.")
        }
        public static var verifyHostKey: String {
            ShinL10n.tr("settings.server.verifyHostKey", fallback: "Verify host key")
        }
        public static var checkSettings: String {
            ShinL10n.tr("settings.server.checkSettings", fallback: "Check connection settings")
        }
        public static var unknown: String { ShinL10n.tr("settings.server.unknown", fallback: "Unknown") }
        public static var checking: String { ShinL10n.tr("settings.server.checking", fallback: "Checking…") }
        public static var online: String { ShinL10n.tr("settings.server.online", fallback: "Online") }
        public static var failed: String { ShinL10n.tr("settings.server.failed", fallback: "Failed") }
        public static var unverified: String { ShinL10n.tr("settings.server.unverified", fallback: "Unverified") }
        public static var title: String { ShinL10n.tr("settings.server.title", fallback: "Server info") }
        public static var host: String { ShinL10n.tr("settings.server.host", fallback: "Host") }
        public static var os: String { ShinL10n.tr("settings.server.os", fallback: "OS / platform") }
        public static var uptime: String { ShinL10n.tr("settings.server.uptime", fallback: "Uptime") }
        public static var cpuLoad: String { ShinL10n.tr("settings.server.cpuLoad", fallback: "CPU load") }
        public static var memory: String { ShinL10n.tr("settings.server.memory", fallback: "Memory") }
        public static var disk: String { ShinL10n.tr("settings.server.disk", fallback: "Disk") }
        public static var workingDir: String { ShinL10n.tr("settings.server.workdir", fallback: "Working dir") }
        public static var liveActivity: String {
            ShinL10n.tr("settings.server.liveActivity", fallback: "Live Activity")
        }
        public static var pullToRefresh: String {
            ShinL10n.tr("settings.server.pullToRefresh", fallback: "Pull to refresh to check this computer.")
        }
        public static var address: String { ShinL10n.tr("settings.server.address", fallback: "Address") }
        public static var refreshing: String {
            ShinL10n.tr("settings.server.refreshing", fallback: "Refreshing host status…")
        }
        public static var switchAction: String { ShinL10n.tr("settings.server.switch", fallback: "Switch") }
        public static var showAutomatically: String {
            ShinL10n.tr("settings.server.showAuto", fallback: "Show automatically")
        }
    }
}

extension L10n.Settings {
    /// Support diagnostics page (#906 PR 2).
    public enum Diagnostics {
        public static var summaryNote: String {
            ShinL10n.tr("settings.diag.summaryNote", fallback: "Only platform, build mode and recent status and SSH stage categories. No host names, addresses, page text, keys, tokens or terminal output. Nothing is sent automatically. Review before sharing.")
        }
        public static var traceNote: String {
            ShinL10n.tr("settings.diag.traceNote", fallback: "What the app did with your recent notification, Live Activity and Agents taps, step by step. Send it with a bug report so the tap can be replayed. Event and session IDs only. No host names, paths, prompts or terminal text.")
        }
        public static var title: String { ShinL10n.tr("settings.diag.title", fallback: "Support diagnostics") }
        public static var summaryLabel: String { ShinL10n.tr("settings.diag.summary", fallback: "Diagnostics summary") }
        public static var timeWindow: String { ShinL10n.tr("settings.diag.window", fallback: "Time window") }
        public static var nothingRecorded: String {
            ShinL10n.tr("settings.diag.nothing", fallback: "Nothing recorded in this window.")
        }
        public static var tapOne: String { ShinL10n.tr("settings.diag.tapOne", fallback: "1 tap") }
        public static func taps(_ count: Int) -> String {
            ShinL10n.trFormat("settings.diag.taps", fallback: "%lld taps", count)
        }
        public static var stepOne: String { ShinL10n.tr("settings.diag.stepOne", fallback: "1 step") }
        public static func steps(_ count: Int) -> String {
            ShinL10n.trFormat("settings.diag.steps", fallback: "%lld steps", count)
        }
        public static var summaryHeader: String {
            ShinL10n.tr("settings.diag.summaryHeader", fallback: "Diagnostic summary")
        }
        public static var traceHeader: String { ShinL10n.tr("settings.diag.traceHeader", fallback: "Tap trace") }
        public static var copySummary: String { ShinL10n.tr("settings.diag.copySummary", fallback: "Copy summary") }
        public static var clearSummary: String { ShinL10n.tr("settings.diag.clearSummary", fallback: "Clear summary") }
        public static var copyTrace: String { ShinL10n.tr("settings.diag.copyTrace", fallback: "Copy trace") }
        public static var exportTrace: String { ShinL10n.tr("settings.diag.exportTrace", fallback: "Export tap trace") }
        public static var saveFailed: String {
            ShinL10n.tr("settings.diag.saveFailed", fallback: "Could not save the trace. Copy it instead.")
        }
        public static var shared: String { ShinL10n.tr("settings.diag.shared", fallback: "Shared") }
        public static var cleared: String { ShinL10n.tr("settings.diag.cleared", fallback: "Cleared") }
    }
}
