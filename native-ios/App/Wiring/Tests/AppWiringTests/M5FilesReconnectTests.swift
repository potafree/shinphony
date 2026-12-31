import AppCore
import AppWiring
import FilesUI
import Foundation
import ShinConnect
import ShinConnectTesting
import ShinFiles
import ShinKit
import ShinModels
import ShinSSH
import XCTest

// #960: Files Retry after a roam / SSH reconnect. The Files seams held one SFTPClient forever, so after its channel
// died every Retry failed on the same dead client while the terminal was green again.

/// PW-D2: Files rides the computer's `.transfer` transport.
private let filesKey = EnsureRole.transfer(serverID: "s1").poolKey

private struct ReconnectCatalog: ServerCatalog {
    let profiles: [ServerProfile]
    func servers() async -> [ServerProfile]? { profiles }
    func hostPins(serverID: String) async -> Set<String>? { nil }
}

/// A pooled connection whose tool channel opens from a script (a dead half-open connection throws).
private final class ToolConnection: ChainConnection, ChainToolConnection, @unchecked Sendable {
    let plan = ConnectionPlan(
        jumps: [], target: Hop(scope: .target, host: "studio.example", port: 22, username: "me",
                               credential: .password(credentialID: "s1")),
        route: .directTCPIP)
    let name: String
    let openError: Error?
    private let lock = NSLock()
    private var _opened = 0
    var opened: Int { lock.withLock { _opened } }

    init(_ name: String, openError: Error? = nil) {
        self.name = name
        self.openError = openError
    }

    func openShell(_ request: ShellRequest) async throws -> any ByteChannel { FakeByteChannel() }
    func exec(_ command: String) async throws -> any ByteChannel { FakeByteChannel() }
    func openTCPStream(host: String, port: Int) async throws -> any ByteChannel { FakeByteChannel() }
    func openSFTPStream() async throws -> any ByteChannel { FakeByteChannel() }
    func close() async {}

    func openSFTPClientObject() async throws -> any Sendable {
        lock.withLock { _opened += 1 }
        if let openError { throw openError }
        return name
    }

    func openLocalForwardObject(remoteHost: String, remotePort: UInt16, localPort: UInt16) async throws -> any Sendable {
        throw M5ToolError.unavailable
    }
}

/// Files over one channel: `dead` answers every call with the transport error a closed SFTP channel gives.
private final class ChannelFiles: FileBrowserBackend, FilePreviewBackend, @unchecked Sendable {
    let name: String
    private let lock = NSLock()
    private var _dead: Bool
    private var _lists = 0
    var dead: Bool {
        get { lock.withLock { _dead } }
        set { lock.withLock { _dead = newValue } }
    }
    var lists: Int { lock.withLock { _lists } }

    init(_ name: String, dead: Bool = false) {
        self.name = name
        _dead = dead
    }

    private func check() throws {
        if dead { throw SSHError.closed }
    }

    func list(_ path: String, includeHidden: Bool) async throws -> DirectoryListing {
        lock.withLock { _lists += 1 }
        try check()
        return DirectoryListing(path: path, entries: [RemoteEntry(name: "README.md", path: path + "/README.md", kind: .file)])
    }
    func rename(_ entry: RemoteEntry, to newName: String) async throws { try check() }
    func delete(_ entry: RemoteEntry) async throws { try check() }
    func upload(local: URL, toDirectory: String, progress: @escaping @Sendable (Int64) -> Void) async throws { try check() }
    func download(remotePath: String, toLocal: URL, progress: @escaping @Sendable (Int64) -> Void) async throws -> URL {
        try check()
        return toLocal
    }
    func credential() async throws -> String? { nil }
    func readBytes(path: String, secret: String?) async throws -> Data {
        try check()
        return Data("hello".utf8)
    }
    func writeText(path: String, content: String, secret: String?) async throws { try check() }
    func createFile(path: String, secret: String?) async throws { try check() }
    func stat(path: String) async throws -> RemoteEntry {
        try check()
        if path.hasSuffix("missing.md") { throw FilePreviewError.notFound(path) }
        return RemoteEntry(name: RemotePath.fileName(path), path: path, kind: .file, size: 5, modified: Date(timeIntervalSince1970: 1))
    }
}

@MainActor
final class M5FilesReconnectTests: XCTestCase {
    private let studio = ServerProfile(id: "s1", name: "Studio", host: "studio.example", port: 22, username: "me")

