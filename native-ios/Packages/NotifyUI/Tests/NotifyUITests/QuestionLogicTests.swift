import Foundation
import Inventory
import NotifyUI
import ShinRouting
import XCTest

final class QuestionLogicTests: XCTestCase {
    private func details(_ map: [String: Any]) -> [String: Any] { map }

    // Dart: 'question details from the hook become text and options'
    func testQuestionDetailsBecomeTextAndOptions() throws {
        let q = try XCTUnwrap(TaskQuestion.parse(details: details([
            "category": "question",
            "title": "手机上有哪个视频平台的会员？",
            "body": "1. 有会员\n2. 没有会员",
        ])))
        XCTAssertEqual(q.text, "手机上有哪个视频平台的会员？")
        XCTAssertEqual(q.options, ["有会员", "没有会员"])
        XCTAssertFalse(q.multiple)
    }

    // Dart: 'free-text question, several questions, and non-questions'
    func testFreeTextSeveralQuestionsAndNonQuestions() throws {
        let free = try XCTUnwrap(TaskQuestion.parse(details: details([
            "category": "question", "title": "Which mailbox?",
        ])))
        XCTAssertEqual(free.options, [])

        let many = try XCTUnwrap(TaskQuestion.parse(details: details([
            "category": "question", "title": "2 questions",
            "body": "1. Which DB?\n2. Cache?",
        ])))
        XCTAssertTrue(many.multiple)
        XCTAssertEqual(many.options, [])
        XCTAssertEqual(many.body, "1. Which DB?\n2. Cache?")

        XCTAssertNil(TaskQuestion.parse(details: details([
            "category": "task_complete", "title": "x",
        ])))
        // A completed push carries no question, even with question details.
        XCTAssertNil(taskQuestion(fromPushPayload: [
            "version": 1, "hostId": "host", "eventId": "e1", "status": "completed",
            "details": ["category": "question", "title": "Q"],
        ]))
    }

    // Dart: 'options must be numbered from 1; unsafe text is refused'
    func testOptionsMustBeNumberedFrom1AndUnsafeTextRefused() throws {
        let fromTwo = try XCTUnwrap(TaskQuestion.parse(details: details([
            "category": "question", "title": "Q", "body": "2. B\n3. C",
        ])))
        XCTAssertEqual(fromTwo.options, [])

        let stops = try XCTUnwrap(TaskQuestion.parse(details: details([
            "category": "question", "title": "Q", "body": "1. A\nnot an option\n2. B",
        ])))
        XCTAssertEqual(stops.options, ["A"])

        XCTAssertNil(TaskQuestion.parse(details: details([
            "category": "question", "title": "Q\u{202E}",
        ])))
        let unsafeOption = try XCTUnwrap(TaskQuestion.parse(details: details([
            "category": "question", "title": "Q", "body": "1. A\u{0007}",
        ])))
        XCTAssertEqual(unsafeOption.options, [])
    }

    // Dart: 'an option types its digit; free text is pasted, then Enter'
    func testOptionTypesDigitFreeTextPastedThenEnter() {
        var typed: [String] = []
        var pasted: [String] = []
        TaskQuestionAnswer.option(1).typeInto(textInput: { typed.append($0) }, paste: { pasted.append($0) })
        XCTAssertEqual(typed, ["2"])
        XCTAssertEqual(pasted, [])

        typed = []
        pasted = []
        TaskQuestionAnswer.text("3 days").typeInto(textInput: { typed.append($0) }, paste: { pasted.append($0) })
        XCTAssertEqual(pasted, ["3 days"], "a leading digit must not pick option 3")
        XCTAssertEqual(typed, ["\r"])
    }

    // Dart: 'an option tapped on the Live Activity is kept only when it exists'
    func testLiveActivityAnswerKeptOnlyWhenItExists() throws {
        func payload(_ answer: Any?, body: String = "1. A\n2. B") -> [String: Any] {
            [
                "version": 1, "hostId": "host", "eventId": "e1", "status": "attention",
                "source": "liveActivity", "answer": answer as Any,
                "details": ["category": "question", "title": "A or B?", "body": body],
            ]
        }
        XCTAssertEqual(liveActivityAnswer(fromPushPayload: payload(2)), 2)
        XCTAssertNil(liveActivityAnswer(fromPushPayload: payload(3)))
        XCTAssertNil(liveActivityAnswer(fromPushPayload: payload(0)))
        XCTAssertNil(liveActivityAnswer(fromPushPayload: payload("2")))
        XCTAssertNil(liveActivityAnswer(fromPushPayload: payload(1, body: "")), "free-text question")
    }

    // Dart (task_question_link): 'only a tap on the agent's own pane can answer'
    func testOnlyTapOnAgentsOwnPaneCanAnswer() {
        let context = AgentRouteContext(
            title: "t", session: "work", thread: "e", route: "e", binary: "")
        XCTAssertTrue(tapLandsOnAgentPane(.attach(AttachSpec(hostId: "h", route: context))))
        XCTAssertTrue(tapLandsOnAgentPane(.reuseTab(hostId: "h", tabId: "a", reason: .decideFrontRoute)),
                      "TF 179: front_route is the agent's pane")
        XCTAssertTrue(tapLandsOnAgentPane(.reuseTab(hostId: "h", tabId: "a", reason: .decideFrontPane)))
        XCTAssertFalse(tapLandsOnAgentPane(.reuseTab(hostId: "h", tabId: "a", reason: .decideFrontLive)))
        XCTAssertFalse(tapLandsOnAgentPane(.serverList(ServerListSpec(hostId: "h"))))
        XCTAssertFalse(tapLandsOnAgentPane(.home(.noRoute)))
    }

