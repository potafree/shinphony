import Foundation
import XCTest
@testable import ShinFiles

private struct Injected: Error, Equatable { let what: String }

final class FakeAtomicBackend: AtomicWriteBackend, @unchecked Sendable {
    typealias Handle = String
    var files: [String: Data] = ["/data/file": Data("original".utf8)]
    var modes: [String: UInt32] = ["/data/file": 0o100600]
    var opened: [String] = []
    var removed: [String] = []
    var failOpen = false
    var failWrite = false
    var failFsync = false
    var failClose = false
    var failRename = false
    var failCleanup = false
    var fsyncUnsupported = false
    var onBeforeRename: (() -> Void)?

    private func locked<T>(_ body: () throws -> T) rethrows -> T { try body() }

    func statForAtomicWrite(_ path: String) async throws -> AtomicStat? {
        try locked {
            guard files[path] != nil else { return nil }
            let mode = modes[path] ?? 0o100644
            let kind: RemoteEntryKind = (mode & 0o170000) == 0o040000 ? .directory : (mode & 0o170000) == 0o120000 ? .symlink : (mode & 0o170000) == 0o100000 ? .file : .other
            return AtomicStat(kind: kind, permissions: mode)
        }
    }

    func openExclusive(_ path: String, permissions: UInt32) async throws -> String {
        try locked {
            if files[path] != nil || failOpen { throw Injected(what: "exists") }
            files[path] = Data()
            modes[path] = 0o100000 | permissions
            opened.append(path)
            return path
        }
    }

    func writeChunk(_ handle: String, _ data: Data) async throws {
        try locked {
            if failWrite { throw Injected(what: "write") }
            files[handle]?.append(data)
        }
    }

    func fsync(_ handle: String) async throws {
        if fsyncUnsupported { throw AtomicWriteBackendError.fsyncUnsupported }
        if failFsync { throw Injected(what: "fsync") }
    }

    func closeHandle(_ handle: String) async throws {
        if failClose { throw Injected(what: "close") }
    }

    func renameReplacing(_ from: String, _ to: String) async throws {
        onBeforeRename?()
        try locked {
            if failRename { throw Injected(what: "rename") }
            files[to] = files.removeValue(forKey: from)
            modes[to] = modes.removeValue(forKey: from)
        }
    }

    func renameNoReplace(_ from: String, _ to: String) async throws {
        if files[to] != nil { throw Injected(what: "exists") }
        try await renameReplacing(from, to)
    }

    func removeFile(_ path: String) async throws {
        removed.append(path)
        if failCleanup { throw Injected(what: "cleanup") }
        files.removeValue(forKey: path)
        modes.removeValue(forKey: path)
    }
}

private func stream(_ chunks: [Data]) -> AsyncThrowingStream<Data, Error> {
    AsyncThrowingStream { continuation in
        for chunk in chunks { continuation.yield(chunk) }
        continuation.finish()
    }
}

final class AtomicWriterTests: XCTestCase {
    func testReplacementPublishesAndPreservesModeWithShinTempName() async throws {
        let backend = FakeAtomicBackend()
        var sawOriginalBeforeRename = false
        backend.onBeforeRename = { sawOriginalBeforeRename = backend.files["/data/file"] == Data("original".utf8) }
        try await AtomicWriter.write(backend: backend, path: "/data/file", chunks: stream([Data("replacement".utf8)]), replaceExisting: true)
        XCTAssertEqual(backend.files, ["/data/file": Data("replacement".utf8)])
        XCTAssertEqual(backend.modes["/data/file"], 0o100600)
        XCTAssertTrue(sawOriginalBeforeRename)
        XCTAssertEqual(backend.opened.count, 1)
        XCTAssertTrue(backend.opened[0].hasPrefix("/data/.file.shin-"))
        XCTAssertTrue(backend.opened[0].hasSuffix(".tmp"))
        XCTAssertTrue(backend.removed.isEmpty)
    }

    func testNewFileWriteNeverTruncatesTargetFirst() async throws {
        let backend = FakeAtomicBackend()
        try await AtomicWriter.write(backend: backend, path: "/data/new", chunks: stream([Data("hi".utf8)]), replaceExisting: false)
        XCTAssertEqual(backend.files["/data/new"], Data("hi".utf8))
        XCTAssertEqual(backend.files["/data/file"], Data("original".utf8))
        XCTAssertTrue(backend.opened[0].hasPrefix("/data/.new.shin-"))
    }

