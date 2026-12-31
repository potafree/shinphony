import CryptoKit
import Foundation
import XCTest
@testable import Inventory

final class PipelineFixturesTests: XCTestCase {
    private var pipelineDir: URL {
        FixturePaths.repoRoot.appendingPathComponent("fixtures/pipeline")
    }

    private func sha256Hex(_ url: URL) -> String {
        let data = try! Data(contentsOf: url)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func sums(in dir: URL) -> [String: String] {
        var result: [String: String] = [:]
        for url in try! FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        where url.pathExtension == "json" {
            result[url.lastPathComponent] = sha256Hex(url)
        }
        return result
    }

    func testCopyMatchesSHA256SUMS() throws {
        let sumsURL = pipelineDir.appendingPathComponent("SHA256SUMS")
        let lines = try String(contentsOf: sumsURL, encoding: .utf8).split(separator: "\n")
        var listed: [String: String] = [:]
        for line in lines {
            let parts = line.split(separator: " ").map(String.init)
            if parts.count >= 2 { listed[parts[parts.count - 1]] = parts[0] }
        }
        XCTAssertFalse(listed.isEmpty)
        XCTAssertEqual(sums(in: pipelineDir), listed)
    }

    func testCopyMatchesHookTestdataPipeline() throws {
        let candidates = ["ShinphonyHook-agent-routes", "ShinphonyHook", "shinphony-hook"].map {
            FixturePaths.repoRoot
                .deletingLastPathComponent()
                .appendingPathComponent("\($0)/testdata/pipeline")
        }
        guard let hook = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }) else {
            throw XCTSkip("No ShinphonyHook checkout next to this one; the copy is checked against its SHA256SUMS only.")
        }
        XCTAssertEqual(sums(in: pipelineDir), sums(in: hook))
    }

    func testEveryPipelineFixtureParses() throws {
        let fixtures = PipelineFixture.loadAll(directory: pipelineDir)
        XCTAssertEqual(fixtures.count, 108)
        XCTAssertEqual(Set(fixtures.map(\.scenario)).count, fixtures.count)
        for fixture in fixtures {
            XCTAssertFalse(fixture.steps.isEmpty, fixture.scenario)
            for step in fixture.steps {
                for push in step.pushes {
                    XCTAssertFalse(push.eventId.isEmpty, fixture.scenario)
                    XCTAssertFalse(push.session.isEmpty, fixture.scenario)
                }
            }
        }
    }

    func testEveryRouteAcceptedForAnyAgent() throws {
        let fixtures = PipelineFixture.loadAll(directory: pipelineDir)
        var routeAgents: Set<String> = []
        var routed = 0
        var routeless = 0
        for fixture in fixtures {
            for step in fixture.steps {
                for push in step.pushes {
                    if let route = push.route ?? push.liveActivityRoute {
                        routed += 1
                        XCTAssertTrue(route.agentSession != nil, "\(fixture.scenario) route agent must name a session")
                    } else {
                        routeless += 1
                    }
                    routeAgents.insert(fixture.agent)
                }
            }
        }
        XCTAssertGreaterThan(routed, 0)
        XCTAssertGreaterThan(routeless, 0)
        XCTAssertTrue(routeAgents.isSuperset(of: ["agy", "claude", "codex", "dsh"]))
    }

    func testRoutedPushSessionKeyMatchesDetailsSession() throws {
        let fixtures = PipelineFixture.loadAll(directory: pipelineDir)
        var checked = 0
        for fixture in fixtures {
            for step in fixture.steps {
                for push in step.pushes {
                    if let route = push.route ?? push.liveActivityRoute {
                        XCTAssertEqual(route.agentSession, push.session, fixture.scenario)
                        checked += 1
                    }
                }
            }
        }
        XCTAssertGreaterThan(checked, 90)
    }

    func testPushStatesMapFromCategory() throws {
        let fixtures = PipelineFixture.loadAll(directory: pipelineDir)
        var states: Set<AgentState> = []
        for fixture in fixtures {
            for step in fixture.steps {
                for push in step.pushes {
                    XCTAssertNotEqual(push.state, .unknown, fixture.scenario)
                    states.insert(push.state)
                }
            }
        }
        XCTAssertTrue(states.isSuperset(of: [.question, .approval, .working, .done, .failed, .idle]))
    }
}
