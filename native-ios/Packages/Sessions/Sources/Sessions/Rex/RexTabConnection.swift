import Foundation
import ShinL10n
import ShinModels

public enum RexTabStatus: String, Equatable, Sendable {
    case disconnected
    case connecting
    case reconnecting
    case connected
    case failed

    public var label: String {
        switch self {
        case .disconnected: return L10n.Logic.statusDisconnected
        case .connecting: return L10n.Logic.statusConnecting
        case .reconnecting: return L10n.Logic.statusReconnecting
        case .connected: return L10n.Logic.statusConnected
        case .failed: return L10n.Logic.statusFailed
        }
    }
}

/// A transport failure that already reads as a sentence for the user.
public protocol RexUserFacingError: Error {
    var userMessage: String { get }
    var retryable: Bool { get }
}

/// Rex answered that the saved pane is not there (D8): the tab keeps its
/// target and offers the host's list instead of retrying.
public struct RexTargetGone: Error, Equatable, Sendable {
    public init() {}
}

extension RexFailure {
    /// Port of Dart `rexOpenFailure`: a gone pane is `RexTargetGone`, any
    /// transport timeout is Rex's `timeout`.
    public static func opening(_ error: Error) -> Error {
        switch error {
        case let failure as RexFailure where failure.code == "target_gone" || failure.code == "session_not_found":
            return RexTargetGone()
        case let error as URLError where error.code == .timedOut:
            return RexFailure("timeout")
        case let error as POSIXError where error.code == .ETIMEDOUT:
            return RexFailure("timeout")
        default:
            return error
        }
    }
}

public struct RexAttachEvents: Sendable {
    public let failed: @Sendable (Error) -> Void
    public let closed: @Sendable () -> Void
}

public struct RexAttachment: Sendable {
    public var connectedMessage: String
    public var resolved: RemoteSessionTarget?
    public var close: @Sendable () async -> Void

    public init(connectedMessage: String, resolved: RemoteSessionTarget?, close: @escaping @Sendable () async -> Void) {
        self.connectedMessage = connectedMessage
        self.resolved = resolved
        self.close = close
    }
}

public struct RexConnectResult: Equatable, Sendable {
    public let connected: Bool
    public let cause: String?
    public let message: String?

    static let connectedResult = RexConnectResult(connected: true, cause: nil, message: nil)
    static var cancelled: RexConnectResult {
        RexConnectResult(connected: false, cause: "cancelled", message: L10n.Logic.rexAttemptEnded)
    }
    static let pending = RexConnectResult(connected: false, cause: "pending", message: nil)
}

/// One tab's connect loop to a saved remote pane (port of the Rex paths of
/// Dart `AppController.connectTerminalSession`): bounded retries with
/// backoff, the Rex restart grace after a drop, the stopped-server re-arm
/// on resume, and M97 — while Rex owns the screen no local text is
/// written; its state lives in `status`, `statusLabel` and `lastError`.
@MainActor
public final class RexTabConnection {
    public typealias Attach = @MainActor (RemoteSessionTarget, RexAttachEvents) async throws -> RexAttachment

    public static let restartBound: TimeInterval = 30
    public static var sessionGoneText: String { L10n.Logic.rexSessionGone }
    public static var genericFailureText: String { L10n.Logic.rexConnectionEnded }
    public static let traceConnectFailed = "connect.failed"
    public static let traceConnectOpenGone = "connect.open_gone"

    public private(set) var target: RemoteSessionTarget
    public private(set) var status: RexTabStatus = .disconnected
    public private(set) var reconnectAttempt = 0
    public private(set) var reconnectReason: String?
    public private(set) var lastError: String?
    public private(set) var isConnecting = false
    public var writeLocal: ((String) -> Void)?
    public var onTrace: ((String, [String: String]) -> Void)?
    public var onChange: (() -> Void)?
    public var isFocused = true {
        didSet {
            guard isFocused, waitingForFocus, !userDisconnected else { return }
            waitingForFocus = false
            Task { _ = await connect() }
        }
    }

