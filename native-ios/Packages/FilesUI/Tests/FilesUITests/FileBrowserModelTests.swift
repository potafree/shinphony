import Foundation
import XCTest
@testable import FilesUI
import ShinFiles

final class FakeBrowserBackend: FileBrowserBackend, @unchecked Sendable {
    var startPath = "/home/user"
    var dirs: [String: [RemoteEntry]] = [:]
    var deniedPaths: Set<String> = []
    var heldPaths: Set<String> = []
    var uploads: [(local: URL, directory: String)] = []
    var downloads: [(remote: String, local: URL)] = []
    var renames: [(from: String, toName: String)] = []
    var deletes: [String] = []
    var createdFiles: [(name: String, directory: String)] = []
    var createdDirectories: [(name: String, directory: String)] = []
    var createError: Error?
    var uploadTotal: Int64 = 100
    var holdUpload = false
    var onUploadStarted: (() -> Void)?
    var uploadedProgress: [Int64] = []

    private let lock = NSLock()
    private var held: [CheckedContinuation<Void, Never>] = []
    private var uploadContinuations: [CheckedContinuation<Void, Error>] = []

    func list(_ path: String, includeHidden: Bool) async throws -> DirectoryListing {
        if deniedPaths.contains(path) { throw BrowserTestError.denied }
        if heldPaths.contains(path) {
            await withCheckedContinuation { c in lock.withLock { held.append(c) } }
        }
        let p = path == "~" ? startPath : path
        var entries = dirs[p] ?? []
        if !includeHidden { entries.removeAll { $0.name.hasPrefix(".") } }
        return DirectoryListing(path: p, entries: entries)
    }
    func releaseHeld() { lock.withLock { held }.forEach { $0.resume() }; lock.withLock { held = [] } }
    var heldCount: Int { lock.withLock { held.count } }
    var uploadContinuationCount: Int { lock.withLock { uploadContinuations.count } }

    func rename(_ entry: RemoteEntry, to newName: String) async throws {
        lock.withLock { renames.append((entry.path, newName)) }
        if var list = dirs[RemotePath.parent(entry.path)] {
            for i in list.indices where list[i].path == entry.path {
                list[i].name = newName
                list[i].path = RemotePath.sibling(entry.path, newName)
            }
            dirs[RemotePath.parent(entry.path)] = list
        }
    }
    func delete(_ entry: RemoteEntry) async throws {
        lock.withLock { deletes.append(entry.path) }
        let parent = RemotePath.parent(entry.path)
        dirs[parent]?.removeAll { $0.path == entry.path }
    }
    func createFile(named name: String, inDirectory directory: String) async throws -> RemoteEntry {
        if let createError { throw createError }
        let path = RemotePath.join(directory, name)
        lock.withLock { createdFiles.append((name, directory)) }
        dirs[directory, default: []].append(RemoteEntry(name: name, path: path, kind: .file, size: 0))
        return RemoteEntry(name: name, path: path, kind: .file, size: 0)
    }
    func createDirectory(named name: String, inDirectory directory: String) async throws -> RemoteEntry {
        if let createError { throw createError }
        let path = RemotePath.join(directory, name)
        lock.withLock { createdDirectories.append((name, directory)) }
        dirs[directory, default: []].append(RemoteEntry(name: name, path: path, kind: .directory))
        return RemoteEntry(name: name, path: path, kind: .directory)
    }
    func upload(local: URL, toDirectory: String, progress: @escaping @Sendable (Int64) -> Void) async throws {
        lock.withLock { uploads.append((local, toDirectory)) }
        onUploadStarted?()
        if holdUpload {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                lock.withLock { uploadContinuations.append(c) }
            }
        }
        for v in [Int64(25), Int64(50), uploadTotal] { progress(v); lock.withLock { uploadedProgress.append(v) } }
        try Task.checkCancellation()
    }
    func releaseUpload() {
        let cs = lock.withLock { uploadContinuations }
        lock.withLock { uploadContinuations = [] }
        cs.forEach { $0.resume() }
    }
    func download(remotePath: String, toLocal local: URL, progress: @escaping @Sendable (Int64) -> Void) async throws -> URL {
        lock.withLock { downloads.append((remotePath, local)) }
        progress(25); progress(uploadTotal)
        try Data("ok".utf8).write(to: local)
        return local
    }
}

