import Foundation
import ShinAuth

/// Which computer a check is for. A changed address, port or user is another target (app_controller.dart).
public struct HookCheckTarget: Equatable, Hashable, Sendable {
    public let id: String
    public let host: String
    public let port: Int
    public let username: String

    public init(id: String, host: String, port: Int, username: String) {
        self.id = id
        self.host = host
        self.port = port
        self.username = username
    }
}

/// The one writer of the per-computer Hook status (R16: pages and rows read `states`, never write it). Explicit
/// checks supersede older results; passive (connection) checks are throttled to one per 15 minutes per computer and
/// never supersede an explicit one; deleting or editing a computer invalidates every check in flight for it. Every
/// operation runs in a `check` flow, so it never earns a Face ID prompt of a connect flow.
public actor HookCheckBoard {
    public typealias IsCurrent = @Sendable (HookCheckTarget) async -> Bool
    public private(set) var states: [String: HookStatus] = [:]
    private var checkedAt: [String: Date] = [:]
    private var inFlight: [String: (token: UUID, passive: Bool)] = [:]
    private let isCurrent: IsCurrent
    private let now: @Sendable () -> Date
    static let passiveInterval: TimeInterval = 15 * 60

    public init(isCurrent: @escaping IsCurrent, now: @escaping @Sendable () -> Date = Date.init) {
        self.isCurrent = isCurrent
        self.now = now
    }

    public func state(_ id: String) -> HookStatus? {
        states[id]
    }

    /// Runs `operation` for `target` and records its status, or returns nil when the result is no longer current
    /// (superseded, or the computer changed) or a passive check was skipped.
    public func check(_ target: HookCheckTarget, passive: Bool = false,
                      _ operation: @escaping @Sendable () async throws -> HookStatus) async throws -> HookStatus? {
        try await run(target, passive: passive) { try await UnlockScope.flow(.check) { try await operation() } }
    }

    private func run(_ target: HookCheckTarget, passive: Bool,
                     _ operation: @escaping @Sendable () async throws -> HookStatus) async throws -> HookStatus? {
        guard await isCurrent(target) else { return nil }
        let id = target.id
        if passive {
            if let running = inFlight[id], !running.passive { return nil }
            if let last = checkedAt[id], now().timeIntervalSince(last) < Self.passiveInterval { return nil }
        }
        let token = UUID()
        inFlight[id] = (token, passive)
        if passive { checkedAt[id] = now() }
        defer { if inFlight[id]?.token == token { inFlight[id] = nil } }
        do {
            let status = try await operation()
            guard await isCurrent(target), inFlight[id]?.token == token else { return nil }
            states[id] = status
            checkedAt[id] = now()
            return status
        } catch {
            guard await isCurrent(target), inFlight[id]?.token == token else { return nil }
            states[id] = HookStatus(.unknown)
            throw error
        }
    }

    /// The computer was deleted, recreated or its address changed: forget it and drop checks in flight.
    public func invalidate(_ id: String) {
        states[id] = nil
        checkedAt[id] = nil
        inFlight[id] = nil
    }

    /// A setup step reported a Hook folder it may not use: Hook setup becomes the next step.
    public func noteSetupFailure(_ id: String, code: String) {
        guard code.hasPrefix("unsafe_state_directory") || code.hasPrefix("credentials_unsafe") else { return }
        states[id] = HookStatus(.unknown, failure: .stateDirectory, diagnostic: "setup · \(code)")
        checkedAt[id] = nil
    }
}
