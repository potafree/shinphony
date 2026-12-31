import Foundation
import Inventory
import XCTest
@testable import AppWiring

/// Port of flutter_test/pipeline_invariants_test.dart: the Hook's pipeline fixtures through the app's own tap path
/// and Agents store (`ReplayPhone`), D11, D12, B7 and B10.
final class PipelineReplayTests: XCTestCase {
    static let sequences = 1500
    static let floor = 200

    static let hook = ReplayScenario.loadAll()
    /// The Hook's fixtures, plus each one that has a route-less push as the fixed Hook sends it (`+routed`).
    static let scenarios: [String: ReplayScenario] = {
        var all = hook
        for scenario in hook.values where scenario.steps.contains(where: { $0.pushes.contains { $0.route == nil } }) {
            let routed = scenario.routed()
            all[routed.name] = routed
        }
        return all
    }()

    private func expectPasses(_ sequence: PSequence, file: StaticString = #filePath, line: UInt = #line) async {
        let violations = await PipelineRun(sequence, Self.scenarios).play()
        XCTAssertEqual(violations, [], "\(sequence)", file: file, line: line)
    }

    func testTheFixturesAreHere() {
        XCTAssertEqual(Self.hook.count, 108, "fixtures/pipeline (and SHA256SUMS)")
        XCTAssertNotNil(Self.scenarios["needs-you-then-done"])
        XCTAssertNotNil(Self.scenarios["claude-question-in-subfolder"])
    }

    // Dart: 'needs-you-then-done: a read after the Done clears the Needs you ' (pipeline_invariants_test.dart:96),
    // with the other named cases of the group (:60, :70, :82), private and plaintext, Hook and +routed.
    func testNeedsYouThenDoneAReadAfterTheDoneClearsTheNeedsYou() async {
        for sealed in [true, false] {
            for suffix in ["", "+routed"] {
                guard let needs = Self.scenarios["needs-you-then-done\(suffix)"],
                      let subfolder = Self.scenarios["claude-question-in-subfolder\(suffix)"] else { continue }
                var live = namedPipelineSequence(subfolder, sealed: sealed) { _, _ in [.advance(2)] }
                live.steps.append(.tapLiveActivity)
                await expectPasses(live)
                var banner = namedPipelineSequence(subfolder, sealed: sealed) { _, _ in [.advance(2)] }
                banner.steps.append(.tapNotification)
                await expectPasses(banner)
                var doneTap = namedPipelineSequence(needs, sealed: sealed) { _, step in
                    [.advance(2)] + (step.pushes.contains { $0.category == "question" } ? [.tapNotification] : [])
                }
                doneTap.steps += [.tapLiveActivity, .advance(5)]
                await expectPasses(doneTap)
                var read = namedPipelineSequence(needs, sealed: sealed) { _, step in
                    [.advance(2)] + (step.pushes.contains { $0.category == "question" } ? [.tapLiveActivity] : [])
                }
                read.steps += [.read, .advance(5)]
                let run = PipelineRun(read, Self.scenarios)
                let violations = await run.play()
                XCTAssertEqual(violations, [], "\(read)")
                XCTAssertTrue(run.finalRows.filter(\.needsYou).isEmpty, "\(read): no Needs you after the read")
            }
        }
    }

    // Dart: 'route-less Live Activity over a read: one row per session ($mode)' (pipeline_invariants_test.dart:119)
    func testRouteLessLiveActivityOverAReadIsOneRowPerSession() async {
        for sealed in [true, false] {
            await expectPasses(PSequence(name: "codex-tmux-root-done", steps: [
                .hook("codex-tmux-root-done", 0), .read, .tapLiveActivity, .advance(2),
            ], sealed: sealed))
        }
    }

    // Dart: 'route-less approval with no Needs you in the base: shown, then the ' (pipeline_invariants_test.dart:134)
    func testRouteLessApprovalWithNoNeedsYouInTheBaseIsShownThenTheReadsRow() async throws {
        let name = "codex-tmux-root-approval"
        let scenario = try XCTUnwrap(Self.scenarios[name])
        let push = try XCTUnwrap(scenario.steps.last?.pushes.last)
        XCTAssertEqual(push.category, "approval_required")
        XCTAssertNil(push.liveActivityRoute)
        for sealed in [true, false] {
            var steps: [PStep] = [.read]
            for index in scenario.steps.indices { steps += [.hook(name, index), .advance(2)] }
            steps += [.tapLiveActivity, .advance(2)]
            let shown = PipelineRun(PSequence(name: name, steps: steps, sealed: sealed), Self.scenarios)
            let before = await shown.play()
            XCTAssertEqual(before, [])
            XCTAssertEqual(shown.finalRows.filter(\.needsYou).map(\.state), [.approval],
                           "the Needs you reaches the list before the next read")
            let after = PipelineRun(PSequence(name: name, steps: steps + [.read, .advance(2)], sealed: sealed), Self.scenarios)
            let violations = await after.play()
            XCTAssertEqual(violations, [])
            XCTAssertEqual(after.finalRows.filter(\.needsYou).map(\.id), ["c_tmux_shinsoku"],
                           "the next read shows the agent's own row, once")
        }
    }

