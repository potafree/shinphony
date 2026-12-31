import Foundation

/// Builds the tap dictionary `PushTap.parse` reads from what iOS hands the app: a Live Activity's attributes and
/// content state, or a notification's payload. Port of the native builders the Dart contract test mirrors
/// (TaskActivityManager.tap, the notification tap); NR-67 calls these from the delegate.
public enum TapInputBuilder {
    public static func activityTap(attributes: [String: Any], contentState state: [String: Any]) -> [String: Any] {
        let event = state["eventId"] as? String
        let status = state["status"] as? String
        var tap: [String: Any] = [
            "version": 2,
            "hostId": attributes["hostId"] ?? "",
            "eventId": event.flatMap { RoutePattern.matches($0, "[A-Za-z0-9_-]{1,64}") ? $0 : nil } ?? PushTap.noEventId,
            "status": ["failed", "attention", "completed"].contains(status ?? "") ? status! : "attention",
            "source": "liveActivity",
        ]
        if let json = state["contextJSON"] as? String, !json.isEmpty, json.utf8.count <= 3000,
           let decoded = decodedObject(json) {
            tap["context"] = decoded
        }
        if let ref = state["hostRef"] as? String, RoutePattern.matches(ref, "[A-Za-z0-9_-]{22}") {
            tap["hostRef"] = ref
        }
        if let route = state["route"] as? [String: Any], RouteEnvelope.parse(route) != nil {
            tap["route"] = route
        }
        if let project = state["project"] as? String, !project.isEmpty, project.utf8.count <= 64 {
            tap["details"] = ["project": project]
        }
        return tap
    }

    public static func notificationTap(payload: [String: Any]) -> [String: Any] {
        let shinphony = payload["shinphony"] as? [String: Any] ?? [:]
        var tap: [String: Any] = [
            "version": 1,
            "hostId": shinphony["hostId"] ?? "",
            "eventId": shinphony["eventId"] ?? "",
            "status": shinphony["status"] ?? "",
        ]
        if let context = shinphony["context"] as? [String: Any],
           let data = try? JSONSerialization.data(withJSONObject: context), data.count <= 3000 {
            tap["context"] = context
        }
        if let details = shinphony["details"] as? [String: Any] {
            var kept: [String: String] = [:]
            for (key, limit) in [("category", 32), ("agent", 32), ("title", 400), ("body", 1200), ("project", 64)] {
                if let value = details[key] as? String, value.utf8.count <= limit { kept[key] = value }
            }
            if !kept.isEmpty { tap["details"] = kept }
        }
        if let ref = payload["hostRef"] as? String, RoutePattern.matches(ref, "[A-Za-z0-9_-]{22}") {
            tap["hostRef"] = ref
        }
        if let json = payload["contextJSON"] as? String, !json.isEmpty { tap["contextJSON"] = json }
        return tap
    }
}
