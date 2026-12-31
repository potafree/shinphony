import AppWiring
import FilesUI
import Foundation
import ShinFiles
import XCTest

// #958 PR D (F7): a tapped file link is stat'ed before anything is presented.

/// A remote tree for `stat`, with a gate to hold an answer (late completions).
private final class StatTree: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String: RemoteEntry] = [:]
    private var _calls: [(String, String)] = []
    private var held: CheckedContinuation<Void, Never>?
    private var holdNext = false

    var calls: [(String, String)] { lock.withLock { _calls } }
    var isHolding: Bool { lock.withLock { held != nil } }

    func file(_ path: String, size: UInt64 = 10) {
        lock.withLock {
            entries[path] = RemoteEntry(name: RemotePath.fileName(path), path: path, kind: .file, size: size,
                                        modified: Date(timeIntervalSince1970: 100))
        }
    }

    func directory(_ path: String) {
        lock.withLock { entries[path] = RemoteEntry(name: RemotePath.fileName(path), path: path, kind: .directory) }
    }

    func holdNextStat() { lock.withLock { holdNext = true } }

    func release() {
        let waiting = lock.withLock { () -> CheckedContinuation<Void, Never>? in
            defer { held = nil }
            return held
        }
        waiting?.resume()
    }

    var stat: M5TerminalLinkFlow.Stat {
        { [self] serverID, path in
            let hold = lock.withLock { () -> Bool in
                _calls.append((serverID, path))
                defer { holdNext = false }
                return holdNext
            }
            if hold { await withCheckedContinuation { c in lock.withLock { held = c } } }
            guard let found = lock.withLock({ entries[path] }) else { throw FilePreviewError.notFound(path) }
            return found
        }
    }
}

@MainActor
final class M5TerminalLinkFlowTests: XCTestCase {
    private func request(_ printed: String, line: Int? = nil, directory: Bool = false,
                         intent: M5FileLinkRequest.Intent = .open) -> M5FileLinkRequest {
        M5FileLinkRequest(printed: printed, lineRange: line.map { TerminalPathLineRange(start: $0) },
                          isDirectoryHint: directory, intent: intent)
    }

    private func context(_ cwd: String = "/srv/app",
                         routing: FederatedServerResolution = .local(serverID: "s1")) -> M5TerminalLinkFlow.Context {
        { (.directory(cwd, source: .osc7), routing) }
    }

    func testDirectoryTargetRoutesToFilesWithoutAPreview() async {
        let tree = StatTree()
        tree.directory("/srv/app/Foo.xcodeproj")
        let outcome = await M5TerminalLinkFlow().resolve(request("Foo.xcodeproj"), context: context(), stat: tree.stat)
        XCTAssertEqual(outcome, .directory(serverID: "s1", path: "/srv/app/Foo.xcodeproj", highlight: nil))
    }

    func testTrailingSlashDirectoryNeedsNoStat() async {
        let tree = StatTree()
        let outcome = await M5TerminalLinkFlow().resolve(request("docs/", directory: true), context: context(), stat: tree.stat)
        XCTAssertEqual(outcome, .directory(serverID: "s1", path: "/srv/app/docs", highlight: nil))
        XCTAssertEqual(tree.calls.count, 0)
    }

    func testFileCarriesStatAndLineTarget() async {
        let tree = StatTree()
        tree.file("/srv/app/Sources/App.swift", size: 15 << 20)
        let outcome = await M5TerminalLinkFlow().resolve(request("Sources/App.swift", line: 42), context: context(), stat: tree.stat)
        guard case let .file(serverID, entry, line) = outcome else { return XCTFail("\(String(describing: outcome))") }
        XCTAssertEqual(serverID, "s1")
        XCTAssertEqual(entry.path, "/srv/app/Sources/App.swift")
        XCTAssertEqual(entry.size, 15 << 20, "the stat size reaches the preview so Too Large needs no read")
        XCTAssertEqual(line, FilePreviewLineTarget(start: 42))
    }

    func testShowInFilesOnAFileOpensItsFolderAndHighlightsIt() async {
        let tree = StatTree()
        tree.file("/srv/app/README.md")
        let outcome = await M5TerminalLinkFlow().resolve(
            request("README.md", intent: .showInFiles), context: context(), stat: tree.stat)
        XCTAssertEqual(outcome, .directory(serverID: "s1", path: "/srv/app", highlight: "/srv/app/README.md"))
    }

    func testNotFoundRetriesUpToThreeParentsThenNamesTheResolvedPath() async {
        let tree = StatTree()
        tree.file("/srv/src/a.swift")
        let found = await M5TerminalLinkFlow().resolve(
            request("src/a.swift"), context: context("/srv/app/sub"), stat: tree.stat)
        guard case let .file(_, entry, _) = found else { return XCTFail("\(String(describing: found))") }
        XCTAssertEqual(entry.path, "/srv/src/a.swift")
        XCTAssertEqual(tree.calls.map(\.1), ["/srv/app/sub/src/a.swift", "/srv/app/src/a.swift", "/srv/src/a.swift"])

        let missing = StatTree()
        let outcome = await M5TerminalLinkFlow().resolve(
            request("docs/x.md"), context: context("/a/b/c/d"), stat: missing.stat)
        XCTAssertEqual(outcome, .notFound(serverID: "s1", path: "/a/b/c/d/docs/x.md"))
        XCTAssertEqual(missing.calls.map(\.1),
                       ["/a/b/c/d/docs/x.md", "/a/b/c/docs/x.md", "/a/b/docs/x.md", "/a/docs/x.md"],
                       "once, at most 3 parents")
    }

