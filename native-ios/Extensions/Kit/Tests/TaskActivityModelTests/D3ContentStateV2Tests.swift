import Foundation
import XCTest
@testable import TaskActivityModel

final class D3ContentStateV2Tests: XCTestCase {
  typealias State = TaskActivityAttributes.ContentState

  static let fixtures = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("fixtures/task_tap")

  private func decodeFixture(_ name: String) throws -> State {
    let data = try Data(contentsOf: Self.fixtures.appendingPathComponent("\(name).json"))
    let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    let state = try XCTUnwrap(root["contentState"] as? [String: Any])
    return try JSONDecoder().decode(State.self, from: JSONSerialization.data(withJSONObject: state))
  }

  func testV1PayloadsDecodeWithNilV2FieldsAndSynthesizedEffectiveCounts() throws {
    let completed = try decodeFixture("plaintext_activity")
    XCTAssertNil(completed.counts)
    XCTAssertNil(completed.items)
    XCTAssertNil(completed.totalCount)
    XCTAssertEqual(completed.effectiveCounts, .init(working: 0, attention: 0, failed: 0, completed: 1))
    XCTAssertFalse(completed.isBoardMode)
    XCTAssertEqual(completed.overflowCount(maxRows: 3), 0)

    let attention = try decodeFixture("private_activity_routed")
    XCTAssertNil(attention.counts)
    XCTAssertNil(attention.items)
    XCTAssertNil(attention.totalCount)
    XCTAssertEqual(attention.effectiveCounts, .init(working: 0, attention: 1, failed: 0, completed: 0))
    XCTAssertTrue(attention.effectiveCounts.hasUrgent)
    XCTAssertEqual(attention.effectiveCounts.activeTotal, 1)
    XCTAssertFalse(attention.isBoardMode)
  }

