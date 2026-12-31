import Foundation
import Inventory
import ShinDesign
import ShinL10n
import ShinModels

/// Where a Home list is shown (DESIGN.md D4). `full` is the phone Home and the collapsed iPad column; `sidebar` is
/// the iPad primary column (Computers only); `dashboard` is the iPad detail column (Needs You + Continue Working).
public enum HomePresentation: String, Sendable, Equatable, CaseIterable {
    case full
    case sidebar
    case dashboard
}

/// Columns and cap of the Continue Working grid (DESIGN.md D4, #883): phone 2 × 2 (one column of two at accessibility
/// sizes); the iPad dashboard fits 196pt-minimum columns (stride 208pt, 1…5; AX 320pt, 1…3) with row-aligned limits
/// (2 rows for <= 3 cols -> 3×2 = 6 on 13" portrait split; 3 rows for 4…5 cols -> 4×3 = 12 landscape split,
/// 5×3 = 15 landscape full).
public struct HomeCardMetrics: Equatable, Hashable, Sendable {
    public var columns: Int
    public var limit: Int

    public init(columns: Int, limit: Int) {
        self.columns = columns
        self.limit = limit
    }

    public static func phone(accessibility: Bool) -> HomeCardMetrics {
        accessibility ? HomeCardMetrics(columns: 1, limit: 2) : HomeCardMetrics(columns: 2, limit: 4)
    }

    public static func dashboard(width: CGFloat, accessibility: Bool = false) -> HomeCardMetrics {
        let cols = homeDashboardColumns(width: width, accessibility: accessibility)
        let rows = (!accessibility && cols >= 4) ? 3 : 2
        return HomeCardMetrics(columns: cols, limit: cols * rows)
    }
}

/// The smallest card width of the dashboard grid at standard Dynamic Type (#883, DESIGN.md D4).
public let homeDashboardMinimumCardWidth: CGFloat = 196

/// Backward-compatible alias for `homeDashboardMinimumCardWidth`.
public let homeCardMinimumWidth: CGFloat = homeDashboardMinimumCardWidth

/// The smallest card width of the dashboard grid at Accessibility Dynamic Type (AX1–AX5).
public let homeCardAccessibilityMinimumWidth: CGFloat = 320

/// Inter-item spacing of the dashboard grid.
public let homeCardGridSpacing: CGFloat = 12

/// Dashboard column count from `width`: stride 208pt clamped 1…5 (standard), or stride 332pt clamped 1…3 (AX1–AX5).
public func homeDashboardColumns(width: CGFloat, accessibility: Bool = false) -> Int {
    guard width.isFinite, width > 0 else { return 1 }
    if accessibility {
        return min(3, max(1, Int(((width + homeCardGridSpacing) / (homeCardAccessibilityMinimumWidth + homeCardGridSpacing)).rounded(.down))))
    }
    if width >= 390, width < homeDashboardMinimumCardWidth * 2 + homeCardGridSpacing {
        return 2 // iPad mini 8.3" portrait split (392pt cardAreaWidth -> 2 × 190pt)
    }
    return min(5, max(1, Int(((width + homeCardGridSpacing) / (homeDashboardMinimumCardWidth + homeCardGridSpacing)).rounded(.down))))
}

/// The x ranges of `columns` grid columns across `width`. A vertical hinge (`fold`, in the same coordinates) splits
/// the columns between its two sides so no card crosses it (Duo, D4).
public func homeGridColumns(width: CGFloat, columns: Int, spacing: CGFloat, fold: ClosedRange<CGFloat>?) -> [ClosedRange<CGFloat>] {
    let count = max(1, columns)
    func even(_ start: CGFloat, _ end: CGFloat, _ n: Int) -> [ClosedRange<CGFloat>] {
        guard n > 0 else { return [] }
        let span = max(0, end - start)
        let each = max(0, (span - spacing * CGFloat(n - 1)) / CGFloat(n))
        return (0..<n).map { index in
            let x = start + CGFloat(index) * (each + spacing)
            return x...(x + each)
        }
    }
    guard let fold, fold.lowerBound > 0, fold.upperBound < width else { return even(0, width, count) }
    let left = fold.lowerBound
    let right = width - fold.upperBound
    if count == 1 { return left >= right ? even(0, left, 1) : even(fold.upperBound, width, 1) }
    var leftCount = Int((CGFloat(count) * left / (left + right)).rounded())
    leftCount = min(count - 1, max(1, leftCount))
    return even(0, left, leftCount) + even(fold.upperBound, width, count - leftCount)
}

