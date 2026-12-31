import Foundation
import XCTest
@testable import Inventory

private struct ModelFailure: Error {
    var message: String
}

private final class RuleCoverage {
    var a2 = 0
    var a3 = 0
    var a5 = 0
    var a6 = 0
    var a8 = 0
    var b1 = 0
    var b2 = 0
    var b3 = 0
    var b5 = 0
    var c2 = 0
    var c3 = 0
    var c4 = 0
    var c5 = 0
    var c6 = 0
    var herdr = 0

    var missing: [String] {
        [("A2", a2), ("A3", a3), ("A5", a5), ("A6", a6), ("A8", a8), ("B1", b1), ("B2", b2),
         ("B3", b3), ("B5", b5), ("C2", c2), ("C3", c3), ("C4", c4), ("C5", c5), ("C6", c6),
         ("B4/herdr", herdr)].filter { $0.1 == 0 }.map(\.0)
    }

    var report: String {
        "A2=\(a2) A3=\(a3) A5=\(a5) A6=\(a6) A8=\(a8) B1=\(b1) B2=\(b2) B3=\(b3) B5=\(b5) C2=\(c2) C3=\(c3) C4=\(c4) C5=\(c5) C6=\(c6) herdrB4=\(herdr)"
    }
}

private final class NoopHold: NeedsYouHoldCancellation {
    func cancel() {}
}

private final class ModelRun {
    let sequence: AgentSequence
    let machine: AgentStateMachine
    let presenter: NeedsYouPresenter
    let coverage: RuleCoverage?
    var homeVisible = false
    var foregroundId: String?
    var primedSeen = false
    var primedStamps: Set<String> = []
    var announcedStamps: Set<String> = []
    var goneTaps: [String: Date] = [:]

    init(sequence: AgentSequence, coverage: RuleCoverage? = nil) {
        self.sequence = sequence
        self.coverage = coverage
        machine = AgentStateMachine(sequence: sequence)
        presenter = NeedsYouPresenter(
            holdFor: 24 * 3600,
            clock: { Date() },
            scheduler: { _, _ in NoopHold() }
        )
    }

    func play() throws {
        for (index, event) in sequence.events.enumerated() {
            try apply(event, index: index)
        }
        presenter.dispose()
    }

    private func apply(_ event: AgentEvent, index: Int) throws {
        let atLabel = "seed \(sequence.seed) step \(index) (\(describeAgentEvent(event)))"
        let before = snapshot()
        let outcome = machine.apply(event)
        cover(event, before: before, outcome: outcome)
        if case .tap = event, let outcome {
            noteGoneTap(event, outcome)
        }
        switch event {
        case .foreground(let paneKey):
            foregroundId = shownId(paneKey)
        case .homeShown:
            homeVisible = true
            presenter.markAllSeen()
            presenter.hideCapsule()
            try expect(!presenter.watcher.hasUnseen, "\(atLabel) C4: showing Home clears the dot")
            try expect(!presenter.capsuleVisible, "\(atLabel) C3: no capsule on the list")
        case .workspaceShown:
            homeVisible = false
        case .fold:
            presenter.hideCapsule()
        default:
            break
        }
        if let outcome, outcome.opened {
            presenter.markSeen(outcome.conversationId)
        }
        try expectRowsMatch(atLabel)
        try expectRules(atLabel)
        if homeVisible {
            try expect(!presenter.capsuleVisible, "\(atLabel) C3: no capsule while Home is visible")
            return
        }
        try expectCapsule(atLabel)
    }

    private func expect(_ condition: Bool, _ message: String) throws {
        if !condition { throw ModelFailure(message: message) }
    }

    private func snapshot() -> [String: [String: AgentConversation]] {
        var result: [String: [String: AgentConversation]] = [:]
        for host in sequence.hosts {
            var rows: [String: AgentConversation] = [:]
            for row in machine.store.conversationsFor(host.id) { rows[row.id] = row }
            result[host.id] = rows
        }
        return result
    }

