import Foundation
import XCTest
@testable import FilesUI
import ShinFiles
import ShinModels

final class FakePickerBackend: RemoteDirectoryBackend, @unchecked Sendable {
    var home = "/home/user"
    var dirs: [String: [RawDirectoryEntry]] = [:]
    var canonicalByInput: [String: String] = [:]
    var deniedPaths: Set<String> = []
    var disconnectedPaths: Set<String> = []
    var heldPaths: Set<String> = []

    private let lock = NSLock()
    private var heldContinuations: [CheckedContinuation<Void, Never>] = []

    func realPath(_ path: String) async throws -> String {
        if path == "." || path == "~" { return home }
        if path.hasPrefix("~/") { return home + String(path.dropFirst(1)) }
        if let mapped = canonicalByInput[path] { return mapped }
        if path.contains("..") {
            var parts: [String] = []
            for part in path.split(separator: "/", omittingEmptySubsequences: true) {
                if part == ".." { _ = parts.popLast() } else { parts.append(String(part)) }
            }
            return "/" + parts.joined(separator: "/")
        }
        return path
    }

    func listRaw(_ path: String) async throws -> [RawDirectoryEntry] {
        if deniedPaths.contains(path) { throw DirectoryPickerError.permissionDenied(path) }
        if disconnectedPaths.contains(path) { throw DirectoryPickerError.disconnected(path) }
        if heldPaths.contains(path) {
            await withCheckedContinuation { continuation in
                lock.withLock { heldContinuations.append(continuation) }
            }
        }
        return dirs[path] ?? []
    }

    func releaseHeld() {
        let continuations = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            let taken = heldContinuations
            heldContinuations = []
            return taken
        }
        continuations.forEach { $0.resume() }
    }
}

final class FakeRecentsStore: DirectoryPickerRecentsStore, @unchecked Sendable {
    private let lock = NSLock()
    private var history: FilesRootHistory
    private(set) var saved: [FilesRootHistory] = []

    init(history: FilesRootHistory = FilesRootHistory()) { self.history = history }

    func loadHistory() async -> FilesRootHistory { lock.withLock { history } }

    func saveHistory(_ newHistory: FilesRootHistory) async {
        lock.withLock {
            history = newHistory
            saved.append(newHistory)
        }
    }

    var current: FilesRootHistory { lock.withLock { history } }
}

@MainActor
final class DirectoryPickerModelTests: XCTestCase {
    private func server(_ backend: FakePickerBackend, id: String = "s1") -> DirectoryPickerServer {
        let lister = DirectoryLister(backend: backend)
        return DirectoryPickerServer(
            id: id,
            list: { path, includeHidden in try await lister.load(path, includeHidden: includeHidden) },
            realPath: { path in try await backend.realPath(path) }
        )
    }

    private func baseBackend() -> FakePickerBackend {
        let backend = FakePickerBackend()
        backend.dirs["/home/user"] = [
            RawDirectoryEntry(name: "docs", kind: .directory),
            RawDirectoryEntry(name: "notes.txt", kind: .file),
            RawDirectoryEntry(name: ".hidden", kind: .file),
            RawDirectoryEntry(name: ".hdir", kind: .directory),
        ]
        backend.dirs["/home/user/docs"] = [RawDirectoryEntry(name: "inner", kind: .directory)]
        backend.dirs["/home"] = [RawDirectoryEntry(name: "user", kind: .directory)]
        backend.dirs["/"] = [RawDirectoryEntry(name: "home", kind: .directory)]
        return backend
    }

    func testCanonicalTildeStartChoosesHomeWithoutTilde() async throws {
        let model = DirectoryPickerModel(server: server(baseBackend()), options: DirectoryPickerOptions())
        await model.load("~")
        XCTAssertEqual(model.currentPath, "/home/user")
        let chosen = try await model.choose()
        XCTAssertEqual(chosen, "/home/user")
        XCTAssertFalse(chosen.contains("~"))
    }

    func testCanonicalDotDotChooseHasNoDotDot() async throws {
        let backend = baseBackend()
        backend.dirs["/home/other"] = []
        let model = DirectoryPickerModel(server: server(backend), options: DirectoryPickerOptions())
        await model.load("/home/user/../other")
        XCTAssertEqual(model.currentPath, "/home/other")
        let chosen = try await model.choose()
        XCTAssertEqual(chosen, "/home/other")
        XCTAssertFalse(chosen.split(separator: "/").contains(".."))
        XCTAssertFalse(chosen.contains("//"))
    }