/// Status dot colours (Astra on #670): semantic, never the accent. The unread marker stays the accent.
public enum HomeStatusTone: String, Sendable, Equatable, Hashable {
    /// Connected, working.
    case success
    /// Needs you.
    case warning
    /// Failed.
    case danger
    /// Idle, done, offline: tertiary text.
    case idle

    public static func forActivity(_ activity: String?) -> HomeStatusTone {
        switch activity {
        case "working": return .success
        case "question", "approval", "blocked": return .warning
        case "failed", "error": return .danger
        default: return .idle
        }
    }

    public static func forState(_ state: AgentState, source: AgentStateSource) -> HomeStatusTone {
        if source == .none { return .idle }
        switch state {
        case .working: return .success
        case .question, .approval: return .warning
        case .failed: return .danger
        case .done, .idle, .unknown: return .idle
        }
    }

    public static func forConversation(_ conversation: TreeConversation) -> HomeStatusTone {
        if conversation.isFinished {
            if let code = conversation.target?.hcExitCode, code != 0 { return .danger }
            if let reason = conversation.target?.hcReason, ["signaled", "holder_lost"].contains(reason) {
                return .danger
            }
            return .idle
        }
        return forActivity(conversation.activity)
    }

    public func color(in theme: ShinTheme) -> ShinColor {
        switch self {
        case .success: return theme.success
        case .warning: return theme.warning
        case .danger: return theme.danger
        case .idle: return theme.textTertiary
        }
    }
}

/// A snapshot card (D4 Continue Working / Needs You). The thumbnail is drawn only when a snapshot exists, with its
/// capture time (Snapshot Honesty Rule); otherwise the card shows title, provider and last state, no placeholder.
public struct HomeCardData: Equatable, Hashable, Sendable {
    public var sessionId: String
    /// #835: the card's computer, so a row can resolve its pin / open state inside the right host. Nil for previews.
    public var serverId: String?
    /// #810: the canonical store key (`target:<serverID>/<identity>` or `tab:<sessionID>`).
    public var snapshotKey: String
    public var title: String
    public var markName: String?
    public var monogram: String?
    public var statusWord: String
    public var tone: HomeStatusTone
    public var timeText: String
    public var directory: String?
    public var hostName: String
    /// Needs You cards: the question, two lines.
    public var question: String?
    public var snapshotLabel: String?
    public var unread: Bool
    /// #810: an opened Pinned session promoted into Continue Working carries a `pin.fill` badge.
    public var isPinned: Bool
    /// #810: the session is still connecting; the card shows an inline spinner instead of the status dot.
    public var isConnecting: Bool
    /// #810: the session is disconnected; an honest snapshot is dimmed and says Offline.
    public var isConnected: Bool

    public init(sessionId: String, serverId: String? = nil, snapshotKey: String = "", title: String, markName: String?, monogram: String?,
                statusWord: String, tone: HomeStatusTone, timeText: String, directory: String?, hostName: String,
                question: String? = nil, snapshotLabel: String? = nil, unread: Bool = false,
                isPinned: Bool = false, isConnecting: Bool = false, isConnected: Bool = true) {
        self.sessionId = sessionId
        self.serverId = serverId
        self.snapshotKey = snapshotKey
        self.title = title
        self.markName = markName
        self.monogram = monogram
        self.statusWord = statusWord
        self.tone = tone
        self.timeText = timeText
        self.directory = directory
        self.hostName = hostName
        self.question = question
        self.snapshotLabel = snapshotLabel
        self.unread = unread
        self.isPinned = isPinned
        self.isConnecting = isConnecting
        self.isConnected = isConnected
    }

    public var hasSnapshot: Bool { snapshotLabel != nil }

    /// A stored-but-not-live snapshot: disconnected or failed. The thumbnail is dimmed, never passed off as live.
    public var isDimmed: Bool { !isConnected || tone == .danger }

