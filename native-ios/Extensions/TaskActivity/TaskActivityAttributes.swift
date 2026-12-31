import ActivityKit
import Foundation
#if canImport(HcSurfaceFormat)
import HcSurfaceFormat
#endif

/// Pure Foundation monogram + display name lookup matching `ShinAgentMarkInfo.known(_:)`
/// across all six supported agents so the Live Activity extension never links `ShinDesign`.
struct AgentMark: Hashable, Sendable {
  let monogram: String
  let name: String

  static func known(_ agent: String?) -> AgentMark? {
    let value = (agent ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if value.isEmpty { return nil }
    if value.contains("claude") { return AgentMark(monogram: "Cl", name: "Claude Code") }
    if value.contains("codex") { return AgentMark(monogram: "Cx", name: "Codex") }
    if value == "agy" || value.contains("antigravity") {
      return AgentMark(monogram: "Ag", name: "Antigravity")
    }
    if value == "dsh" || value.hasPrefix("dsh") {
      return AgentMark(monogram: "ds", name: "dsh")
    }
    if value == "pi" || value.hasPrefix("π") {
      return AgentMark(monogram: "π", name: "pi")
    }
    if value == "omp" || value.hasSuffix("omp") {
      return AgentMark(monogram: "om", name: "omp")
    }
    return nil
  }
}

@available(iOS 16.2, *)
struct TaskActivityAttributes: ActivityAttributes {
  /// Two-hour stale horizon matching the Relay's `RUNNING_TTL` (7200 s).
  static let staleInterval: TimeInterval = 7200

  struct ContentState: Codable, Hashable {
    var status: String
    // Optional for activities created before the relay sent event categories.
    var category: String? = nil
    var agent: String = ""
    var title: String = ""
    var summary: String = ""
    var project: String = ""
    var updatedAt: Int
    var eventId: String = ""
    var contextJSON: String = ""
    /// Private mode: the opaque host reference, resolved to a name from the
    /// shared Keychain on this phone. Never carries text by itself.
    var hostRef: String? = nil
    /// Opt-in Live Activity preview (Settings › Terminal lines in Live
    /// Activity). Plaintext from the Hook, only for this surface.
    var lines: [String]? = nil
    /// Private mode: the task's terminal route, sealed by the Hook for this
    /// phone. Opaque here; only the app opens it, the widget and the views
    /// never read it. A tap hands it to the app, which falls back to the host's
    /// session list when it cannot be opened.
    var route: Route? = nil
    /// Additive v2 multi-session fields (all optional / `decodeIfPresent` for M73).
    var counts: SessionCounts? = nil
    var items: [SessionItem]? = nil
    var totalCount: Int? = nil

    /// The sealed route envelope the relay passes through untouched. The same
    /// `{v, epk, n, ct}` shape the notification envelope uses.
    struct Route: Codable, Hashable {
      var v: Int
      var epk: String
      var n: String
      var ct: String
    }

    struct SessionCounts: Codable, Hashable {
      var working: Int
      var attention: Int
      var failed: Int
      var completed: Int

      var activeTotal: Int { working + attention + failed }
      var hasUrgent: Bool { attention > 0 || failed > 0 }

      init(working: Int = 0, attention: Int = 0, failed: Int = 0, completed: Int = 0) {
        self.working = max(0, working)
        self.attention = max(0, attention)
        self.failed = max(0, failed)
        self.completed = max(0, completed)
      }

      enum CodingKeys: String, CodingKey {
        case working, attention, failed, completed
      }

      init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        working = max(0, try container.decode(Int.self, forKey: .working))
        attention = max(0, try container.decode(Int.self, forKey: .attention))
        failed = max(0, try container.decode(Int.self, forKey: .failed))
        completed = max(0, try container.decode(Int.self, forKey: .completed))
      }
    }

    struct SessionItem: Codable, Hashable, Identifiable {
      var id: String
      var status: String
      var agent: String? = nil
      var title: String? = nil
      var project: String? = nil
      var updatedAt: Int

      init(id: String, status: String, agent: String? = nil, title: String? = nil,
           project: String? = nil, updatedAt: Int) {
        self.id = id
        self.status = status
        self.agent = agent
        self.title = title
        self.project = project
        self.updatedAt = updatedAt
      }

      enum CodingKeys: String, CodingKey {
        case id, status, agent, title, project, updatedAt
      }

      init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        status = try container.decode(String.self, forKey: .status)
        agent = try container.decodeIfPresent(String.self, forKey: .agent)
        title = try container.decodeIfPresent(String.self, forKey: .title)
        project = try container.decodeIfPresent(String.self, forKey: .project)
        updatedAt = try container.decode(Int.self, forKey: .updatedAt)
      }
    }

    /// The keys the relay sends. Declared so the custom decoder below reads the
    /// same names the synthesized encoder writes.
    enum CodingKeys: String, CodingKey {
      case status, category, agent, title, summary, project, updatedAt, eventId, contextJSON, hostRef, lines, route
      case counts, items, totalCount
    }

