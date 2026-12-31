import Foundation
import XCTest
@testable import Sessions

final class SidebandReadsTests: XCTestCase {
    private let host = "fd609109-bf14-4494-afb7-b6a418d7ef36"
    private let instance = "9f7576a6-804b-489e-9600-e09030416330"
    private let session = "session:01a2176f-edc7-762e-8369-5c76b4ff225b"
    private let block = "block:01a2176f-edc7-7e77-aefb-5564221e4b16"

    private func statusJSON(revision: Int = 24) -> String {
        "{\"endpoint\":\"unix:///tmp/example/rex.sock\",\"instance_id\":\"\(instance)\",\"host_id\":\"\(host)\",\"api_revision\":\(revision)}"
    }

    private func viewJSON() -> String {
        "{\"session_id\":\"\(session)\",\"label\":\"example\",\"windows\":[{\"layers\":[{\"blocks\":[{\"block_id\":\"\(block)\",\"label\":\"shell\",\"creator_name\":\"com.superlogical.terminal\",\"host_id\":\"\(host)\"}]}]}]}"
    }

    private func cliOutput(revision: Int = 24) -> String {
        [
            "\(RexSideband.statusMarker) \(statusJSON(revision: revision))",
            "\(RexSideband.viewMarker) \(viewJSON())",
            "\(RexSideband.viewMarker) not json",
            "",
        ].joined(separator: "\n")
    }

    /// Port: the Rex CLI listing names each terminal block with its identity.
    func testRexCliListingNamesEachBlockWithIdentity() throws {
        let targets = try RexSideband.parseCliDiscovery(cliOutput())
        XCTAssertEqual(targets.count, 1)
        let target = targets[0]
        XCTAssertEqual(target.block, block)
        XCTAssertEqual(target.sessionId, session)
        XCTAssertEqual(target.sessionLabel, "example")
        XCTAssertEqual(target.instanceId, instance)
        XCTAssertEqual(target.socket, "/tmp/example/rex.sock")
        XCTAssertTrue(target.hasRoute)
    }

    /// Port: the CLI listing of an older Rex or no Rex lists nothing.
    func testRexCliListingOfOlderRexOrNoRexListsNothing() {
        XCTAssertThrowsError(try RexSideband.parseCliDiscovery(cliOutput(revision: 8)))
        XCTAssertThrowsError(try RexSideband.parseCliDiscovery("")) { error in
            XCTAssertEqual(error as? RexFailure, RexFailure("unavailable"))
        }
    }

    /// Port: the command is read-only, bounded and never starts a server.
    func testRexDiscoveryCommandIsReadOnlyBoundedAndNeverStartsServer() {
        let command = RexSideband.discoveryCommand
        XCTAssertTrue(command.contains("--autostart=false"), command)
        XCTAssertTrue(command.contains("server status --json"))
        XCTAssertTrue(command.contains("ls --json"))
        XCTAssertTrue(command.contains("session.view"))
        XCTAssertTrue(command.contains("head -n 32"))
        XCTAssertFalse(command.contains("session.attach"))
    }

    /// Port: an hc tab sideband lists the host Rex panes too (paced).
    func testHcTabSidebandListsRexPanesPaced() async throws {
        let poller = SidebandDiscoveryPoller(rexAvailable: { true })
        var commands: [String] = []
        let runner: (String) async throws -> String? = { command in
            commands.append(command)
            if command == RexSideband.discoveryCommand { return self.cliOutput() }
            return "__SHINPHONY_TREE_HC_V1__\n{\"terminals\":[]}\n"
        }
        let first = try await poller.poll(runner: runner)
        XCTAssertEqual(first.sessions.filter { $0.manager == .rex }.count, 1)
        let second = try await poller.poll(runner: runner)
        XCTAssertEqual(second.sessions.filter { $0.manager == .rex }.count, 1)
        XCTAssertEqual(commands.filter { $0 == RexSideband.discoveryCommand }.count, 1,
                       "paced like the tree poll")
    }

