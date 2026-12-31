import Foundation
@testable import ShinSSH
import XCTest

private struct Injected: Error, Equatable {
    let what: String
}

private final class MemorySFTP: SFTPWriteBackend, @unchecked Sendable {
    private let lock = NSLock()
    var files: [String: Data] = ["/data/file": Data("original".utf8)]
    var modes: [String: UInt32] = ["/data/file": 0o100600]
    var opened: [String] = []
    var removed: [String] = []
    var violations: [String] = []
    var supportsReplace = true
    var failWrite = false
    var failClose = false
    var failRename = false
    var failMetadata = false
    var failFsync = false
    var failOpen = false
    var failCleanup = false
    var onBeforeRename: (() -> Void)?

    func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }

    func lstat(_ path: String) async throws -> SFTPAttributes {
        try locked {
            guard let data = files[path] else { throw SFTPError.status(.noSuchFile, path: path) }
            return SFTPAttributes(size: UInt64(data.count), uid: 1, gid: 1, permissions: modes[path] ?? 0o100644)
        }
    }

    func supportsAtomicReplace(beside path: String) async throws -> Bool {
        locked { supportsReplace }
    }

    func openExclusive(_ path: String, permissions: UInt32) async throws -> String {
        try locked {
            if files[path] != nil || failOpen { throw SFTPError.status(.failure, path: path) }
            files[path] = Data()
            modes[path] = 0o100000 | permissions
            opened.append(path)
            return path
        }
    }

    func fstat(_ file: String) async throws -> SFTPAttributes {
        try await lstat(file)
    }

    func fsetstat(_ file: String, _ attributes: SFTPAttributes) async throws {
        try locked {
            if failMetadata { throw Injected(what: "metadata denied") }
            if let p = attributes.permissions { modes[file] = 0o100000 | (p & 0o7777) }
        }
    }

    func write(_ file: String, _ data: Data, progress: (@Sendable (Int) -> Void)?) async throws {
        try locked {
            if failWrite { throw Injected(what: "disk full") }
            if let original = files["/data/file"], original != Data("original".utf8), file != "/data/file" {
                violations.append("original changed during write")
            }
            files[file, default: Data()].append(data)
        }
        progress?(data.count)
    }

    func fsync(_ file: String) async throws {
        try locked { if failFsync { throw Injected(what: "fsync failed") } }
    }

    func close(_ file: String) async throws {
        try locked { if failClose { throw Injected(what: "close failed") } }
    }

    func renameReplacing(_ from: String, _ to: String) async throws {
        onBeforeRename?()
        try locked {
            if failRename { throw SFTPError.status(.failure, path: from) }
            if !supportsReplace { violations.append("replacing rename without support") }
            files[to] = files.removeValue(forKey: from)
            modes[to] = modes.removeValue(forKey: from)
        }
    }

    func renameNoReplace(_ from: String, _ to: String) async throws {
        try locked {
            if failRename { throw SFTPError.status(.failure, path: from) }
            if files[to] != nil { throw SFTPError.status(.failure, path: to) }
            files[to] = files.removeValue(forKey: from)
            modes[to] = modes.removeValue(forKey: from)
        }
    }

    func remove(_ path: String) async throws {
        try locked {
            removed.append(path)
            if failCleanup { throw Injected(what: "disconnected") }
            files.removeValue(forKey: path)
        }
    }
}

private func bytes(_ text: String) -> AsyncThrowingStream<Data, Error> {
    AsyncThrowingStream { c in
        if !text.isEmpty { c.yield(Data(text.utf8)) }
        c.finish()
    }
}

private func interrupted(_ first: Data) -> AsyncThrowingStream<Data, Error> {
    AsyncThrowingStream { c in
        c.yield(first)
        c.finish(throwing: Injected(what: "source lost"))
    }
}

final class SFTPSafeWriteTests: ShinSSHTestCase {
    func testExclusiveCreateNeverModifiesAnExistingFile() async throws {
        let sftp = MemorySFTP()
        do {
            try await SFTPSafeWrite.createExclusively(sftp, path: "/data/file", contents: bytes(""))
            XCTFail("existing file was opened")
        } catch let e as SFTPError {
            XCTAssertEqual(e, .status(.failure, path: "/data/file"))
        }
        XCTAssertEqual(sftp.files["/data/file"], Data("original".utf8))
        XCTAssertEqual(sftp.removed, [])
    }

    func testExclusiveCreateWorksForANewEmptyFile() async throws {
        let sftp = MemorySFTP()
        try await SFTPSafeWrite.createExclusively(sftp, path: "/data/new", contents: bytes(""))
        XCTAssertEqual(sftp.files["/data/new"], Data())
        XCTAssertEqual(sftp.files["/data/file"], Data("original".utf8))
    }

    func testReplacementPublishesCompleteContentsAndPreserves0600() async throws {
        let sftp = MemorySFTP()
        sftp.onBeforeRename = {
            if sftp.locked({ sftp.files["/data/file"] }) != Data("original".utf8) {
                sftp.locked { sftp.violations.append("published before rename") }
            }
        }
        try await SFTPSafeWrite.write(sftp, path: "/data/file", contents: bytes("replacement"), replaceExisting: true)
        XCTAssertEqual(sftp.files, ["/data/file": Data("replacement".utf8)])
        XCTAssertEqual(sftp.modes["/data/file"], 0o100600)
        XCTAssertEqual(sftp.opened.count, 1)
        XCTAssertTrue(sftp.opened[0].hasPrefix("/data/.shinphony-"), sftp.opened[0])
        XCTAssertTrue(sftp.opened[0].hasSuffix(".part"), sftp.opened[0])
        XCTAssertEqual(sftp.removed, [])
        XCTAssertEqual(sftp.violations, [])
    }