    private func connections(_ outcomes: [EnsureOutcome]) -> (M5ToolConnections, ScriptedConnectionEnsurer) {
        let ensurer = ScriptedConnectionEnsurer(outcomes: outcomes)
        return (M5ToolConnections(ensurer: ensurer, catalog: ReconnectCatalog(profiles: [studio])), ensurer)
    }

    private func connected(_ connection: ToolConnection) -> EnsureOutcome {
        .connected(EnsuredConnection(connection: connection, attach: nil, reused: true))
    }

    func testFilesTargetIDIsTheToolPoolID() {
        XCTAssertEqual(M5ToolConnections.targetID(serverID: "s1", tool: "files"), filesKey)
    }

    /// The user's real-device report: a stale half-open connection stays cached on the transfer transport.
    /// A failed SFTP open on it evicts it (`connectionEnded`) BEFORE ensuring again with `.retry`.
    func testFailedSFTPOpenOnStaleConnectionEvictsAndReensuresWithRetry() async throws {
        let stale = ToolConnection("stale", openError: SSHError.closed)
        let live = ToolConnection("live")
        let (tools, ensurer) = connections([connected(stale), connected(live)])
        let opened = try await tools.toolObject(serverID: "s1", tool: "files") { try await $0.openSFTPClientObject() }
        XCTAssertEqual(opened as? String, "live")
        let ended = await ensurer.ended
        let calls = await ensurer.calls
        XCTAssertEqual(ended, [filesKey])
        XCTAssertEqual(calls.map(\.entry), [.tap, .retry])
        XCTAssertEqual(calls.map(\.target.id), [filesKey, filesKey])
        XCTAssertEqual(calls.last?.intent, .interactive)
        XCTAssertEqual(stale.opened, 1)
        XCTAssertEqual(live.opened, 1)
    }

    /// A dead channel seen by a call opens `fresh`: evict first, then one `.retry` ensure.
    func testFreshOpenEvictsBeforeTheRetryEnsure() async throws {
        let live = ToolConnection("live")
        let (tools, ensurer) = connections([connected(live)])
        _ = try await tools.toolObject(serverID: "s1", tool: "files", fresh: true) { try await $0.openSFTPClientObject() }
        let ended = await ensurer.ended
        let calls = await ensurer.calls
        XCTAssertEqual(ended, [filesKey])
        XCTAssertEqual(calls.map(\.entry), [.retry])
    }

    func testTransportClassificationSeparatesDeadChannelsFromFileAnswers() {
        XCTAssertTrue(M5FilesTransport.isDeadChannel(SSHError.closed))
        XCTAssertTrue(M5FilesTransport.isDeadChannel(SSHError.timedOut))
        XCTAssertTrue(M5FilesTransport.isDeadChannel(SFTPError.status(SFTPStatusCode(rawValue: 7), path: "/x")))
        XCTAssertTrue(M5FilesTransport.isDeadChannel(POSIXError(.ECONNRESET)))
        XCTAssertFalse(M5FilesTransport.isDeadChannel(SFTPError.status(.noSuchFile, path: "/x")))
        XCTAssertFalse(M5FilesTransport.isDeadChannel(SFTPError.status(.permissionDenied, path: "/x")))
        XCTAssertFalse(M5FilesTransport.isDeadChannel(FilePreviewError.notFound("/x")))
        XCTAssertFalse(M5FilesTransport.isDeadChannel(CancellationError()))
    }

    /// The whole chain: the browser's first channel dies after the first load (a 5G roam). The next load replaces it
    /// on a re-dialled connection (`connectionEnded` + `.retry`) and the folder lists again.
    func testDeadSFTPAfterFirstLoadRecoversOnTheNextLoadThroughTheEnsurer() async throws {
        let first = ChannelFiles("first")
        let second = ChannelFiles("second")
        let (tools, ensurer) = connections([connected(ToolConnection("a")), connected(ToolConnection("b"))])
        let files = ["a": first, "b": second]
        let tool = M5SelfHealingTool<M5FilesBundle> { fresh in
            let name = try await tools.toolObject(serverID: "s1", tool: "files", fresh: fresh) {
                try await $0.openSFTPClientObject()
            } as? String
            let backend = files[name ?? ""]!
            return M5FilesBundle(browser: backend, preview: backend)
        }
        let model = FileBrowserModel(backend: M5ReconnectingFileBackend(tool: tool), startPath: "/srv")
        await model.load()
        XCTAssertEqual(model.state, .loaded)
        first.dead = true
        await model.retry()
        XCTAssertEqual(model.state, .loaded, "Retry after the channel died must load from a fresh client")
        XCTAssertEqual(second.lists, 1)
        let ended = await ensurer.ended
        XCTAssertTrue(ended.contains(filesKey))
        let calls = await ensurer.calls
        XCTAssertEqual(calls.last?.entry, .retry)
    }