    var effectiveCounts: SessionCounts {
      if let counts { return counts }
      switch status {
      case "working": return SessionCounts(working: 1)
      case "attention": return SessionCounts(attention: 1)
      case "failed": return SessionCounts(failed: 1)
      case "completed": return SessionCounts(completed: 1)
      default: return SessionCounts()
      }
    }

    var isBoardMode: Bool {
      let c = effectiveCounts
      return c.activeTotal + c.completed >= 2 || (items?.count ?? 0) >= 2
    }

    func overflowCount(maxRows: Int) -> Int {
      let currentItems = items ?? []
      guard !currentItems.isEmpty else { return 0 }
      let shown = min(currentItems.count, max(0, maxRows))
      let total = max(totalCount ?? (effectiveCounts.activeTotal + effectiveCounts.completed), currentItems.count)
      return max(0, total - shown)
    }

    var relevanceScore: Double {
      relevanceScore(stale: false)
    }

    func relevanceScore(stale: Bool) -> Double {
      if stale || status == "ended" { return 0 }
      let c = effectiveCounts
      if c.attention > 0 { return 100 }
      if c.failed > 0 { return 80 }
      if c.working > 0 { return 60 }
      if status == "completed" || c.completed > 0 { return 20 }
      if status == "waiting" { return 5 }
      return 0
    }

    private static func priorityBand(for status: String) -> Int {
      switch status {
      case "attention": return 0
      case "failed": return 1
      case "working": return 2
      case "completed": return 3
      default: return 4
      }
    }

    /// Keeps multi-session rows calm during streaming ticks:
    /// Band 0 `attention` > Band 1 `failed` > Band 2 `working` > Band 3 `completed` > Band 4 `waiting`.
    /// Within the same band, items present in `previous` keep their relative slot; new entries slot
    /// after existing peers ordered by `updatedAt DESC, id ASC`. Duplicate IDs keep the highest priority band.
    static func stabilizeOrder(previous: [SessionItem], incoming: [SessionItem], maxCount: Int = 4) -> [SessionItem] {
      guard maxCount > 0, !incoming.isEmpty else { return [] }
      var dedupedById: [String: SessionItem] = [:]
      for item in incoming {
        if let existing = dedupedById[item.id] {
          let newBand = priorityBand(for: item.status)
          let oldBand = priorityBand(for: existing.status)
          if newBand < oldBand || (newBand == oldBand && item.updatedAt > existing.updatedAt) {
            dedupedById[item.id] = item
          }
        } else {
          dedupedById[item.id] = item
        }
      }

      var previousSlots: [String: (band: Int, index: Int)] = [:]
      for (index, item) in previous.enumerated() where previousSlots[item.id] == nil {
        previousSlots[item.id] = (priorityBand(for: item.status), index)
      }

      let ordered = dedupedById.values.sorted { lhs, rhs in
        let lBand = priorityBand(for: lhs.status)
        let rBand = priorityBand(for: rhs.status)
        if lBand != rBand { return lBand < rBand }

        let lPrev = previousSlots[lhs.id]
        let rPrev = previousSlots[rhs.id]
        let lStayed = lPrev?.band == lBand
        let rStayed = rPrev?.band == rBand
        if lStayed != rStayed { return lStayed }
        if lStayed, rStayed, let lIndex = lPrev?.index, let rIndex = rPrev?.index {
          return lIndex < rIndex
        }
        if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
        return lhs.id < rhs.id
      }
      return Array(ordered.prefix(maxCount))
    }

    /// Bounded terminal preview: format before the display clamp so the sender
    /// and message survive even when the leading envelope itself is long.
    var displayLines: [String] {
      Array((lines ?? []).lazy.map { $0.trimmingCharacters(in: .whitespaces) }
        .filter { !$0.isEmpty }.map { Self.clean($0) }.filter { !$0.isEmpty }
        .prefix(6).map { String($0.prefix(120)) })
    }

    struct Presentation {
      let title: String
      let summary: String
      let displayLines: [String]
      let questionOptions: [String]
      let allowsQuickAnswer: Bool
      let speechText: String
    }

    /// Classify the original question before touching any option label. Even a
    /// malformed formatted option occupies its original button/index.
    func presentation(stale: Bool, accessibilitySize: Bool) -> Presentation {
      let classifiedOptions = questionOptions.map { raw -> String in
        let clean = Self.clean(raw)
        return clean.isEmpty ? String(localized: "Unavailable") : clean
      }
      let options = stale ? [] : classifiedOptions
      let title = Self.clean(self.title)
      let summary = classifiedOptions.isEmpty ? Self.clean(self.summary)
        : classifiedOptions.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
      let lines = options.isEmpty && !accessibilitySize ? displayLines : []
      let excerpt = [title, summary].filter { !$0.isEmpty }.joined(separator: " — ")
      let speechText: String
      if !options.isEmpty {
        speechText = title
      } else if accessibilitySize {
        speechText = ""
      } else {
        speechText = lines.isEmpty ? excerpt : lines.joined(separator: ", ")
      }
      return Presentation(title: title, summary: summary, displayLines: lines,
                          questionOptions: options, allowsQuickAnswer: !options.isEmpty && allowsQuickAnswer,
                          speechText: speechText)
    }