    func testEachFailureLeavesOriginalIntact() async throws {
        for failure in ["write", "close", "rename", "metadata", "fsync", "source", "cleanup"] {
            let sftp = MemorySFTP()
            sftp.failWrite = failure == "write"
            sftp.failClose = failure == "close"
            sftp.failRename = failure == "rename"
            sftp.failMetadata = failure == "metadata"
            sftp.failFsync = failure == "fsync"
            sftp.failCleanup = failure == "cleanup"
            let source = failure == "source" || failure == "cleanup"
                ? interrupted(Data("partial".utf8)) : bytes("partial")
            do {
                try await SFTPSafeWrite.write(sftp, path: "/data/file", contents: source, replaceExisting: true)
                XCTFail("\(failure): no error")
            } catch {
                XCTAssertTrue(error is Injected || error is SFTPError, "\(failure): \(error)")
            }
            XCTAssertEqual(sftp.files["/data/file"], Data("original".utf8), failure)
            XCTAssertFalse(sftp.removed.contains("/data/file"), failure)
            XCTAssertEqual(sftp.violations, [], failure)
            if failure != "cleanup" {
                XCTAssertEqual(Array(sftp.files.keys), ["/data/file"], failure)
            }
        }
    }

    func testFailedExclusiveTempOpenDoesNotRemoveSomebodyElsesFile() async throws {
        let sftp = MemorySFTP()
        sftp.failOpen = true
        do {
            try await SFTPSafeWrite.write(sftp, path: "/data/file", contents: bytes("new"), replaceExisting: true)
            XCTFail("no error")
        } catch let e as SFTPError {
            guard case .status(.failure, _) = e else { return XCTFail("\(e)") }
        }
        XCTAssertEqual(sftp.removed, [])
    }

    func testUnsupportedAtomicRenameFailsBeforeWriting() async throws {
        let sftp = MemorySFTP()
        sftp.supportsReplace = false
        do {
            try await SFTPSafeWrite.write(sftp, path: "/data/file", contents: bytes("new"), replaceExisting: true)
            XCTFail("no error")
        } catch let e as SFTPError {
            XCTAssertEqual(e, .atomicReplaceUnsupported(path: "/data/file"))
        }
        XCTAssertEqual(sftp.files["/data/file"], Data("original".utf8))
        XCTAssertEqual(sftp.opened, [])
    }

    func testSymlinksAreNotSilentlyReplaced() async throws {
        let sftp = MemorySFTP()
        sftp.modes["/data/file"] = 0o120777
        do {
            try await SFTPSafeWrite.write(sftp, path: "/data/file", contents: bytes("new"), replaceExisting: true)
            XCTFail("no error")
        } catch let e as SFTPError {
            XCTAssertEqual(e, .notRegularFile(path: "/data/file"))
        }
        XCTAssertEqual(sftp.opened, [])
    }

    func testNewUploadRefusesAnUnconfirmedCollision() async throws {
        let sftp = MemorySFTP()
        do {
            try await SFTPSafeWrite.write(sftp, path: "/data/file", contents: bytes("new"))
            XCTFail("no error")
        } catch let e as SFTPError {
            XCTAssertEqual(e, .fileExists(path: "/data/file"))
        }
        XCTAssertEqual(sftp.files["/data/file"], Data("original".utf8))
        XCTAssertEqual(sftp.removed, [])
    }

    func testInterruptedNewUploadRemovesOnlyItsOwnPartialFile() async throws {
        let sftp = MemorySFTP()
        do {
            try await SFTPSafeWrite.write(sftp, path: "/data/new", contents: interrupted(Data([1, 2])))
            XCTFail("no error")
        } catch {
            XCTAssertEqual(error as? Injected, Injected(what: "source lost"))
        }
        XCTAssertEqual(Array(sftp.files.keys), ["/data/file"])
        XCTAssertEqual(sftp.removed.count, 1)
        XCTAssertEqual(sftp.removed, sftp.opened)
        XCTAssertTrue(sftp.removed[0].hasPrefix("/data/.shinphony-"), sftp.removed[0])
    }

    func testNewFileIsPublishedWithoutReplacingAConcurrentCreator() async throws {
        let sftp = MemorySFTP()
        let racer = AsyncThrowingStream<Data, Error> { c in
            c.yield(Data("mine".utf8))
            sftp.locked { sftp.files["/data/new"] = Data("theirs".utf8) }
            c.finish()
        }
        do {
            try await SFTPSafeWrite.write(sftp, path: "/data/new", contents: racer)
            XCTFail("no error")
        } catch let e as SFTPError {
            XCTAssertEqual(e, .fileExists(path: "/data/new"))
        }
        XCTAssertEqual(sftp.files["/data/new"], Data("theirs".utf8))
        XCTAssertEqual(Set(sftp.files.keys), ["/data/file", "/data/new"])
    }

    func testTemporaryNameIsASiblingInTheSameDirectory() {
        let a = SFTPSafeWrite.temporaryPath(for: "/data/dir/name.txt")
        let b = SFTPSafeWrite.temporaryPath(for: "/data/dir/name.txt")
        XCTAssertTrue(a.hasPrefix("/data/dir/.shinphony-"), a)
        XCTAssertNotEqual(a, b)
        XCTAssertEqual(SFTPSafeWrite.temporaryPath(for: "relative").split(separator: "/").count, 1)
        XCTAssertTrue(SFTPSafeWrite.temporaryPath(for: "/top").hasPrefix("/.shinphony-"))
    }
}