    func testCanonicalSymlinkChooseReturnsResolvedTarget() async throws {
        let backend = baseBackend()
        backend.dirs["/real/target"] = [RawDirectoryEntry(name: "inside", kind: .directory)]
        backend.canonicalByInput["/home/user/link"] = "/real/target"
        backend.dirs["/home/user"] = [RawDirectoryEntry(name: "link", kind: .symlink, symlinkTarget: "/real/target")]
        let model = DirectoryPickerModel(server: server(backend), options: DirectoryPickerOptions())
        await model.load("/home/user")
        let link = try XCTUnwrap(model.visibleEntries.first)
        XCTAssertTrue(model.isSelectable(link))
        await model.open(link)
        XCTAssertEqual(model.currentPath, "/real/target")
        let chosen = try await model.choose()
        XCTAssertEqual(chosen, "/real/target")
    }

    func testRecentOrderMostRecentFirst() async throws {
        let store = FakeRecentsStore()
        let backend = baseBackend()
        backend.dirs["/a"] = []
        backend.dirs["/b"] = []
        backend.dirs["/c"] = []
        let model = DirectoryPickerModel(server: server(backend), options: DirectoryPickerOptions(recentsStore: store))
        await model.loadRecents()
        for path in ["/a", "/b", "/c"] {
            await model.load(path)
            _ = try await model.choose()
        }
        XCTAssertEqual(model.recentsVisible, ["/c", "/b", "/a"])
    }

    func testRecentCapOfFiveAndMoveToFrontOnRechoose() async throws {
        let store = FakeRecentsStore()
        let backend = baseBackend()
        for index in 0..<7 { backend.dirs["/r\(index)"] = [] }
        let model = DirectoryPickerModel(server: server(backend), options: DirectoryPickerOptions(recentsStore: store))
        await model.loadRecents()
        for index in 0..<7 {
            await model.load("/r\(index)")
            _ = try await model.choose()
        }
        XCTAssertEqual(model.recentsVisible.count, 5)
        XCTAssertEqual(model.recentsVisible.first, "/r6")
        await model.load("/r3")
        _ = try await model.choose()
        XCTAssertEqual(model.recentsVisible.first, "/r3")
        XCTAssertEqual(model.recentsVisible.count, 5)
    }

    func testRecentPerServerAndPersistedThroughStore() async throws {
        let seeded = FilesRootHistory(rootsByServer: [
            "s1": ["/srv/old", "/srv/stale"],
            "s2": ["/other"],
        ])
        let store = FakeRecentsStore(history: seeded)
        let backend = baseBackend()
        let model = DirectoryPickerModel(server: server(backend, id: "s1"), options: DirectoryPickerOptions(recentsStore: store))
        await model.loadRecents()
        XCTAssertEqual(model.recentsVisible, ["/srv/old", "/srv/stale"])
        backend.dirs["/srv/new"] = []
        await model.load("/srv/new")
        _ = try await model.choose()
        XCTAssertEqual(store.current.roots(forServer: "s1").first, "/srv/new")
        XCTAssertEqual(store.current.roots(forServer: "s2"), ["/other"])
        XCTAssertEqual(store.saved.last?.roots(forServer: "s1").first, "/srv/new")
    }

    func testFilesRootsPersistAsBoundedPerServerMRUHistory() async throws {
        let store = FakeRecentsStore(history: FilesRootHistory(rootsByServer: [
            "production": ["/srv/old", "/srv/stale"],
            "removed-server": ["/should/be/dropped"],
        ]))
        let backend = baseBackend()
        let model = DirectoryPickerModel(server: server(backend, id: "production"), options: DirectoryPickerOptions(recentsStore: store))
        await model.loadRecents()
        XCTAssertEqual(model.recentsVisible, ["/srv/old", "/srv/stale"])
        for index in 0..<7 {
            backend.dirs["/srv/\(index)"] = []
            await model.load("/srv/\(index)")
            _ = try await model.choose()
        }
        backend.dirs["/srv/3"] = []
        await model.load("/srv/3/")
        _ = try await model.choose()
        XCTAssertEqual(model.recentsVisible, ["/srv/3", "/srv/6", "/srv/5", "/srv/4", "/srv/2"])
        XCTAssertEqual(model.recentsVisible.count, 5)
        XCTAssertEqual(store.current.roots(forServer: "production").first, "/srv/3")
        let restored = DirectoryPickerModel(server: server(backend, id: "production"), options: DirectoryPickerOptions(recentsStore: store))
        await restored.loadRecents()
        XCTAssertEqual(restored.recentsVisible, model.recentsVisible)
    }