    func testExplicitRelativePrefixIsNotRetriedInParents() async {
        let tree = StatTree()
        let outcome = await M5TerminalLinkFlow().resolve(request("./x.md"), context: context("/a/b"), stat: tree.stat)
        XCTAssertEqual(outcome, .notFound(serverID: "s1", path: "/a/b/x.md"))
        XCTAssertEqual(tree.calls.count, 1)
    }

    func testLateStatAfterANewerTapOrCancelReturnsNothing() async {
        let tree = StatTree()
        tree.directory("/srv/app/old")
        tree.file("/srv/app/new.md")
        let flow = M5TerminalLinkFlow()
        tree.holdNextStat()
        let first = Task { await flow.resolve(self.request("old"), context: self.context(), stat: tree.stat) }
        while !tree.isHolding { await Task.yield() }
        let second = await flow.resolve(request("new.md"), context: context(), stat: tree.stat)
        tree.release()
        let late = await first.value
        XCTAssertNil(late, "a late stat for an older tap must switch no tool")
        guard case .file = second else { return XCTFail("\(String(describing: second))") }

        tree.holdNextStat()
        let third = Task { await flow.resolve(self.request("old"), context: self.context(), stat: tree.stat) }
        while !tree.isHolding { await Task.yield() }
        flow.cancel()
        tree.release()
        let cancelled = await third.value
        XCTAssertNil(cancelled, "a stat that ends after the page closed presents nothing")
    }

    func testRemoteJumpNeverStatsLocally() async {
        let tree = StatTree()
        let outcome = await M5TerminalLinkFlow().resolve(
            request("notes.md"), context: { (.unknownRemoteJump(program: "ssh"), .local(serverID: "s1")) },
            stat: tree.stat)
        XCTAssertEqual(outcome, .remoteJump(printed: "notes.md"))
        XCTAssertEqual(tree.calls.count, 0)
    }

    func testUnpairedFederatedTerminalMakesNoCallToTheHub() async {
        let tree = StatTree()
        let unpaired = await M5TerminalLinkFlow().resolve(
            request("/etc/hosts"), context: context(routing: .unpaired(machine: "pc", hubServerID: "hub")), stat: tree.stat)
        XCTAssertEqual(unpaired, .unpaired(machine: "pc", hubServerID: "hub", printed: "/etc/hosts"))
        let unread = await M5TerminalLinkFlow().resolve(
            request("/etc/hosts"),
            context: context(routing: .needsCoreIdRead(machine: "pc", hubServerID: "hub", unread: ["s2"])),
            stat: tree.stat)
        XCTAssertEqual(unread, .unpaired(machine: "pc", hubServerID: "hub", printed: "/etc/hosts"))
        XCTAssertEqual(tree.calls.count, 0)
    }

    func testPairedPeerStatsOnThePeerComputer() async {
        let tree = StatTree()
        tree.file("/home/me/a.md")
        let outcome = await M5TerminalLinkFlow().resolve(
            request("/home/me/a.md"), context: context(routing: .peer(serverID: "s2", machine: "pc")), stat: tree.stat)
        guard case let .file(serverID, _, _) = outcome else { return XCTFail() }
        XCTAssertEqual(serverID, "s2")
        XCTAssertEqual(tree.calls.map(\.0), ["s2"])
    }

    func testCleanupRemovesTheSessionFilesRootPendingTargetAndCancelsLinks() async {
        let state = M5SessionFilesState()
        state.setRoot("/srv/app", for: "p1")
        state.setRoot("/srv/other", for: "p2")
        state.setPending(M5FilesTarget(path: "/srv/app/docs", highlight: nil), for: "p1")
        let tree = StatTree()
        tree.file("/srv/app/a.md")
        tree.holdNextStat()
        let pending = Task { await state.linkFlow.resolve(self.request("a.md"), context: self.context(), stat: tree.stat) }
        while !tree.isHolding { await Task.yield() }
        state.cleanup(sessionID: "p1")
        tree.release()
        let late = await pending.value
        XCTAssertNil(state.root(for: "p1"))
        XCTAssertNil(state.takePending(for: "p1"))
        XCTAssertEqual(state.root(for: "p2"), "/srv/other", "another page keeps its root")
        XCTAssertNil(late, "a link still resolving for the closed page presents nothing")
    }

    func testTmuxProbeParsesPathAndCommand() {
        XCTAssertEqual(M5TmuxForegroundProbe.parse("/srv/app\tagy\n"),
                       TerminalForegroundSnapshot(cwd: "/srv/app", program: "agy"))
        XCTAssertEqual(M5TmuxForegroundProbe.parse("/srv/my dir\tzsh"),
                       TerminalForegroundSnapshot(cwd: "/srv/my dir", program: "zsh"))
        XCTAssertNil(M5TmuxForegroundProbe.parse(""))
        let command = M5TmuxForegroundProbe.command(session: "it's")
        XCTAssertTrue(command.contains("tmux display-message -p -t 'it'\\''s' '#{pane_current_path}\t#{pane_current_command}'"),
                      command)
    }
}
