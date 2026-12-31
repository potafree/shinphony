import Foundation
import XCTest
@testable import ShinSharedShared

final class TaskActivitySharedTests: XCTestCase {
  private let sealedEpk = String(repeating: "a", count: 43)
  private let sealedNonce = String(repeating: "b", count: 16)
  private let sealedCt = String(repeating: "c", count: 40)

  func testValidIDBounds() {
    XCTAssertTrue(TaskActivityShared.validID("host-1_AB"))
    XCTAssertFalse(TaskActivityShared.validID(""))
    XCTAssertFalse(TaskActivityShared.validID("h h"))
    XCTAssertFalse(TaskActivityShared.validID(String(repeating: "a", count: 65)))
  }

  func testBoundedRouteAcceptsWellFormedEnvelope() {
    let route = TaskActivityShared.boundedRoute(v: 1, epk: sealedEpk, n: sealedNonce, ct: sealedCt)
    XCTAssertEqual(route?["v"] as? Int, 1)
    XCTAssertEqual(route?["epk"] as? String, sealedEpk)
    XCTAssertEqual(route?["n"] as? String, sealedNonce)
    XCTAssertEqual(route?["ct"] as? String, sealedCt)
  }

  func testBoundedRouteRejectsMalformedFields() {
    XCTAssertNil(TaskActivityShared.boundedRoute(v: 2, epk: sealedEpk, n: sealedNonce, ct: sealedCt))
    XCTAssertNil(TaskActivityShared.boundedRoute(v: 1, epk: "short", n: sealedNonce, ct: sealedCt))
    XCTAssertNil(TaskActivityShared.boundedRoute(v: 1, epk: sealedEpk, n: "short", ct: sealedCt))
    XCTAssertNil(TaskActivityShared.boundedRoute(v: 1, epk: sealedEpk, n: sealedNonce, ct: "short"))
    XCTAssertNil(TaskActivityShared.boundedRoute(
      v: 1, epk: String(repeating: "!", count: 43), n: sealedNonce, ct: sealedCt))
    XCTAssertNil(TaskActivityShared.boundedRoute(
      v: 1, epk: sealedEpk, n: sealedNonce, ct: String(repeating: "c", count: 1101)))
  }

  private func payload(
    status: String = "working", category: String? = nil, eventId: String = "ev1",
    updatedAt: Int = 1_700_000_000, contextJSON: String = "", hostRef: String? = nil,
    route: (v: Int, epk: String, n: String, ct: String)? = nil,
    project: String = "", title: String = "", summary: String = "", agent: String = ""
  ) -> [String: Any] {
    TaskActivityShared.payload(
      host: "host-1", status: status, category: category, eventId: eventId,
      updatedAt: updatedAt, contextJSON: contextJSON, hostRef: hostRef, route: route,
      project: project, title: title, summary: summary, agent: agent)
  }

  func testPayloadMapsStatusAndEvent() {
    XCTAssertEqual(payload(status: "completed")["status"] as? String, "completed")
    XCTAssertEqual(payload(status: "failed")["status"] as? String, "failed")
    XCTAssertEqual(payload(status: "working")["status"] as? String, "attention")
    XCTAssertEqual(payload(eventId: "bad id")["eventId"] as? String, "activity")
    XCTAssertEqual(payload()["version"] as? Int, 2)
    XCTAssertEqual(payload()["source"] as? String, "liveActivity")
    XCTAssertEqual(payload()["at"] as? Int, 1_700_000_000_000)
    XCTAssertNil(payload(updatedAt: 1)["at"])
  }

  func testPayloadContextHostRefAndRoute() {
    let withContext = payload(contextJSON: #"{"agent":"codex"}"#)
    XCTAssertEqual((withContext["context"] as? [String: Any])?["agent"] as? String, "codex")
    XCTAssertNil(payload(contextJSON: String(repeating: "x", count: 3001))["context"])
    let ref = String(repeating: "A", count: 22)
    XCTAssertEqual(payload(hostRef: ref)["hostRef"] as? String, ref)
    XCTAssertNil(payload(hostRef: "short")["hostRef"])
    let routed = payload(route: (1, sealedEpk, sealedNonce, sealedCt))
    XCTAssertNotNil(routed["route"])
    XCTAssertNil(payload(route: (1, "x", sealedNonce, sealedCt))["route"])
  }

  func testPayloadDetailsAndQuestion() {
    let details = payload(status: "attention", category: "task_started", project: "demo")["details"] as? [String: Any]
    XCTAssertEqual(details?["project"] as? String, "demo")
    XCTAssertEqual(details?["category"] as? String, "task_started")
    let question = payload(
      status: "attention", category: "question", project: "demo",
      title: "Which?", summary: "1. A", agent: "codex")["details"] as? [String: Any]
    XCTAssertEqual(question?["category"] as? String, "question")
    XCTAssertEqual(question?["title"] as? String, "Which?")
    XCTAssertEqual(question?["body"] as? String, "1. A")
    XCTAssertEqual(question?["agent"] as? String, "codex")
    let longAgent = payload(
      status: "attention", category: "question", title: "t", summary: "s",
      agent: String(repeating: "a", count: 33))["details"] as? [String: Any]
    XCTAssertEqual(longAgent?["agent"] as? String, "")
  }
}
