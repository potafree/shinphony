// Host check for the delivered-notification facts (state invariants B10).
//
// Run on macOS:
//   tool/test_delivered_facts.sh
// (compiles this file with native-ios/Packages/ShinShared/Sources/ShinShared/Shared/PrivateNotificationShared.swift).

import Foundation

@main
struct DeliveredFactsCheck {
  static var failures = 0

  static func expect(_ ok: Bool, _ what: String) {
    if !ok {
      failures += 1
      print("FAIL: \(what)")
    }
  }

  static let session = String(repeating: "c", count: 32)

  static func main() {
    typealias S = PrivateNotificationShared

    // Plaintext v2: details and context.
    let plain: [AnyHashable: Any] = ["shinphony": [
      "version": 2, "hostId": "host-1", "eventId": "ev1", "status": "attention",
      "details": ["category": "question", "session": session, "agent": "claude"],
      "context": ["agent": "claude", "thread": "t-1", "title": "x"],
    ]]
    let p = S.deliveredFacts(plain)
    expect(p?["hostId"] as? String == "host-1", "plain host")
    expect(p?["eventId"] as? String == "ev1", "plain event")
    expect(p?["status"] as? String == "attention", "plain status")
    expect(p?["category"] as? String == "question", "plain category")
    expect(p?["session"] as? String == session, "plain session")
    expect(p?["agent"] as? String == "claude" && p?["thread"] as? String == "t-1", "plain route")

    // Private, old build: only the NSE's opened route.
    let oldPrivate: [AnyHashable: Any] = [
      "shinphony": ["version": 1, "hostId": "h", "eventId": "e", "status": "attention"],
      "hostRef": String(repeating: "A", count: 22),
      "contextJSON": #"{"agent":"codex","thread":"th","route":"e"}"#,
    ]
    let o = S.deliveredFacts(oldPrivate)
    expect(o?["session"] == nil && o?["category"] == nil, "old private has no sealed facts")
    expect(o?["agent"] as? String == "codex" && o?["thread"] as? String == "th", "old private route")

    // Private, new build: the NSE stamp.
    var stamped = oldPrivate
    stamped["contextJSON"] = nil
    stamped["e2eFacts"] = ["category": "approval_required", "session": session]
    let n = S.deliveredFacts(stamped)
    expect(n?["category"] as? String == "approval_required" && n?["session"] as? String == session, "stamp")
    expect(n?["agent"] == nil, "no route, no agent")

    // Invalid fields are dropped, the notification still reads.
    let bad: [AnyHashable: Any] = ["shinphony": [
      "hostId": "h", "eventId": "e", "status": "attention",
      "details": ["category": "Question!", "session": "XYZ"],
      "context": ["agent": String(repeating: "a", count: 33), "thread": "t"],
    ]]
    let d = S.deliveredFacts(bad)
    expect(d != nil && d?["category"] == nil && d?["session"] == nil && d?["agent"] == nil, "bounds")

    // Not a Shinphony notification, or malformed.
    expect(S.deliveredFacts(["aps": ["alert": "x"]]) == nil, "foreign")
    expect(S.deliveredFacts(["shinphony": ["hostId": "h", "eventId": "e", "status": "weird"]]) == nil, "status")
    expect(S.deliveredFacts(["shinphony": ["hostId": "h h", "eventId": "e", "status": "failed"]]) == nil, "host id")

    // The NSE stamp.
    let f = S.e2eFacts(["category": "question", "session": session, "title": "secret"])
    expect(f == ["category": "question", "session": session], "e2eFacts keeps only the two keys")
    expect(S.e2eFacts(["title": "x"]) == nil, "e2eFacts nil when empty")
    expect(S.e2eFacts(["category": "x", "session": "short"]) == ["category": "x"], "e2eFacts drops bad session")

    if failures > 0 {
      print("\(failures) failure(s)")
      exit(1)
    }
    print("delivered_facts: ok")
  }
}
