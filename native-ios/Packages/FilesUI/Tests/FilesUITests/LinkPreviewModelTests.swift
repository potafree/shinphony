import Foundation
import XCTest
@testable import FilesUI
import ShinFiles

// #958 PR D: stat-first preview (F7), the image cache key (SR-A4), line targets and #960 preview Retry.

/// A preview backend with `stat` and a read counter.
final class StatPreviewBackend: FilePreviewBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var files: [String: (data: Data, modified: Date)] = [:]
    private var directories: Set<String> = []
    private var sizes: [String: UInt64] = [:]
    private var _reads: [String] = []
    private var _stats: [String] = []
    private var _reconnects = 0

    var reads: [String] { lock.withLock { _reads } }
    var stats: [String] { lock.withLock { _stats } }
    var reconnects: Int { lock.withLock { _reconnects } }

    func file(_ path: String, _ data: Data, modified: Date = Date(timeIntervalSince1970: 1), size: UInt64? = nil) {
        lock.withLock {
            files[path] = (data, modified)
            sizes[path] = size ?? UInt64(data.count)
        }
    }

    func directory(_ path: String) { lock.withLock { _ = directories.insert(path) } }

    func credential() async throws -> String? { nil }

    func readBytes(path: String, secret: String?) async throws -> Data {
        try lock.withLock {
            _reads.append(path)
            guard let file = files[path] else { throw FilePreviewError.notFound(path) }
            return file.data
        }
    }

    func writeText(path: String, content: String, secret: String?) async throws {}
    func createFile(path: String, secret: String?) async throws {}

    func stat(path: String) async throws -> RemoteEntry {
        try lock.withLock {
            _stats.append(path)
            if directories.contains(path) {
                return RemoteEntry(name: RemotePath.fileName(path), path: path, kind: .directory)
            }
            guard let file = files[path] else { throw FilePreviewError.notFound(path) }
            return RemoteEntry(name: RemotePath.fileName(path), path: path, kind: .file, size: sizes[path],
                               modified: file.modified)
        }
    }

    func reconnectPreview() async { lock.withLock { _reconnects += 1 } }
}

@MainActor
final class LinkPreviewModelTests: XCTestCase {
    private let png = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAFBQIAX8jx0gAAAABJRU5ErkJggg==")!

    private func link(_ path: String) -> RemoteEntry {
        RemoteEntry(name: RemotePath.fileName(path), path: path, kind: .file)
    }

    func testLargeTextFileShowsTooLargeAfterStatWithZeroReads() async {
        let backend = StatPreviewBackend()
        backend.file("/srv/big.log", Data("x".utf8), size: 15 << 20)
        let model = FilePreviewModel(backend: backend, directory: "/srv")
        await model.open(link("/srv/big.log"))
        XCTAssertEqual(backend.stats, ["/srv/big.log"])
        XCTAssertEqual(backend.reads.count, 0, "a 15 MiB text file must not be downloaded")
        XCTAssertTrue(model.isTooLarge)
        XCTAssertFalse(model.isEditable, "Too Large hides Edit")
        XCTAssertEqual(model.state, .ready)
        XCTAssertNotNil(model.errorMessage)
    }

    func testStatDirectoryHandsOffToFilesWithoutReading() async {
        let backend = StatPreviewBackend()
        backend.directory("/srv/App.xcodeproj")
        let model = FilePreviewModel(backend: backend, directory: "/srv")
        var handedOff: RemoteEntry?
        model.onDirectory = { handedOff = $0 }
        await model.open(link("/srv/App.xcodeproj"))
        XCTAssertEqual(handedOff?.path, "/srv/App.xcodeproj")
        XCTAssertEqual(backend.reads.count, 0)
        XCTAssertEqual(model.state, .idle)
    }

