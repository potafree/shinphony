import Foundation
import ShinModels

/// Only a host-validated `resolve-event` reply may supply local hc identity (port of Dart `HcNotification`).
public enum HcResolve {
    /// The terminal a reply names, or nil when the reply is not for this hint, is too large, or names no identity.
    /// A terminal-only reply (the agent that reported is gone) opens the terminal itself, with no event to replay.
    public static func parseResolved(_ raw: String, hint: RemoteSessionTarget) -> RemoteSessionTarget? {
        guard raw.utf8.count <= 8192, let value = decodedObject(raw), (value["multiplexer"] as? String) == "hc",
              let hc = value["hc"] as? [String: Any] else { return nil }
        let terminalOnly = (value["terminalOnly"] as? Bool) == true
        if terminalOnly {
            guard (value["route"] as? String) == "", (value["binary"] as? String) == "" else { return nil }
        } else {
            guard let route = value["route"] as? String, route == hint.notificationEvent,
                  let binary = value["binary"] as? String, binary == hint.notificationBinary else { return nil }
        }
        let session = (hc["session"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "default"
        let target = RemoteSessionTarget(
            manager: .hc, name: hc["address"] as? String ?? "",
            notificationEvent: terminalOnly ? nil : hint.notificationEvent,
            notificationBinary: terminalOnly ? nil : hint.notificationBinary,
            hcCoreId: hc["coreId"] as? String, hcCreatedMs: integer(hc["createdMs"]), hcPid: integer(hc["pid"]),
            hcSocket: hc["socket"] as? String, hcSession: session, hcWindows: hint.hcWindows,
            displayName: hint.title
        )
        return target.hasHcIdentity && target.isValid ? target : nil
    }

    public static func sameTerminal(_ a: RemoteSessionTarget?, _ b: RemoteSessionTarget?) -> Bool {
        guard let a, let b else { return false }
        return a.sameHcTerminal(b)
    }

    static func integer(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let int = number.intValue
        return Double(int) == number.doubleValue ? int : nil
    }
}