    public var ownsScreen: Bool { target.manager == .rex }

    public var statusLabel: String {
        guard status == .reconnecting, reconnectAttempt > 1 else { return status.label }
        let reason = ownsScreen ? reconnectReason : nil
        return L10n.Logic.reconnectingAttempt(reconnectAttempt) + (reason.map { " · \($0)" } ?? "")
    }

    private let address: String
    private let baseDelay: TimeInterval
    private let attach: Attach
    private let clock: @MainActor () -> Date
    private let sleep: @MainActor (TimeInterval) async -> Void
    private var generation = 0
    private var nextAttemptId = 0
    private var pendingAttemptId: Int?
    private var startupFailures: [Int: Error] = [:]
    private var attachment: (id: Int, value: RexAttachment)?
    private var restartUntil: Date?
    private var serverStopped = false
    private var rearmOnResume = false
    private var waitingForFocus = false
    private var userDisconnected = false

    public init(target: RemoteSessionTarget, address: String, baseDelay: TimeInterval = 1,
                attach: @escaping Attach,
                clock: @escaping @MainActor () -> Date = Date.init,
                sleep: @escaping @MainActor (TimeInterval) async -> Void = { seconds in
                    try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
                }) {
        self.target = target
        self.address = address
        self.baseDelay = baseDelay
        self.attach = attach
        self.clock = clock
        self.sleep = sleep
    }

    public static func connectedMarker(_ message: String, _ target: RemoteSessionTarget?) -> String {
        guard let target else { return message }
        return "\(message) · \(target.manager.label):\(target.manager == .rex ? target.title : target.name)"
    }

    public static func failureText(_ error: Error) -> String {
        switch error {
        case let failure as RexFailure: return failure.message
        case is RexTargetGone: return sessionGoneText
        case let failure as RexUserFacingError: return failure.userMessage
        default: return genericFailureText
        }
    }

    public static func retryable(_ error: Error) -> Bool {
        switch error {
        case let failure as RexFailure: return failure.retryable
        case is RexTargetGone: return false
        case let failure as RexUserFacingError: return failure.retryable
        default: return true
        }
    }

    static func failureCause(_ error: Error) -> String {
        switch error {
        case is RexTargetGone: return "target_gone"
        case let failure as RexFailure where failure.code == "timeout": return "timeout"
        default: return "other"
        }
    }

    /// Connects, or retries a failed tab; the same entry serves Retry.
    public func connect() async -> RexConnectResult {
        guard !isConnecting else { return .pending }
        if status == .connected, attachment != nil { return .connectedResult }
        isConnecting = true
        defer { isConnecting = false }
        userDisconnected = false
        waitingForFocus = false
        generation += 1
        let gen = generation
        let deadline = clock().addingTimeInterval(Self.restartBound)
        lastError = nil
        serverStopped = false
        var restartWaitShown = false
        var attempt = 1
        while true {
            reconnectAttempt = attempt
            let quiet = attempt > 1 || restartUntil != nil || ownsScreen
            status = attempt == 1 ? .connecting : .reconnecting
            changed()
            if !quiet { local(L10n.Logic.connectingTo(address) + "\r\n") }
            nextAttemptId += 1
            let id = nextAttemptId
            pendingAttemptId = id
            do {
                let opened = try await attach(target, events(id))
                pendingAttemptId = nil
                guard gen == generation else {
                    await opened.close()
                    return .cancelled
                }
                if let failure = startupFailures.removeValue(forKey: id) {
                    await opened.close()
                    throw failure
                }
                install(opened, id: id)
                return .connectedResult
            } catch {
                pendingAttemptId = nil
                startupFailures[id] = nil
                guard gen == generation, !(error is CancellationError) else { return .cancelled }
                let failure = RexFailure.opening(error)
                let now = clock()
                let restarting = (failure as? RexFailure)?.code == "server_stopped"
                    && restartUntil.map { now < $0 } == true
                let text = Self.failureText(failure)
                if (Self.retryable(failure) || restarting) && now < deadline {
                    reconnectReason = text
                    if !restarting || !restartWaitShown { local("\(text) [Reconnecting \(attempt + 1)]\r\n") }
                    restartWaitShown = restartWaitShown || restarting
                    let delay = min(baseDelay * Double(1 << min(attempt - 1, 2)), deadline.timeIntervalSince(now))
                    await sleep(max(0, delay))
                    guard gen == generation else { return .cancelled }
                    attempt += 1
                    continue
                }
                return fail(failure, text: text, attempts: attempt)
            }
        }
    }