  func testV2PayloadDecodesCountsItemsCappedAtFourAndClampsNegatives() throws {
    let json = #"""
    {
      "status": "attention",
      "updatedAt": 1794000500,
      "counts": {"working": 3, "attention": 1, "failed": -2, "completed": 1},
      "totalCount": 5,
      "items": [
        {"id": "s1", "status": "attention", "agent": "claude", "title": "Approve deploy", "project": "Shinphony", "updatedAt": 1794000500},
        {"id": "s2", "status": "working", "agent": "codex", "title": "Run tests", "project": "AuthKit", "updatedAt": 1794000490},
        {"id": "s3", "status": "working", "agent": "agy", "title": "Refactor UI", "updatedAt": 1794000480},
        {"id": "s4", "status": "working", "agent": "pi", "title": "Review PR", "updatedAt": 1794000470},
        {"id": "s5", "status": "completed", "agent": "omp", "title": "Extra item clipped", "updatedAt": 1794000460}
      ]
    }
    """#
    let state = try JSONDecoder().decode(State.self, from: Data(json.utf8))
    let counts = try XCTUnwrap(state.counts)
    XCTAssertEqual(counts, .init(working: 3, attention: 1, failed: 0, completed: 1))
    XCTAssertEqual(counts.activeTotal, 4)
    XCTAssertTrue(counts.hasUrgent)
    XCTAssertEqual(state.items?.count, 4)
    XCTAssertEqual(state.items?.map(\.id), ["s1", "s2", "s3", "s4"])
    XCTAssertEqual(state.totalCount, 5)
    XCTAssertTrue(state.isBoardMode)
    XCTAssertEqual(state.overflowCount(maxRows: 3), 2)
    XCTAssertEqual(state.overflowCount(maxRows: 4), 1)
  }

  func testV2PrivateBoardPayloadDecodesCountsWithoutPlaintext() throws {
    let json = #"""
    {
      "status": "attention",
      "updatedAt": 1794000500,
      "hostRef": "WBi3H4ssf9hb7_cJb6yMMn",
      "counts": {"working": 3, "attention": 1, "failed": 1, "completed": 0},
      "totalCount": 5
    }
    """#
    let state = try JSONDecoder().decode(State.self, from: Data(json.utf8))
    XCTAssertEqual(state.counts, .init(working: 3, attention: 1, failed: 1, completed: 0))
    XCTAssertNil(state.items)
    XCTAssertEqual(state.title, "")
    XCTAssertEqual(state.summary, "")
    XCTAssertTrue(state.isBoardMode)
  }

  func testMalformedV2FieldsThrowDecodeErrors() {
    let cases = [
      #"{"status":"working","updatedAt":123,"counts":"bad"}"#,
      #"{"status":"working","updatedAt":123,"counts":{"working":"x","attention":0,"failed":0,"completed":0}}"#,
      #"{"status":"working","updatedAt":123,"items":["not-an-object"]}"#,
      #"{"status":"working","updatedAt":123,"totalCount":"five"}"#,
      #"{"status":"working","updatedAt":123,"route":{"v":1,"epk":"only"}}"#,
    ]
    for raw in cases {
      XCTAssertThrowsError(try JSONDecoder().decode(State.self, from: Data(raw.utf8)), "Expected failure for \(raw)")
    }
  }

  func testStabilizeOrderSameBandStayPutCrossBandPromoteAndDedupe() {
    let previous: [State.SessionItem] = [
      .init(id: "w1", status: "working", updatedAt: 100),
      .init(id: "w2", status: "working", updatedAt: 90),
    ]
    // Same-band ticks do not ping-pong; new working entries slot after existing peers by updatedAt DESC, id ASC.
    let tick1 = State.stabilizeOrder(previous: previous, incoming: [
      .init(id: "w2", status: "working", updatedAt: 200),
      .init(id: "w1", status: "working", updatedAt: 150),
      .init(id: "w4", status: "working", updatedAt: 250),
      .init(id: "w3", status: "working", updatedAt: 250),
    ])
    XCTAssertEqual(tick1.map(\.id), ["w1", "w2", "w3", "w4"])

    // Cross-band promotion/demotion + same-ID dedupe (highest priority band wins).
    let tick2 = State.stabilizeOrder(previous: tick1, incoming: [
      .init(id: "w1", status: "completed", updatedAt: 300),
      .init(id: "w2", status: "working", updatedAt: 301),
      .init(id: "w2", status: "attention", updatedAt: 299),
      .init(id: "w3", status: "failed", updatedAt: 302),
      .init(id: "w4", status: "waiting", updatedAt: 303),
      .init(id: "w5", status: "working", updatedAt: 304),
    ], maxCount: 4)
    XCTAssertEqual(tick2.map(\.id), ["w2", "w3", "w5", "w1"])
    XCTAssertEqual(tick2.map(\.status), ["attention", "failed", "working", "completed"])
  }

  func testRelevanceScoreOrderingAndStaleZero() {
    let attention = State(status: "attention", updatedAt: 1)
    let failed = State(status: "failed", updatedAt: 1)
    let working = State(status: "working", updatedAt: 1)
    let completed = State(status: "completed", updatedAt: 1)
    let waiting = State(status: "waiting", updatedAt: 1)
    let ended = State(status: "ended", updatedAt: 1)

    XCTAssertEqual(attention.relevanceScore, 100)
    XCTAssertEqual(failed.relevanceScore, 80)
    XCTAssertEqual(working.relevanceScore, 60)
    XCTAssertEqual(completed.relevanceScore, 20)
    XCTAssertEqual(waiting.relevanceScore, 5)
    XCTAssertEqual(ended.relevanceScore, 0)
    XCTAssertEqual(attention.relevanceScore(stale: true), 0)

    let boardUrgent = State(status: "working", updatedAt: 1,
                            counts: .init(working: 3, attention: 1, failed: 1, completed: 0))
    let boardFailed = State(status: "working", updatedAt: 1,
                            counts: .init(working: 3, attention: 0, failed: 1, completed: 0))
    XCTAssertEqual(boardUrgent.relevanceScore, 100)
    XCTAssertEqual(boardFailed.relevanceScore, 80)
  }

  func testAgentMarkParityAcrossAllSixAgents() {
    let expected: [(String?, String?, String?)] = [
      ("claude", "Cl", "Claude Code"),
      ("Claude-Code", "Cl", "Claude Code"),
      ("codex", "Cx", "Codex"),
      ("codex-cli", "Cx", "Codex"),
      ("agy", "Ag", "Antigravity"),
      ("antigravity", "Ag", "Antigravity"),
      ("dsh", "ds", "dsh"),
      ("dsh-worker", "ds", "dsh"),
      ("pi", "π", "pi"),
      ("π-agent", "π", "pi"),
      ("omp", "om", "omp"),
      ("custom-omp", "om", "omp"),
      ("", nil, nil),
      ("   ", nil, nil),
      (nil, nil, nil),
      ("unknown-agent", nil, nil),
    ]
    for (input, monogram, name) in expected {
      let mark = AgentMark.known(input)
      XCTAssertEqual(mark?.monogram, monogram, "monogram mismatch for \(String(describing: input))")
      XCTAssertEqual(mark?.name, name, "name mismatch for \(String(describing: input))")
    }
  }

  func testStaleIntervalIsTwoHours() {
    XCTAssertEqual(TaskActivityAttributes.staleInterval, 7200)
  }
}