    static func cleanText(_ text: String) -> String {
      clean(text)
    }

    private static func clean(_ text: String) -> String {
      #if canImport(CHcMessage) || canImport(HcSurfaceFormat)
      let formatted = HcSurfaceText.format(text)
      guard formatted.isMessage else { return text }
      guard !formatted.body.isEmpty else { return "" }
      let sender = formatted.sender ?? String(localized: "Unknown sender")
      return "▸ \(sender): \(formatted.body)"
      #else
      return text
      #endif
    }

    /// Localized in the extension's own bundle (`Bundle.main` there). The main app compiles
    /// this file too but never shows the label, so its lookup falls back to the English key.
    var label: String {
      switch status {
      case "working": return String(localized: "Working")
      case "attention":
        return category == "question" ? String(localized: "Needs your answer") : String(localized: "Needs your attention")
      case "completed":
        return category == "task_complete" ? String(localized: "Reply complete") : String(localized: "Task completed")
      case "failed": return String(localized: "Task failed")
      case "ended": return String(localized: "Session ended")
      default: return String(localized: "Waiting for a task")
      }
    }
    /// The one text for a stale activity, shared by every surface.
    static var noRecentUpdate: String { String(localized: "No recent update") }
    /// A question's suggested answers: the hook lists them as "1. label"
    /// lines in the summary. At most 4 fit the Lock Screen.
    var questionOptions: [String] {
      guard status == "attention", category == "question" else { return [] }
      var options: [String] = []
      for line in summary.split(separator: "\n") {
        let text = line.trimmingCharacters(in: .whitespaces)
        let prefix = "\(options.count + 1). "
        guard text.hasPrefix(prefix), options.count < 4 else { break }
        let label = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        guard !label.isEmpty else { break }
        options.append(label)
      }
      return options
    }
    var symbol: String {
      switch status {
      case "working": return "terminal"
      case "attention": return "hand.raised"
      case "completed": return category == "task_complete" ? "text.bubble" : "checkmark.circle"
      case "failed": return "exclamationmark.circle"
      default: return "clock"
      }
    }
    /// Quick answers type the chosen option into the agent's own terminal pane,
    /// which needs a verified route. Antigravity has none in this iteration, so
    /// its question stays readable without a control that could not answer it.
    var allowsQuickAnswer: Bool { agent != "agy" }
  }
  var hostId: String
  var hostName: String
  // Set only on activities the relay started with a push (iOS 17.2+): a one-time
  // ticket that lets this activity register its update token, and the lane path.
  var ticket: String? = nil
  var prefix: String? = nil

  /// Tapping an option of a question: the app types its digit into the agent's pane.
  func url(for state: ContentState, answer: Int) -> URL? {
    guard let base = url(for: state), var parts = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
    parts.queryItems = (parts.queryItems ?? []) + [URLQueryItem(name: "answer", value: String(answer))]
    return parts.url
  }

  func url(for state: ContentState) -> URL? {
    // The native handler resolves this ID against ActivityKit, never trusts
    // arbitrary context or connection commands supplied in an external URL.
    var url = URLComponents()
    url.scheme = "shinphony"
    url.host = "activity"
    url.queryItems = [URLQueryItem(name: "host", value: hostId)]
    return url.url
  }
}

@available(iOS 16.2, *)
extension TaskActivityAttributes.ContentState {
  /// Private mode sends only `status`, `hostRef`, the sealed `route` and
  /// timestamps: no title, summary, project, agent, category, event id,
  /// context or lines. A property's
  /// default value does not make its key optional for the synthesized decoder,
  /// so the shipped 149 widget rejected every private update with
  /// `keyNotFound`. Missing text decodes to empty here and the view then shows
  /// only the generic status words; `status` and `updatedAt` stay required and a
  /// present field of the wrong type still fails.
  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    status = try container.decode(String.self, forKey: .status)
    updatedAt = try container.decode(Int.self, forKey: .updatedAt)
    category = try container.decodeIfPresent(String.self, forKey: .category)
    agent = try container.decodeIfPresent(String.self, forKey: .agent) ?? ""
    title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
    summary = try container.decodeIfPresent(String.self, forKey: .summary) ?? ""
    project = try container.decodeIfPresent(String.self, forKey: .project) ?? ""
    eventId = try container.decodeIfPresent(String.self, forKey: .eventId) ?? ""
    contextJSON = try container.decodeIfPresent(String.self, forKey: .contextJSON) ?? ""
    hostRef = try container.decodeIfPresent(String.self, forKey: .hostRef)
    lines = try container.decodeIfPresent([String].self, forKey: .lines)
    // Private routing: optional like the text fields, but a malformed envelope
    // is still a decode failure rather than a silently missing route.
    route = try container.decodeIfPresent(Route.self, forKey: .route)
    counts = try container.decodeIfPresent(SessionCounts.self, forKey: .counts)
    items = try container.decodeIfPresent([SessionItem].self, forKey: .items).map { Array($0.prefix(4)) }
    totalCount = try container.decodeIfPresent(Int.self, forKey: .totalCount).map { max(0, $0) }
  }
}
