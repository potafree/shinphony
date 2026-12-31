import UserNotifications
import XCTest
@testable import NotificationServiceModel

final class NotificationServiceD3SlotsTests: XCTestCase {
  private func deliver(
    preview: String,
    category: String = "question",
    title: String = "Approve deploy to staging?",
    body: String = "Review the release command before continuing.",
    agent: String? = "claude",
    project: String? = "Shinphony",
    hostRef: String = "ref-opaque-1",
    hostName: String = "Mac mini"
  ) -> UNNotificationContent {
    let original = UNMutableNotificationContent()
    original.title = "Generic relay title"
    original.subtitle = "Inherited relay subtitle"
    original.body = "Inherited relay body"
    original.categoryIdentifier = category
    original.threadIdentifier = "relay-thread"
    original.userInfo = ["marker": "kept"]

    var fields: [String: Any] = [
      "title": title,
      "body": body,
      "category": category,
      "route": ["sessionId": "session-1"],
      "eventId": "event-1",
      "session": "11111111111111111111111111111111",
    ]
    if let agent { fields["agent"] = agent }
    if let project { fields["project"] = project }

    let service = NotificationService()
    var deliveries: [UNNotificationContent] = []
    let projected = NotificationService.project(fields, hostRef: hostRef, name: hostName, preview: preview)
    service.receive(original, withContentHandler: { deliveries.append($0) }, open: { _ in projected })
    service.serviceExtensionTimeWillExpire()
    XCTAssertEqual(deliveries.count, 1)
    return deliveries.first ?? UNNotificationContent()
  }

  func testFullModeThreeSlotHierarchyNonHcAndAllSixAgents() {
    let full = deliver(preview: "full", category: "question", title: "Approve deploy to staging?",
                       body: "Review the release command.", agent: "claude", project: "Shinphony")
    XCTAssertEqual(full.title, "Approve deploy to staging?")
    XCTAssertEqual(full.subtitle, "Mac mini · Claude Code · Shinphony")
    XCTAssertEqual(full.body, "Review the release command.")

    // Strips redundant leading "\(name) · " prefix from Name-First title.
    let prefixed = deliver(preview: "full", title: "Mac mini · Ship PR #1020", agent: "pi", project: nil)
    XCTAssertEqual(prefixed.title, "Ship PR #1020")
    XCTAssertEqual(prefixed.subtitle, "Mac mini · pi")

    let omp = deliver(preview: "full", title: "Done", agent: "omp", project: "Core")
    XCTAssertEqual(omp.subtitle, "Mac mini · omp · Core")

    let noMeta = deliver(preview: "full", title: "Plain update", agent: nil, project: nil)
    XCTAssertEqual(noMeta.subtitle, "Mac mini")

    // Avoid verbatim duplication of title on task_complete.
    let duplicateComplete = deliver(preview: "full", category: "task_complete",
                                    title: "All 26 tests passed", body: "All 26 tests passed",
                                    agent: "codex", project: "Shinphony")
    XCTAssertEqual(duplicateComplete.title, "All 26 tests passed")
    XCTAssertEqual(duplicateComplete.body, "")
  }

  func testFullModeHcMessageKeepsHostAndSenderInSubtitle() {
    let hc = deliver(preview: "full",
                     title: "<hc from='t7 reviewer'>Heading</hc>",
                     body: "<hc from='t8 worker'>Secret body</hc>",
                     agent: "codex", project: "Shinphony")
    XCTAssertEqual(hc.title, "Heading")
    XCTAssertEqual(hc.subtitle, "Mac mini · ▸ worker (t8)")
    XCTAssertEqual(hc.body, "Secret body")
  }

  func testTitleModeUsesNameFirstTitleAndHostSubtitleWithEmptyBody() {
    let result = deliver(preview: "title", title: "Mac mini · Approve deploy",
                         body: "Sensitive command output", agent: "claude", project: "SecretRepo")
    XCTAssertEqual(result.title, "Approve deploy")
    XCTAssertEqual(result.subtitle, "Mac mini")
    XCTAssertEqual(result.body, "")
  }

  func testPrivateModeLeaksZeroPlaintextAcrossAllSlotsAndThreadId() {
    let secrets = ["TopSecretTitle", "TopSecretBody", "SecretRepo", "claude", "Claude Code", "worker", "t8"]
    for level in ["none", "", "corrupt-value"] {
      let urgent = deliver(preview: level, category: "question",
                           title: "<hc from='t8 worker'>TopSecretTitle</hc>",
                           body: "TopSecretBody", agent: "claude", project: "SecretRepo")
      XCTAssertEqual(urgent.title, "Needs your attention on Mac mini")
      XCTAssertEqual(urgent.subtitle, "")
      XCTAssertEqual(urgent.body, "")
      XCTAssertEqual(urgent.threadIdentifier, "ref-opaque-1:attention")
      let joined = [urgent.title, urgent.subtitle, urgent.body, urgent.threadIdentifier].joined(separator: " ")
      for secret in secrets {
        XCTAssertFalse(joined.contains(secret), "Private mode (\(level)) leaked \(secret)")
      }
    }
  }

  func testUrgencyThreadingAndInterruptionLevels() {
    let blocking = ["question", "attention", "needs_attention", "approval", "approval_required"]
    for cat in blocking {
      let note = deliver(preview: "none", category: cat)
      XCTAssertEqual(note.threadIdentifier, "ref-opaque-1:attention", "thread for \(cat)")
      XCTAssertEqual(note.interruptionLevel, .timeSensitive, "interruptionLevel for \(cat)")
      XCTAssertEqual(note.relevanceScore, 1.0, accuracy: 0.001, "relevanceScore for \(cat)")
    }

    let failed = ["failed", "task_failed", "error"]
    for cat in failed {
      let note = deliver(preview: "none", category: cat)
      XCTAssertEqual(note.threadIdentifier, "ref-opaque-1:attention", "thread for \(cat)")
      XCTAssertEqual(note.interruptionLevel, .timeSensitive, "interruptionLevel for \(cat)")
      XCTAssertEqual(note.relevanceScore, 0.85, accuracy: 0.001, "relevanceScore for \(cat)")
    }

    let routine = ["completed", "task_complete"]
    for cat in routine {
      let note = deliver(preview: "full", category: cat)
      XCTAssertEqual(note.threadIdentifier, "ref-opaque-1:done", "thread for \(cat)")
      XCTAssertEqual(note.interruptionLevel, .active, "interruptionLevel for \(cat)")
      XCTAssertEqual(note.relevanceScore, 0.4, accuracy: 0.001, "relevanceScore for \(cat)")
    }
  }
}