    /// `dir · host`, the card's monoMeta line.
    public var metaLine: String {
        [directory, hostName].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// Split `(leading, trailing)` parts of `metaLine`: `(directory, " · \(hostName)")` when both are non-empty,
    /// so narrow cards truncate only the directory while preserving `" · \(hostName)"` intact.
    public var metaParts: (leading: String, trailing: String?) {
        let dir = directory?.isEmpty == false ? directory : nil
        let host = hostName.isEmpty ? nil : hostName
        switch (dir, host) {
        case let (d?, h?): return (d, " · \(h)")
        case let (d?, nil): return (d, nil)
        case let (nil, h?): return (h, nil)
        case (nil, nil): return ("", nil)
        }
    }

    public var spokenLabel: String {
        let parts: [String?] = [
            title, SessionDisplayTitle.secondaryHarness(markName, beside: title), statusWord.isEmpty ? nil : statusWord.lowercased(), timeText.isEmpty ? nil : timeText,
            question, directory, hostName, snapshotLabel.map { L10n.Home.snapshotSpoken($0) }, unread ? L10n.Home.unread : nil,
        ]
        return parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// A computer group's header row: neutral badge with the initial (identity colour only as a small dot), name,
/// status dot + word, a 44pt `+` for a new session and the fold chevron (D4 Computers).
public struct HomeComputerHeaderData: Equatable, Hashable, Sendable {
    public var serverId: String
    public var name: String
    public var initial: String
    public var statusWord: String
    public var tone: HomeStatusTone
    public var canAddSession: Bool
    /// A second line under the status: what to check after a failed connect, or "Retrying…" (#740).
    public var detail: String
    /// A connect the person started is under way: an activity indicator stands in for the status dot.
    public var isConnecting: Bool

    public init(serverId: String, name: String, statusWord: String, tone: HomeStatusTone, canAddSession: Bool,
                detail: String = "", isConnecting: Bool = false) {
        self.serverId = serverId
        self.name = name
        self.initial = name.trimmingCharacters(in: .whitespacesAndNewlines).first.map { String($0).uppercased() } ?? "?"
        self.statusWord = statusWord
        self.tone = tone
        self.canAddSession = canAddSession
        self.detail = detail
        self.isConnecting = isConnecting
    }

    /// A word joiner keeps the ellipsis on the word's line (U+2060; never spoken, see `spoken`).
    public static var connectingWord: String { L10n.Home.connecting }
    public static var retryingWord: String { L10n.Home.retrying }

    /// `text` for VoiceOver: without the invisible joiner.
    public static func spoken(_ text: String) -> String { text.replacingOccurrences(of: "\u{2060}", with: "") }

    /// Plain "Connecting…": one line, scaled to fit when the word is wider than the line (largest text sizes).
    public var isPlainConnecting: Bool { isConnecting && detail.isEmpty }

    /// What `onSelect` receives for the `+` (App routing opens a new session on this computer).
    public var newSessionSelection: String { "new-session:\(serverId)" }
}

/// "2m ago", "Just now": when the snapshot on a card was taken.
public func homeSnapshotLabel(_ capturedAt: Date, now: Date) -> String {
    let age = homeRelativeTime(capturedAt, now: now)
    return age == L10n.Home.relativeNow ? L10n.Common.justNow : L10n.Home.ago(age)
}

/// One stored terminal snapshot (JPEG or PNG bytes) and when it was taken.
public struct HomeSnapshot: Sendable, Equatable {
    public var data: Data
    public var capturedAt: Date

    public init(data: Data, capturedAt: Date) {
        self.data = data
        self.capturedAt = capturedAt
    }
}

/// Where Home reads session snapshots (the app adapts `SessionSnapshotStore`; tests use a fake).
public protocol HomeSnapshotProviding: AnyObject, Sendable {
    func snapshot(for sessionId: String) async -> HomeSnapshot?
}

extension TreeConversation {
    /// The active pane's working directory (or discovered target directory), last path component.
    var folderName: String? {
        let directory = (panes.first(where: \.active) ?? panes.first)?.directory ?? target?.directory
        guard let directory, !directory.isEmpty else { return nil }
        let name = (directory as NSString).lastPathComponent
        return name.isEmpty ? directory : name
    }
}

func homeCardData(_ conversation: TreeConversation, sessionId: String, serverId: String, hostName: String, now: Date,
                  snapshotTimes: [String: Date], isPinned: Bool = false, isConnected: Bool = true) -> HomeCardData {
    let mark = ShinAgentMarkInfo.known(conversation.agent)
    let snapshotKey = HomeSnapshotKey.resolve(serverID: serverId, target: conversation.target, sessionID: sessionId)
    let snapshotAt = snapshotTimes[snapshotKey] ?? snapshotTimes[sessionId]
    let statusWord: String
    if conversation.isConnecting {
        statusWord = HomeComputerHeaderData.connectingWord
    } else if !isConnected && !conversation.isFinished {
        statusWord = L10n.Home.offline
    } else if HomeStatusTone.forConversation(conversation) == .danger && !conversation.isFinished {
        statusWord = L10n.Home.failed
    } else {
        statusWord = conversation.statusLabel
    }
    return HomeCardData(
        sessionId: sessionId, serverId: serverId, snapshotKey: snapshotKey, title: conversation.title,
        markName: mark?.name, monogram: mark?.monogram, statusWord: statusWord,
        tone: HomeStatusTone.forConversation(conversation),
        timeText: homeRelativeTime(conversation.updatedAt, now: now),
        directory: [conversation.displayQualifier, conversation.folderName].compactMap { $0 }.isEmpty ? nil :
            [conversation.displayQualifier, conversation.folderName].compactMap { $0 }.joined(separator: " · "),
        hostName: hostName, snapshotLabel: snapshotAt.map { homeSnapshotLabel($0, now: now) },
        unread: conversation.isUnread, isPinned: isPinned, isConnecting: conversation.isConnecting,
        isConnected: isConnected)
}

func homeCardData(_ entry: AgentEntry, sessionId: String, unread: Bool, now: Date, snapshotTimes: [String: Date],
                  needsYou: Bool = false, isPinned: Bool = false) -> HomeCardData {
    let conversation = entry.conversation
    let mark = ShinAgentMarkInfo.known(conversation.agent)
    let word = needsYou ? L10n.Home.needsYouState : agentStateWord(conversation.state, source: conversation.stateSource, mux: conversation.mux)
    let snapshotKey = HomeSnapshotKey.resolve(serverID: entry.hostId, targetIdentity: nil, sessionID: sessionId)
    let snapshotAt = snapshotTimes[snapshotKey] ?? snapshotTimes[sessionId]
    return HomeCardData(
        sessionId: sessionId, serverId: entry.hostId, snapshotKey: snapshotKey, title: entry.title,
        markName: mark?.name, monogram: mark?.monogram,
        statusWord: word,
        tone: needsYou ? .warning : HomeStatusTone.forState(conversation.state, source: conversation.stateSource),
        timeText: conversation.stateSource == .none ? "" : homeRelativeTime(conversation.since, now: now),
        directory: conversation.folderName, hostName: entry.hostName,
        question: needsYou ? entry.line.map(homeHcDisplayText) : nil, snapshotLabel: snapshotAt.map { homeSnapshotLabel($0, now: now) },
        unread: unread, isPinned: isPinned)
}

func homeComputerHeader(_ machine: TreeMachine) -> HomeComputerHeaderData {
    if !machine.connected, let connect = machine.connect {
        switch connect {
        case .connecting(nil):
            return HomeComputerHeaderData(
                serverId: machine.serverId, name: machine.serverName, statusWord: HomeComputerHeaderData.connectingWord,
                tone: .idle, canAddSession: false, isConnecting: true)
        case let .connecting(note?):
            return HomeComputerHeaderData(
                serverId: machine.serverId, name: machine.serverName, statusWord: note.status, tone: .danger,
                canAddSession: false, detail: HomeComputerHeaderData.retryingWord, isConnecting: true)
        case let .failed(note):
            return HomeComputerHeaderData(
                serverId: machine.serverId, name: machine.serverName, statusWord: note.status, tone: .danger,
                canAddSession: false, detail: note.detail)
        }
    }
    let tone: HomeStatusTone
    if machine.connected {
        tone = .success
    } else if machine.asksToConnect {
        tone = .warning
    } else if machine.error != nil {
        tone = .danger
    } else {
        tone = .idle
    }
    return HomeComputerHeaderData(
        serverId: machine.serverId, name: machine.serverName, statusWord: machine.stateLabel, tone: tone,
        canAddSession: machine.connected)
}
