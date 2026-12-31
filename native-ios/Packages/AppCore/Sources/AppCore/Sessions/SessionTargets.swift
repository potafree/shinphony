import Foundation
import ShinKit
import ShinModels

/// The rules about a session's attach target that do not need the registry's state.
enum SessionTargets {
    /// Whether two targets of one server name the same remote session. The one-shot push event is not part of it.
    static func same(_ a: RemoteSessionTarget, _ b: RemoteSessionTarget) -> Bool {
        a.withoutNotification().sameIdentity(b.withoutNotification())
    }

    /// The part of a target that survives a restart: the target itself, or for a push target the hc terminal it
    /// names, without the event. A name alone under a push event is not proof and is not kept.
    static func durable(_ target: RemoteSessionTarget?) -> RemoteSessionTarget? {
        guard let target, target.notificationEvent != nil else { return target }
        guard target.hasHcIdentity else { return nil }
        let durable = target.withoutNotification()
        return durable.isValid ? durable : nil
    }

    /// A title the app gives a plain shell: the server's name or "name #N".
    static func isShellTitle(_ title: String, serverName: String) -> Bool {
        if title == serverName { return true }
        let prefix = serverName + " #"
        guard title.hasPrefix(prefix) else { return false }
        let number = title.dropFirst(prefix.count)
        return !number.isEmpty && number.allSatisfy { $0.isASCII && $0.isNumber }
    }

    /// A title no open session has. Two hc terminals that share a title are told apart by their address, not "#2".
    static func uniqueTitle(
        taken: [String], serverName: String, preferred: String? = nil, target: RemoteSessionTarget? = nil
    ) -> String {
        let existing = Set(taken.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        let wanted = preferred?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let base = wanted.isEmpty ? serverName : wanted
        if !existing.contains(base.lowercased()) { return base }
        if let target, target.hasHcIdentity, !base.contains(target.name) {
            let withAddress = "\(base) · \(target.name)"
            if !existing.contains(withAddress.lowercased()) { return withAddress }
        }
        var index = 2
        while existing.contains("\(base) #\(index)".lowercased()) { index += 1 }
        return "\(base) #\(index)"
    }
}

/// What a connect does with an attach target, given the multiplexer entitlement.
enum TargetAccess: Sendable, Hashable {
    case attach
    case wait
    case drop

    /// Drops only on a known free tier. While the answer is not known the connect waits, and after the wait it
    /// attaches: a fallback never destroys what it falls back from (M91, M93).
    static func decide(_ access: Tri, waited: Bool) -> TargetAccess {
        switch access {
        case .yes: .attach
        case .no: .drop
        case .unknown: waited ? .attach : .wait
        }
    }
}

/// Why a session lost its target and became a plain shell. Recorded as `cause` of `connect.target_dropped`.
enum TargetLoss: String, Sendable {
    case restoredPushTarget = "restored_push_target"
    case proRequired = "pro_required"
}

/// The trace reasons of the registry.
enum SessionTraceReason: String, TraceReason, CaseIterable {
    case targetDropped = "target_dropped"
    case entitlementWait = "entitlement_wait"

    var step: TraceStep { TraceStep(rawValue: "connect") }
    var code: String { rawValue }
}
