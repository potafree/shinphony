import Foundation

extension L10n {
    /// Home list, cards, switcher, New session and the Needs-you capsule (#906 PR 2).
    public enum Home {
        public static var railEmptyOther: String { ShinL10n.tr("home.rail.emptyOther", fallback: "No other active sessions") }
        public static var railAllSessions: String { ShinL10n.tr("home.rail.allSessions", fallback: "All Sessions") }
        public static var railNew: String { ShinL10n.tr("home.rail.new", fallback: "+ New") }
        public static var railCurrent: String { ShinL10n.tr("home.rail.current", fallback: "Current") }
        public static var railEnded: String { ShinL10n.tr("home.rail.ended", fallback: "Ended") }
        public static func railSwitchTo(_ count: Int) -> String {
            ShinL10n.trFormat("home.rail.switchTo", fallback: "Switch to · %lld", count)
        }
        public static var title: String { ShinL10n.tr("home.title", fallback: "Home") }
        public static var searchAll: String {
            ShinL10n.tr("home.search.all", fallback: "Search sessions, folders, computers")
        }
        public static var searchSessions: String { ShinL10n.tr("home.search.sessions", fallback: "Search sessions") }
        public static var newSessionCommand: String { ShinL10n.tr("home.newSession.command", fallback: "New Session") }
        public static var open: String { ShinL10n.tr("home.menu.open", fallback: "Open") }
        public static var copyAddress: String { ShinL10n.tr("home.menu.copyAddress", fallback: "Copy address") }
        public static var showHelpers: String { ShinL10n.tr("home.menu.showHelpers", fallback: "Show helpers") }
        public static var unpin: String { ShinL10n.tr("home.pin.unpin", fallback: "Unpin from Home") }
        public static var pinSession: String { ShinL10n.tr("home.pin.pinSession", fallback: "Pin session to Home") }
        public static var pin: String { ShinL10n.tr("home.pin.pin", fallback: "Pin to Home") }
        public static func pinSynced(_ host: String) -> String {
            ShinL10n.trFormat("home.pin.syncedVia", fallback: "Synced with %@ via herdr", host)
        }
        public static var pinLocalOnly: String { ShinL10n.tr("home.pin.localOnly", fallback: "On this device only") }
        public static var keepInBackground: String {
            ShinL10n.tr("home.keepInBackground", fallback: "Keep in background")
        }
        public static var monitor: String { ShinL10n.tr("home.swipe.monitor", fallback: "Monitor") }
        public static var relativeNow: String { ShinL10n.tr("home.time.now", fallback: "now") }
        public static func relativeMinutes(_ count: Int) -> String {
            ShinL10n.trFormat("home.time.minutes", fallback: "%lldm", count)
        }
        public static func relativeHours(_ count: Int) -> String {
            ShinL10n.trFormat("home.time.hours", fallback: "%lldh", count)
        }
        public static func relativeDays(_ count: Int) -> String {
            ShinL10n.trFormat("home.time.days", fallback: "%lldd", count)
        }
        public static func relativeWeeks(_ count: Int) -> String {
            ShinL10n.trFormat("home.time.weeks", fallback: "%lldw", count)
        }
        public static func relativeYears(_ count: Int) -> String {
            ShinL10n.trFormat("home.time.years", fallback: "%lldy", count)
        }
        public static func ago(_ age: String) -> String {
            ShinL10n.trFormat("home.time.ago", fallback: "%@ ago", age)
        }
        public static func asOf(_ age: String) -> String {
            ShinL10n.trFormat("home.time.asOf", fallback: "as of %@", age)
        }
        public static func noReportYet(_ note: String) -> String {
            ShinL10n.trFormat("home.hostNote.noReport", fallback: "%@ · No report yet", note)
        }
        public static func lastSeenJustNow(_ note: String) -> String {
            ShinL10n.trFormat("home.hostNote.seenJustNow", fallback: "%@ · Last seen just now", note)
        }
        public static func lastSeenAgo(_ note: String, _ age: String) -> String {
            ShinL10n.trFormat("home.hostNote.seenAgo", fallback: "%1$@ · Last seen %2$@ ago", note, age)
        }
        public static var statusOpen: String { ShinL10n.tr("home.status.open", fallback: "Open") }
        public static var statusIdle: String { ShinL10n.tr("home.status.idle", fallback: "Idle") }
        public static var newSession: String { ShinL10n.tr("home.computerMenu.newSession", fallback: "New session") }
        public static var hostMonitor: String { ShinL10n.tr("home.computerMenu.hostMonitor", fallback: "Host Monitor") }
        public static func noResults(_ query: String) -> String {
            ShinL10n.trFormat("home.noResults", fallback: "No results for “%@”", query)
        }
        public static var needsYouState: String { ShinL10n.tr("home.needsYou.state", fallback: "Needs you") }
        public static func more(_ count: Int) -> String {
            ShinL10n.trFormat("home.needsYou.more", fallback: "%lld more", count)
        }
        public static var sectionNeedsYou: String { ShinL10n.tr("home.section.needsYou", fallback: "Needs You") }
        public static var showLess: String { ShinL10n.tr("home.showLess", fallback: "Show less") }
        public static var showAll: String { ShinL10n.tr("home.showAll", fallback: "Show all") }
        public static var sectionContinueWorking: String {
            ShinL10n.tr("home.section.continueWorking", fallback: "Continue Working")
        }
        public static var startSession: String { ShinL10n.tr("home.startSession", fallback: "Start a session") }
        public static var sectionComputers: String { ShinL10n.tr("home.section.computers", fallback: "Computers") }
        public static var sectionPinned: String { ShinL10n.tr("home.section.pinned", fallback: "Pinned") }
        public static var sectionWorking: String { ShinL10n.tr("home.section.working", fallback: "Working") }
        public static var finishedOne: String { ShinL10n.tr("home.history.one", fallback: "1 finished session") }
        public static func finishedCount(_ count: Int) -> String {
            ShinL10n.trFormat("home.history.count", fallback: "%lld finished sessions", count)
        }
        public static var sectionHistory: String { ShinL10n.tr("home.section.history", fallback: "History") }
        public static var addComputer: String { ShinL10n.tr("home.addComputer", fallback: "Add computer") }
        public static var addFirstComputer: String {
            ShinL10n.tr("home.addFirstComputer", fallback: "Add your first computer to see its sessions here")
        }
        public static var notConnected: String { ShinL10n.tr("home.computer.notConnected", fallback: "Not connected") }
        public static var connected: String { ShinL10n.tr("home.computer.connected", fallback: "Connected") }
        public static var helperOne: String { ShinL10n.tr("home.helpers.one", fallback: "1 helper") }
        public static func helpers(_ count: Int) -> String {
            ShinL10n.trFormat("home.helpers.count", fallback: "%lld helpers", count)
        }
        public static func helperOneWorking(_ working: Int) -> String {
            ShinL10n.trFormat("home.helpers.oneWorking", fallback: "1 helper · %lld working", working)
        }
        public static func helpersWorking(_ count: Int, _ working: Int) -> String {
            ShinL10n.trFormat("home.helpers.countWorking", fallback: "%1$lld helpers · %2$lld working", count, working)
        }
        public static func sessionsCount(_ count: Int) -> String {
            ShinL10n.trFormat("home.computer.sessionsCount", fallback: "%lld sessions", count)
        }
        public static func snapshotSpoken(_ label: String) -> String {
            ShinL10n.trFormat("home.card.snapshot", fallback: "snapshot %@", label)
        }
        public static var unread: String { ShinL10n.tr("home.semantics.unread", fallback: "unread") }
        public static var connecting: String { ShinL10n.tr("home.connecting", fallback: "Connecting⁠…") }
        public static var retrying: String { ShinL10n.tr("home.retrying", fallback: "Retrying⁠…") }
        public static var offline: String { ShinL10n.tr("home.card.offline", fallback: "Offline") }
        public static var failed: String { ShinL10n.tr("home.card.failed", fallback: "Failed") }
        public static var noPreview: String { ShinL10n.tr("home.card.noPreview", fallback: "No preview yet") }
        public static func newSessionOn(_ computer: String) -> String {
            ShinL10n.trFormat("home.cell.newSessionOn", fallback: "New session on %@", computer)
        }
        public static var collapse: String { ShinL10n.tr("home.cell.collapse", fallback: "Collapse") }
        public static var expand: String { ShinL10n.tr("home.cell.expand", fallback: "Expand") }
        public static var capsuleOpensList: String {
            ShinL10n.tr("home.capsule.opensList", fallback: "Opens the list of waiting sessions.")
        }
        public static var capsuleOpensSession: String {
            ShinL10n.tr("home.capsule.opensSession", fallback: "Opens this session.")
        }
        public static var sessions: String { ShinL10n.tr("home.switcher.title", fallback: "Sessions") }
        public static var renameSession: String { ShinL10n.tr("home.switcher.rename", fallback: "Rename session") }
        public static var switcherTitleLabel: String {
            ShinL10n.tr("home.switcher.titleLabel", fallback: "Session title. Long press for previous session.")
        }
        public static var recent: String { ShinL10n.tr("home.switcher.recent", fallback: "Recent") }
        public static var noMatches: String { ShinL10n.tr("home.switcher.noMatches", fallback: "No matches") }
        public static var noOpenSessions: String {
            ShinL10n.tr("home.switcher.noSessions", fallback: "No open sessions")
        }
        public static var cmdOpenSwitcher: String { ShinL10n.tr("home.switcher.cmd.open", fallback: "Open Switcher") }
        public static var cmdPreviousSession: String {
            ShinL10n.tr("home.switcher.cmd.previous", fallback: "Previous Session")
        }
        public static var cmdSelectPrevious: String {
            ShinL10n.tr("home.switcher.cmd.up", fallback: "Select Previous Row")
        }
        public static var cmdSelectNext: String { ShinL10n.tr("home.switcher.cmd.down", fallback: "Select Next Row") }
        public static var cmdOpenSelected: String {
            ShinL10n.tr("home.switcher.cmd.openSelected", fallback: "Open Selected Session")
        }
        public static var newSessionTitle: String { ShinL10n.tr("home.newSession.title", fallback: "New session") }
        public static var newWindow: String { ShinL10n.tr("home.newSession.window", fallback: "New window") }
        public static var start: String { ShinL10n.tr("home.newSession.start", fallback: "Start") }
        public static var modeLabel: String {
            ShinL10n.tr("home.newSession.mode", fallback: "Start a new session or a new window")
        }
        public static var runWith: String { ShinL10n.tr("home.newSession.runWith", fallback: "Run with") }
        public static var tmuxSession: String { ShinL10n.tr("home.newSession.tmuxSession", fallback: "tmux session") }
        public static var computer: String { ShinL10n.tr("home.newSession.computer", fallback: "Computer") }
        public static var folder: String { ShinL10n.tr("home.newSession.folder", fallback: "Folder") }
        public static var space: String { ShinL10n.tr("home.newSession.space", fallback: "Space") }
        public static var newSpace: String { ShinL10n.tr("home.newSession.newSpace", fallback: "New space") }
        public static var errTmuxGone: String {
            ShinL10n.tr("home.newSession.err.tmuxGone", fallback: "That tmux session no longer exists. Pick another session.")
        }
        public static var errTmuxName: String {
            ShinL10n.tr("home.newSession.err.tmuxName", fallback: "That name cannot be used for a tmux session. Use letters, numbers, dash or underscore.")
        }
        public static var errOperation: String {
            ShinL10n.tr("home.newSession.err.operation", fallback: "This create lost its operation ID. Close and reopen the panel.")
        }
        public static var errTmuxRequest: String {
            ShinL10n.tr("home.newSession.err.tmuxRequest", fallback: "This tmux create request is not valid. Check the name and folder.")
        }
        public static var errTmuxTarget: String {
            ShinL10n.tr("home.newSession.err.tmuxTarget", fallback: "That tmux target is no longer valid. Pick another session.")
        }
        public static var errTmuxIdentity: String {
            ShinL10n.tr("home.newSession.err.tmuxIdentity", fallback: "The tmux session identity could not be verified. Refresh the session list.")
        }
        public static var errHerdrName: String {
            ShinL10n.tr("home.newSession.err.herdrName", fallback: "That name cannot be used for a herdr session.")
        }
        public static var errHerdrRejected: String {
            ShinL10n.tr("home.newSession.err.herdrRejected", fallback: "herdr-core did not accept this session. Refresh the session list and try again.")
        }
        public static var errHerdrUnreachable: String {
            ShinL10n.tr("home.newSession.err.herdrUnreachable", fallback: "herdr-core is not reachable on this host. Check the connection and try again.")
        }
        public static var errHerdrOld: String {
            ShinL10n.tr("home.newSession.err.herdrOld", fallback: "This host runs an older herdr-core. Update it on the host and try again.")
        }
        public static func errPermission(_ path: String) -> String {
            ShinL10n.trFormat("home.newSession.err.permission", fallback: "Permission denied reading %@.", path)
        }
        public static func errDisconnected(_ path: String) -> String {
            ShinL10n.trFormat("home.newSession.err.disconnected", fallback: "Not connected while reading %@.", path)
        }
        public static func errNotFolder(_ path: String) -> String {
            ShinL10n.trFormat("home.newSession.err.notFolder", fallback: "%@ is not a folder that can be used.", path)
        }
        public static var errGeneric: String {
            ShinL10n.tr("home.newSession.err.generic", fallback: "Something went wrong creating this session. Try again.")
        }
    }
}