    func testNotFoundIsReadOnlyAndNamesTheResolvedPath() async {
        let backend = StatPreviewBackend()
        let model = FilePreviewModel(backend: backend, directory: "/srv")
        await model.open(link("/srv/docs/missing.md"))
        XCTAssertEqual(model.notFoundPath, "/srv/docs/missing.md")
        XCTAssertFalse(model.isEditable, "Not Found hides Edit")
        XCTAssertEqual(backend.reads.count, 0)
        XCTAssertTrue(model.errorMessage?.contains("/srv/docs/missing.md") == true)
        model.showNotFound(path: "/srv/other.md")
        XCTAssertEqual(model.notFoundPath, "/srv/other.md")
        XCTAssertFalse(model.isEditable)
    }

    func testLinkPreviewNeverCreatesFiles() async {
        let backend = StatPreviewBackend()
        let model = FilePreviewModel(backend: backend, directory: "/srv")
        model.allowsEditing = false
        await model.createFile(named: "new.md")
        XCTAssertNil(model.current)
        XCTAssertEqual(backend.stats.count, 0)
    }

    func testLineTargetIsKeptForTheView() async {
        let backend = StatPreviewBackend()
        backend.file("/srv/a.swift", Data("one\ntwo\nthree\n".utf8))
        let model = FilePreviewModel(backend: backend, directory: "/srv")
        await model.open(link("/srv/a.swift"), lineTarget: FilePreviewLineTarget(start: 2))
        XCTAssertEqual(model.lineTarget, FilePreviewLineTarget(start: 2))
        XCTAssertEqual(model.lineTarget?.utf16Range(in: model.draft), NSRange(location: 4, length: 3))
        XCTAssertEqual(FilePreviewLineTarget(start: 2, end: 3).utf16Range(in: model.draft), NSRange(location: 4, length: 9))
        XCTAssertEqual(FilePreviewLineTarget(start: 3).utf16Range(in: "a\nb\nlast"), NSRange(location: 4, length: 4))
        XCTAssertNil(FilePreviewLineTarget(start: 9).utf16Range(in: "a\nb"))
        XCTAssertEqual(FilePreviewLineTarget(start: 42).label, "L42")
        XCTAssertEqual(FilePreviewLineTarget(start: 10, end: 20).label, "L10–20")
    }

    func testRetryReconnectsTheBackendAndReadsAgain() async {
        let backend = StatPreviewBackend()
        let model = FilePreviewModel(backend: backend, directory: "/srv")
        await model.open(link("/srv/late.txt"))
        XCTAssertNotNil(model.notFoundPath)
        backend.file("/srv/late.txt", Data("here".utf8))
        await model.retry()
        XCTAssertEqual(backend.reconnects, 1)
        XCTAssertNil(model.notFoundPath)
        XCTAssertEqual(model.draft, "here")
    }

    // MARK: SR-A4 image cache

    func testImageCacheIsolatesComputersAndRereadsARegeneratedImage() async {
        let cache = ImagePreviewCache()
        let a = StatPreviewBackend()
        let b = StatPreviewBackend()
        a.file("/tmp/out.png", png, modified: Date(timeIntervalSince1970: 10))
        b.file("/tmp/out.png", png + Data([0]), modified: Date(timeIntervalSince1970: 10))
        let onA = FilePreviewModel(backend: a, directory: "/tmp", imageCache: cache, serverID: "a")
        await onA.open(link("/tmp/out.png"))
        let onB = FilePreviewModel(backend: b, directory: "/tmp", imageCache: cache, serverID: "b")
        await onB.open(link("/tmp/out.png"))
        XCTAssertEqual(onB.imageData, png + Data([0]), "the same path on another computer is not served from cache")
        XCTAssertEqual(b.reads.count, 1)

        let again = FilePreviewModel(backend: a, directory: "/tmp", imageCache: cache, serverID: "a")
        await again.open(link("/tmp/out.png"))
        XCTAssertEqual(a.reads.count, 1, "an unchanged picture is served from cache")

        a.file("/tmp/out.png", png + Data([1, 2]), modified: Date(timeIntervalSince1970: 20))
        let regenerated = FilePreviewModel(backend: a, directory: "/tmp", imageCache: cache, serverID: "a")
        await regenerated.open(link("/tmp/out.png"))
        XCTAssertEqual(regenerated.imageData, png + Data([1, 2]), "a regenerated picture is read again")
        XCTAssertEqual(a.reads.count, 2)
        XCTAssertEqual(cache.count, 2, "the stale read of a/out.png is replaced, not kept")
    }

