import UserNotifications
#if canImport(HcSurfaceFormat)
import HcSurfaceFormat
#endif

/// Rewrites the relay's generic alert from the end-to-end encrypted envelope.
/// An envelope-open failure delivers the original generic alert unchanged. A
/// formatting failure still delivers the permitted fields and phone-local route.
final class NotificationService: UNNotificationServiceExtension {
  private let deliveryLock = NSLock()
  private var contentHandler: ((UNNotificationContent) -> Void)?
  private var fallback: UNNotificationContent?

  override func didReceive(
    _ request: UNNotificationRequest,
    withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
  ) {
    receive(request.content, withContentHandler: contentHandler, open: Self.open)
  }

  // Also exercised on the host with real UNNotificationContent. Opening is
  // injected so tests can cover the phone-local presentation without Keychain access.
  func receive(
    _ original: UNNotificationContent,
    withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void,
    open: (UNNotificationContent) -> OpenedAlert?
  ) {
    deliveryLock.withLock {
      self.contentHandler = contentHandler
      self.fallback = original
    }
    guard let alert = open(original) else { return deliver(original) }
    let opened = alert.data
    let content = (original.mutableCopy() as? UNMutableNotificationContent)
      ?? UNMutableNotificationContent()
    content.title = opened.title
    content.subtitle = alert.subtitle
    if alert.replaceBody { content.body = opened.body }
    // Opaque urgency-scoped threading: separates blocking/failed prompts from
    // routine completions without placing any plaintext into `threadIdentifier`.
    content.threadIdentifier = alert.threadIdentifier
    content.interruptionLevel = alert.interruptionLevel
    content.relevanceScore = alert.relevanceScore
    // Private routing: the relay never learns which pane the task runs in. This
    // phone opens the sealed route and hands it to the app as `contextJSON`, the
    // key the plaintext path already uses. The alert text never shows it.
    if let route = opened.route {
      var userInfo = content.userInfo
      userInfo["contextJSON"] = route
      content.userInfo = userInfo
    }
    // B10: the sealed category and session, so the app can remove this
    // Needs you once it learns the session moved on. Bounded, phone-local.
    if let facts = opened.facts {
      var userInfo = content.userInfo
      userInfo["e2eFacts"] = facts
      content.userInfo = userInfo
    }
    deliver(content)
  }

  override func serviceExtensionTimeWillExpire() {
    deliver(nil)
  }

  private func deliver(_ content: UNNotificationContent?) {
    // Expiry may race opening or formatting. Claim the handler only once, and
    // invoke Apple's callback outside the lock.
    let delivery = deliveryLock.withLock {
      let handler = contentHandler
      contentHandler = nil
      let final = content ?? fallback
      fallback = nil
      return (handler, final)
    }
    delivery.0?(delivery.1 ?? UNNotificationContent())
  }

  struct OpenedAlert {
    let data: PrivateNotificationShared.Opened
    let subtitle: String
    let replaceBody: Bool
    let threadIdentifier: String
    let interruptionLevel: UNNotificationInterruptionLevel
    let relevanceScore: Double
  }

