import Foundation
import ShinModels

public enum HcResolveError: Error, Equatable, Sendable {
    case noAnswer
}

public enum HcResolveAnswer: Equatable, Sendable {
    case resolved(RemoteSessionTarget)
    case gone
}

public enum HcNotificationResolve {
    public static let goneMarker = "target_exited_or_replaced"

    public static func parseResolved(
        _ raw: String, hint: RemoteSessionTarget
    ) -> RemoteSessionTarget? {
        guard Data(raw.utf8).count <= 8192,
              let value = try? JSONSerialization.jsonObject(with: Data(raw.utf8)),
              let dict = JSONAny.dict(value),
              JSONAny.string(dict["multiplexer"]) == "hc",
              let hc = JSONAny.dict(dict["hc"])
        else { return nil }
        let terminalOnly = JSONAny.bool(dict["terminalOnly"]) == true
        if terminalOnly {
            guard JSONAny.string(dict["route"]) == "",
                  JSONAny.string(dict["binary"]) == ""
            else { return nil }
        } else {
            guard JSONAny.string(dict["route"]) == hint.notificationEvent,
                  JSONAny.string(dict["binary"]) == hint.notificationBinary
            else { return nil }
        }
        let session = JSONAny.string(hc["session"])
        let target = RemoteSessionTarget(
            manager: .hc,
            name: JSONAny.string(hc["address"]) ?? "",
            notificationEvent: terminalOnly ? nil : hint.notificationEvent,
            notificationBinary: terminalOnly ? nil : hint.notificationBinary,
            hcCoreId: JSONAny.string(hc["coreId"]),
            hcCreatedMs: JSONAny.int(hc["createdMs"]),
            hcPid: JSONAny.int(hc["pid"]),
            hcSocket: JSONAny.string(hc["socket"]),
            hcSession: session != nil && !(session ?? "").isEmpty ? session! : "default",
            hcWindows: hint.hcWindows,
            displayName: hint.title)
        return target.hasHcIdentity && target.isValid ? target : nil
    }

    public static func resolveAnswer(
        _ raw: String, hint: RemoteSessionTarget
    ) throws -> HcResolveAnswer {
        if let target = parseResolved(raw, hint: hint) {
            return .resolved(target)
        }
        if raw.trimmingCharacters(in: .whitespacesAndNewlines) == goneMarker {
            return .gone
        }
        throw HcResolveError.noAnswer
    }

    public static func sameTerminal(
        _ a: RemoteSessionTarget?, _ b: RemoteSessionTarget?
    ) -> Bool {
        guard let a, let b else { return false }
        return a.sameHcTerminal(b)
    }
}
