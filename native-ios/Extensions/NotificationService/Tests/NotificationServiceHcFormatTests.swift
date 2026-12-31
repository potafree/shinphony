import UserNotifications
import XCTest
@testable import NotificationServiceModel

final class NotificationServiceHcFormatTests: XCTestCase {
  private func deliver(preview: String, title: String = "<hc from='t7 reviewer'>Heading</hc>",
                       body: String = "<hc from='t8 worker'>Secret body</hc>") -> UNNotificationContent {
    let original = UNMutableNotificationContent()
    original.title = "Generic relay title"
    original.subtitle = "Inherited relay subtitle"
    original.body = "Inherited relay body"
    original.categoryIdentifier = "question"
    original.threadIdentifier = "relay-thread"
    original.userInfo = ["marker": "kept"]
    let service = NotificationService()
    var deliveries: [UNNotificationContent] = []
    let fields: [String: Any] = [
      "title": title, "body": body, "category": "question",
      "route": ["sessionId": "session-1"],
      "eventId": "event-1", "session": "11111111111111111111111111111111", "agent": "codex"
    ]
    let projected = NotificationService.project(fields, hostRef: "ref", name: "Test host", preview: preview)
    service.receive(original, withContentHandler: { deliveries.append($0) }, open: { _ in projected })
    service.serviceExtensionTimeWillExpire()
    XCTAssertEqual(deliveries.count, 1)
    let result = deliveries.first ?? UNNotificationContent()
    XCTAssertEqual(result.threadIdentifier, "ref:attention")
    XCTAssertEqual(result.categoryIdentifier, "question")
    XCTAssertEqual(result.userInfo["marker"] as? String, "kept")
    XCTAssertEqual(result.userInfo["contextJSON"] as? String, projected.data.route)
    XCTAssertEqual(result.userInfo["e2eFacts"] as? [String: String], projected.data.facts)
    XCTAssertNotNil(projected.data.route)
    XCTAssertEqual(projected.data.facts, ["category": "question", "session": "11111111111111111111111111111111"])
    return result
  }

  func testPreviewCannotPromoteBodyOrInheritSubtitle() {
    let full = deliver(preview: "full")
    XCTAssertEqual(full.title, "Heading")
    XCTAssertEqual(full.subtitle, "Test host · ▸ worker (t8)")
    XCTAssertEqual(full.body, "Secret body")
    let title = deliver(preview: "title")
    XCTAssertEqual(title.title, "Heading")
    XCTAssertEqual(title.subtitle, "Test host")
    XCTAssertEqual(title.body, "")
    for level in ["none", "bad-preference"] {
      let none = deliver(preview: level)
      XCTAssertEqual(none.title, "Needs your attention on Test host")
      XCTAssertEqual(none.subtitle, "")
      XCTAssertEqual(none.body, "")
    }
  }

  func testTruncatedHcPayloadStripsRawXml() {
    let partial = deliver(preview: "full", body: "<hc from='t8 worker'>Partial🙂")
    XCTAssertEqual(partial.subtitle, "Test host · ▸ worker (t8)")
    XCTAssertEqual(partial.body, "Partial🙂")
    let tag = deliver(preview: "full", body: "<hc")
    XCTAssertFalse(tag.subtitle.isEmpty)
    XCTAssertEqual(tag.body, "")
  }

  func testFormatterFailurePreservesRoutesAndDelivery() {
    let result = deliver(preview: "full", body: "<hc from=bad>Some text</hc>")
    XCTAssertEqual(result.title, "Heading")
    XCTAssertFalse(result.subtitle.isEmpty)
    XCTAssertEqual(result.body, "")
  }

  func testPlaintextAndTitleOnlyMessage() {
    let plain = deliver(preview: "full", title: "Plain &amp; title", body: "Plain &amp; body")
    XCTAssertEqual(plain.title, "Plain &amp; title")
    XCTAssertEqual(plain.body, "Plain &amp; body")
    XCTAssertEqual(plain.subtitle, "Test host · Codex")
    let title = deliver(preview: "full", body: "Plain body")
    XCTAssertEqual(title.subtitle, "Test host · ▸ reviewer (t7)")
    XCTAssertEqual(title.body, "Plain body")
    XCTAssertEqual(deliver(preview: "full", body: "").body, "")
  }

  func testFailedOpenAndExpiryDeliverOriginalOnce() {
    let original = UNMutableNotificationContent()
    original.title = "Generic"
    original.body = "Original body"
    let service = NotificationService()
    var deliveries: [UNNotificationContent] = []
    service.receive(original, withContentHandler: { deliveries.append($0) }, open: { _ in
      service.serviceExtensionTimeWillExpire()
      return nil
    })
    service.serviceExtensionTimeWillExpire()
    XCTAssertEqual(deliveries.count, 1)
    XCTAssertEqual(deliveries.first?.title, original.title)
    XCTAssertEqual(deliveries.first?.body, original.body)
  }

  func testClampsAfterFormatting() {
    let result = deliver(preview: "full", body: "<hc from='t8 worker'>" + String(repeating: "🙂", count: 1500) + "</hc>")
    XCTAssertEqual(result.body, String(repeating: "🙂", count: 1200))
    XCTAssertEqual(result.subtitle, "Test host · ▸ worker (t8)")
  }
}