  /// Only a top-level `e2e` envelope with a resolvable `hostRef` is opened.
  private static func open(_ content: UNNotificationContent) -> OpenedAlert? {
    let userInfo = content.userInfo
    var envelope = userInfo["e2e"] as? [String: Any]
    if envelope == nil, let text = userInfo["e2e"] as? String,
       let data = text.data(using: .utf8) {
      envelope = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
    guard let envelope,
          (envelope["v"] as? Int) == 1 || (envelope["v"] as? NSNumber)?.intValue == 1,
          let hostRef = userInfo["hostRef"] as? String,
          PrivateNotificationShared.host(hostRef) != nil,
          PrivateNotificationShared.hostName(hostRef) != nil,
          let fields = PrivateNotificationShared.open(envelope, hostRef: hostRef) else { return nil }
    return project(fields, hostRef: hostRef,
                   name: PrivateNotificationShared.hostName(hostRef) ?? "",
                   preview: PrivateNotificationShared.preview())
  }

  /// Privacy is decided before interpreting any text. The route and facts are
  /// independent of presentation, including malformed or truncated HC input.
  static func project(_ fields: [String: Any], hostRef: String, name: String, preview: String) -> OpenedAlert {
    let route = Self.routeJSON(fields["route"])
    let facts = PrivateNotificationShared.e2eFacts(fields)
    let category = fields["category"] as? String
    let threadId = threadIdentifier(hostRef: hostRef, category: category)
    let urgency = urgencyMetadata(for: category)

    guard preview == "title" || preview == "full" else {
      return OpenedAlert(
        data: .init(title: genericTitle(category, name), body: "", hostRef: hostRef, route: route, facts: facts),
        subtitle: "",
        replaceBody: true,
        threadIdentifier: threadId,
        interruptionLevel: urgency.level,
        relevanceScore: urgency.score
      )
    }

    let rawTitle = (fields["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    #if canImport(CHcMessage) || canImport(HcSurfaceFormat)
    let formattedTitle = HcSurfaceText.format(rawTitle)
    let parsedTitle = formattedTitle.body
    #else
    let parsedTitle = rawTitle
    #endif

    let cleanTitle = stripHostPrefix(parsedTitle, hostName: name)
    let heading = cleanTitle.isEmpty ? genericTitle(category, name) : String(cleanTitle.prefix(200))

    guard preview == "full" else {
      return OpenedAlert(
        data: .init(title: heading, body: "", hostRef: hostRef, route: route, facts: facts),
        subtitle: String(name.prefix(60)),
        replaceBody: true,
        threadIdentifier: threadId,
        interruptionLevel: urgency.level,
        relevanceScore: urgency.score
      )
    }

    let rawBody = (fields["body"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    let agent = agentLabel(fields["agent"] as? String)
    let project = (fields["project"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

    #if canImport(CHcMessage) || canImport(HcSurfaceFormat)
    let formattedBody = HcSurfaceText.format(rawBody)
    let attribution = formattedBody.isMessage ? formattedBody : formattedTitle
    let subtitle: String
    if attribution.isMessage {
      let sender = attribution.sender ?? String(localized: "Unknown sender")
      subtitle = Self.joinContext([name, "▸ \(sender)"])
    } else {
      subtitle = Self.joinContext([name, agent, project])
    }
    var body = formattedBody.body
    #else
    // Legacy Flutter target shares this source but has no HC formatter linkage.
    let subtitle = Self.joinContext([name, agent, project])
    var body = rawBody
    #endif

    if category == "task_complete" || category == "completed" {
      body = deduplicateCompletionBody(body, title: cleanTitle)
    }

    return OpenedAlert(
      data: .init(title: heading, body: String(body.prefix(1200)), hostRef: hostRef, route: route, facts: facts),
      subtitle: subtitle,
      replaceBody: true,
      threadIdentifier: threadId,
      interruptionLevel: urgency.level,
      relevanceScore: urgency.score
    )
  }

  private static func stripHostPrefix(_ title: String, hostName: String) -> String {
    guard !hostName.isEmpty else { return title }
    let prefix = "\(hostName) · "
    guard title.hasPrefix(prefix) else { return title }
    return String(title.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private static func joinContext(_ parts: [String?]) -> String {
    let text = parts.compactMap { part -> String? in
      guard let trimmed = part?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
        return nil
      }
      return trimmed
    }.joined(separator: " · ")
    return String(text.prefix(60))
  }

  private static func deduplicateCompletionBody(_ body: String, title: String) -> String {
    let trimmedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !title.isEmpty, !trimmedBody.isEmpty else { return trimmedBody }
    if trimmedBody == title { return "" }
    for separator in ["\n", " — ", ": "] {
      let prefix = title + separator
      if trimmedBody.hasPrefix(prefix) {
        return String(trimmedBody.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
      }
    }
    return trimmedBody
  }

  private static func agentLabel(_ raw: String?) -> String? {
    let value = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if value.isEmpty { return nil }
    if value.contains("claude") { return "Claude Code" }
    if value.contains("codex") { return "Codex" }
    if value == "agy" || value.contains("antigravity") { return "Antigravity" }
    if value == "dsh" || value.hasPrefix("dsh") { return "dsh" }
    if value == "pi" || value.hasPrefix("π") { return "pi" }
    if value == "omp" || value.hasSuffix("omp") { return "omp" }
    return nil
  }

  private static func threadIdentifier(hostRef: String, category: String?) -> String {
    switch category {
    case "question", "attention", "needs_attention", "approval", "approval_required",
         "failed", "task_failed", "error":
      return "\(hostRef):attention"
    default:
      return "\(hostRef):done"
    }
  }

  private static func urgencyMetadata(for category: String?) -> (level: UNNotificationInterruptionLevel, score: Double) {
    switch category {
    case "question", "attention", "needs_attention", "approval", "approval_required":
      return (.timeSensitive, 1.0)
    case "failed", "task_failed", "error":
      return (.timeSensitive, 0.85)
    default:
      return (.active, 0.4)
    }
  }

  /// A bounded JSON text of the sealed plaintext's `route` object, or nil when
  /// the Hook did not include one (an old Hook, or a non-routed event).
  private static func routeJSON(_ value: Any?) -> String? {
    guard let route = value as? [String: Any],
          let data = try? JSONSerialization.data(withJSONObject: route),
          data.count <= 1200,
          let text = String(data: data, encoding: .utf8) else { return nil }
    return text
  }

  private static func genericTitle(_ category: String?, _ name: String) -> String {
    switch category {
    case "question", "attention", "needs_attention", "approval", "approval_required":
      return String(localized: "Needs your attention on \(name)")
    case "failed", "task_failed", "error":
      return String(localized: "Task failed on \(name)")
    default:
      return String(localized: "Task finished on \(name)")
    }
  }
}