    func testImageCacheEvictsLeastRecentlyUsedPast24EntriesOr32MiB() {
        let cache = ImagePreviewCache()
        XCTAssertEqual(cache.maxEntries, 24)
        XCTAssertEqual(cache.maxBytes, 32 << 20)
        func key(_ i: Int) -> ImagePreviewCacheKey {
            ImagePreviewCacheKey(serverID: "s", path: "/p/\(i).png", size: 1, modified: nil)
        }
        for i in 0 ..< 24 { cache.insert(Data([UInt8(i)]), for: key(i)) }
        _ = cache.data(for: key(0))
        cache.insert(Data([99]), for: key(24))
        XCTAssertEqual(cache.count, 24)
        XCTAssertNotNil(cache.data(for: key(0)), "recently used survives")
        XCTAssertNil(cache.data(for: key(1)), "least recently used goes first")

        let bytes = ImagePreviewCache()
        let tenMiB = Data(count: 10 << 20)
        for i in 0 ..< 4 { bytes.insert(tenMiB, for: key(i)) }
        XCTAssertEqual(bytes.count, 3)
        XCTAssertLessThanOrEqual(bytes.totalBytes, 32 << 20)
        XCTAssertNil(bytes.data(for: key(0)))
        bytes.insert(Data(count: 33 << 20), for: key(9))
        XCTAssertNil(bytes.data(for: key(9)), "a picture over the whole budget is not cached")
    }
}

/// #960: a browser seam that fails until it is reconnected (a dead SFTP channel).
private final class ReconnectingBrowser: FileBrowserBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var connected = false
    private var _reconnects = 0
    var reconnects: Int { lock.withLock { _reconnects } }

    func list(_ path: String, includeHidden: Bool) async throws -> DirectoryListing {
        guard lock.withLock({ connected }) else { throw BrowserTestError.denied }
        return DirectoryListing(path: path, entries: [RemoteEntry(name: "a", path: path + "/a", kind: .file)])
    }
    func reconnect() async { lock.withLock { connected = true; _reconnects += 1 } }
    func rename(_ entry: RemoteEntry, to newName: String) async throws {}
    func delete(_ entry: RemoteEntry) async throws {}
    func upload(local: URL, toDirectory: String, progress: @escaping @Sendable (Int64) -> Void) async throws {}
    func download(remotePath: String, toLocal: URL, progress: @escaping @Sendable (Int64) -> Void) async throws -> URL { toLocal }
}

@MainActor
final class FileBrowserRetryReconnectTests: XCTestCase {
    func testRetryReconnectsTheBackendBeforeListing() async {
        let backend = ReconnectingBrowser()
        let model = FileBrowserModel(backend: backend, startPath: "/srv")
        await model.load()
        guard case .failed = model.state else { return XCTFail("\(model.state)") }
        await model.retry()
        XCTAssertEqual(backend.reconnects, 1)
        XCTAssertEqual(model.state, .loaded)
    }

    func testNavigateSetsTheHighlightForTheListing() async {
        let backend = ReconnectingBrowser()
        await backend.reconnect()
        let model = FileBrowserModel(backend: backend, startPath: "/srv")
        await model.navigate(to: "/srv/docs", highlight: "/srv/docs/a")
        XCTAssertEqual(model.currentPath, "/srv/docs")
        XCTAssertEqual(model.highlightedPath, "/srv/docs/a")
        model.clearHighlight()
        XCTAssertNil(model.highlightedPath)
    }
}