    public func disconnect() async {
        userDisconnected = true
        waitingForFocus = false
        generation += 1
        let opened = attachment
        attachment = nil
        status = .disconnected
        reconnectAttempt = 0
        reconnectReason = nil
        if opened != nil { local("\r\n[SSH disconnected]\r\n") }
        changed()
        await opened?.value.close()
    }

    public func appDidEnterBackground() {
        if serverStopped { rearmOnResume = true }
    }

    public func appDidBecomeActive() async {
        guard rearmOnResume else { return }
        rearmOnResume = false
        _ = await connect()
    }

    private func install(_ opened: RexAttachment, id: Int) {
        attachment = (id, opened)
        if let resolved = opened.resolved, resolved.notificationEvent == nil { target = resolved }
        status = .connected
        reconnectAttempt = 0
        reconnectReason = nil
        lastError = nil
        restartUntil = nil
        local("\(Self.connectedMarker(opened.connectedMessage, target))\r\n")
        changed()
    }

    private func fail(_ failure: Error, text: String, attempts: Int) -> RexConnectResult {
        restartUntil = nil
        serverStopped = (failure as? RexFailure)?.code == "server_stopped"
        reconnectReason = nil
        reconnectAttempt = 0
        status = .failed
        var data = ["cause": Self.failureCause(failure), "mux": target.manager.rawValue, "attempts": String(attempts)]
        if let failure = failure as? RexFailure { data["rex"] = failure.code }
        let gone = failure is RexTargetGone
        onTrace?(gone ? Self.traceConnectOpenGone : Self.traceConnectFailed, data)
        lastError = text
        local("\r\n\(text)\r\n")
        changed()
        return RexConnectResult(connected: false, cause: data["cause"], message: text)
    }

    private func events(_ id: Int) -> RexAttachEvents {
        RexAttachEvents(
            failed: { [weak self] error in Task { @MainActor in self?.dropped(id, error) } },
            closed: { [weak self] in Task { @MainActor in self?.closed(id) } })
    }

    private func dropped(_ id: Int, _ error: Error) {
        if pendingAttemptId == id {
            startupFailures[id] = error
            return
        }
        guard let opened = attachment, opened.id == id else { return }
        attachment = nil
        status = .failed
        lastError = Self.failureText(RexFailure.opening(error))
        changed()
        Task { await opened.value.close() }
        guard ownsScreen, let failure = error as? RexFailure, failure.retryable, !userDisconnected else { return }
        guard isFocused else {
            waitingForFocus = true
            return
        }
        restartUntil = clock().addingTimeInterval(Self.restartBound)
        Task { _ = await connect() }
    }

    private func closed(_ id: Int) {
        if pendingAttemptId == id {
            startupFailures[id] = RexFailure("disconnected")
            return
        }
        guard let opened = attachment, opened.id == id else { return }
        attachment = nil
        status = .disconnected
        reconnectAttempt = 0
        changed()
        Task { await opened.value.close() }
    }

    private func local(_ text: String) {
        if !ownsScreen { writeLocal?(text) }
    }

    private func changed() {
        onChange?()
    }
}