    func testPermissionDeniedKeepsParentListing() async {
        let backend = baseBackend()
        backend.deniedPaths = ["/home/user/secret"]
        backend.canonicalByInput["/home/user/secret"] = "/home/user/secret"
        backend.dirs["/home/user"] = [
            RawDirectoryEntry(name: "secret", kind: .directory),
            RawDirectoryEntry(name: "docs", kind: .directory),
        ]
        let model = DirectoryPickerModel(server: server(backend), options: DirectoryPickerOptions())
        await model.load("/home/user")
        let before = model.visibleEntries.map(\.name)
        let secret = model.visibleEntries.first { $0.name == "secret" }
        await model.open(secret!)
        XCTAssertEqual(model.currentPath, "/home/user")
        XCTAssertEqual(model.visibleEntries.map(\.name), before)
        XCTAssertEqual(model.state, .failed(message: "Permission denied", permissionDenied: true))
    }

    func testCancelOnNavigateAwayIgnoresLateLoad() async {
        let backend = baseBackend()
        backend.heldPaths = ["/slow"]
        backend.dirs["/slow"] = [RawDirectoryEntry(name: "late", kind: .directory)]
        backend.dirs["/fast"] = [RawDirectoryEntry(name: "quick", kind: .directory)]
        let model = DirectoryPickerModel(server: server(backend), options: DirectoryPickerOptions())
        let slowTask = Task { await model.load("/slow") }
        try? await Task.sleep(nanoseconds: 50_000_000)
        await model.load("/fast")
        XCTAssertEqual(model.currentPath, "/fast")
        backend.releaseHeld()
        await slowTask.value
        XCTAssertEqual(model.currentPath, "/fast")
        XCTAssertEqual(model.visibleEntries.map(\.name), ["quick"])
    }

    func testLoadingIndicatorNotShownForFastLoad() async {
        let backend = baseBackend()
        let sleepGate = SleepGate()
        let model = DirectoryPickerModel(
            server: server(backend),
            options: DirectoryPickerOptions(),
            sleep: { _ in await sleepGate.wait() }
        )
        await model.load("/home/user")
        XCTAssertFalse(model.showsLoadingIndicator)
        XCTAssertEqual(model.state, .loaded)
        await sleepGate.release()
        XCTAssertFalse(model.showsLoadingIndicator)
    }

