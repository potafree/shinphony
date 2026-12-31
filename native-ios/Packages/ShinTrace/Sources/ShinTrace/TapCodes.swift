import CryptoKit
import Foundation
import ShinKit

public enum TapStep: String, Sendable, CaseIterable {
    case push, row, tap, plan, decide, execute, connect, shown, revoke, notify, unlock, app, device
}

public enum TapReason: String, Sendable, CaseIterable, TraceReason {
    case tapNotification = "tap.notification"
    case tapLiveActivity = "tap.live_activity"
    case tapRow = "tap.row"
    case pushInvalid = "push.invalid"
    case pushContextMismatch = "push.context_mismatch"
    case pushAnswerDropped = "push.answer_dropped"
    case pushHostUnknown = "push.host_unknown"
    case planPlainContext = "plan.plain_context"
    case planRouteOpened = "plan.route_opened"
    case planContextJson = "plan.context_json"
    case planNoRoute = "plan.no_route"
    case planRouteUnopened = "plan.route_unopened"
    case planRouteUnreadable = "plan.route_unreadable"
    case planPrivateNoRoute = "plan.private_no_route"
    case decideHostUnknown = "decide.host_unknown"
    case decideFrontPane = "decide.front_pane"
    case decideListPane = "decide.list_pane"
    case decideFrontRoute = "decide.front_route"
    case decideSession = "decide.session"
    case decideSessionGone = "decide.session_gone"
    case decideUnreachable = "decide.unreachable"
    case decideFrontLive = "decide.front_live"
    case decideListLive = "decide.list_live"
    case decideListPrivate = "decide.list_private"
    case decideDialog = "decide.dialog"
    case executeOpened = "execute.opened"
    case executeFront = "execute.front"
    case executeList = "execute.list"
    case executeTabClosed = "execute.tab_closed"
    case executeIgnored = "execute.ignored"
    case executeDialogDeclined = "execute.dialog_declined"
    case executeGated = "execute.gated"
    case executeNotAlive = "execute.not_alive"
    case executeHostRemoved = "execute.host_removed"
    case rowRecorded = "row.recorded"
    case rowReplaced = "row.replaced"
    case rowLate = "row.late"
    case rowExpired = "row.expired"
    case rowGone = "row.gone"
    case rowNoEvent = "row.no_event"
    case rowRead = "row.read"
    case rowReadOlder = "row.read_older"
    case rowSnapshot = "row.snapshot"
    case rowSnapshotRefused = "row.snapshot_refused"
    case rowEntryRead = "row.entry_read"
    case connectAlive = "connect.alive"
    case connectMosh = "connect.mosh"
    case connectProbeFailed = "connect.probe_failed"
    case connectReconnected = "connect.reconnected"
    case connectElsewhere = "connect.elsewhere"
    case connectNotFront = "connect.not_front"
    case connectNeedsPrompt = "connect.needs_prompt"
    case connectFailed = "connect.failed"
    case connectHostWait = "connect.host_wait"
    case connectHostUnreachable = "connect.host_unreachable"
    case connectOpenGone = "connect.open_gone"
    case connectAttachRefused = "connect.attach_refused"
    case connectTargetDropped = "connect.target_dropped"
    case connectEntitlementWait = "connect.entitlement_wait"
    case connectEnsure = "connect.ensure"
    case connectSshFailed = "connect.ssh_failed"
    case shownTabFocused = "shown.tab_focused"
    case shownWorkspace = "shown.workspace"
    case shownList = "shown.list"
    case shownListWithNote = "shown.list_with_note"
    case shownAutoPick = "shown.auto_pick"
    case shownPickerChoice = "shown.picker_choice"
    case shownQuestionSheet = "shown.question_sheet"
    case shownAnswerTyped = "shown.answer_typed"
    case shownDialog = "shown.dialog"
    case revokeSent = "revoke.sent"
    case revokeFailed = "revoke.failed"
    case revokeHeld = "revoke.held"
    case notifySweep = "notify.sweep"
    case notifyHeld = "notify.held"
    case notifyCleared = "notify.cleared"
    case notifyKeptNewer = "notify.kept_newer"
    case notifyKeptStillAsks = "notify.kept_still_asks"
    case notifyKeptUnknown = "notify.kept_unknown"
    case notifyKeptNoSession = "notify.kept_no_session"
    case notifyRemoveFailed = "notify.remove_failed"
    case unlockPrompted = "unlock.prompted"
    case unlockReused = "unlock.reused"
    case unlockRefused = "unlock.refused"
    case unlockCancelled = "unlock.cancelled"
    case unlockSystemPrompted = "unlock.system_prompted"
    case appLaunched = "app.launched"
    case appBackground = "app.background"
    case appForeground = "app.foreground"
    case deviceLocked = "device.locked"
    case deviceUnlocked = "device.unlocked"

