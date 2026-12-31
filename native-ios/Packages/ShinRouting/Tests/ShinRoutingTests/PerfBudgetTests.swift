import Foundation
import Inventory
import ShinModels
import XCTest
@testable import ShinRouting

/// NR-40 done criterion 5: decide() <= 50 us p95 for a snapshot of 200 tabs over 50 servers. A wall-clock budget:
/// runs only under SHINPHONY_PERF_BUDGET=1 without TSan, serially via tool/checks.d/60-perf-budgets.sh (M114).
final class PerfBudgetTests: XCTestCase {
    static func snapshot() -> RoutingSnapshot {
        var tabs: [RouteTab] = []
        for index in 0..<200 {
            let host = "host\(index % 50)"
            let target: RemoteSessionTarget
            switch index % 3 {
            case 0: target = RemoteSessionTarget(manager: .tmux, name: "s\(index)")
            case 1: target = RemoteSessionTarget(manager: .hc, name: "t\(index)", notificationEvent: "e\(index)",
                                                 notificationBinary: TapFixtures.binaryA)
            default: target = RemoteSessionTarget(manager: .tmux, name: "w\(index)", notificationEvent: "e\(index)",
                                                  notificationBinary: TapFixtures.binaryA)
            }
            tabs.append(RouteTab(id: "tab\(index)", hostId: host, target: target, connected: index % 4 != 0))
        }
        return RoutingSnapshot(servers: Set((0..<50).map { "host\($0)" }), tabs: tabs, frontTabId: "tab7")
    }

    func testDecideP95Within50MicrosAt200Tabs50Servers() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["SHINPHONY_PERF_BUDGET"] == "1" && dlsym(UnsafeMutableRawPointer(bitPattern: -2), "__tsan_init") == nil,
                          "wall-clock budget: set SHINPHONY_PERF_BUDGET=1; runs serially via checks.d/60-perf-budgets.sh (M114)")
        let snapshot = Self.snapshot()
        let taps: [(PushTap, TapPlan?)] = [
            (PushTap(hostId: "host49", eventId: "e199", status: "attention",
                     context: AgentRouteContext(session: "x", thread: "e199", route: "e199",
                                                binary: TapFixtures.binaryA, multiplexer: "hc", window: "t199")), nil),
            (PushTap(hostId: "host3", eventId: "e9", status: "attention",
                     context: AgentRouteContext(session: "nope", thread: "e9", route: "e9",
                                                binary: TapFixtures.binaryA, multiplexer: "tmux")), nil),
            (PushTap(hostId: "host7", eventId: "activity", status: "attention", liveActivity: true), nil),
            (PushTap(hostId: "host11", eventId: "e1", status: "attention", hostRef: TapFixtures.hostRef), .list()),
        ]
        var sink = 0
        for _ in 0..<500 { for (tap, plan) in taps { sink &+= decide(tap, plan: plan, in: snapshot).kind.hashValue } }
        var samples: [Double] = []
        samples.reserveCapacity(8000)
        for round in 0..<8000 {
            let (tap, plan) = taps[round % taps.count]
            let start = DispatchTime.now().uptimeNanoseconds
            let destination = decide(tap, plan: plan, in: snapshot)
            let end = DispatchTime.now().uptimeNanoseconds
            sink &+= destination.kind.hashValue
            samples.append(Double(end - start) / 1000)
        }
        samples.sort()
        let p95 = samples[Int(Double(samples.count) * 0.95)]
        let p50 = samples[samples.count / 2]
        print(String(format: "PERF_BUDGET routingDecideP95us=%.2f p50us=%.2f tabs=200 servers=50 sink=%d", p95, p50, sink))
        XCTAssertLessThanOrEqual(p95, 50, "decide() p95 \(p95) us over 200 tabs / 50 servers")
    }
}
