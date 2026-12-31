import AppWiring
import FilesUI
import HomeUI
import Inventory
import Sessions
import ShinFiles
import ShinModels
import ShinStore
import XCTest

final class NewSessionCreatorTests: XCTestCase {
    func testATmuxSessionIsCreatedOnceUnderAFreeNameAndItsTargetIsKept() async throws {
        let runs = Commands(replies: [TmuxCommandResult(exitCode: 0, stdout: "", stderr: "")])
        let created = CreatedSessions()
        let creator = ChainNewSessionCreator(serverID: "s1", created: created, tmux: runs.run)
        let model = NewSessionModel(probe: NewSessionProbe(supportedKinds: [.tmux]))
        model.typedName = "work"

        let reference = try await creator.create(try model.buildRequest())

        let commands = await runs.commands
        XCTAssertEqual(commands.count, 3, "list, one new-session, then the operation lookup")
        XCTAssertTrue(commands[1].contains("tmux new-session -d -s 'work'"), commands[1])
        XCTAssertEqual(commands[2], TmuxProvider.listOperationsCommand)
        let target = await created.take(reference)
        XCTAssertEqual(target?.serverID, "s1")
        XCTAssertEqual(target?.target, RemoteSessionTarget(manager: .tmux, name: "work"))
        let again = await created.take(reference)
        XCTAssertNil(again, "a created session opens once")
    }

    func testATmuxWindowRunsInItsSessionAndOpensThatSession() async throws {
        let runs = Commands(replies: [TmuxCommandResult(exitCode: 0, stdout: "", stderr: "")])
        let created = CreatedSessions()
        let creator = ChainNewSessionCreator(serverID: "s1", created: created, tmux: runs.run)
        let model = NewSessionModel(probe: NewSessionProbe(supportedKinds: [.tmux], tmuxSessions: ["main"]))
        model.tmuxMode = .newWindow

        let reference = try await creator.create(try model.buildRequest())

        let commands = await runs.commands
        XCTAssertEqual(commands.count, 2, "one new-window, then the operation lookup")
        XCTAssertTrue(commands[0].contains("tmux new-window -t '=main:'"), commands[0])
        XCTAssertEqual(commands[1], TmuxProvider.listWindowOperationsCommand)
        let target = await created.take(reference)
        XCTAssertEqual(target?.target, RemoteSessionTarget(manager: .tmux, name: "main"))
    }

    /// NR-98d B1: the kept target was the bare name, so home showed the open tab and the listed session (which has
    /// its `$id` and server pid) as two rows. The created session is looked up by its operation, as Dart does.
    func testACreatedTmuxSessionKeepsTheListedIdentitySoItLandsOnce() async throws {
        let model = NewSessionModel(probe: NewSessionProbe(supportedKinds: [.tmux]))
        model.typedName = "work"
        let request = try model.buildRequest()
        let m = TmuxProvider.fieldMarker
        let listed = ["work", "0", "1", "$7", "4242", "1797000000", "/home/u", request.operationId].joined(separator: m)
        let other = ["old", "0", "1", "$3", "4242", "1796000000", "/home/u", ""].joined(separator: m)
        let runs = Commands(replies: [
            TmuxCommandResult(exitCode: 0, stdout: "", stderr: ""),
            TmuxCommandResult(exitCode: 0, stdout: "", stderr: ""),
            TmuxCommandResult(exitCode: 0, stdout: other + "\n" + listed + "\n", stderr: ""),
        ])
        let created = CreatedSessions()
        let creator = ChainNewSessionCreator(serverID: "s1", created: created, tmux: runs.run)

        let reference = try await creator.create(request)

        let taken = await created.take(reference)
        let kept = try XCTUnwrap(taken).target
        XCTAssertEqual(kept.sessionId, "$7")
        XCTAssertEqual(kept.serverPid, 4242)
        let discovered = TmuxProvider.parseSessions(
            ["work", "1", "1", "$7", "4242", "1797000000", "/home/u"].joined(separator: m))
        XCTAssertEqual(discovered.count, 1)
        XCTAssertTrue(kept.sameIdentity(discovered[0]), "the open tab and the listed session are one row")
    }

    func testHerdrAndRexCreatesGoThroughTheirOwnTransports() async throws {
        let created = CreatedSessions()
        let hc = RemoteSessionTarget(manager: .hc, name: "agent")
        let rex = RexTarget(block: "b1", socket: "/tmp/rex.sock")
        let creator = ChainNewSessionCreator(
            serverID: "s1", created: created,
            tmux: { _ in XCTFail("no tmux"); return TmuxCommandResult(exitCode: 1, stdout: "", stderr: "") },
            hc: { request in
                XCTAssertEqual(request.operationId, "op3")
                return hc
            },
            rex: { request in
                XCTAssertEqual(request.operationId, "op4")
                return rex
            })

        let herdr = NewSessionModel(probe: NewSessionProbe(supportedKinds: [.herdr]), operationId: "op3")
        let first = try await creator.create(try herdr.buildRequest())
        let rexModel = NewSessionModel(probe: NewSessionProbe(supportedKinds: [.rex]), operationId: "op4")
        let second = try await creator.create(try rexModel.buildRequest())

        let firstTarget = await created.take(first)
        let secondTarget = await created.take(second)
        XCTAssertEqual(firstTarget?.target, hc)
        XCTAssertEqual(secondTarget?.target, rex.remoteSessionTarget)
    }

