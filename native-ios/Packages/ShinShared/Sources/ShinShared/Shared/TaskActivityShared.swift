import Foundation

public enum TaskActivityShared {
  public static func validID(_ value: String) -> Bool {
    value.range(of: "^[A-Za-z0-9_-]{1,64}$", options: .regularExpression) != nil
  }

  /// The tap dictionary carries only a bounded, well-formed envelope: the app
  /// validates again and a bad route falls back to the host's session list.
  public static func boundedRoute(v: Int, epk: String, n: String, ct: String) -> [String: Any]? {
    let key = "^[A-Za-z0-9_-]{43}$", nonce = "^[A-Za-z0-9_-]{16}$", sealed = "^[A-Za-z0-9_-]{40,1100}$"
    guard v == 1,
      epk.range(of: key, options: .regularExpression) != nil,
      n.range(of: nonce, options: .regularExpression) != nil,
      ct.range(of: sealed, options: .regularExpression) != nil else { return nil }
    return ["v": v, "epk": epk, "n": n, "ct": ct]
  }

  public static func payload(
    host: String, status: String, category: String?, eventId: String, updatedAt: Int,
    contextJSON: String, hostRef: String?, route: (v: Int, epk: String, n: String, ct: String)?,
    project: String, title: String, summary: String, agent: String
  ) -> [String: Any] {
    var tap: [String: Any] = ["version": 2, "hostId": host,
      "eventId": validID(eventId) ? eventId : "activity",
      "status": ["failed", "attention", "completed"].contains(status) ? status : "attention",
      "source": "liveActivity"]
    // When the activity last changed (its event's time, ms since 1970; A8).
    if updatedAt > 1_600_000_000 { tap["at"] = updatedAt * 1000 }
    if contextJSON.utf8.count <= 3000, let data = contextJSON.data(using: .utf8),
      let context = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { tap["context"] = context }
    // Private mode: the phone's own hostRef and the sealed route envelope. The
    // app opens the envelope with this phone's key; nothing here is decrypted
    // and no pane ever reaches the relay.
    if let hostRef, hostRef.range(of: "^[A-Za-z0-9_-]{22}$", options: .regularExpression) != nil {
      tap["hostRef"] = hostRef
    }
    if let route, let kept = boundedRoute(v: route.v, epk: route.epk, n: route.n, ct: route.ct) { tap["route"] = kept }
    // The project lets the app find the session when no pane is known.
    // The category names the row's state (task_started is Working, not Done).
    var details: [String: Any] = [:]
    if !project.isEmpty, project.utf8.count <= 64 { details["project"] = project }
    if let category, category.range(of: "^[a-z_]{1,32}$", options: .regularExpression) != nil {
      details["category"] = category
    }
    if !details.isEmpty { tap["details"] = details }
    // A question: its text and options.
    if category == "question", title.utf8.count <= 400, summary.utf8.count <= 1200 {
      tap["details"] = ["category": "question", "title": title, "body": summary, "project": project,
        "agent": agent.utf8.count <= 32 ? agent : ""]
    }
    return tap
  }
}