    func testConversationSidebandParsesMarkedBlocks() throws {
        let output = [
            "__SHINPHONY_TREE_SESSIONS_V1__",
            "__SHINPHONY_REMOTE_TMUX__",
            "__SHINPHONY_AVAILABLE__",
            "",
            "__SHINPHONY_TREE_TMUX_V1__",
            "sess\(TmuxProvider.fieldMarker)0\(TmuxProvider.fieldMarker)win\(TmuxProvider.fieldMarker)1\(TmuxProvider.fieldMarker)1",
            "__SHINPHONY_TREE_HC_V1__",
            "{\"terminals\":[{\"address\":\"t7\",\"state\":\"live\"}]}",
        ].joined(separator: "\n")
        let parsed = ConversationSideband.parse(output)
        XCTAssertEqual(parsed.hcRows.first?.address, "t7")
        XCTAssertEqual(parsed.hcRows.first?.isLive, true)
    }

    /// Port (inbound from NR-30): the command asks for sessions, tmux windows/panes and hc rows.
    func testConversationCommandAsksForSessionsTmuxAndHcRows() throws {
        let command = try ConversationSideband.command()
        XCTAssertTrue(command.contains(ConversationSideband.sessionsMarker))
        XCTAssertTrue(command.contains(RemoteSessionDiscovery.posixCommand))
        XCTAssertTrue(command.contains(ConversationSideband.tmuxMarker))
        XCTAssertTrue(command.contains(TmuxProvider.treeCommand))
        XCTAssertTrue(command.contains(ConversationSideband.hcMarker))
        XCTAssertTrue(command.contains("ls --json"))
    }

    /// Port (inbound from NR-30): malformed blocks parse to empty lists instead of throwing.
    func testConversationMalformedBlocksParseToEmptyLists() {
        let parsed = ConversationSideband.parse("noise\n__SHINPHONY_TREE_HC_V1__\nnot json\n__SHINPHONY_TREE_TMUX_V1__\ngarbage")
        XCTAssertTrue(parsed.sessions.isEmpty)
        XCTAssertTrue(parsed.tmuxWindows.isEmpty)
        XCTAssertTrue(parsed.hcRows.isEmpty)
        XCTAssertTrue(ConversationSideband.parse("").sessions.isEmpty)
    }

    func testTmuxCaptureAndDisplayMessageCommands() throws {
        let capture = try XCTUnwrap(TmuxSidebandRead.capturePaneCommand(paneId: "%3", startLine: -100, endLine: -1))
        XCTAssertTrue(capture.contains("capture-pane -p -e -J"), capture)
        XCTAssertTrue(capture.contains("-t \"$pane_id\""), capture)
        XCTAssertTrue(capture.contains("-S -100 -E -1"), capture)

        let display = TmuxSidebandRead.displayMessageCommand(paneId: "%3")
        XCTAssertTrue(display.contains("display-message -p"), display)
        XCTAssertTrue(display.contains("#{pane_in_mode}"), display)

        let info = TmuxSidebandRead.parseDisplayMessage("2 1 0 450 38")
        XCTAssertEqual(info?.windowPanes, 2)
        XCTAssertEqual(info?.windowZoomed, true)
        XCTAssertEqual(info?.inCopyMode, false)
        XCTAssertEqual(info?.historySize, 450)
        XCTAssertEqual(info?.paneHeight, 38)
        XCTAssertNil(TmuxSidebandRead.parseDisplayMessage("junk"))
        XCTAssertNil(TmuxSidebandRead.parseDisplayMessage(""))
    }

    func testTmuxCaptureCommandRejectsBadPaneId() {
        XCTAssertNil(TmuxSidebandRead.capturePaneCommand(paneId: "x; rm -rf /", startLine: 0, endLine: -1))
        XCTAssertNil(TmuxSidebandRead.capturePaneCommand(paneId: "", startLine: 0, endLine: -1))
    }

    func testSidebandReadThroughPersistentRunner() async throws {
        let factory = FakeShellFactory()
        let runner = factory.makeRunner()
        let commands: [String] = []
        _ = commands
        let read = SidebandReader(runner: runner)
        let capture = try await read.capturePane(paneId: "%1", startLine: 0, endLine: -1)
        XCTAssertEqual(capture, "ok")
        XCTAssertEqual(factory.opens, 1)
        await runner.close()
    }
}
