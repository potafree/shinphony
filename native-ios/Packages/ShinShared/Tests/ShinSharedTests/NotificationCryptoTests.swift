import Foundation
import XCTest
@testable import ShinSharedShared

final class NotificationCryptoTests: XCTestCase {
  private let session = String(repeating: "c", count: 32)

  private func embeddedEnvelope() -> [String: Any] {
    [
      "v": 1,
      "epk": "YFpyXSpK3-6xop4X7dYhwbdZPujNvESsbEq24vgF0jw",
      "n": "MDEyMzQ1Njc4OTo7",
      "ct": "nJ4rHJGHMCXkUnTmYKvjoC_G7L8WvTS2v1Iq7nhHhaXN0C1Q7sy_qyYa0tUN95rE2XWRYpU6MYUbclcZgzKY5ekvlFNPprOGYJrLEmg6uA6Dea23GCAkyAiFFgvbqhuZ8M8JzVMACF2-Xudtksvt2VZ7NT8v22xvalIlfAZLUqtcNCGfmz34G70UTXjKbK-BbgG20zbgD_fUbgeOV6awZr7RoM1AXC3vq50WbPyF8jI2HYBCoLDIVSKF51HT",
    ]
  }

  private func embeddedPhoneKey() -> Data {
    PrivateNotificationShared.decodeBase64URL("AQIDBAUGBwgJCgsMDQ4PEBESExQVFhcYGRobHB0eHyA")!
  }

  func testEmbeddedVectorOpensWithSharedEnvelope() {
    let aad = PrivateNotificationShared.aadPrefix + Data("A5MFjVveSmFFyXjgEwCOLa".utf8)
    let opened = PrivateNotificationShared.openEnvelope(
      embeddedEnvelope(), privateKey: embeddedPhoneKey(), aad: aad)
    XCTAssertEqual(opened?["category"] as? String, "task_complete")
    XCTAssertEqual(opened?["agent"] as? String, "codex")
    XCTAssertEqual(opened?["session"] as? String, "fieldnotes")
    XCTAssertEqual(opened?["title"] as? String, "Deploy finished ✓")
  }

  func testWrongAadAndWrongKeyAreRejected() {
    let envelope = embeddedEnvelope()
    let wrongAad = PrivateNotificationShared.aadPrefix + Data("AAAAAAAAAAAAAAAAAAAAAA".utf8)
    XCTAssertNil(PrivateNotificationShared.openEnvelope(
      envelope, privateKey: embeddedPhoneKey(), aad: wrongAad))
    let aad = PrivateNotificationShared.aadPrefix + Data("A5MFjVveSmFFyXjgEwCOLa".utf8)
    XCTAssertNil(PrivateNotificationShared.openEnvelope(
      envelope, privateKey: Data(repeating: 9, count: 32), aad: aad))
    XCTAssertNil(PrivateNotificationShared.openEnvelope(envelope, privateKey: Data(count: 31), aad: aad))
    var tampered = envelope
    tampered["ct"] = "AAAA"
    XCTAssertNil(PrivateNotificationShared.openEnvelope(
      tampered, privateKey: embeddedPhoneKey(), aad: aad))
  }

  func testDeliveredFactsFromPlaintext() {
    let plain: [AnyHashable: Any] = ["shinphony": [
      "version": 2, "hostId": "host-1", "eventId": "ev1", "status": "attention",
      "details": ["category": "question", "session": session, "agent": "claude"],
      "context": ["agent": "claude", "thread": "t-1", "title": "x"],
    ]]
    let facts = PrivateNotificationShared.deliveredFacts(plain)
    XCTAssertEqual(facts?["hostId"] as? String, "host-1")
    XCTAssertEqual(facts?["eventId"] as? String, "ev1")
    XCTAssertEqual(facts?["status"] as? String, "attention")
    XCTAssertEqual(facts?["category"] as? String, "question")
    XCTAssertEqual(facts?["session"] as? String, session)
    XCTAssertEqual(facts?["agent"] as? String, "claude")
    XCTAssertEqual(facts?["thread"] as? String, "t-1")
  }

  func testDeliveredFactsFromStampAndRoute() {
    let stamped: [AnyHashable: Any] = [
      "shinphony": ["version": 1, "hostId": "h", "eventId": "e", "status": "attention"],
      "hostRef": String(repeating: "A", count: 22),
      "contextJSON": #"{"agent":"codex","thread":"th","route":"e"}"#,
      "e2eFacts": ["category": "approval_required", "session": session],
    ]
    let facts = PrivateNotificationShared.deliveredFacts(stamped)
    XCTAssertEqual(facts?["category"] as? String, "approval_required")
    XCTAssertEqual(facts?["session"] as? String, session)
    XCTAssertEqual(facts?["agent"] as? String, "codex")
    XCTAssertEqual(facts?["thread"] as? String, "th")
  }

  func testDeliveredFactsDropsInvalidAndForeign() {
    let bad: [AnyHashable: Any] = ["shinphony": [
      "hostId": "h", "eventId": "e", "status": "attention",
      "details": ["category": "Question!", "session": "XYZ"],
      "context": ["agent": String(repeating: "a", count: 33), "thread": "t"],
    ]]
    let facts = PrivateNotificationShared.deliveredFacts(bad)
    XCTAssertNotNil(facts)
    XCTAssertNil(facts?["category"])
    XCTAssertNil(facts?["session"])
    XCTAssertNil(facts?["agent"])
    XCTAssertNil(PrivateNotificationShared.deliveredFacts(["aps": ["alert": "x"]]))
    XCTAssertNil(PrivateNotificationShared.deliveredFacts([
      "shinphony": ["hostId": "h", "eventId": "e", "status": "weird"]]))
    XCTAssertNil(PrivateNotificationShared.deliveredFacts([
      "shinphony": ["hostId": "h h", "eventId": "e", "status": "failed"]]))
  }

  func testE2eFactsKeepsOnlyValidKeys() {
    XCTAssertEqual(
      PrivateNotificationShared.e2eFacts(["category": "question", "session": session, "title": "secret"]),
      ["category": "question", "session": session])
    XCTAssertNil(PrivateNotificationShared.e2eFacts(["title": "x"]))
    XCTAssertEqual(
      PrivateNotificationShared.e2eFacts(["category": "x", "session": "short"]),
      ["category": "x"])
  }

  func testIdentifierAndBase64URLBounds() {
    XCTAssertTrue(PrivateNotificationShared.identifier("host-1_AB"))
    XCTAssertFalse(PrivateNotificationShared.identifier(""))
    XCTAssertFalse(PrivateNotificationShared.identifier("h h"))
    XCTAssertFalse(PrivateNotificationShared.identifier(String(repeating: "a", count: 65)))
    let data = Data("shinphony✓".utf8)
    XCTAssertEqual(
      PrivateNotificationShared.decodeBase64URL(PrivateNotificationShared.base64URL(data)), data)
    XCTAssertNil(PrivateNotificationShared.decodeBase64URL(String(repeating: "A", count: 4097)))
    XCTAssertTrue(PrivateNotificationShared.factCategory("task_complete"))
    XCTAssertFalse(PrivateNotificationShared.factCategory("Task"))
    XCTAssertTrue(PrivateNotificationShared.factSession(session))
    XCTAssertFalse(PrivateNotificationShared.factSession("xyz"))
  }
}
