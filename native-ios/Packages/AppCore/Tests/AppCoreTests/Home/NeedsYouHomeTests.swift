import AppCore
import Foundation
import Inventory
import XCTest

private final class ManualHoldScheduler {
    private(set) var scheduled: [(interval: TimeInterval, work: () -> Void)] = []
    private(set) var cancelled = 0

    func schedule(_ interval: TimeInterval, _ work: @escaping () -> Void) -> any NeedsYouHoldCancellation {
        scheduled.append((interval, work))
        return Handle { [weak self] in self?.cancelled += 1 }
    }

    func fireLast() {
        scheduled.last?.work()
    }

    private final class Handle: NeedsYouHoldCancellation {
        private let onCancel: () -> Void
        init(onCancel: @escaping () -> Void) { self.onCancel = onCancel }
        func cancel() { onCancel() }
    }
}

final class NeedsYouHomeTests: XCTestCase {
    private func atMinutesAgo(_ minutes: Int) -> Date {
        Date(timeIntervalSince1970: 1763299200).addingTimeInterval(TimeInterval(-minutes * 60))
    }

    private func row(
        _ id: String,
        state: AgentState = .question,
        source: AgentStateSource = .hook,
        sinceAgoMinutes: Int = 0,
        agent: String? = "claude",
        title: String = "fix tap routing",
        message: String? = "Which branch?",
        mux: String = "hc"
    ) -> AgentConversation {
        AgentConversation(
            id: id, title: title, mux: mux, agent: agent, state: state,
            stateSource: source, since: atMinutesAgo(sinceAgoMinutes), message: message
        )
    }

    private func entry(_ conversation: AgentConversation, host: String = "h1") -> AgentEntry {
        AgentEntry(conversation: conversation, hostId: host, hostName: host == "h1" ? "Production" : "Home Lab")
    }

    func testConversationEnteringQuestionIsAnnouncedOnce() {
        let watcher = NeedsYouWatcher()
        XCTAssertNil(watcher.observe([entry(row("c_old", sinceAgoMinutes: 60))]))
        XCTAssertTrue(watcher.primed)
        XCTAssertFalse(watcher.hasUnseen)

        let next = row("c_new")
        let finished = row("c_old", state: .done, sinceAgoMinutes: 59)
        let announcement = watcher.observe([entry(finished), entry(next)])
        XCTAssertNotNil(announcement)
        XCTAssertEqual(announcement?.headline, "Claude needs you")
        XCTAssertEqual(announcement?.message, "Which branch?")
        XCTAssertEqual(announcement?.spoken, "Claude needs you: Which branch?")
        XCTAssertEqual(announcement?.opensList, false)
        XCTAssertTrue(watcher.hasUnseen)

        XCTAssertNil(watcher.observe([entry(finished), entry(next)]))

        let again = watcher.observe([entry(next), entry(row("c_new", sinceAgoMinutes: -1))])
        XCTAssertNotNil(again)
        XCTAssertEqual(again?.newest.id, "c_new")
    }

    func testHerdrBlockedAsksTooAndTmuxActivityNever() {
        let watcher = NeedsYouWatcher()
        watcher.observe([])
        let blocked = watcher.observe([entry(row("c_herdr", source: .mux))])
        XCTAssertNotNil(blocked)
        XCTAssertEqual(blocked?.newest.id, "c_herdr")
        XCTAssertTrue(watcher.hasUnseen)
        XCTAssertEqual(watcher.waiting.map(\.id), ["c_herdr"])

        XCTAssertNil(watcher.observe([
            entry(row("c_herdr", source: .mux)),
            entry(row("c_tmux", source: .mux, sinceAgoMinutes: -1, mux: "tmux")),
        ]))
        XCTAssertEqual(watcher.waiting.map(\.id), ["c_herdr"])
    }

    func testApprovalCountsWorkAndStatelessNeverAsk() {
        let watcher = NeedsYouWatcher()
        watcher.observe([])
        let approval = watcher.observe([entry(row("c_approval", state: .approval))])
        XCTAssertNotNil(approval)
        XCTAssertEqual(approval?.headline, "Claude needs you")

        XCTAssertNil(watcher.observe([
            entry(row("c_approval", state: .approval)),
            entry(row("c_coarse", state: .working, source: .mux)),
        ]))
        XCTAssertEqual(watcher.waiting.map(\.id), ["c_approval"])

        XCTAssertNil(watcher.observe([
            entry(row("c_approval", state: .approval)),
            entry(row("c_none", source: .none)),
        ]))
    }

    func testForegroundConversationNeverAnnounces() {
        let watcher = NeedsYouWatcher()
        watcher.observe([])
        let conversation = row("c_fg")
        XCTAssertNil(watcher.observe([entry(conversation)], foregroundId: "c_fg"))
        XCTAssertFalse(watcher.hasUnseen)
        XCTAssertNotNil(watcher.observe([entry(conversation)]))
    }

    func testRowAlreadyWaitingCountsTowardTotal() {
        let watcher = NeedsYouWatcher()
        watcher.observe([entry(row("c_old", sinceAgoMinutes: 30))])
        let announcement = watcher.observe([
            entry(row("c_old", sinceAgoMinutes: 30)),
            entry(row("c_new")),
        ])
        XCTAssertEqual(announcement?.headline, "2 agents need you")
        XCTAssertEqual(announcement?.newest.id, "c_new")
    }

