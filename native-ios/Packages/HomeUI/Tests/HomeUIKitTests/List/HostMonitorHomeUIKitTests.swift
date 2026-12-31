import Foundation
#if canImport(UIKit)
import HostRender
import Inventory
import ShinDesign
import ShinModels
import UIKit
import XCTest
@testable import HomeUI

/// #884 PR 2B (duo-ipad-monitor-layout §3.2): Home reaches Host Monitor in one gesture (a leading `Monitor` swipe on a
/// connected computer header) or two taps (the header menu's item #2, right below New session).
@MainActor
final class HostMonitorHomeUIKitTests: XCTestCase {
    private func home(connected: Bool) -> HomeListViewController {
        let conv = HomeTestSupport.treeConversation("t1", title: "Fix login redirect")
        let machine = HomeTestSupport.treeMachine("s1", "Production", groups: [
            TreeGroup(id: "g1", label: "shinphony", kind: .hcSpace, conversations: [conv]),
        ], connected: connected, stateLabel: connected ? "Connected" : "Offline")
        let vc = HomeListViewController(theme: .appDark)
        var input = HomeTestSupport.input(tree: ConversationTree(machines: [machine]))
        input.expandedMachines = ["s1"]
        vc.apply(input)
        _ = HostRender.host(vc, size: CGSize(width: 393, height: 852), theme: .dark)
        vc.collectionView.layoutIfNeeded()
        return vc
    }

    private func index(_ vc: HomeListViewController, where match: (HomeListItem) -> Bool) throws -> IndexPath {
        let item = try XCTUnwrap(vc.snapshot.allItems.first(where: match))
        return try XCTUnwrap(vc.indexPath(ofItemId: item.id))
    }

    func testConnectedComputerHeaderOffersLeadingMonitorSwipeAndHostMonitorAsMenuItemTwo() throws {
        let vc = home(connected: true)
        var calls: [String] = []
        vc.onComputerAction = { id, action in calls.append("\(id):\(action.rawValue)") }
        let header = try index(vc) { $0.kind == .computerHeader }

        // Menu: Host Monitor is #2 with the gauge symbol.
        let actions = vc.contextMenuActions(indexPath: header)
        XCTAssertEqual(actions.prefix(2).map(\.title), ["New session", "Host Monitor"])
        XCTAssertEqual(actions[1].image, UIImage(systemName: "gauge.with.dots.needle.33percent"))
        XCTAssertEqual(HomeComputerAction.hostMonitor.symbol, "gauge.with.dots.needle.33percent")

        // Leading swipe: one `Monitor` action, full swipe allowed, surfaceRaised tint, gauge icon.
        let swipe = try XCTUnwrap(vc.leadingSwipeActions(indexPath: header), "connected header swipes right")
        XCTAssertEqual(swipe.actions.map(\.title), ["Monitor"])
        let monitor = try XCTUnwrap(swipe.actions.first)
        XCTAssertEqual(monitor.style, .normal)
        XCTAssertEqual(monitor.image, UIImage(systemName: "gauge.with.dots.needle.33percent"))
        XCTAssertEqual(monitor.backgroundColor, ShinTheme.appDark.surfaceRaised.uiColor)
        var done: Bool?
        monitor.handler(monitor, UIView()) { done = $0 }
        XCTAssertEqual(done, true)
        XCTAssertEqual(calls, ["s1:hostMonitor"])

        // Session rows keep their trailing Close only: no leading swipe.
        let row = try index(vc) { $0.tree?.id == "t1" }
        XCTAssertNil(vc.leadingSwipeActions(indexPath: row))
    }

    func testNoMonitorSwipeOnAnOfflineHeaderOrWhenNobodyListens() throws {
        let offline = home(connected: false)
        offline.onComputerAction = { _, _ in }
        if let header = offline.snapshot.allItems.first(where: { $0.kind == .computerHeader }),
           let path = offline.indexPath(ofItemId: header.id) {
            XCTAssertNil(offline.leadingSwipeActions(indexPath: path), "offline: no zero-result swipe")
        }
        let quiet = home(connected: true)
        let header = try index(quiet) { $0.kind == .computerHeader }
        XCTAssertNil(quiet.leadingSwipeActions(indexPath: header), "no listener: no swipe")
    }
}
#endif
