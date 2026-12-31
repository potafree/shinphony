import Foundation
import Inventory
import ShinModels
import XCTest
@testable import HomeUI

/// NR-99c: a tap that fell back to a computer's sessions (ShinRouting `ServerListSpec`) lands on Home, which is
/// native's session list. Home says why, once, under that computer, and lists the task's kind first.
final class HomeListNoteTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_763_200_000)

    private func tree() -> ConversationTree {
        let server = ServerProfile(id: "lost", name: "Mac mini", host: "192.0.2.10", port: 22, username: "u")
        let term = RemoteSessionTarget(manager: .tmux, name: "term", directory: "/Volumes/work/repos/Shinphony",
                                       observedAt: now)
        let hc3 = RemoteSessionTarget(manager: .hc, name: "t3", directory: "/Volumes/work/repos/Shinphony",
                                      observedAt: now.addingTimeInterval(-600))
        return ConversationTree.build([MachineTreeInput(server: server, connected: true, discovered: [term, hc3])])
    }

    private func items(_ note: HomeListNote?) -> [HomeListItem] {
        HomeListSnapshot.build(HomeListInput(tree: tree(), now: now, expandedMachines: ["lost"], listNote: note)).allItems
    }

    // Dart: 'the session list shows the line and the task kind first' (flutter_test/task_push_route_test.dart:293)
    func testTheSessionListShowsTheLineAndTheTaskKindFirst() throws {
        let all = items(HomeListNote(hostId: "lost", text: taskSessionGoneLine, prefer: .hc))
        let notes = all.filter { $0.kind == .listNote }
        XCTAssertEqual(notes.map(\.title), [taskSessionGoneLine])
        let header = try XCTUnwrap(all.firstIndex { $0.id == "computer:lost" })
        XCTAssertEqual(all.firstIndex { $0.kind == .listNote }, header + 1, "the line sits under its computer")
        let hc = try XCTUnwrap(all.firstIndex { $0.tree?.hcAddress == "t3" })
        let tmux = try XCTUnwrap(all.firstIndex { $0.tree?.title == "term" })
        XCTAssertLessThan(hc, tmux, "the lost task was an hc task: its terminals come first")
    }

    // Dart: 'a picker without the note shows no extra line' (flutter_test/task_push_route_test.dart:346)
    func testAPickerWithoutTheNoteShowsNoExtraLine() throws {
        let all = items(nil)
        XCTAssertFalse(all.contains { $0.kind == .listNote })
        let hc = try XCTUnwrap(all.firstIndex { $0.tree?.hcAddress == "t3" })
        let tmux = try XCTUnwrap(all.firstIndex { $0.tree?.title == "term" })
        XCTAssertLessThan(tmux, hc, "without a preference the newest group stays first")
    }

    /// A note for another computer adds nothing here.
    func testANoteForAnotherComputerShowsNothing() {
        XCTAssertFalse(items(HomeListNote(hostId: "other", text: "x", prefer: nil)).contains { $0.kind == .listNote })
    }
}
