import CryptoKit
import Foundation
import XCTest
@testable import AppWiring

/// Port of flutter_test/replay_test.dart (the named Hook and app bundles) and replay_gen_test.dart (the generated
/// corpora): each bundle on its own clock through the app's parse, plan, decision, execution and Agents store
/// (`ReplayPhone`), then the invariants and the bundle's `expect`.
final class BundleReplayTests: XCTestCase {
    /// Dart test counts per set (replay_test.dart, replay_gen_test.dart), for the report.
    struct Tally: CustomStringConvertible {
        var bundles = 0, runs = 0, failed = 0
        var checked: [String: Int] = [:]
        var skipped: [String: Int] = [:]
        var failures: [String] = []
        mutating func add(_ name: String, _ result: ReplayBundle.Result) {
            runs += 1
            for (key, n) in result.checked { checked[key, default: 0] += n }
            for (key, n) in result.skipped { skipped[key, default: 0] += n }
            if !result.failures.isEmpty {
                failed += 1
                if failures.count < 12 { failures.append("\(name): \(result.failures.prefix(4).joined(separator: "\n    "))") }
            }
        }
        mutating func merge(_ other: Tally) {
            bundles += other.bundles; runs += other.runs; failed += other.failed
            for (k, n) in other.checked { checked[k, default: 0] += n }
            for (k, n) in other.skipped { skipped[k, default: 0] += n }
            failures += other.failures
        }
        var description: String {
            let skip = skipped.keys.sorted().map { key -> String in
                let owner = ReplayBundle.skippedKeys[key] ?? ReplayBundle.skippedTapKeys[String(key.dropFirst(5))]
                return "\(key) \(skipped[key]!) [\(owner?.owner ?? "?"); covered: \(owner?.covered.isEmpty == false ? owner!.covered : "no")]"
            }
            return "bundles \(bundles), runs \(runs), failed \(failed); checked "
                + checked.keys.sorted().map { "\($0) \(checked[$0]!)" }.joined(separator: ", ")
                + "; skipped " + skip.joined(separator: ", ")
        }
    }

    /// Known native divergences from the Dart model, each a STATE-NR-99c follow-up. Asserted exactly: a new failure
    /// fails the test, and so does a known one that starts passing (remove it here).
    static let knownDivergences: [String: String] = [
        "gen-resolved-v1#126 (LA, plaintext)":
            "a plaintext route-less banner: Flutter's dialog auto-picks the one project match (auto_pick hc:t2); "
            + "native lands on Home and the person picks (NR-40 open decision 1), so nothing opens",
        "gen-resolved-0021-session-ended-no-row.json (LA, private)":
            "a session that ended and spoke again in an event the phone never got: no row for it at the end "
            + "(Dart keeps one); the ended filter in AgentInventoryStore.viewFor hides the read's row",
    ]

    /// The failures that are not known divergences; and the known ones that did not show (fixed: remove them).
    static func unexpected(_ tally: Tally) -> (new: [String], fixed: [String]) {
        let new = tally.failures.filter { failure in !knownDivergences.keys.contains { failure.hasPrefix($0 + ":") } }
        let seen = knownDivergences.keys.filter { key in tally.failures.contains { $0.hasPrefix(key + ":") } }
        return (new, seen)
    }

    static func load(_ dir: String) -> [ReplayBundle] {
        ReplayFixtures.files(dir).map { ReplayBundle(ReplayFixtures.json($0), file: $0.lastPathComponent) }
    }

    /// The runs Dart makes of one bundle: its own timeline, or the Live Activity and the banner over both pairings.
    static func variants(_ bundle: ReplayBundle) -> [(live: Bool, sealed: Bool)] {
        if !bundle.appRecords.isEmpty || bundle.isGen { return [(true, bundle.sealed)] }
        return [true, false].flatMap { live in (bundle.sealedOnly ? [true] : [true, false]).map { (live, $0) } }
    }

    static func replay(_ bundles: [ReplayBundle]) async -> Tally {
        let workers = max(2, ProcessInfo.processInfo.activeProcessorCount)
        let parts = await withTaskGroup(of: Tally.self) { group in
            for worker in 0..<workers {
                group.addTask {
                    var tally = Tally()
                    for index in stride(from: worker, to: bundles.count, by: workers) {
                        let bundle = bundles[index]
                        tally.bundles += 1
                        for variant in variants(bundle) {
                            let result = await bundle.play(liveActivity: variant.live, sealed: variant.sealed)
                            tally.add("\(bundle.file) (\(variant.live ? "LA" : "banner"), \(variant.sealed ? "private" : "plaintext"))", result)
                        }
                    }
                    return tally
                }
            }
            var all: [Tally] = []
            for await part in group { all.append(part) }
            return all
        }
        var tally = Tally()
        for part in parts { tally.merge(part) }
        return tally
    }

    // Dart: 'the named bundles are here' (replay_test.dart:19)
    func testTheNamedBundlesAreHere() {
        let names = Set(Self.load("fixtures/replay").map(\.name))
        for name in ["tf172-claude-question-in-subfolder", "relay-refuses-claude-context", "needs-you-then-done"] {
            XCTAssertTrue(names.contains(name), name)
        }
        XCTAssertTrue(Set(Self.load("fixtures/replay/app").map(\.name)).contains("tf176-stale-pairing-host-unknown"))
    }

    // Dart: '$file replays ($label)' (replay_test.dart:51), the Hook's bundles: 26 files, 50 runs.
    func testEveryHookBundleReplays() async {
        let bundles = Self.load("fixtures/replay")
        let tally = await Self.replay(bundles)
        print("NR-99c replay Hook bundles (Dart 26 files, 44 runs): \(tally)")
        XCTAssertEqual(tally.bundles, 26)
        XCTAssertEqual(tally.runs, 44, "18 generated bundles once; 5 four ways; 3 Rex bundles sealed only, two ways")
        XCTAssertEqual(tally.failures, [])
    }