    private func cover(_ event: AgentEvent, before: [String: [String: AgentConversation]], outcome: AgentTapOutcome?) {
        guard let coverage else { return }
        switch event {
        case .push(let pane, _, let since):
            let previous = before[pane.hostId]?.values.first { $0.paneKey == pane.paneKey }
            let after = machine.store.conversationsFor(pane.hostId).first { $0.paneKey == pane.paneKey }
            if let previous, let prevSince = previous.since, since < prevSince { coverage.a8 += 1 }
            if let previous, previous.needsYou, let after, !after.needsYou { coverage.b2 += 1 }
            if machine.model.baseGeneratedAt(pane.hostId) != nil && after == nil { coverage.a2 += 1 }
        case .tap(_, _, let result):
            if outcome != nil && result == .gone { coverage.b1 += 1 }
            if outcome != nil && result == .opened { coverage.c4 += 1 }
        case .clock:
            for host in sequence.hosts {
                let after = Set(machine.store.conversationsFor(host.id).map(\.id))
                let lost = (before[host.id]?.keys ?? [:].keys).filter { !after.contains($0) }
                if lost.contains(where: { $0.hasPrefix("p_") }) { coverage.b3 += 1 }
            }
        case .hostRemoved:
            coverage.a6 += 1
        case .foreground:
            if foregroundId != nil { coverage.c3 += 1 }
        default:
            break
        }
        for host in sequence.hosts {
            let view = machine.store.viewFor(host.id)
            if view.notSeenRecently { coverage.a5 += 1 }
            for row in view.conversations where row.id.hasPrefix("p_") {
                if view.source == .live || view.source == .relay { coverage.a3 += 1 }
                if row.titleIsHost { coverage.b5 += 1 }
            }
        }
    }

    private func expectRules(_ at: String) throws {
        let now = machine.model.now
        for host in sequence.hosts {
            let rows = machine.store.conversationsFor(host.id)
            let baseAt = machine.model.baseGeneratedAt(host.id)
            try expect(Set(rows.map(\.id)).count == rows.count, "\(at) A7: duplicate row ids on \(host.id)")
            try expect(Set(rows.map(\.paneKey)).count == rows.count, "\(at) A7: two rows for one pane on \(host.id)")
            for row in rows {
                let atLabel = "\(at) \(host.id)/\(row.id)"
                if row.id.hasPrefix("p_"), let since = row.since {
                    if let baseAt, since < baseAt {
                        throw ModelFailure(message: "\(atLabel) A2: a push older than its base is shown")
                    }
                    if row.needsYou && now.timeIntervalSince(since) >= agentPushNeedsYouTTL {
                        throw ModelFailure(message: "\(atLabel) B3: a needs-you claim older than the TTL is shown")
                    }
                    if let goneAt = goneTaps[row.paneKey], !(since > goneAt) {
                        throw ModelFailure(message: "\(atLabel) B1: shown after a tap proved the pane gone")
                    }
                }
                if row.coarse && !row.isHerdr && row.asksForUser {
                    throw ModelFailure(message: "\(atLabel) B4: a coarse tmux row asks for the user")
                }
                if row.id.hasPrefix("p_") && row.route == nil && !row.titleIsHost {
                    throw ModelFailure(message: "\(atLabel) B5: a push without a route has a conversation title")
                }
            }
        }
        let entries = entries()
        let asked = entries.filter { $0.conversation.asksForUser }.count
        let shown = sequence.hosts.flatMap { machine.store.conversationsFor($0.id) }.filter(\.asksForUser).count
        try expect(asked == shown, "\(at) B6: the list and the store disagree on the count")
    }

    private func expectRowsMatch(_ at: String) throws {
        for host in sequence.hosts {
            var actual: [String: String] = [:]
            for row in machine.store.conversationsFor(host.id) { actual[row.id] = describeRow(row) }
            var expected: [String: String] = [:]
            for row in machine.model.rowsFor(host.id) { expected[row.id] = row.describe }
            try expect(actual == expected, "\(at) rows for \(host.id): actual \(actual) expected \(expected)")
        }
    }

    private func expectCapsule(_ at: String) throws {
        let entries = entries()
        let asking = entries.filter { $0.conversation.asksForUser && $0.id != foregroundId }
        let askingIds = Set(asking.map(\.id))
        let awaiting = Set(asking.map(stamp))
        if entries.contains(where: { $0.conversation.coarse && $0.conversation.asksForUser && $0.id != foregroundId }) {
            coverage?.herdr += 1
        }
        let primed = !primedSeen
        if primed {
            primedSeen = true
            primedStamps.formUnion(awaiting)
            if !awaiting.isEmpty { coverage?.c6 += 1 }
        }
        let expected = awaiting.subtracting(announcedStamps).subtracting(primedStamps)
        let announcement = presenter.observe(entries, foregroundId: foregroundId)
        if primed {
            try expect(announcement == nil, "\(at) C6: primed rows were announced")
        }
        try expect(
            (announcement != nil) == !expected.isEmpty,
            expected.isEmpty ? "\(at) C2: a pair was announced again, or a quiet list announced" : "\(at) C5: a waiting row was not announced"
        )
        if expected.isEmpty && !awaiting.isEmpty { coverage?.c2 += 1 }
        if let announcement {
            let announced = Set(announcement.pending.map(\.id))
            try expect(announced == askingIds, "\(at) C1: an announcement is not a shown needs-you row")
            try expect(!announced.contains(foregroundId ?? ""), "\(at) C3: the foreground conversation was announced")
            announcedStamps.formUnion(announcement.pending.map(stamp))
            if !expected.isEmpty { coverage?.c5 += 1 }
        }
        try expect(
            Set(presenter.watcher.waiting.map(\.id)) == askingIds,
            "\(at) C1/C4: the waiting list and the rows disagree"
        )
        let unseen = Set(presenter.watcher.unseen.map(\.id))
        try expect(unseen.subtracting(askingIds).isEmpty, "\(at) C1/C4: a dot points at a row that is not shown")
        if let foregroundId {
            try expect(!unseen.contains(foregroundId), "\(at) C4: the foreground conversation keeps a dot")
        }
        try expect(presenter.homeDot == (!presenter.capsuleVisible && presenter.watcher.hasUnseen), "\(at) C1: the Home dot is the unseen mark")
    }

