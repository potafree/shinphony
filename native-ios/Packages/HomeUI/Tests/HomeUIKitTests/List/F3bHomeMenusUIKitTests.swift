import Foundation
#if canImport(UIKit)
import HostRender
import Inventory
import ShinDesign
import ShinModels
import UIKit
import XCTest
@testable import HomeUI

/// Wave F3b (#753, A3): a search with no match says so; list rows offer Close (and Pin where pinning means
/// something) only for sessions that are open; a computer's header has its own menu.
@MainActor
final class F3bHomeMenusUIKitTests: XCTestCase {
    private func home(search: String? = nil) -> HomeListViewController {
        let conv = HomeTestSupport.treeConversation("t1", title: "Fix login redirect")
        let machine = HomeTestSupport.treeMachine("s1", "Mac mini", groups: [
            TreeGroup(id: "g1", label: "shinphony", kind: .hcSpace, conversations: [conv]),
        ])
        let vc = HomeListViewController(theme: .appDark)
        var input = HomeTestSupport.input(tree: ConversationTree(machines: [machine]))
        input.expandedMachines = ["s1"]
        vc.apply(input)
        _ = HostRender.host(vc, size: CGSize(width: 393, height: 852), theme: .dark)
        if let search { vc.search(search) }
        vc.collectionView.layoutIfNeeded()
        return vc
    }

    private func index(_ vc: HomeListViewController, where match: (HomeListItem) -> Bool) throws -> IndexPath {
        let item = try XCTUnwrap(vc.snapshot.allItems.first(where: match))
        return try XCTUnwrap(vc.indexPath(ofItemId: item.id))
    }

    func testSearchWithNoMatchSaysNoResultsInsteadOfAddComputer() throws {
        let vc = home(search: "zzz")
        var added = 0
        vc.onAddComputer = { added += 1 }
        let items = vc.snapshot.allItems
        XCTAssertFalse(items.contains { $0.kind == .emptyHome }, "\(items.map(\.title))")
        XCTAssertEqual(items.map(\.title), ["No results for “zzz”"])
        XCTAssertEqual(items.first?.kind, .listNote)
        let path = try XCTUnwrap(vc.indexPath(ofItemId: try XCTUnwrap(items.first).id))
        vc.collectionView(vc.collectionView, didSelectItemAt: path)
        XCTAssertEqual(added, 0)

        vc.search("")
        XCTAssertTrue(vc.snapshot.allItems.contains { $0.kind == .computerHeader })
    }

    func testAnEmptyHomeWithoutASearchStillOffersAddComputer() {
        let vc = HomeListViewController(theme: .appDark)
        vc.apply(HomeTestSupport.input(tree: ConversationTree(machines: [])))
        XCTAssertEqual(vc.snapshot.allItems.map(\.kind), [.emptyHome])
    }

    func testAnOpenSessionRowOffersCloseAndPinWithItsState() throws {
        let vc = home()
        var asked: [String] = []
        var pinned = false
        vc.openSessionState = { id in
            asked.append(id)
            return HomeOpenSessionState(keptInBackground: pinned)
        }
        var pins: [String] = []
        var closes: [String] = []
        vc.onSetBackgroundKeepAlive = { id, _ in pins.append(id) }
        vc.onClose = { closes.append($0) }
        let path = try index(vc) { $0.tree?.id == "t1" }
        var actions = vc.contextMenuActions(indexPath: path)
        XCTAssertEqual(actions.map(\.title), ["Open", "Rename", "Copy address", "Keep in background", "Close"])
        XCTAssertEqual(asked.last, "t1")
        XCTAssertTrue(try XCTUnwrap(actions.last).attributes.contains(.destructive))
        XCTAssertEqual(actions[3].state, .off)

        pinned = true
        actions = vc.contextMenuActions(indexPath: path)
        XCTAssertEqual(actions[3].title, "Keep in background")
        XCTAssertEqual(actions[3].state, .on, "a kept session shows the checkmark")

        let swipe = try XCTUnwrap(vc.trailingSwipeActions(indexPath: path))
        XCTAssertEqual(swipe.actions.map(\.title), ["Close"], "the swipe closes; keeping is a menu choice with a checkmark")
        XCTAssertEqual(swipe.actions.last?.style, .destructive)
        vc.performSetBackgroundKeepAlive("t1", desired: true)
        vc.performClose("t1")
        XCTAssertEqual(pins, ["t1"])
        XCTAssertEqual(closes, ["t1"])
    }

    func testPinIsNotOfferedWhenPinningDoesNothing() throws {
        let vc = home()
        vc.openSessionState = { _ in HomeOpenSessionState(keptInBackground: nil) }
        let path = try index(vc) { $0.tree?.id == "t1" }
        XCTAssertEqual(vc.contextMenuActions(indexPath: path).map(\.title), ["Open", "Rename", "Copy address", "Close"])
        XCTAssertEqual(vc.trailingSwipeActions(indexPath: path)?.actions.map(\.title), ["Close"])
    }

    func testARowThatIsNotOpenHasNothingToCloseOrPin() throws {
        let vc = home()
        vc.openSessionState = { _ in nil }
        let path = try index(vc) { $0.tree?.id == "t1" }
        XCTAssertEqual(vc.contextMenuActions(indexPath: path).map(\.title), ["Open", "Rename", "Copy address"])
        XCTAssertNil(vc.trailingSwipeActions(indexPath: path))
    }

    func testAComputerHeaderHasItsOwnMenu() throws {
        let vc = home()
        var calls: [String] = []
        vc.onComputerAction = { id, action in calls.append("\(id):\(action)") }
        let path = try index(vc) { $0.kind == .computerHeader }
        XCTAssertNotNil(vc.contextMenuConfiguration(indexPath: path))
        let actions = vc.contextMenuActions(indexPath: path)
        // #884: Host Monitor is promoted to #2, right below New session.
        XCTAssertEqual(actions.map(\.title), ["New session", "Host Monitor", "Edit", "Copy address", "Delete"])
        XCTAssertEqual(actions.map { $0.attributes.contains(.destructive) }, [false, false, false, false, true])
        XCTAssertEqual(HomeComputerAction.allCases.map(\.title),
                       ["New session", "Host Monitor", "Edit", "Copy address", "Delete"])
        for action in HomeComputerAction.allCases { vc.performComputerAction(action, machineId: "s1") }
        XCTAssertEqual(calls, ["s1:newSession", "s1:hostMonitor", "s1:edit", "s1:copyAddress", "s1:delete"])
    }

    func testAComputerHeaderHasNoMenuWhenNobodyListens() throws {
        let vc = home()
        let path = try index(vc) { $0.kind == .computerHeader }
        XCTAssertNil(vc.contextMenuConfiguration(indexPath: path))
    }
}
#endif