    func testWriteFailureAtWriteStepLeavesTargetUntouched() async throws {
        let backend = FakeAtomicBackend(); backend.failWrite = true
        do {
            try await AtomicWriter.write(backend: backend, path: "/data/file", chunks: stream([Data("x".utf8)]), replaceExisting: true)
            XCTFail()
        } catch { XCTAssertEqual(error as? Injected, Injected(what: "write")) }
        XCTAssertEqual(backend.files, ["/data/file": Data("original".utf8)])
        XCTAssertEqual(backend.removed, backend.opened)
    }

    func testWriteFailureAtFsyncStepLeavesTargetUntouched() async throws {
        let backend = FakeAtomicBackend(); backend.failFsync = true
        do {
            try await AtomicWriter.write(backend: backend, path: "/data/file", chunks: stream([Data("x".utf8)]), replaceExisting: true)
            XCTFail()
        } catch { XCTAssertEqual(error as? Injected, Injected(what: "fsync")) }
        XCTAssertEqual(backend.files, ["/data/file": Data("original".utf8)])
    }

    func testWriteFailureAtRenameStepLeavesTargetUntouched() async throws {
        let backend = FakeAtomicBackend(); backend.failRename = true
        do {
            try await AtomicWriter.write(backend: backend, path: "/data/file", chunks: stream([Data("x".utf8)]), replaceExisting: true)
            XCTFail()
        } catch { XCTAssertEqual(error as? Injected, Injected(what: "rename")) }
        XCTAssertEqual(backend.files, ["/data/file": Data("original".utf8)])
        XCTAssertFalse(backend.files.keys.contains { $0.contains(".shin-") })
    }

    func testWriteFailureAtCloseStepAndCleanupFailureLeaveTargetUntouched() async throws {
        for failing in ["close", "cleanup"] {
            let backend = FakeAtomicBackend()
            backend.failClose = failing == "close"
            backend.failCleanup = failing == "cleanup"
            let chunks = AsyncThrowingStream<Data, Error> { c in
                c.yield(Data("partial".utf8))
                if failing == "cleanup" { c.finish(throwing: Injected(what: "source")) } else { c.finish() }
            }
            do {
                try await AtomicWriter.write(backend: backend, path: "/data/file", chunks: chunks, replaceExisting: true)
                XCTFail(failing)
            } catch { XCTAssertNotNil(error) }
            XCTAssertEqual(backend.files["/data/file"], Data("original".utf8), failing)
            XCTAssertFalse(backend.removed.contains("/data/file"), failing)
        }
    }

    func testFailedExclusiveTempOpenDoesNotRemoveAnyFile() async throws {
        let backend = FakeAtomicBackend(); backend.failOpen = true
        do {
            try await AtomicWriter.write(backend: backend, path: "/data/file", chunks: stream([Data("new".utf8)]), replaceExisting: true)
            XCTFail()
        } catch { XCTAssertEqual(error as? Injected, Injected(what: "exists")) }
        XCTAssertTrue(backend.removed.isEmpty)
        XCTAssertEqual(backend.files["/data/file"], Data("original".utf8))
    }

    func testNewUploadRefusesUnconfirmedCollision() async throws {
        let backend = FakeAtomicBackend()
        do {
            try await AtomicWriter.write(backend: backend, path: "/data/file", chunks: stream([Data("new".utf8)]), replaceExisting: false)
            XCTFail()
        } catch { XCTAssertEqual(error as? ShinFilesError, .fileExists("/data/file")) }
        XCTAssertEqual(backend.files["/data/file"], Data("original".utf8))
        XCTAssertTrue(backend.opened.isEmpty)
    }

    func testSymlinkIsNotSilentlyReplaced() async throws {
        let backend = FakeAtomicBackend()
        backend.modes["/data/file"] = 0xa1ff
        do {
            try await AtomicWriter.write(backend: backend, path: "/data/file", chunks: stream([Data("new".utf8)]), replaceExisting: true)
            XCTFail()
        } catch { XCTAssertEqual(error as? ShinFilesError, .notRegularFile("/data/file")) }
        XCTAssertTrue(backend.opened.isEmpty)
    }

    func testFsyncUnsupportedIsTolerated() async throws {
        let backend = FakeAtomicBackend(); backend.fsyncUnsupported = true
        try await AtomicWriter.write(backend: backend, path: "/data/file", chunks: stream([Data("ok".utf8)]), replaceExisting: true)
        XCTAssertEqual(backend.files["/data/file"], Data("ok".utf8))
    }

    func testTemporaryPathIsSiblingWithShinNaming() {
        let temp = AtomicWriter.temporaryPath(for: "/a/b/file.txt")
        XCTAssertTrue(temp.hasPrefix("/a/b/.file.txt.shin-"))
        XCTAssertTrue(temp.hasSuffix(".tmp"))
        XCTAssertEqual(AtomicWriter.temporaryPath(for: "file.txt").hasPrefix(".file.txt.shin-"), true)
    }
}