    // Dart: 'an older banner tapped after a newer state does not rewind the row' (pipeline_invariants_test.dart:172)
    func testAnOlderBannerTappedAfterANewerStateDoesNotRewindTheRow() async {
        for sealed in [true, false] {
            await expectPasses(PSequence(name: "needs-you-then-done", steps: [
                .hook("needs-you-then-done", 1), .tapLiveActivity, .hook("needs-you-then-done", 2),
                .hook("needs-you-then-done", 3), .tapLiveActivity, .tapNotification,
            ], sealed: sealed))
        }
    }

    // Dart: 'claude-tmux-subfolder-done-armed: a routeless notification lands in the pane the inventory names'
    // (pipeline_invariants_test.dart:190)
    func testARoutelessNotificationLandsInThePaneTheInventoryNames() async throws {
        let scenario = try XCTUnwrap(Self.scenarios["claude-tmux-subfolder-done-armed"])
        for sealed in [true, false] {
            let coverage = PipelineCoverage()
            var sequence = namedPipelineSequence(scenario, sealed: sealed, before: [.openPane("hc:t2")]) { _, _ in [.advance(2)] }
            sequence.steps += [.read, .tapNotification]
            let violations = await PipelineRun(sequence, Self.scenarios, coverage: coverage).play()
            XCTAssertEqual(violations, [], "\(sequence)")
            XCTAssertEqual(coverage.d12Inventory, 1, "the inventory path ran")
        }
    }

    // Dart: '$_sequences generated sequences over $label keep D11, D12 and B7 ' (pipeline_invariants_test.dart:223)
    func testGeneratedSequencesOverTheHookFixturesKeepD11D12AndB7() async {
        await generated(Self.hook, label: "the Hook fixtures")
    }

    func testGeneratedSequencesOverTheRoutedFixturesKeepD11D12AndB7() async {
        let routed = Self.scenarios.filter { $0.key.hasSuffix("+routed") || Self.scenarios["\($0.key)+routed"] == nil }
        await generated(routed, label: "the routed fixtures")
    }

    /// One seed, traced: REPLAY_SEED=52 [REPLAY_SET=routed] swift test --filter PipelineReplayTests/testOneSeed
    func testOneSeed() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let seed = env["REPLAY_SEED"].flatMap(Int.init) else { throw XCTSkip("REPLAY_SEED not set") }
        let set = env["REPLAY_SET"] == "routed"
            ? Self.scenarios.filter { $0.key.hasSuffix("+routed") || Self.scenarios["\($0.key)+routed"] == nil } : Self.hook
        let run = PipelineRun(generatePipelineSequence(seed, set), set)
        run.trace = true
        let violations = await run.play()
        print(run.sequence)
        print(violations.joined(separator: "\n"))
    }

    private func generated(_ set: [String: ReplayScenario], label: String) async {
        // Each run has its own phone and store: the seeds run in parallel, then the coverage is summed.
        let workers = max(2, ProcessInfo.processInfo.activeProcessorCount)
        let results = await withTaskGroup(of: (PipelineCoverage, Int, [String]).self) { group in
            for worker in 0..<workers {
                group.addTask {
                    let coverage = PipelineCoverage()
                    var failed = 0
                    var failures: [String] = []
                    for seed in stride(from: 1 + worker, through: Self.sequences, by: workers) {
                        let sequence = generatePipelineSequence(seed, set)
                        let violations = await PipelineRun(sequence, set, coverage: coverage).play()
                        if !violations.isEmpty {
                            failed += 1
                            if failures.count < 3 {
                                failures.append("\(sequence)\n  \(violations.prefix(3).joined(separator: "\n  "))")
                            }
                        }
                    }
                    return (coverage, failed, failures)
                }
            }
            var all: [(PipelineCoverage, Int, [String])] = []
            for await result in group { all.append(result) }
            return all
        }
        let coverage = PipelineCoverage()
        for (part, _, _) in results { coverage.add(part) }
        let failed = results.map(\.1).reduce(0, +)
        let failures = Array(results.flatMap(\.2).prefix(3))
        print("NR-99c replay \(label): \(Self.sequences) sequences, \(failed) failed; \(coverage)")
        XCTAssertEqual(failures, [], "\(failed) of \(Self.sequences) failed")
        XCTAssertGreaterThanOrEqual(coverage.d11, Self.floor, "\(coverage)")
        XCTAssertGreaterThanOrEqual(coverage.d12, Self.floor, "\(coverage)")
        XCTAssertGreaterThanOrEqual(coverage.b6, Self.floor, "\(coverage)")
        XCTAssertGreaterThanOrEqual(coverage.b10Removed, 10, "\(coverage)")
        XCTAssertGreaterThan(coverage.d12Inventory, 0, "\(coverage)")
    }
}
