import Foundation
import XCTest
@testable import ShinFiles

final class ProgressBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Int] = []
    var values: [Int] { lock.withLock { stored } }
    func append(_ value: Int) { lock.withLock { stored.append(value) } }
}

final class FakeTransferBackend: TransferBackend, @unchecked Sendable {
    var files: [String: Data] = ["/remote/existing.txt": Data("old".utf8)]
    var delayPerChunk: Duration = .zero
    var chunkSize = 4

    func remoteFileExists(_ path: String) async throws -> Bool { files[path] != nil }

    func uploadChunks(to path: String, chunks: AsyncThrowingStream<Data, Error>, replaceExisting: Bool, progress: @escaping @Sendable (Int) -> Void) async throws {
        if files[path] != nil && !replaceExisting { throw ShinFilesError.fileExists(path) }
        var collected = Data()
        for try await chunk in chunks {
            try Task.checkCancellation()
            if delayPerChunk != .zero { try await Task.sleep(for: delayPerChunk) }
            collected.append(chunk)
            progress(collected.count)
        }
        try Task.checkCancellation()
        files[path] = collected
    }

    func downloadChunks(from path: String) async throws -> AsyncThrowingStream<Data, Error> {
        guard let data = files[path] else { throw ShinFilesError.fileExists(path) }
        let size = chunkSize
        let delay = delayPerChunk
        return AsyncThrowingStream { continuation in
            let task = Task {
                var offset = 0
                do {
                    while offset < data.count {
                        try Task.checkCancellation()
                        if delay != .zero { try await Task.sleep(for: delay) }
                        let end = min(offset + size, data.count)
                        continuation.yield(data.subdata(in: offset..<end))
                        offset = end
                    }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

final class TransferTests: XCTestCase {
    private func tempDir() throws -> URL {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "ShinFilesTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    func testUploadSelectedFilesIntoCurrentDirectory() async throws {
        let dir = try tempDir()
        let local = dir.appending(path: "hello.txt")
        try Data("hello world".utf8).write(to: local)
        let backend = FakeTransferBackend()
        let transfer = FileTransfer(backend: backend)
        let progressBox = ProgressBox()
        let outcome = try await transfer.upload(local: local, toDirectory: "/remote/dir", progress: { progressBox.append($0) }, conflictPolicy: { _ in .replace })
        XCTAssertEqual(outcome, .completed(destination: "/remote/dir/hello.txt"))
        XCTAssertEqual(backend.files["/remote/dir/hello.txt"], Data("hello world".utf8))
        XCTAssertEqual(progressBox.values.last, 11)
    }

    func testUploadConflictPolicyReplace() async throws {
        let dir = try tempDir()
        let local = dir.appending(path: "existing.txt")
        try Data("new".utf8).write(to: local)
        let backend = FakeTransferBackend()
        let outcome = try await FileTransfer(backend: backend).upload(local: local, toDirectory: "/remote", conflictPolicy: { _ in .replace })
        XCTAssertEqual(outcome, .completed(destination: "/remote/existing.txt"))
        XCTAssertEqual(backend.files["/remote/existing.txt"], Data("new".utf8))
    }

    func testUploadConflictPolicyKeepBoth() async throws {
        let dir = try tempDir()
        let local = dir.appending(path: "existing.txt")
        try Data("new".utf8).write(to: local)
        let backend = FakeTransferBackend()
        let outcome = try await FileTransfer(backend: backend).upload(local: local, toDirectory: "/remote", conflictPolicy: { _ in .keepBoth })
        XCTAssertEqual(outcome, .completed(destination: "/remote/existing 2.txt"))
        XCTAssertEqual(backend.files["/remote/existing.txt"], Data("old".utf8))
        XCTAssertEqual(backend.files["/remote/existing 2.txt"], Data("new".utf8))
    }

    func testUploadConflictPolicySkip() async throws {
        let dir = try tempDir()
        let local = dir.appending(path: "existing.txt")
        try Data("new".utf8).write(to: local)
        let backend = FakeTransferBackend()
        let outcome = try await FileTransfer(backend: backend).upload(local: local, toDirectory: "/remote", conflictPolicy: { _ in .skip })
        XCTAssertEqual(outcome, .skipped(destination: "/remote/existing.txt"))
        XCTAssertEqual(backend.files["/remote/existing.txt"], Data("old".utf8))
    }

    func testDownloadSelectedFileCompletesAndReportsProgress() async throws {
        let dir = try tempDir()
        let backend = FakeTransferBackend()
        backend.files["/remote/big.bin"] = Data(repeating: 7, count: 10)
        let progressBox = ProgressBox()
        let local = dir.appending(path: "big.bin")
        let outcome = try await FileTransfer(backend: backend).download(remotePath: "/remote/big.bin", toLocal: local, progress: { progressBox.append($0) }, conflictPolicy: { _ in .replace })
        XCTAssertEqual(outcome, .completed(destination: local.path))
        XCTAssertEqual(try Data(contentsOf: local), Data(repeating: 7, count: 10))
        XCTAssertEqual(progressBox.values.last, 10)
    }

    func testDownloadConflictPolicySkipKeepsLocalFile() async throws {
        let dir = try tempDir()
        let local = dir.appending(path: "existing.txt")
        try Data("mine".utf8).write(to: local)
        let backend = FakeTransferBackend()
        let outcome = try await FileTransfer(backend: backend).download(remotePath: "/remote/existing.txt", toLocal: local, conflictPolicy: { _ in .skip })
        XCTAssertEqual(outcome, .skipped(destination: local.path))
        XCTAssertEqual(try Data(contentsOf: local), Data("mine".utf8))
    }

    func testDownloadConflictPolicyKeepBothUsesUniqueLocalName() async throws {
        let dir = try tempDir()
        let local = dir.appending(path: "existing.txt")
        try Data("mine".utf8).write(to: local)
        let backend = FakeTransferBackend()
        let outcome = try await FileTransfer(backend: backend).download(remotePath: "/remote/existing.txt", toLocal: local, conflictPolicy: { _ in .keepBoth })
        let expected = dir.appending(path: "existing 2.txt")
        XCTAssertEqual(outcome, .completed(destination: expected.path))
        XCTAssertEqual(try Data(contentsOf: local), Data("mine".utf8))
        XCTAssertEqual(try Data(contentsOf: expected), Data("old".utf8))
    }

    func testCancelledUploadStopsWithinOneSecond() async throws {
        let dir = try tempDir()
        let local = dir.appending(path: "slow.bin")
        try Data(repeating: 1, count: 64).write(to: local)
        let backend = FakeTransferBackend()
        backend.delayPerChunk = .seconds(5)
        let start = ContinuousClock.now
        let task = Task {
            try await FileTransfer(backend: backend).upload(local: local, toDirectory: "/remote", chunkSize: 4, conflictPolicy: { _ in .replace })
        }
        try await Task.sleep(for: .milliseconds(50))
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("expected cancellation")
        } catch is CancellationError {}
        let elapsed = ContinuousClock.now - start
        XCTAssertLessThan(elapsed, .seconds(1))
        XCTAssertNil(backend.files["/remote/slow.bin"])
        for key in backend.files.keys { XCTAssertFalse(key.contains(".shin-")) }
    }

    func testCancelledDownloadStopsWithinOneSecondAndKeepsLocalUntouched() async throws {
        let dir = try tempDir()
        let local = dir.appending(path: "big.bin")
        try Data("keep-me".utf8).write(to: local)
        let backend = FakeTransferBackend()
        backend.files["/remote/big.bin"] = Data(repeating: 3, count: 64)
        backend.delayPerChunk = .seconds(5)
        let start = ContinuousClock.now
        let task = Task {
            try await FileTransfer(backend: backend).download(remotePath: "/remote/big.bin", toLocal: local, chunkSize: 4, conflictPolicy: { _ in .replace })
        }
        try await Task.sleep(for: .milliseconds(50))
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("expected cancellation")
        } catch is CancellationError {}
        let elapsed = ContinuousClock.now - start
        XCTAssertLessThan(elapsed, .seconds(1))
        XCTAssertEqual(try Data(contentsOf: local), Data("keep-me".utf8))
        let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        XCTAssertFalse(leftovers.contains { $0.contains(".shin-") })
    }

    func testCancellingPickerNeverContactsServer() async throws {
        let backend = FakeTransferBackend()
        let transfer = FileTransfer(backend: backend)
        let picked: URL? = nil
        guard let picked else { return }
        _ = try await transfer.upload(local: picked, toDirectory: "/remote", conflictPolicy: { _ in .replace })
        XCTFail("unreachable")
    }

    func testUploadKeepsOriginalRootAcrossAsyncPolicyLookup() async throws {
        let dir = try tempDir()
        let local = dir.appending(path: "existing.txt")
        try Data("new".utf8).write(to: local)
        let backend = FakeTransferBackend()
        let entered = Gate()
        let rootBox = StringBox("/remote")
        let transfer = FileTransfer(backend: backend)
        let task = Task {
            try await transfer.upload(local: local, toDirectory: rootBox.value, conflictPolicy: { _ in
                entered.open()
                await entered.waitRelease()
                return .replace
            })
        }
        await entered.waitOpen()
        rootBox.value = "/other"
        entered.release()
        _ = try await task.value
        XCTAssertEqual(backend.files["/remote/existing.txt"], Data("new".utf8))
        XCTAssertNil(backend.files["/other/existing.txt"])
    }
}

final class Gate: @unchecked Sendable {
    private let lock = NSLock()
    private var opened = false
    private var released = false
    private var openWaiters: [CheckedContinuation<Void, Never>] = []
    private var releaseWaiters: [CheckedContinuation<Void, Never>] = []

    func open() {
        lock.lock()
        opened = true
        let waiters = openWaiters
        openWaiters = []
        lock.unlock()
        waiters.forEach { $0.resume() }
    }

    func release() {
        lock.lock()
        released = true
        let waiters = releaseWaiters
        releaseWaiters = []
        lock.unlock()
        waiters.forEach { $0.resume() }
    }

    func waitOpen() async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            lock.lock()
            if opened { lock.unlock(); c.resume() } else { openWaiters.append(c); lock.unlock() }
        }
    }

    func waitRelease() async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            lock.lock()
            if released { lock.unlock(); c.resume() } else { releaseWaiters.append(c); lock.unlock() }
        }
    }
}

final class StringBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: String
    init(_ value: String) { stored = value }
    var value: String {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}