    // Dart (task_question sheet): the availability rule has one place.
    func testDecideQuestionAvailabilityTable() {
        XCTAssertEqual(decideQuestionAvailability(onPane: false, connected: true, connecting: true, needsUnlock: true), .elsewhere)
        XCTAssertEqual(decideQuestionAvailability(onPane: true, connected: true, connecting: true, needsUnlock: true), .answerable)
        XCTAssertEqual(decideQuestionAvailability(onPane: true, connected: false, connecting: true, needsUnlock: true), .connecting)
        XCTAssertEqual(decideQuestionAvailability(onPane: true, connected: false, connecting: false, needsUnlock: true), .unlock)
        XCTAssertEqual(decideQuestionAvailability(onPane: true, connected: false, connecting: false, needsUnlock: false), .reconnect)
    }
    // Dart (agy_task_push, moved NR-64 to NR-67): Antigravity questions
    // decode with their readable options.
    func testAntigravityQuestionsDecodeWithReadableOptions() throws {
        let payload: [String: Any] = [
            "version": 2, "hostId": "home", "eventId": "event", "status": "attention",
            "source": "liveActivity",
            "details": [
                "category": "question", "agent": "agy",
                "title": "Which test environment should I use?",
                "body": "1. Staging\n2. Local", "project": "Shinphony",
            ],
        ]
        let question = try XCTUnwrap(taskQuestion(fromPushPayload: payload))
        XCTAssertEqual(question.text, "Which test environment should I use?")
        XCTAssertEqual(question.options, ["Staging", "Local"])
        let tap = try XCTUnwrap(PushTap.parse(payload))
        XCTAssertTrue(tap.liveActivity)
        XCTAssertEqual(tap.project, "Shinphony")
        XCTAssertNil(tap.context, "no exact terminal route: the host workspace is the fallback")
    }

    // Dart (agy_task_push): an answer attributed to Antigravity is not acted on.
    func testAntigravityAnswerIsNotActedOn() throws {
        let payload: [String: Any] = [
            "version": 2, "hostId": "home", "eventId": "event", "status": "attention",
            "source": "liveActivity", "answer": 2,
            "details": [
                "category": "question", "agent": "agy",
                "title": "Which test environment should I use?",
                "body": "1. Staging\n2. Local", "project": "Shinphony",
            ],
        ]
        XCTAssertNotNil(taskQuestion(fromPushPayload: payload), "the question stays readable")
        XCTAssertNil(liveActivityAnswer(fromPushPayload: payload))
    }

    // Dart (agy_task_push): Codex keeps its quick answer and validated context.
    func testCodexKeepsQuickAnswerAndValidatedContext() throws {
        let payload: [String: Any] = [
            "version": 2, "hostId": "home", "eventId": "event", "status": "attention",
            "source": "liveActivity", "answer": 2,
            "context": [
                "version": 1, "agent": "codex", "multiplexer": "tmux", "thread": "thread-1",
                "route": "event", "binary": String(repeating: "a", count: 64),
                "title": "Fix the build", "session": "pane-1", "preview": "go test ./...",
            ],
            "details": [
                "category": "question", "agent": "codex",
                "title": "Which test environment should I use?",
                "body": "1. Staging\n2. Local", "project": "Shinphony",
            ],
        ]
        XCTAssertEqual(liveActivityAnswer(fromPushPayload: payload), 2)
        let tap = try XCTUnwrap(PushTap.parse(payload))
        XCTAssertEqual(tap.context?.thread, "thread-1")
        XCTAssertEqual(taskQuestion(fromPushPayload: payload)?.options, ["Staging", "Local"])
    }

    // Dart (agy_task_push): Antigravity completion carries no question and no answer.
    func testAntigravityCompletionCarriesNoQuestionAndNoAnswer() throws {
        let payload: [String: Any] = [
            "version": 2, "hostId": "home", "eventId": "event", "status": "completed",
            "source": "liveActivity",
            "details": ["category": "task_complete", "agent": "agy", "project": "Shinphony"],
        ]
        XCTAssertNil(taskQuestion(fromPushPayload: payload))
        XCTAssertNil(liveActivityAnswer(fromPushPayload: payload))
        XCTAssertEqual(try XCTUnwrap(PushTap.parse(payload)).status, "completed")
    }

    // Dart (agy_task_push): a private-mode activity tap carries no text,
    // options or answer.
    func testPrivateModeActivityTapCarriesNoTextOptionsOrAnswer() throws {
        let payload: [String: Any] = [
            "version": 2, "hostId": "home", "eventId": "event", "status": "attention",
            "source": "liveActivity",
        ]
        let tap = try XCTUnwrap(PushTap.parse(payload))
        XCTAssertEqual(tap.eventId, "event")
        XCTAssertNil(tap.project)
        XCTAssertNil(tap.context)
        XCTAssertNil(taskQuestion(fromPushPayload: payload))
        XCTAssertNil(liveActivityAnswer(fromPushPayload: payload))
    }

}
