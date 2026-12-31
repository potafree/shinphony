import Foundation
#if canImport(UIKit)
import HostRender
import Inventory
import ShinDesign
import ShinModels
import UIKit
import XCTest
@testable import HomeUI

/// Phase 2 (#835) criterion: `Pin to Home` (target-level) and `Keep in background` (tab-level U16) are two
/// independent controls — four distinguishable combinations, zero cross-writes — and a tmux row says
/// "Pin session to Home" with no remote write.
@MainActor
final class HomePinMenuTests: XCTestCase {
    func testHomePinAndKeepAliveAreIndependent() throws {
        let target = RemoteSessionTarget(
            manager: .tmux, name: "team", sessionId: "$1", serverPid: 100, sessionCreated: 1_000)
        let conversation = TreeConversation(
            id: "\(target.identity):w0", title: "team", target: target, isOpen: true)
        let machine = HomeTestSupport.treeMachine("s1", "Mac mini", groups: [
            TreeGroup(id: "tmux:team", label: "team", kind: .tmuxSession, conversations: [conversation]),
        ])
        let vc = HomeListViewController(theme: .appDark)
        let input = HomeTestSupport.input(
            tree: ConversationTree(machines: [machine]), expandedMachines: ["s1"], layout: .list)
        vc.apply(input)
        _ = HostRender.host(vc, size: CGSize(width: 393, height: 852), theme: .dark)
        vc.collectionView.layoutIfNeeded()

        let key = target.homePinKey(serverID: "s1")
        var pinned = false
        var kept = false
        var pinCalls: [(HomePinMenuState, Bool)] = []
        var keepCalls: [(String, Bool)] = []
        vc.homePinState = { _ in
            HomePinMenuState(
                key: key, source: .local, isPinned: pinned, hostName: "Mac mini", title: "team",
                isWindowRow: true, address: target.name)
        }
        vc.openSessionState = { _ in HomeOpenSessionState(keptInBackground: kept) }
        vc.onSetHomePin = { state, desired in pinCalls.append((state, desired)); pinned = desired }
        vc.onSetBackgroundKeepAlive = { id, desired in keepCalls.append((id, desired)); kept = desired }

        let item = try XCTUnwrap(vc.snapshot.allItems.first { $0.tree?.id == conversation.id })
        let path = try XCTUnwrap(vc.indexPath(ofItemId: item.id))

        // All four combinations are drawn differently and the two controls never change each other.
        for pin in [false, true] {
            for background in [false, true] {
                pinned = pin
                kept = background
                let actions = vc.contextMenuActions(indexPath: path)
                let pinAction = try XCTUnwrap(actions.first { $0.title.lowercased().contains("pin") }, "actions: \(actions.map(\.title))")
                let keepAction = try XCTUnwrap(actions.first { $0.title == "Keep in background" })
                XCTAssertEqual(pinAction.title, pin ? "Unpin from Home" : "Pin session to Home")
                XCTAssertEqual(keepAction.state, background ? .on : .off, "keep-alive checkmark")
                XCTAssertEqual(pinAction.image, UIImage(systemName: pin ? "pin.slash" : "pin"))
                XCTAssertEqual(keepAction.image, UIImage(systemName: HomeListViewController.backgroundKeepAliveSymbol))
                XCTAssertNotEqual(pinAction.image, keepAction.image, "the two actions never share a symbol")
                XCTAssertEqual(pinAction.subtitle, "On this device only", "a tmux pin says who stores it")
            }
        }

        pinCalls.removeAll()
        keepCalls.removeAll()
        pinned = false
        kept = false
        vc.performSetHomePin(conversation.id, desired: true)
        XCTAssertEqual(pinCalls.count, 1)
        XCTAssertTrue(pinCalls.first?.0.isWindowRow == true, "a tmux window row pins the session")
        XCTAssertTrue(keepCalls.isEmpty, "pinning never writes the keep-alive")

        vc.performSetBackgroundKeepAlive(conversation.id, desired: true)
        XCTAssertEqual(keepCalls.count, 1)
        XCTAssertEqual(pinCalls.count, 1, "keeping in the background never writes the pin")
    }
}
#endif