enum BrowserTestError: Error { case denied }

@MainActor
final class FileBrowserModelTests: XCTestCase {
    private func entry(_ name: String, _ kind: RemoteEntryKind, path: String, size: UInt64? = nil, date: Date? = nil) -> RemoteEntry {
        RemoteEntry(name: name, path: path, kind: kind, size: size, modified: date)
    }
    private func base() -> FakeBrowserBackend {
        let b = FakeBrowserBackend()
        let d0 = Date(timeIntervalSince1970: 1000)
        let d1 = Date(timeIntervalSince1970: 2000)
        b.dirs["/home/user"] = [
            entry("zeta.txt", .file, path: "/home/user/zeta.txt", size: 300, date: d0),
            entry("docs", .directory, path: "/home/user/docs"),
            entry("alpha.txt", .file, path: "/home/user/alpha.txt", size: 100, date: d1),
            entry("mid.txt", .file, path: "/home/user/mid.txt", size: 200, date: d0),
            entry(".hidden", .file, path: "/home/user/.hidden", size: 1),
        ]
        b.dirs["/home/user/docs"] = [entry("inner.txt", .file, path: "/home/user/docs/inner.txt", size: 1)]
        return b
    }

    private func waitUntil(_ what: String, _ cond: () async -> Bool) async {
        for _ in 0..<300 {
            if await cond() { return }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("timed out waiting for \(what)")
    }

    func testListingLoadsSortedDirectoriesFirstAndHidesHidden() async {
        let m = FileBrowserModel(backend: base(), startPath: "~")
        await m.load()
        XCTAssertEqual(m.state, .loaded)
        XCTAssertEqual(m.currentPath, "/home/user")
        XCTAssertEqual(m.visibleEntries.map(\.name), ["docs", "alpha.txt", "mid.txt", "zeta.txt"])
    }

    func testEmptyDirectoryState() async {
        let b = base(); b.dirs["/home/user"] = []
        let m = FileBrowserModel(backend: b, startPath: "/home/user")
        await m.load()
        XCTAssertEqual(m.state, .empty)
        XCTAssertTrue(m.visibleEntries.isEmpty)
    }

    func testErrorStateKeepsPreviousListingVisible() async {
        let b = base(); b.deniedPaths = ["/home/user/docs"]
        let m = FileBrowserModel(backend: b, startPath: "/home/user")
        await m.load(); let before = m.visibleEntries
        await m.open(m.entry(named: "docs")!)
        XCTAssertEqual(m.currentPath, "/home/user")
        XCTAssertEqual(m.visibleEntries, before)
        if case .failed = m.state {} else { XCTFail("expected failed, got \(m.state)") }
    }

    func testNavigationAndBreadcrumbs() async {
        let m = FileBrowserModel(backend: base(), startPath: "/home/user")
        await m.load()
        await m.open(m.entry(named: "docs")!)
        XCTAssertEqual(m.currentPath, "/home/user/docs")
        XCTAssertEqual(m.ancestors, ["/", "/home", "/home/user", "/home/user/docs"])
        await m.goToAncestor("/home/user")
        XCTAssertEqual(m.currentPath, "/home/user")
        await m.goUp()
        XCTAssertEqual(m.currentPath, "/home")
    }

    func testSortByNameSizeAndDateAscDesc() async {
        let m = FileBrowserModel(backend: base(), startPath: "/home/user")
        await m.load()
        m.setSort(.size, ascending: true)
        XCTAssertEqual(m.visibleEntries.filter { !$0.isDirectory }.map(\.name), ["alpha.txt", "mid.txt", "zeta.txt"])
        m.setSort(.size, ascending: false)
        XCTAssertEqual(m.visibleEntries.filter { !$0.isDirectory }.map(\.name), ["zeta.txt", "mid.txt", "alpha.txt"])
        m.setSort(.date, ascending: true)
        XCTAssertEqual(m.visibleEntries.filter { !$0.isDirectory }.map(\.name), ["mid.txt", "zeta.txt", "alpha.txt"])
        m.setSort(.name, ascending: true)
        XCTAssertEqual(m.visibleEntries.map(\.name), ["docs", "alpha.txt", "mid.txt", "zeta.txt"])
    }

    func testPullToRefreshReloadsCurrentPath() async {
        let b = base()
        let m = FileBrowserModel(backend: b, startPath: "/home/user")
        await m.load()
        b.dirs["/home/user"]?.append(entry("new.txt", .file, path: "/home/user/new.txt", size: 9))
        await m.refresh()
        XCTAssertTrue(m.visibleEntries.contains { $0.name == "new.txt" })
        XCTAssertEqual(m.currentPath, "/home/user")
    }

    func testLateStaleListingDoesNotOverwriteNewerFolder() async {
        let b = base(); b.heldPaths = ["/home/user/docs"]
        let m = FileBrowserModel(backend: b, startPath: "/home/user")
        await m.load()
        let slow = Task { await m.load("/home/user/docs") }
        await waitUntil("held listing") { b.heldCount > 0 }
        // newer request wins while slow is in flight
        await m.load("/home/user")
        b.releaseHeld()
        await slow.value
        XCTAssertEqual(m.currentPath, "/home/user")
        XCTAssertEqual(m.state, .loaded)
    }

    func testRenameRequiresConfirmationAndUsesNewName() async {
        let b = base()
        let m = FileBrowserModel(backend: b, startPath: "/home/user")
        await m.load()
        let e = m.entry(named: "alpha.txt")!
        m.requestRename(e)
        XCTAssertEqual(m.pendingRename, e)
        XCTAssertTrue(b.renames.isEmpty)
        await m.confirmRename(to: "renamed.txt")
        XCTAssertEqual(b.renames.first?.toName, "renamed.txt")
        XCTAssertNil(m.pendingRename)
        XCTAssertTrue(m.visibleEntries.contains { $0.name == "renamed.txt" })
    }

    func testRenameCollidingWithExistingNameIsRefusedWithoutBackendCall() async {
        let b = base()
        let m = FileBrowserModel(backend: b, startPath: "/home/user")
        await m.load()
        m.requestRename(m.entry(named: "alpha.txt")!)
        await m.confirmRename(to: "zeta.txt")
        XCTAssertTrue(b.renames.isEmpty)
        XCTAssertNotNil(m.pendingRenameError)
        m.cancelRename()
        XCTAssertNil(m.pendingRename)
    }

    func testRenameRejectsEmptySlashAndDotDotButKeepsSignificantWhitespace() async {
        let b = base()
        let m = FileBrowserModel(backend: b, startPath: "/home/user")
        await m.load()
        for bad in ["", "a/b", "..", "."] {
            m.requestRename(m.entry(named: "alpha.txt")!)
            await m.confirmRename(to: bad)
            XCTAssertTrue(b.renames.isEmpty, bad)
            XCTAssertNotNil(m.pendingRenameError, bad)
            m.cancelRename()
        }
        m.requestRename(m.entry(named: "alpha.txt")!)
        await m.confirmRename(to: " lead.txt ")
        XCTAssertEqual(b.renames.first?.toName, " lead.txt ")
    }

    func testDeleteRequiresConfirmationByName() async {
        let b = base()
        let m = FileBrowserModel(backend: b, startPath: "/home/user")
        await m.load()
        let e = m.entry(named: "zeta.txt")!
        m.requestDelete(e)
        XCTAssertEqual(m.pendingDelete?.name, "zeta.txt")
        XCTAssertTrue(b.deletes.isEmpty)
        await m.confirmDelete()
        XCTAssertEqual(b.deletes, ["/home/user/zeta.txt"])
        XCTAssertNil(m.pendingDelete)
        XCTAssertFalse(m.visibleEntries.contains { $0.name == "zeta.txt" })
    }

    func testCancelDeleteMakesNoBackendCall() async {
        let b = base()
        let m = FileBrowserModel(backend: b, startPath: "/home/user")
        await m.load()
        m.requestDelete(m.entry(named: "zeta.txt")!)
        m.cancelDelete()
        XCTAssertTrue(b.deletes.isEmpty)
        XCTAssertNil(m.pendingDelete)
    }

    func testUploadReportsProgressAndKeepsOriginalRootAcrossNavigation() async {
        let b = base(); b.holdUpload = true
        let m = FileBrowserModel(backend: b, startPath: "/home/user")
        await m.load()
        let url = URL(fileURLWithPath: "/tmp/report.pdf")
        let task = Task { await m.startUpload(local: url, total: 100) }
        await waitUntil("held upload") { b.uploadContinuationCount > 0 }
        // navigate away mid-upload
        await m.open(m.entry(named: "docs")!)
        b.releaseUpload()
        await task.value
        XCTAssertEqual(b.uploads.first?.directory, "/home/user")
        XCTAssertEqual(b.uploads.first?.local, url)
        if case .completed(let name) = m.transferState { XCTAssertEqual(name, "report.pdf") } else { XCTFail("\(m.transferState)") }
    }

    func testUploadProgressValuesReachModel() async {
        let b = base()
        let m = FileBrowserModel(backend: b, startPath: "/home/user")
        await m.load()
        await m.startUpload(local: URL(fileURLWithPath: "/tmp/a.bin"), total: 100)
        XCTAssertEqual(b.uploadedProgress, [25, 50, 100])
        if case .completed = m.transferState {} else { XCTFail("\(m.transferState)") }
    }

    func testCancelTransferStopsActiveUpload() async {
        let b = base(); b.holdUpload = true
        let m = FileBrowserModel(backend: b, startPath: "/home/user")
        await m.load()
        let task = Task { await m.startUpload(local: URL(fileURLWithPath: "/tmp/a.bin"), total: 100) }
        await waitUntil("active upload") { if case .active = m.transferState { return true }; return false }
        if case .active = m.transferState {} else { XCTFail("not active: \(m.transferState)") }
        m.cancelTransfer()
        b.releaseUpload()
        await task.value
        XCTAssertEqual(m.transferState, .cancelled)
    }

    func testDownloadReportsProgressAndReturnsLocalURL() async throws {
        let b = base()
        let m = FileBrowserModel(backend: b, startPath: "/home/user")
        await m.load()
        let dest = URL(fileURLWithPath: "/tmp/dl-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: dest) }
        await m.startDownload(m.entry(named: "alpha.txt")!, toLocal: dest)
        XCTAssertEqual(b.downloads.first?.remote, "/home/user/alpha.txt")
        XCTAssertEqual(m.lastDownloadedURL, dest)
        XCTAssertEqual(try String(contentsOf: dest, encoding: .utf8), "ok")
    }

    func testKindIconSymbolGroups() {
        XCTAssertEqual(FileBrowserModel.iconSymbol(forName: "photo.jpg"), "photo")
        XCTAssertEqual(FileBrowserModel.iconSymbol(forName: "clip.mp4"), "film")
        XCTAssertEqual(FileBrowserModel.iconSymbol(forName: "snd.mp3"), "music.note")
        XCTAssertEqual(FileBrowserModel.iconSymbol(forName: "arc.zip"), "archivebox")
        XCTAssertEqual(FileBrowserModel.iconSymbol(forName: "code.swift"), "doc.text")
        XCTAssertEqual(FileBrowserModel.iconSymbol(forName: "plain"), "doc")
        XCTAssertEqual(FileBrowserModel.iconSymbol(for: entry("d", .directory, path: "/d")), "folder")
        XCTAssertEqual(FileBrowserModel.iconSymbol(for: entry("l", .symlink, path: "/l")), "link")
    }

    func testFormattedSize() {
        XCTAssertEqual(FileBrowserModel.formattedSize(512), "512 B")
        XCTAssertEqual(FileBrowserModel.formattedSize(2048), "2 KB")
        XCTAssertEqual(FileBrowserModel.formattedSize(3 * 1024 * 1024), "3 MB")
    }
}
