import Foundation
#if canImport(UIKit)
import HostRender
import Inventory
import ShinDesign
import ShinModels
import UIKit
import XCTest
@testable import HomeUI

/// TF 235 (W1-3, #810) criterion 3: while a session is still connecting, Home shows an inline activity indicator
/// where the status dot goes, with the word "Connecting…", on both the compact row (`HomeListCell`, List layout) and
/// the snapshot card (`HomeSessionCardCell`, Cards layout).
@MainActor
final class HomeConnectingRowTests: XCTestCase {
    private let now = HomeTestSupport.now

    private func connectingConversation() -> TreeConversation {
        let tree = ConversationTree.build([
            MachineTreeInput(
                server: HomeTestSupport.server("s1", "Mac mini"),
                connected: true,
                open: [OpenConversation(id: "open-conn", title: "Connecting session", isConnecting: true)])
        ])
        return tree.machines.first?.conversations.first ?? TreeConversation(id: "tab:open-conn", title: "Connecting session")
    }

    func testConnectingOpenSessionShowsInlineSpinnerOnTreeRowAndSessionCard() {
        let conversation = connectingConversation()
        XCTAssertTrue(conversation.isConnecting, "isConnecting rides from the open session onto the tree row")

        let row = HomeListCell(frame: CGRect(x: 0, y: 0, width: 390, height: 60))
        row.configure(
            item: HomeListItem(id: "recent:s1/row", kind: .treeRow,
                               tree: homeTreeRowData(conversation, hostName: "Mac mini", now: now)),
            theme: .appDark)
        row.layoutIfNeeded()
        XCTAssertFalse(row.statusSpinner.isHidden)
        XCTAssertTrue(row.statusSpinner.isAnimating)
        // The bullet is drawn clear in the connecting state; the spinner stands in its place.
        XCTAssertTrue(row.statusLineText?.hasSuffix("Connecting\u{2060}…") == true, row.statusLineText ?? "nil")

        let card = HomeSessionCardCell(frame: CGRect(x: 0, y: 0, width: 180, height: 160))
        let cardData = homeCardData(conversation, sessionId: conversation.id, serverId: "s1",
                                    hostName: "Mac mini", now: now, snapshotTimes: [:])
        card.configure(item: HomeListItem(id: "card:tab:open-conn", kind: .sessionCard,
                                          title: cardData.title, card: cardData),
                       theme: .appDark, image: nil)
        card.layoutIfNeeded()
        XCTAssertFalse(card.spinner.isHidden)
        XCTAssertTrue(card.spinner.isAnimating)
        XCTAssertTrue(card.statusLabel.text?.hasPrefix("Connecting") == true)
    }
}
#endif