    func testTheProbeOffersOnlyWhatTheComputerHas() {
        let spaceTarget = RemoteSessionTarget(manager: .hc, name: "agent", hcSpace: "Docs")
        let probe = NewSessionProbes.probe(
            managers: [.hc, .tmux], targets: [spaceTarget, RemoteSessionTarget(manager: .tmux, name: "main")], picker: nil)
        XCTAssertEqual(probe.supportedKinds, [.herdr, .tmux])
        XCTAssertEqual(probe.tmuxSessions, ["main"])
        XCTAssertEqual(probe.herdrSpaces.map(\.name), HerdrSpaces.of([spaceTarget]).map(\.name))
        XCTAssertEqual(NewSessionProbes.probe(managers: [.rex], targets: [], picker: nil).supportedKinds, [.rex])
    }
}

final class NeedsYouFeedTests: XCTestCase {
    private let server = ServerProfile(id: "s1", name: "Studio", host: "studio.example", port: 22, username: "me")

    private func tree(_ activity: String) -> ConversationTree {
        let target = RemoteSessionTarget(manager: .hc, name: "agent", agent: "claude", activity: activity, observedAt: Date())
        return ConversationTree.build([MachineTreeInput(server: server, connected: true, discovered: [target])])
    }

    func testABlockedHerdrRowNeedsYouAndTheSameSinceAnnouncesOnce() {
        var feed = NeedsYouFeed()
        let watcher = NeedsYouWatcher()
        let start = Date(timeIntervalSince1970: 1_000)

        XCTAssertNil(watcher.observe(feed.entries(from: tree("working"), now: start)), "primes")
        let first = feed.entries(from: tree("blocked"), now: start.addingTimeInterval(5))
        XCTAssertEqual(first.count, 1)
        XCTAssertEqual(first.first?.hostName, "Studio")
        XCTAssertTrue(first.first?.conversation.asksForUser ?? false)
        XCTAssertNotNil(watcher.observe(first), "a new question plays")
        let poll = feed.entries(from: tree("blocked"), now: start.addingTimeInterval(35))
        XCTAssertEqual(poll.first?.conversation.since, first.first?.conversation.since, "since stays while it waits")
        XCTAssertNil(watcher.observe(poll), "the same (session, since) plays only once")

        XCTAssertTrue(feed.entries(from: tree("working"), now: start.addingTimeInterval(40)).isEmpty)
        let again = feed.entries(from: tree("blocked"), now: start.addingTimeInterval(60))
        XCTAssertNotEqual(again.first?.conversation.since, first.first?.conversation.since)
        XCTAssertNotNil(watcher.observe(again), "a new question after an answer plays again")
    }

    func testAQuestionThatArrivesWhileTheWorkspaceIsOpenShowsIt() {
        var feed = NeedsYouFeed()
        let watcher = NeedsYouWatcher()
        let start = Date(timeIntervalSince1970: 2_000)
        XCTAssertNil(watcher.observe(feed.entries(from: tree("working"), now: start), foregroundId: "open-tab"))
        let arrived = feed.entries(from: tree("blocked"), now: start.addingTimeInterval(5))
        XCTAssertNotNil(watcher.observe(arrived, foregroundId: "open-tab"), "the 5 s poll's question shows over the open page")
    }
}

final class DirectoryPickerWiringTests: XCTestCase {
    func testTheExecBackendListsFoldersAndResolvesTheCanonicalPath() async throws {
        let backend = ExecDirectoryBackend { command in
            if command.hasSuffix("pwd -P") { return "/home/me/src\n" }
            return "d\tapp\nf\tREADME.md\nl\tlatest\n"
        }
        let real = try await backend.realPath("~/src")
        XCTAssertEqual(real, "/home/me/src")
        let entries = try await backend.listRaw("/home/me/src")
        XCTAssertEqual(entries, [
            RawDirectoryEntry(name: "app", kind: .directory),
            RawDirectoryEntry(name: "README.md", kind: .file),
            RawDirectoryEntry(name: "latest", kind: .symlink),
        ])
    }

    func testPickerRecentsPersistInTheFilesRootHistory() async {
        let defaults = DefaultsStore(backend: InMemoryDefaultsBackend())
        let store = DefaultsDirectoryRecents(defaults: defaults)
        await store.saveHistory(FilesRootHistory().recording(serverId: "s1", rootPath: "/srv/app"))
        let reread = await DefaultsDirectoryRecents(defaults: defaults).loadHistory()
        XCTAssertEqual(reread.roots(forServer: "s1"), ["/srv/app"])
    }
}

private actor Commands {
    private(set) var commands: [String] = []
    private var replies: [TmuxCommandResult]

    init(replies: [TmuxCommandResult]) {
        self.replies = replies
    }

    nonisolated var run: TmuxCommandRunner {
        { command in await self.record(command) }
    }

    private func record(_ command: String) -> TmuxCommandResult {
        commands.append(command)
        return replies.isEmpty ? TmuxCommandResult(exitCode: 0, stdout: "", stderr: "") : replies.removeFirst()
    }
}