    public var tapStep: TapStep {
        switch self {
        case .tapNotification, .tapLiveActivity, .tapRow: .tap
        case .pushInvalid, .pushContextMismatch, .pushAnswerDropped, .pushHostUnknown: .push
        case .planPlainContext, .planRouteOpened, .planContextJson, .planNoRoute, .planRouteUnopened, .planRouteUnreadable, .planPrivateNoRoute: .plan
        case .decideHostUnknown, .decideFrontPane, .decideListPane, .decideFrontRoute, .decideSession, .decideSessionGone, .decideUnreachable, .decideFrontLive, .decideListLive, .decideListPrivate, .decideDialog: .decide
        case .executeOpened, .executeFront, .executeList, .executeTabClosed, .executeIgnored, .executeDialogDeclined, .executeGated, .executeNotAlive, .executeHostRemoved: .execute
        case .rowRecorded, .rowReplaced, .rowLate, .rowExpired, .rowGone, .rowNoEvent, .rowRead, .rowReadOlder, .rowSnapshot, .rowSnapshotRefused, .rowEntryRead: .row
        case .connectAlive, .connectMosh, .connectProbeFailed, .connectReconnected, .connectElsewhere, .connectNotFront, .connectNeedsPrompt, .connectFailed, .connectHostWait, .connectHostUnreachable, .connectOpenGone, .connectAttachRefused, .connectTargetDropped, .connectEntitlementWait, .connectEnsure, .connectSshFailed: .connect
        case .shownTabFocused, .shownWorkspace, .shownList, .shownListWithNote, .shownAutoPick, .shownPickerChoice, .shownQuestionSheet, .shownAnswerTyped, .shownDialog: .shown
        case .revokeSent, .revokeFailed, .revokeHeld: .revoke
        case .notifySweep, .notifyHeld, .notifyCleared, .notifyKeptNewer, .notifyKeptStillAsks, .notifyKeptUnknown, .notifyKeptNoSession, .notifyRemoveFailed: .notify
        case .unlockPrompted, .unlockReused, .unlockRefused, .unlockCancelled, .unlockSystemPrompted: .unlock
        case .appLaunched, .appBackground, .appForeground: .app
        case .deviceLocked, .deviceUnlocked: .device
        }
    }

    public var step: TraceStep {
        TraceStep(rawValue: tapStep.rawValue)
    }

    public var code: String {
        String(rawValue.dropFirst(tapStep.rawValue.count + 1))
    }

    public static func lookup(_ fullCode: String) -> TapReason? {
        TapReason(rawValue: fullCode)
    }
}

public enum UnlockWhy: String, Sendable, CaseIterable {
    case coldStart = "cold_start"
    case expired = "expired"
    case closedLock = "closed_lock"
    case closedAway = "closed_away"
    case closedSettings = "closed_settings"
    case policyEvery = "policy_every"
    case alwaysAskKey = "always_ask_key"
    case perReadPassword = "per_read_password"
    case deviceKey = "device_key"
    case nativeCacheEmpty = "native_cache_empty"
}

public let unlockFailCodes: [String] = [
    "request_background", "request_locked", "request_not_active", "inactive_wait_timeout",
    "inactive_timeout", "background", "device_locked", "lock_now", "not_foreground",
    "released", "epoch_changed", "expired_reply", "expired_handoff", "invalid_handoff",
    "operation_not_active", "concurrent_request", "user_cancelled", "system_cancelled",
    "context_cancelled", "locked_out", "unavailable", "authentication_failed", "other",
]

public func unlockFailCode(_ reason: String) -> String {
    unlockFailCodes.contains(reason) ? reason : "other"
}

public let traceSecondBuckets: [Int] = [0, 10, 60, 300, 600, 900, 1800, 3600, 14400, 28800, 86400]

public func traceSeconds(_ seconds: TimeInterval) -> Int {
    let value = Int(seconds)
    return traceSecondBuckets.last(where: { $0 <= value }) ?? 0
}

func sha256Hex(_ string: String) -> String {
    SHA256.hash(data: Data(string.utf8)).map { String(format: "%02x", $0) }.joined()
}

func isLowerHex(_ string: String) -> Bool {
    string.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
}

func isHex64(_ string: String) -> Bool {
    string.count == 64 && isLowerHex(string)
}

func isInputID(_ string: String) -> Bool {
    string.hasPrefix("in-") && string.count == 19 && isLowerHex(String(string.dropFirst(3)))
}

func isSessionID(_ string: String) -> Bool {
    string.count == 32 && isLowerHex(string)
}

public func traceEventID(_ raw: String?, salt: String = "") -> String {
    if let raw, isHex64(raw) || isInputID(raw) { return raw }
    return "in-" + String(sha256Hex(salt + "\0" + (raw ?? "")).prefix(16))
}

public func traceHost(_ hostID: String) -> String {
    String(sha256Hex(hostID).prefix(12))
}

private final class TabIDBox: @unchecked Sendable {
    let lock = NSLock()
    var values: [String: Int] = [:]
}

private let tabIDBox = TabIDBox()

public func traceTabId(_ tab: String) -> Int {
    tabIDBox.lock.lock()
    defer { tabIDBox.lock.unlock() }
    if let existing = tabIDBox.values[tab] { return existing }
    let next = tabIDBox.values.count + 1
    tabIDBox.values[tab] = next
    return next
}