    // Dart: '$file replays ($label)' (replay_test.dart:51), the app's bundles: 9 files, one run each.
    func testEveryAppBundleReplays() async {
        let bundles = Self.load("fixtures/replay/app")
        let tally = await Self.replay(bundles)
        print("NR-99c replay app bundles (Dart 9 files, 9 runs): \(tally)")
        XCTAssertEqual(tally.bundles, 9)
        XCTAssertEqual(tally.runs, 9)
        let (new, known) = Self.unexpected(tally)
        XCTAssertEqual(new, [])
        XCTAssertEqual(known, ["gen-resolved-0021-session-ended-no-row.json (LA, private)"], "a known divergence passed: remove it")
    }

    /// One bundle, traced: REPLAY_BUNDLE='gen-lessons-v1#7' (or a file name in replay/ or replay/app).
    func testOneBundle() async throws {
        guard let wanted = ProcessInfo.processInfo.environment["REPLAY_BUNDLE"] else { throw XCTSkip("REPLAY_BUNDLE not set") }
        var bundle: ReplayBundle?
        if let hash = wanted.firstIndex(of: "#") {
            let corpus = String(wanted[..<hash]), seed = Int(wanted[wanted.index(after: hash)...])
            for line in ReplayFixtures.gzipLines("fixtures/replay/gen/\(corpus).jsonl.gz") {
                let json = try JSONSerialization.jsonObject(with: Data(line.utf8)) as! [String: Any]
                if json["seed"] as? Int == seed { bundle = ReplayBundle(json, file: wanted) }
            }
        } else {
            bundle = (Self.load("fixtures/replay") + Self.load("fixtures/replay/app"))
                .first { $0.file == wanted || $0.name == wanted }
        }
        let found = try XCTUnwrap(bundle)
        for variant in Self.variants(found) {
            let result = await found.play(liveActivity: variant.live, sealed: variant.sealed, trace: true)
            print("== \(variant)\n\(result.run.sequence)\n" + result.failures.joined(separator: "\n"))
            print("final rows: " + result.run.finalRows.map { "\($0.id) \($0.mux):\($0.window ?? "-") \($0.kind ?? "-") \($0.state) s=\($0.agentSession?.prefix(6) ?? "-")" }.joined(separator: "; "))
        }
    }

    // Dart: 'every seed replays green' (replay_gen_test.dart:66), per corpus, with the corpus hash check
    // ('the jsonl is the one the Hook generated'). The three corpora load and replay at the same time.
    func testEverySeedReplaysGreen() async throws {
        let corpora = [("gen-v1", 500), ("gen-lessons-v1", 200), ("gen-resolved-v1", 200)]
        let started = Date()
        let tallies = await withTaskGroup(of: (String, Int, String?, String?, Tally).self) { group in
            for (corpus, count) in corpora {
                group.addTask {
                    let dir = "fixtures/replay/gen"
                    let lines = ReplayFixtures.gzipLines("\(dir)/\(corpus).jsonl.gz")
                    let raw = Data((lines.joined(separator: "\n") + "\n").utf8)
                    let hash = SHA256.hash(data: raw).map { String(format: "%02x", $0) }.joined()
                    let want = (try? String(contentsOf: ReplayFixtures.url("\(dir)/\(corpus).sha256"), encoding: .utf8))?
                        .split(whereSeparator: \.isWhitespace).first.map(String.init)
                    let bundles = await Self.parse(lines, corpus: corpus)
                    return (corpus, count, hash, want, await Self.replay(bundles))
                }
            }
            var out: [(String, Int, String?, String?, Tally)] = []
            for await result in group { out.append(result) }
            return out.sorted { $0.0 < $1.0 }
        }
        var total = Tally()
        for (corpus, count, hash, want, tally) in tallies {
            XCTAssertEqual(hash, want, "\(corpus): the jsonl is the one the Hook generated")
            print("NR-99c replay \(corpus) (Dart \(count) seeds): \(tally)")
            XCTAssertEqual(tally.bundles, count, corpus)
            let (new, known) = Self.unexpected(tally)
            XCTAssertEqual(new, [], "\(tally.failed) of \(count) seeds failed in \(corpus)")
            XCTAssertEqual(known, corpus == "gen-resolved-v1" ? ["gen-resolved-v1#126 (LA, plaintext)"] : [],
                           "a known divergence passed: remove it")
            total.merge(tally)
        }
        print("NR-99c replay gen total (\(String(format: "%.2f", Date().timeIntervalSince(started))) s): \(total)")
    }

    /// The corpus lines as bundles, parsed in parallel.
    static func parse(_ lines: [String], corpus: String) async -> [ReplayBundle] {
        let workers = max(2, ProcessInfo.processInfo.activeProcessorCount)
        let parts = await withTaskGroup(of: [(Int, ReplayBundle)].self) { group in
            for worker in 0..<workers {
                group.addTask {
                    stride(from: worker, to: lines.count, by: workers).map { index in
                        let json = try! JSONSerialization.jsonObject(with: Data(lines[index].utf8)) as! [String: Any]
                        return (index, ReplayBundle(json, file: "\(corpus)#\(json["seed"] ?? "?")"))
                    }
                }
            }
            var all: [(Int, ReplayBundle)] = []
            for await part in group { all += part }
            return all
        }
        return parts.sorted { $0.0 < $1.0 }.map(\.1)
    }
}