    func testLoadingIndicatorShownForSlowLoadAfterDelay() async {
        let backend = baseBackend()
        backend.heldPaths = ["/home/user"]
        let sleepGate = SleepGate()
        let model = DirectoryPickerModel(
            server: server(backend),
            options: DirectoryPickerOptions(),
            sleep: { _ in await sleepGate.wait() }
        )
        let loadTask = Task { await model.load("/home/user") }
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertFalse(model.showsLoadingIndicator)
        await sleepGate.release()
        for _ in 0..<100 where !model.showsLoadingIndicator {
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTAssertTrue(model.showsLoadingIndicator)
        backend.releaseHeld()
        await loadTask.value
        XCTAssertFalse(model.showsLoadingIndicator)
        XCTAssertEqual(model.state, .loaded)
    }

    func testHiddenToggleFiltersAndShowsHiddenEntries() async {
        let model = DirectoryPickerModel(server: server(baseBackend()), options: DirectoryPickerOptions())
        await model.load("/home/user")
        XCTAssertEqual(model.visibleEntries.map(\.name), ["docs"])
        await model.setIncludeHidden(true)
        XCTAssertEqual(Set(model.visibleEntries.map(\.name)), [".hdir", "docs"])
    }

    func testFilesShownDimmedAndUnselectableBehindFlag() async {
        let backend = baseBackend()
        let foldersOnly = DirectoryPickerModel(server: server(backend), options: DirectoryPickerOptions(showFiles: false))
        await foldersOnly.load("/home/user")
        XCTAssertEqual(foldersOnly.visibleEntries.map(\.name), ["docs"])
        let withFiles = DirectoryPickerModel(server: server(backend), options: DirectoryPickerOptions(showFiles: true))
        await withFiles.load("/home/user")
        XCTAssertEqual(Set(withFiles.visibleEntries.map(\.name)), ["docs", "notes.txt"])
        let file = withFiles.visibleEntries.first { $0.name == "notes.txt" }
        let folder = withFiles.visibleEntries.first { $0.name == "docs" }
        XCTAssertEqual(withFiles.isSelectable(file!), false)
        XCTAssertEqual(withFiles.isSelectable(folder!), true)
    }

    func testPathBarAncestorsAndJump() async {
        let backend = baseBackend()
        backend.dirs["/a/b/c"] = []
        backend.dirs["/a"] = [RawDirectoryEntry(name: "b", kind: .directory)]
        let model = DirectoryPickerModel(server: server(backend), options: DirectoryPickerOptions())
        await model.load("/a/b/c")
        XCTAssertEqual(model.ancestors, ["/", "/a", "/a/b", "/a/b/c"])
        await model.jumpToAncestor("/a")
        XCTAssertEqual(model.currentPath, "/a")
        XCTAssertEqual(model.ancestors, ["/", "/a"])
    }

    func testRemoteFolderPickerFiltersFoldersByPrefix() async {
        let backend = baseBackend()
        backend.dirs["/home/user"] = [
            RawDirectoryEntry(name: "apple", kind: .directory),
            RawDirectoryEntry(name: "api", kind: .directory),
            RawDirectoryEntry(name: "banana", kind: .directory),
            RawDirectoryEntry(name: "apricot.txt", kind: .file),
        ]
        let model = DirectoryPickerModel(server: server(backend), options: DirectoryPickerOptions())
        await model.load("/home/user")
        model.filterPrefix = "ap"
        XCTAssertEqual(Set(model.visibleEntries.map(\.name)), ["apple", "api"])
        model.filterPrefix = "zz"
        XCTAssertEqual(model.visibleEntries.map(\.name), [])
    }

    func testEmptyFolderState() async {
        let backend = baseBackend()
        backend.dirs["/empty"] = [RawDirectoryEntry(name: "only.txt", kind: .file)]
        let model = DirectoryPickerModel(server: server(backend), options: DirectoryPickerOptions())
        await model.load("/empty")
        XCTAssertEqual(model.state, .empty)
        XCTAssertEqual(model.currentPath, "/empty")
    }

    func testDisconnectedFailureThenRetrySucceeds() async {
        let backend = baseBackend()
        backend.disconnectedPaths = ["/home/user"]
        let model = DirectoryPickerModel(server: server(backend), options: DirectoryPickerOptions())
        await model.load("/home/user")
        XCTAssertEqual(model.state, .failed(message: "Not connected", permissionDenied: false))
        backend.disconnectedPaths = []
        await model.retry()
        XCTAssertEqual(model.state, .loaded)
        XCTAssertEqual(model.currentPath, "/home/user")
    }

    func testExactlyOnePublicEntryPoint() throws {
        var url = URL(fileURLWithPath: #filePath)
        while url.pathComponents.count > 1 {
            url.deleteLastPathComponent()
            if FileManager.default.fileExists(atPath: url.appendingPathComponent("Packages/FilesUI/Package.swift").path) {
                break
            }
        }
        let sources = url.appendingPathComponent("Packages/FilesUI/Sources/FilesUI")
        let files = try FileManager.default.subpathsOfDirectory(atPath: sources.path)
        var presentCount = 0
        for file in files where file.hasSuffix(".swift") {
            let text = try String(contentsOf: sources.appendingPathComponent(file), encoding: .utf8)
            for line in text.split(separator: "\n") where line.contains("func present(") {
                if line.contains("public") { presentCount += 1 }
            }
        }
        XCTAssertEqual(presentCount, 1)
    }
}


final class SleepGate: @unchecked Sendable {
    private let lock = NSLock()
    private var continuations: [CheckedContinuation<Void, Never>] = []
    private var released = false

    func wait() async {
        await withCheckedContinuation { continuation in
            lock.withLock {
                if released {
                    continuation.resume()
                } else {
                    continuations.append(continuation)
                }
            }
        }
    }

    func release() async {
        let pending = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            released = true
            let taken = continuations
            continuations = []
            return taken
        }
        pending.forEach { $0.resume() }
    }
}
