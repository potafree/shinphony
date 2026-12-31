import Foundation
import Inventory
import XCTest
@testable import ShinNotify

/// Port of flutter_test/delivered_clear_test.dart (B10 pure decision).
final class DeliveredClearTests: XCTestCase {
    static let t0 = Date(timeIntervalSince1970: 1_700_000_000)
    func at(_ seconds: Int) -> Date { Self.t0.addingTimeInterval(TimeInterval(seconds)) }
    var s1: String { agentSessionKey(agent: "claude", thread: "thread-1") }
    var s2: String { agentSessionKey(agent: "codex", thread: "thread-2") }

    func fact(
        _ id: String, _ seconds: Int, host: String = "h1", session: String? = nil, status: String = "attention",
        category: String? = "question", agent: String? = nil, thread: String? = nil
    ) -> [String: Any] {
        var map: [String: Any] = [
            "id": id, "date": Int(at(seconds).timeIntervalSince1970 * 1000),
            "hostId": host, "eventId": "ev-\(id)", "status": status,
        ]
        if let category { map["category"] = category }
        if let session { map["session"] = session }
        if let agent { map["agent"] = agent }
        if let thread { map["thread"] = thread }
        return map
    }

    func notice(
        _ id: String, _ seconds: Int, host: String = "h1", session: String? = nil, status: String = "attention",
        category: String? = "question", agent: String? = nil, thread: String? = nil
    ) -> DeliveredNotice {
        DeliveredNotice.parse(fact(id, seconds, host: host, session: session, status: status, category: category, agent: agent, thread: thread))!
    }

    func row(
        _ session: String?, _ state: AgentState, _ seconds: Int?,
        source: AgentStateSource = .hook, mux: String = "tmux"
    ) -> AgentConversation {
        AgentConversation(
            id: "row-\(session ?? "x")-\(seconds ?? -1)", title: "t", mux: mux, agent: "claude",
            state: state, stateSource: source,
            since: seconds.map { at($0) }, agentSession: session
        )
    }

    func verdicts(_ delivered: [DeliveredNotice], _ news: [SessionNews]) -> [String: DeliveredVerdict] {
        var out: [String: DeliveredVerdict] = [:]
        for (notice, verdict) in planDeliveredClear(delivered: delivered, latest: latestBySession(news)).verdicts {
            out[notice.id] = verdict
        }
        return out
    }

    func testPlaintextV2NamesItsSession() {
        XCTAssertEqual(notice("a", 0, session: s1).session, s1)
    }

    func testOldPrivateNoticeMatchedByOpenedRoute() {
        let parsed = notice("a", 0, category: nil, agent: "claude", thread: "thread-1")
        XCTAssertEqual(parsed.session, s1)
        XCTAssertTrue(parsed.needsYou)
    }

    func testSessionFieldWinsOverRoute() {
        XCTAssertEqual(notice("a", 0, session: s2, agent: "claude", thread: "thread-1").session, s2)
    }

    func testNoSessionNoRouteNoSession() {
        XCTAssertNil(notice("a", 0, category: nil).session)
    }

    func testMalformedEntriesDropped() {
        var badHost = fact("a", 0); badHost["hostId"] = "a b"
        var badStatus = fact("a", 0); badStatus["status"] = "x"
        var badDate = fact("a", 0); badDate["date"] = "now"
        XCTAssertNil(DeliveredNotice.parse(badHost))
        XCTAssertNil(DeliveredNotice.parse(badStatus))
        XCTAssertNil(DeliveredNotice.parse(badDate))
        XCTAssertNil(DeliveredNotice.parse("x"))
        var badSession = fact("a", 0); badSession["session"] = "XYZ"
        XCTAssertNil(DeliveredNotice.parse(badSession)?.session)
    }

    func testNeedsYouFollowsCategoryElseStatus() {
        XCTAssertTrue(pushNeedsYou(category: "approval_required", status: "completed"))
        XCTAssertFalse(pushNeedsYou(category: "task_complete", status: "attention"))
        XCTAssertFalse(pushNeedsYou(category: "error", status: "failed"))
        XCTAssertTrue(pushNeedsYou(category: nil, status: "attention"))
        XCTAssertFalse(pushNeedsYou(category: nil, status: "completed"))
        XCTAssertTrue(pushNeedsYou(category: "something_new", status: "attention"))
    }

    func testNewerWorkingReadClearsQuestion() {
        XCTAssertEqual(
            verdicts([notice("q", 10, session: s1)], newsFromRows(hostId: "h1", rows: [row(s1, .working, 20)])),
            ["q": .cleared]
        )
    }