    /// No Retry at all: the next call on a dead channel (pull to refresh) replaces it by itself, evicting first.
    func testDeadChannelSeenByACallIsReplacedAutomatically() async throws {
        let first = ChannelFiles("first")
        let second = ChannelFiles("second")
        let (tools, ensurer) = connections([connected(ToolConnection("a")), connected(ToolConnection("b"))])
        let files = ["a": first, "b": second]
        let tool = M5SelfHealingTool<M5FilesBundle> { fresh in
            let name = try await tools.toolObject(serverID: "s1", tool: "files", fresh: fresh) {
                try await $0.openSFTPClientObject()
            } as? String
            let backend = files[name ?? ""]!
            return M5FilesBundle(browser: backend, preview: backend)
        }
        let model = FileBrowserModel(backend: M5ReconnectingFileBackend(tool: tool), startPath: "/srv")
        await model.load()
        first.dead = true
        await model.refresh()
        XCTAssertEqual(model.state, .loaded)
        XCTAssertEqual(first.lists, 2)
        XCTAssertEqual(second.lists, 1)
        let ended = await ensurer.ended
        let calls = await ensurer.calls
        XCTAssertEqual(ended, [filesKey])
        XCTAssertEqual(calls.map(\.entry), [.tap, .retry])
    }

    /// The reported bug: Retry kept failing on the same dead client. Now a failure that also fails to reopen once
    /// is recovered by the next explicit Retry (a fresh live client each time), never stuck.
    func testRetryAfterFailedReopenOpensAFreshClientAndSucceeds() async {
        let dead = ChannelFiles("dead", dead: true)
        let good = ChannelFiles("good")
        let attempt = OpenCounter()
        let tool = M5SelfHealingTool<M5FilesBundle> { _ in
            let n = attempt.next()
            if n == 1 { return M5FilesBundle(browser: dead, preview: dead) }
            if n == 2 { throw M5ToolError.unavailable }
            return M5FilesBundle(browser: good, preview: good)
        }
        let model = FileBrowserModel(backend: M5ReconnectingFileBackend(tool: tool), startPath: "/srv")
        await model.load()
        XCTAssertEqual(model.state, .failed(message: model.failedMessage ?? ""))
        await model.retry()
        XCTAssertEqual(model.state, .loaded)
        XCTAssertEqual(good.lists, 1)
        let opens = await tool.opens
        XCTAssertEqual(opens, 3)
    }

    /// A file answer (not found) is not a dead channel: no reopen.
    func testNotFoundDoesNotReopenTheChannel() async throws {
        let only = ChannelFiles("only")
        let tool = M5SelfHealingTool<M5FilesBundle> { _ in M5FilesBundle(browser: only, preview: only) }
        let backend = M5ReconnectingFileBackend(tool: tool)
        do {
            _ = try await backend.stat(path: "/srv/missing.md")
            XCTFail("expected not found")
        } catch FilePreviewError.notFound(let path) {
            XCTAssertEqual(path, "/srv/missing.md")
        }
        let opens = await tool.opens
        XCTAssertEqual(opens, 1)
    }

    /// The preview's Retry also reaches the self-healing client (stat + read on a fresh channel).
    func testPreviewRetryReadsThroughAFreshClient() async {
        let dead = ChannelFiles("dead", dead: true)
        let good = ChannelFiles("good")
        let attempt = OpenCounter()
        let tool = M5SelfHealingTool<M5FilesBundle> { _ in
            let n = attempt.next()
            if n == 1 { return M5FilesBundle(browser: dead, preview: dead) }
            if n == 2 { throw M5ToolError.unavailable }
            return M5FilesBundle(browser: good, preview: good)
        }
        let model = FilePreviewModel(backend: M5ReconnectingFileBackend(tool: tool), directory: "/srv")
        await model.open(RemoteEntry(name: "a.txt", path: "/srv/a.txt", kind: .file))
        guard case .failed = model.state else { return XCTFail("expected failure, got \(model.state)") }
        await model.retry()
        XCTAssertEqual(model.state, .ready)
        XCTAssertEqual(model.draft, "hello")
    }
}

private final class OpenCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func next() -> Int { lock.withLock { value += 1; return value } }
}

private extension FileBrowserModel {
    var failedMessage: String? {
        if case let .failed(message) = state { return message }
        return nil
    }
}