    private func entries() -> [AgentEntry] {
        sequence.hosts.flatMap { host in
            let view = machine.store.viewFor(host.id)
            return view.conversations.map {
                AgentEntry(conversation: $0, hostId: host.id, hostName: host.name, asOf: view.asOfFor($0.id))
            }
        }
    }

    private func shownId(_ paneKey: String) -> String? {
        for host in sequence.hosts {
            if let row = machine.store.conversationsFor(host.id).first(where: { $0.paneKey == paneKey }) {
                return row.id
            }
        }
        return nil
    }

    private func stamp(_ entry: AgentEntry) -> String {
        let conversation = entry.conversation
        return "\(conversation.id)|\(Int((conversation.since?.timeIntervalSince1970 ?? 0) * 1000))"
    }

    private func describeRow(_ row: AgentConversation) -> String {
        ModelRow(
            id: row.id, paneKey: row.paneKey, state: row.state, source: row.stateSource,
            mux: row.mux, since: row.since ?? Date(timeIntervalSince1970: 0),
            title: row.title, titleIsHost: row.titleIsHost
        ).describe
    }

    private func noteGoneTap(_ event: AgentEvent, _ outcome: AgentTapOutcome) {
        if case .tap(_, let paneKey, let result) = event, result == .gone {
            goneTaps[paneKey] = machine.model.now
        }
    }
}

final class AgentStateModelTests: XCTestCase {
    private let sequences = 2000
    private let eventsPerSequence = 30

    func testSeededSequencesAgreeWithReferenceModel() {
        let coverage = RuleCoverage()
        var failureReport: String?
        for seed in 0..<sequences {
            let sequence = generateAgentSequence(seed, length: eventsPerSequence)
            if failureReport == nil {
                if let failure = failureOf(sequence, coverage) {
                    let shrunk = shrink(sequence)
                    failureReport = "\(shrunk.describe())\n\(failureOf(shrunk) ?? failure)"
                }
            }
        }
        XCTAssertNil(failureReport, failureReport ?? "")
        XCTAssertTrue(coverage.missing.isEmpty, "\(coverage.report) missing \(coverage.missing)")
    }

    func testGeneratedSequencePureFunctionOfSeed() {
        let a = generateAgentSequence(7, length: eventsPerSequence)
        let b = generateAgentSequence(7, length: eventsPerSequence)
        let c = generateAgentSequence(8, length: eventsPerSequence)
        XCTAssertEqual(a.describe(), b.describe())
        XCTAssertNotEqual(a.describe(), c.describe())
    }

    private func failureOf(_ sequence: AgentSequence, _ coverage: RuleCoverage? = nil) -> String? {
        do {
            try ModelRun(sequence: sequence, coverage: coverage).play()
            return nil
        } catch let error as ModelFailure {
            return error.message
        } catch {
            return "\(error)"
        }
    }

    private func shrink(_ sequence: AgentSequence) -> AgentSequence {
        var best = sequence
        for length in 1..<best.events.count {
            let prefix = AgentSequence(
                seed: best.seed, startAt: best.startAt, hosts: best.hosts,
                panes: best.panes, events: Array(best.events.prefix(length)))
            if failureOf(prefix) != nil {
                best = prefix
                break
            }
        }
        var changed = true
        while changed && best.events.count > 1 {
            changed = false
            for index in best.events.indices {
                var events = best.events
                events.remove(at: index)
                let candidate = AgentSequence(
                    seed: best.seed, startAt: best.startAt, hosts: best.hosts,
                    panes: best.panes, events: events)
                if failureOf(candidate) != nil {
                    best = candidate
                    changed = true
                    break
                }
            }
        }
        return best
    }
}
