import Foundation
import ShinRouting
import XCTest
@testable import TaskActivityModel

final class TaskActivityHcFormatTests: XCTestCase {
  typealias State = TaskActivityAttributes.ContentState

  func testFormattingPreservesQuestionOrderAndSpeechPrivacy() throws {
    let state = State(status: "attention", category: "question", agent: "codex",
                      title: "<hc from='t7 reviewer'>Which option?</hc>",
                      summary: "1. <hc from='t7 reviewer'>First</hc>\n2. Second",
                      updatedAt: 123, lines: ["ignored live line"])
    let rawOptions = state.questionOptions
    let view = state.presentation(stale: false, accessibilitySize: false)
    XCTAssertEqual(rawOptions, ["<hc from='t7 reviewer'>First</hc>", "Second"])
    XCTAssertEqual(view.questionOptions, ["▸ reviewer (t7): First", "Second"])
    XCTAssertEqual(view.title, "▸ reviewer (t7): Which option?")
    XCTAssertEqual(view.speechText, view.title)
    XCTAssertTrue(view.displayLines.isEmpty)
    let attributes = TaskActivityAttributes(hostId: "test", hostName: "Test")
    for index in view.questionOptions.indices {
      let url = try XCTUnwrap(attributes.url(for: state, answer: index + 1))
      XCTAssertEqual(ActivityLink.parse(url), ActivityLink(hostId: "test", answer: index + 1))
    }
    let stale = state.presentation(stale: true, accessibilitySize: false)
    XCTAssertTrue(stale.questionOptions.isEmpty)
    XCTAssertEqual(stale.speechText, "ignored live line")
    var readOnly = state
    readOnly.agent = "agy"
    XCTAssertFalse(readOnly.presentation(stale: false, accessibilitySize: false).allowsQuickAnswer)
  }

  func testPrivateModePayloadStillDecodes() throws {
    let data = Data(#"{"status":"attention","updatedAt":123,"hostRef":"private-ref","route":{"v":1,"epk":"a","n":"b","ct":"c"}}"#.utf8)
    let state = try JSONDecoder().decode(State.self, from: data)
    XCTAssertNotNil(state.route)
    XCTAssertNil(state.lines)
    let view = state.presentation(stale: false, accessibilitySize: false)
    XCTAssertEqual(view.title, "")
    XCTAssertEqual(view.summary, "")
    XCTAssertTrue(view.displayLines.isEmpty)
    XCTAssertTrue(view.questionOptions.isEmpty)
    XCTAssertEqual(view.speechText, "")
  }

  func testDisplayLinesFormatHcCleanly() {
    let lines = ["<hc from='t7 reviewer'>Done</hc>", "<hc from='t8 worker'>Partial",
                 "<hc from=bad>Raw</hc>", String(repeating: "🙂", count: 150),
                 " plain &amp; line ", "sixth", "seventh", "eighth"]
    let state = State(status: "working", updatedAt: 123, lines: lines)
    let view = state.presentation(stale: false, accessibilitySize: false)
    XCTAssertEqual(view.displayLines, ["▸ reviewer (t7): Done", "▸ worker (t8): Partial",
                                       String(repeating: "🙂", count: 120), "plain &amp; line", "sixth", "seventh"])
    XCTAssertEqual(view.speechText, view.displayLines.joined(separator: ", "))
    XCTAssertEqual(state.presentation(stale: false, accessibilitySize: true).speechText, "")
  }

  func testEmptyFormattedOptionKeepsItsAnswerIndex() {
    let state = State(status: "attention", category: "question", agent: "codex", title: "Question",
                      summary: "1. <hc from=broken>First</hc>\n2. Second", updatedAt: 123)
    let view = state.presentation(stale: false, accessibilitySize: false)
    XCTAssertEqual(view.questionOptions.count, 2)
    XCTAssertEqual(view.questionOptions[1], "Second")
  }
}
