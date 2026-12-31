import ShinModels
import XCTest
@testable import Inventory

/// TF 235 (W1-3, #810): `isConnecting` rides on `OpenConversation` and is propagated onto the built
/// `TreeConversation`, so Home can show an inline spinner for a session that is still connecting.
final class ConnectingOpenConversationTests: XCTestCase {
    func testOpenConversationDefaultsToNotConnecting() {
        let conversation = OpenConversation(id: "o1", title: "Shell")
        XCTAssertFalse(conversation.isConnecting)
    }

    func testBuildPropagatesConnectingOntoTheTreeConversation() {
        let tree = ConversationTree.build([
            MachineTreeInput(
                server: ServerProfile(id: "s1", name: "Mac mini", host: "mini.local", port: 22, username: "me"),
                connected: true,
                open: [
                    OpenConversation(id: "o1", title: "Connecting shell", isConnecting: true),
                    OpenConversation(id: "o2", title: "Idle shell", isConnecting: false),
                ])
        ])
        let conversations = tree.machines.first?.conversations ?? []
        let connecting = conversations.first { $0.title == "Connecting shell" }
        let idle = conversations.first { $0.title == "Idle shell" }
        XCTAssertEqual(connecting?.isConnecting, true)
        XCTAssertEqual(idle?.isConnecting, false)
    }

    func testCopyWithPreservesConnecting() {
        let conversation = TreeConversation(id: "t1", title: "Shell", isConnecting: true)
        XCTAssertTrue(conversation.copyWith(title: "Other").isConnecting)
        XCTAssertTrue(conversation.copyWith(activity: "working").isConnecting)
    }
}