    func testDoneAndFailedStay() {
        XCTAssertEqual(
            verdicts([
                notice("d", 10, session: s1, status: "completed", category: "task_complete"),
                notice("f", 11, session: s1, status: "failed", category: "error"),
            ], newsFromRows(hostId: "h1", rows: [row(s1, .idle, 30)])),
            ["d": .keptNotNeedsYou, "f": .keptNotNeedsYou]
        )
    }

    func testNeedsYouNewerThanKnownStays() {
        XCTAssertEqual(
            verdicts([notice("q", 30, session: s1)], newsFromRows(hostId: "h1", rows: [row(s1, .done, 20)])),
            ["q": .keptNewer]
        )
    }

    func testSameInstantNotOlderKept() {
        XCTAssertEqual(
            verdicts([notice("q", 20, session: s1)], newsFromRows(hostId: "h1", rows: [row(s1, .done, 20)])),
            ["q": .keptNewer]
        )
    }

    func testAskedAgainWhileItAsksEveryBannerStays() {
        let news = newsFromRows(hostId: "h1", rows: [row(s1, .question, 20)]) + newsFromRows(hostId: "h1", rows: [row(s1, .working, 15)])
        let both = [notice("q1", 10, session: s1), notice("q2", 20, session: s1)]
        XCTAssertEqual(verdicts(both, news), ["q1": .keptStillAsks, "q2": .keptStillAsks])
        let answered = news + newsFromRows(hostId: "h1", rows: [row(s1, .done, 30)])
        XCTAssertEqual(verdicts(both, answered), ["q1": .cleared, "q2": .cleared])
    }

    func testSessionStillAskingKept() {
        XCTAssertEqual(
            verdicts([notice("q", 10, session: s1)], newsFromRows(hostId: "h1", rows: [row(s1, .question, 10)])),
            ["q": .keptStillAsks]
        )
    }

    func testTieAskingCountsAsAsking() {
        let news = newsFromRows(hostId: "h1", rows: [row(s1, .working, 20), row(s1, .approval, 20)])
        XCTAssertEqual(verdicts([notice("q", 10, session: s1)], news), ["q": .keptStillAsks])
    }

    func testTieIsSameMomentWhateverTimeZoneFlag() {
        let local = SessionNews(hostId: "h1", session: s1, at: at(20), needsYou: false)
        let utc = SessionNews(hostId: "h1", session: s1, at: at(20), needsYou: true)
        XCTAssertEqual(verdicts([notice("q", 10, session: s1)], [local, utc]), ["q": .keptStillAsks])
        XCTAssertEqual(verdicts([notice("q", 10, session: s1)], [utc, local]), ["q": .keptStillAsks])
    }

    func testHostAheadAskingNowKeepsBanner() {
        let skew = 300
        let news = newsFromRows(hostId: "h1", rows: [row(s1, .working, skew), row(s1, .question, 60 + skew)])
        XCTAssertEqual(verdicts([notice("q", 60, session: s1)], news), ["q": .keptStillAsks])
    }

    func testHostAheadKnownAnswerClears() {
        let news = newsFromRows(hostId: "h1", rows: [row(s1, .working, 120 + 300)])
        XCTAssertEqual(verdicts([notice("q", 60, session: s1)], news), ["q": .cleared])
    }

    func testHostBehindOlderAnswerKeepsBanner() {
        let news = newsFromRows(hostId: "h1", rows: [row(s1, .working, 120 - 300)])
        XCTAssertEqual(verdicts([notice("q", 60, session: s1)], news), ["q": .keptNewer])
    }

    func testHostBehindAskingAgainKeepsEveryBanner() {
        let news = newsFromRows(hostId: "h1", rows: [row(s1, .working, 120 - 300), row(s1, .question, 180 - 300)])
        XCTAssertEqual(
            verdicts([notice("q1", 60, session: s1), notice("q2", 180, session: s1)], news),
            ["q1": .keptStillAsks, "q2": .keptStillAsks]
        )
    }

    func testNothingKnownKept() {
        XCTAssertEqual(
            verdicts([notice("q", 10, session: s1)], newsFromRows(hostId: "h1", rows: [row(s2, .done, 99)])),
            ["q": .keptUnknown]
        )
    }

    func testNoticeWithoutSessionNeverMatched() {
        XCTAssertEqual(
            verdicts([notice("q", 10, category: nil)], newsFromRows(hostId: "h1", rows: [row(s1, .done, 99)])),
            ["q": .keptNoSession]
        )
    }

    func testHostIsPartOfKey() {
        XCTAssertEqual(
            verdicts([notice("q", 10, host: "h2", session: s1)], newsFromRows(hostId: "h1", rows: [row(s1, .done, 99)])),
            ["q": .keptUnknown]
        )
    }