    func testTwoWaitingSayCountAndOpenList() {
        let watcher = NeedsYouWatcher()
        watcher.observe([])
        let announcement = watcher.observe([
            entry(row("c_a", sinceAgoMinutes: 2)),
            entry(row("c_b", agent: "pi"), host: "h2"),
        ])
        XCTAssertNotNil(announcement)
        XCTAssertEqual(announcement?.pending.count, 2)
        XCTAssertEqual(announcement?.headline, "2 agents need you")
        XCTAssertEqual(announcement?.opensList, true)
        XCTAssertEqual(announcement?.newest.id, "c_b")
        XCTAssertTrue(announcement?.spoken.hasPrefix("2 agents need you") ?? false)
    }

    func testAgentWordIsShortNameAndUnknownStillReads() {
        XCTAssertEqual(needsYouAgentWord("claude"), "Claude")
        XCTAssertEqual(needsYouAgentWord("claude-code"), "Claude")
        XCTAssertEqual(needsYouAgentWord("codex"), "Codex")
        XCTAssertEqual(needsYouAgentWord("agy"), "Antigravity")
        XCTAssertEqual(needsYouAgentWord("pi"), "pi")
        XCTAssertEqual(needsYouAgentWord("dsh"), "dsh")
        XCTAssertEqual(needsYouAgentWord("omp"), "omp")
        XCTAssertEqual(needsYouAgentWord(nil), "An agent")
        XCTAssertEqual(needsYouAgentWord("something-new"), "An agent")
    }

    func testUnseenClearsPerConversationAndWhenListLookedAt() {
        let watcher = NeedsYouWatcher()
        watcher.observe([])
        watcher.observe([entry(row("c_a", sinceAgoMinutes: 1))])
        watcher.observe([
            entry(row("c_a", sinceAgoMinutes: 1)),
            entry(row("c_b")),
        ])
        XCTAssertEqual(watcher.unseen.map(\.id), ["c_b", "c_a"])

        XCTAssertTrue(watcher.markSeen("c_a"))
        XCTAssertEqual(watcher.unseen.map(\.id), ["c_b"])
        XCTAssertFalse(watcher.markSeen("c_a"))

        XCTAssertTrue(watcher.markAllSeen())
        XCTAssertFalse(watcher.hasUnseen)
        XCTAssertFalse(watcher.markAllSeen())
    }

    func testConversationThatStopsAskingDropsUnseenDot() {
        let watcher = NeedsYouWatcher()
        watcher.observe([])
        watcher.observe([entry(row("c_a"))])
        XCTAssertTrue(watcher.hasUnseen)
        watcher.observe([entry(row("c_a", state: .working))])
        XCTAssertFalse(watcher.hasUnseen)
        XCTAssertTrue(watcher.waiting.isEmpty)
        XCTAssertNotNil(watcher.observe([entry(row("c_a", sinceAgoMinutes: -2))]))
    }

    func testPresenterHoldsFourSecondsThenFoldsAwayAndLeavesHomeDot() {
        let scheduler = ManualHoldScheduler()
        let presenter = NeedsYouPresenter(watcher: NeedsYouWatcher(), scheduler: scheduler.schedule)
        presenter.observe([])
        let announcement = presenter.observe([entry(row("c_a"))])
        XCTAssertNotNil(announcement)
        XCTAssertTrue(presenter.capsuleVisible)
        XCTAssertFalse(presenter.homeDot)
        XCTAssertEqual(scheduler.scheduled.last?.interval, 4)

        scheduler.fireLast()
        XCTAssertFalse(presenter.capsuleVisible)
        XCTAssertTrue(presenter.homeDot)

        presenter.markSeen("c_a")
        XCTAssertFalse(presenter.homeDot)
        presenter.dispose()
    }

    func testPresenterHardCollapseKeepsDotUntilUserLooks() {
        let scheduler = ManualHoldScheduler()
        let presenter = NeedsYouPresenter(watcher: NeedsYouWatcher(), scheduler: scheduler.schedule)
        presenter.observe([])
        presenter.observe([entry(row("c_a"))])
        presenter.hideCapsule()
        XCTAssertFalse(presenter.capsuleVisible)
        XCTAssertTrue(presenter.homeDot)
        presenter.markAllSeen()
        XCTAssertFalse(presenter.homeDot)
        presenter.dispose()
    }

    func testPresenterDebugTriggerShowsFixtureThatOpensNothing() {
        let scheduler = ManualHoldScheduler()
        let presenter = NeedsYouPresenter(watcher: NeedsYouWatcher(), scheduler: scheduler.schedule)
        presenter.announceDebug()
        XCTAssertTrue(presenter.capsuleVisible)
        let announcement = presenter.announcement
        XCTAssertNotNil(announcement)
        XCTAssertEqual(announcement?.debug, true)
        XCTAssertEqual(announcement?.headline, "Claude needs you")
        XCTAssertFalse(announcement?.message?.isEmpty ?? true)
        XCTAssertEqual(announcement?.opensList, false)
        presenter.dispose()
    }
}