    func testCoarseTmuxGuessIsNoFactButHerdrIs() {
        XCTAssertEqual(
            verdicts([notice("q", 10, session: s1)], newsFromRows(hostId: "h1", rows: [row(s1, .idle, 99, source: .mux)])),
            ["q": .keptUnknown]
        )
        XCTAssertEqual(
            verdicts([notice("q", 10, session: s1)], newsFromRows(hostId: "h1", rows: [row(s1, .working, 99, source: .mux, mux: "hc")])),
            ["q": .cleared]
        )
    }

    func testRowWithNoTimeOrKnownStateIsNoFact() {
        let news = newsFromRows(hostId: "h1", rows: [
            row(s1, .done, nil), row(s1, .unknown, 99), row(nil, .done, 99),
        ])
        XCTAssertEqual(verdicts([notice("q", 10, session: s1)], news), ["q": .keptUnknown])
    }

    func testNewerSessionEndedClearsOlderDoesNot() {
        XCTAssertEqual(
            verdicts(
                [notice("q1", 10, session: s1), notice("q2", 40, session: s1)],
                newsFromEnded(hostId: "h1", ended: [s1: at(30)])
            ),
            ["q1": .cleared, "q2": .keptNewer]
        )
    }

    func testRoutedLiveActivityMovedOnClearsBlindIsNoFact() {
        let blind = LiveActivityFact(hostId: "h1", eventId: "ev", status: "completed", category: "task_started", at: at(20))
        let routed = LiveActivityFact(hostId: "h1", eventId: "ev", status: "completed", category: "task_started", at: at(20))
        let noTime = LiveActivityFact(hostId: "h1", eventId: "ev", status: "completed", category: "task_started", at: nil)
        XCTAssertNil(newsFromActivity(blind, session: nil), "blind")
        XCTAssertNil(newsFromActivity(noTime, session: s1), "no time")
        XCTAssertEqual(
            verdicts([notice("q", 10, session: s1)], [newsFromActivity(routed, session: s1)!]),
            ["q": .cleared]
        )
        let asking = LiveActivityFact(hostId: "h1", eventId: "ev", status: "attention", category: "question", at: at(20))
        XCTAssertEqual(
            verdicts([notice("q", 10, session: s1)], [newsFromActivity(asking, session: s1)!]),
            ["q": .keptStillAsks]
        )
    }

    func testNewestFactWinsAcrossSources() {
        let news = newsFromRows(hostId: "h1", rows: [row(s1, .done, 12)]) + newsFromEnded(hostId: "h1", ended: [s1: at(25)])
        let latest = latestBySession(news)
        XCTAssertEqual(latest[SessionRef(hostId: "h1", session: s1)]?.at, at(25))
        XCTAssertEqual(latest[SessionRef(hostId: "h1", session: s1)]?.asks, false)
        XCTAssertEqual(verdicts([notice("q", 20, session: s1)], news), ["q": .cleared])
    }

    func testRemoveListsOnlyClearedInOrder() {
        let plan = planDeliveredClear(
            delivered: [notice("a", 1, session: s1), notice("b", 2, category: nil), notice("c", 3, session: s1)],
            latest: [SessionRef(hostId: "h1", session: s1): SessionLatest(at: at(5), asks: false)]
        )
        XCTAssertEqual(plan.remove.map(\.id), ["a", "c"])
        XCTAssertEqual(plan.count(.keptNoSession), 1)
    }

    func testPureDecisionTable() {
        let rows: [(DeliveredNotice, [SessionNews], DeliveredVerdict)] = [
            (notice("a", 10, session: s1), newsFromRows(hostId: "h1", rows: [row(s1, .working, 20)]), .cleared),
            (notice("b", 10, session: s1), newsFromRows(hostId: "h1", rows: [row(s1, .question, 20)]), .keptStillAsks),
            (notice("c", 10, session: s1), [], .keptUnknown),
            (notice("d", 10, category: nil), newsFromRows(hostId: "h1", rows: [row(s1, .done, 20)]), .keptNoSession),
            (notice("e", 10, session: s1, status: "completed", category: "task_complete"), newsFromRows(hostId: "h1", rows: [row(s1, .idle, 20)]), .keptNotNeedsYou),
            (notice("f", 99, session: s1), newsFromRows(hostId: "h1", rows: [row(s1, .done, 20)]), .keptNewer),
        ]
        for (delivered, news, expected) in rows {
            XCTAssertEqual(verdicts([delivered], news)[delivered.id], expected, delivered.id)
        }
    }
}
