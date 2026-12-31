import CryptoKit
import Foundation
@testable import ShinSSH
import XCTest

#if os(macOS)

private func perfBudgetGate() throws {
    let env = ProcessInfo.processInfo.environment
    try XCTSkipUnless(env["SHINPHONY_PERF_BUDGET"] == "1" && dlsym(UnsafeMutableRawPointer(bitPattern: -2), "__tsan_init") == nil, "wall-clock budget: set SHINPHONY_PERF_BUDGET=1; runs serially via checks.d/61-shinssh-sftp-budgets.sh (M114)")
}

private struct SourceLost: Error {}

private final class Latch: @unchecked Sendable {
    private let lock = NSLock()
    private var open = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func signal() {
        lock.lock()
        let pending = open ? [] : waiters
        open = true
        waiters = []
        lock.unlock()
        pending.forEach { $0.resume() }
    }

    func wait() async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            lock.lock()
            if open {
                lock.unlock()
                c.resume()
            } else {
                waiters.append(c)
                lock.unlock()
            }
        }
    }
}

private final class Steps: @unchecked Sendable {
    private let lock = NSLock()
    private var index = 0
    func next() -> Int {
        lock.lock()
        defer { lock.unlock() }
        index += 1
        return index
    }
}

final class SFTPClientTests: ShinSSHTestCase {
    private var sshd: TestSSHD!
    private var local: URL!

    override func setUpWithError() throws {
        try XCTSkipIf(TestSSHD.sftpServer == nil, "no OpenSSH sftp-server on this host")
        sshd = try TestSSHD()
        local = try TestSSHD.makeTempDir("shinssh-sftp-local")
    }

    override func tearDown() {
        sshd?.stop()
        sshd = nil
        if let local { try? FileManager.default.removeItem(at: local) }
        local = nil
    }

    private func open(_ server: TestSSHD? = nil) async throws -> (SSHSession, SFTPClient) {
        let server = server ?? sshd!
        let session = SSHSession(configuration: SSHConfiguration(host: "127.0.0.1", port: server.port,
                                                                 connectTimeout: .seconds(10)))
        let expected = server.hostFingerprint
        try await session.connect { $0.sha256Fingerprint == expected }
        try await session.authenticate(username: TestSSHD.user, password: TestSSHD.password)
        return (session, try await session.openSFTP())
    }

    private func remote(_ name: String) -> String { sshd.home.appendingPathComponent(name).path }

    private func homeNames() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: sshd.home.path).sorted()
    }

    private func makeLocalFile(_ name: String, bytes count: Int) throws -> URL {
        let url = local.appendingPathComponent(name)
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let h = try FileHandle(forWritingTo: url)
        var left = count
        var block = [UInt8](repeating: 0, count: 1 << 20)
        while left > 0 {
            let n = min(left, block.count)
            block.withUnsafeMutableBytes { arc4random_buf($0.baseAddress, n) }
            try h.write(contentsOf: block[0..<n])
            left -= n
        }
        try h.close()
        return url
    }

    private func sha256(_ url: URL) throws -> String {
        let h = try FileHandle(forReadingFrom: url)
        defer { try? h.close() }
        var hasher = SHA256()
        while let d = try h.read(upToCount: 1 << 20), !d.isEmpty { hasher.update(data: d) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func footprint() throws -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.stride)
        let capacity = Int(count)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { throw NSError(domain: NSMachErrorDomain, code: Int(result)) }
        return info.phys_footprint
    }

    func testReadChunksBoundedOrderedDownload() async throws {
        let chunk = 1 << 20
        let fixture = sshd.home.appendingPathComponent("large")
        try FileManager.default.moveItem(at: makeLocalFile("source", bytes: 64 * chunk), to: fixture)
        let expected = try autoreleasepool { try sha256(fixture) }
        let (session, sftp) = try await open()
        var digest = SHA256()
        var total = 0
        let baseline = try footprint()
        let stream = try await sftp.readChunks(fixture.path, chunk: chunk)
        var peak = try footprint()
        for try await data in stream {
            XCTAssertEqual(data.count, chunk)
            digest.update(data: data)
            total += data.count
            try await Task.sleep(for: .milliseconds(5))
            peak = max(peak, try footprint())
        }
        let actual = digest.finalize().map { String(format: "%02x", $0) }.joined()
        print("SFTP bytes", total, "baseline", baseline, "peak", peak, "delta", peak - min(baseline, peak), "SHA256", actual, "match", actual == expected)
        XCTAssertEqual(total, 64 * chunk)
        XCTAssertEqual(actual, expected)
        XCTAssertLessThanOrEqual(peak, baseline + UInt64(2 * chunk + (8 << 20)))
        await sftp.close()
        await session.close()
    }

    func testReadChunksTailAndEmptyFile() async throws {
        let (session, sftp) = try await open()
        for size in [0, 11] {
            let path = remote("test-\(size)")
            let bytes = Data(0..<UInt8(size))
            try bytes.write(to: URL(fileURLWithPath: path))
            var chunks: [Data] = []
            for try await block in try await sftp.readChunks(path, chunk: 4) { chunks.append(block) }
            XCTAssertEqual(chunks.map { $0.count }, size == 0 ? [] : [4, 4, 3])
            XCTAssertEqual(Data(chunks.joined()), bytes)
        }
        await sftp.close()
        await session.close()
    }

    func testRealPathListMakeDirectoryRenameAndRemove() async throws {
        let (session, sftp) = try await open()
        let home = try await sftp.realPath(".")
        XCTAssertEqual(home, sshd.home.resolvingSymlinksInPath().path)

        try await sftp.makeDirectory(remote("dir"))
        try Data("abc".utf8).write(to: sshd.home.appendingPathComponent("dir/a.txt"))
        let entries = try await sftp.list(remote("dir"))
        XCTAssertEqual(entries.map(\.name), ["a.txt"])
        XCTAssertEqual(entries.first?.attributes.type, .regular)
        XCTAssertEqual(entries.first?.attributes.size, 3)
        let top = try await sftp.list(home)
        XCTAssertEqual(top.first { $0.name == "dir" }?.attributes.type, .directory)

        try await sftp.rename(remote("dir/a.txt"), to: remote("dir/b.txt"))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: remote("dir")), ["b.txt"])
        try Data("other".utf8).write(to: sshd.home.appendingPathComponent("dir/c.txt"))
        do {
            try await sftp.rename(remote("dir/b.txt"), to: remote("dir/c.txt"))
            XCTFail("rename replaced an existing file")
        } catch let e as SFTPError {
            XCTAssertEqual(e, .fileExists(path: remote("dir/c.txt")))
        }
        XCTAssertEqual(try String(contentsOfFile: remote("dir/c.txt"), encoding: .utf8), "other")

        try await sftp.remove(remote("dir/b.txt"))
        try await sftp.remove(remote("dir/c.txt"))
        try await sftp.removeDirectory(remote("dir"))
        XCTAssertEqual(try homeNames(), [])
        do {
            _ = try await sftp.attributes(remote("dir"))
            XCTFail("removed directory still there")
        } catch let e as SFTPError {
            XCTAssertEqual(e, .status(.noSuchFile, path: remote("dir")))
        }
        await sftp.close()
        await session.close()
    }

    func testReadAndWriteSmallFiles() async throws {
        let (session, sftp) = try await open()
        try await sftp.write(Data("hello".utf8), to: remote("note.txt"))
        let back = try await sftp.read(remote("note.txt"))
        XCTAssertEqual(back, Data("hello".utf8))
        try await sftp.write(Data("replaced".utf8), to: remote("note.txt"), replaceExisting: true)
        XCTAssertEqual(try String(contentsOfFile: remote("note.txt"), encoding: .utf8), "replaced")
        do {
            _ = try await sftp.read(remote("note.txt"), limit: 4)
            XCTFail("limit ignored")
        } catch let e as SFTPError {
            XCTAssertEqual(e, .tooLarge(path: remote("note.txt"), limit: 4))
        }
        XCTAssertEqual(try homeNames(), ["note.txt"])
        await session.close()
    }

    func testReadWithoutALimitDoesNotOverflow() async throws {
        let (session, sftp) = try await open()
        try Data("whole".utf8).write(to: sshd.home.appendingPathComponent("w.txt"))
        let data = try await sftp.read(remote("w.txt"), limit: .max)
        XCTAssertEqual(data, Data("whole".utf8))
        await session.close()
    }

    func testRenameOfAMissingSourceNamesTheSource() async throws {
        let (session, sftp) = try await open()
        do {
            try await sftp.rename(remote("absent"), to: remote("target"))
            XCTFail("missing source renamed")
        } catch let e as SFTPError {
            XCTAssertEqual(e, .status(.noSuchFile, path: remote("absent")))
        }
        await session.close()
    }

    func testSubsystemChannelCarriesRawSFTP() async throws {
        let (session, _) = try await open()
        let channel = try await session.openSubsystem("sftp")
        try await channel.write(Data([0, 0, 0, 5, 1, 0, 0, 0, 3]))
        var reply = Data()
        for try await chunk in channel.stdout {
            reply.append(chunk)
            if reply.count >= 9 { break }
        }
        XCTAssertGreaterThanOrEqual(reply.count, 9)
        XCTAssertEqual(reply[4], 2)
        XCTAssertEqual(Array(reply[5..<9]), [0, 0, 0, 3])
        do {
            _ = try await session.openSubsystem("no-such-subsystem")
            XCTFail("unknown subsystem opened")
        } catch let e as SSHError {
            XCTAssertEqual(e.kind, .channel, "\(e)")
        }
        await session.close()
    }

    func testConcurrentCallsOnOneClientBesideAShellChannel() async throws {
        let (session, sftp) = try await open()
        for i in 0..<4 { try Data(repeating: UInt8(i), count: 300_000).write(to: sshd.home.appendingPathComponent("f\(i)")) }
        let channel = try await session.exec("head -c 2000000 /dev/zero")
        async let streamed: Int = {
            var n = 0
            for try await chunk in channel.stdout { n += chunk.count }
            return n
        }()
        let reads = try await withThrowingTaskGroup(of: (Int, Data).self) { group in
            for i in 0..<4 { group.addTask { (i, try await sftp.read(self.remote("f\(i)"))) } }
            group.addTask { (-1, Data(try await sftp.list(self.sshd.home.path).map(\.name).sorted().joined().utf8)) }
            var all: [Int: Data] = [:]
            for try await (i, d) in group { all[i] = d }
            return all
        }
        for i in 0..<4 { XCTAssertEqual(reads[i], Data(repeating: UInt8(i), count: 300_000), "f\(i)") }
        XCTAssertEqual(reads[-1], Data("f0f1f2f3".utf8))
        let n = try await streamed
        XCTAssertEqual(n, 2_000_000)
        await session.close()
    }

    private func roundTrip(bytes count: Int) async throws -> Duration {
        let (session, sftp) = try await open()
        let source = try makeLocalFile("source.bin", bytes: count)
        let start = ContinuousClock.now
        try await sftp.upload(from: source, to: remote("big.bin"))
        let uploaded = ContinuousClock.now - start
        let back = local.appendingPathComponent("back.bin")
        try await sftp.download(remote("big.bin"), to: back)
        let expected = try sha256(source)
        XCTAssertEqual(try sha256(URL(fileURLWithPath: remote("big.bin"))), expected)
        XCTAssertEqual(try sha256(back), expected)
        XCTAssertEqual(try homeNames(), ["big.bin"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: local.path).sorted(), ["back.bin", "source.bin"])
        await session.close()
        return uploaded
    }

    func testOneMiBRoundTripKeepsSHA256() async throws {
        _ = try await roundTrip(bytes: 1 << 20)
    }

    func testSixtyFourMiBRoundTripKeepsSHA256() async throws {
        _ = try await roundTrip(bytes: 64 << 20)
    }

    func testSixtyFourMiBUploadTakesAtMostTenSeconds() async throws {
        try perfBudgetGate()
        let uploaded = try await roundTrip(bytes: 64 << 20)
        let seconds = Double(uploaded.components.seconds) + Double(uploaded.components.attoseconds) / 1e18
        print("PERF_BUDGET shinssh-sftp-upload-64mib seconds=\(String(format: "%.3f", seconds)) budget=10")
        XCTAssertLessThanOrEqual(seconds, 10)
    }

    private func cancelledUpload() async throws -> Duration {
        let (session, sftp) = try await open()
        let source = try makeLocalFile("source.bin", bytes: 64 << 20)
        let started = Latch()
        let task = Task {
            try await sftp.upload(from: source, to: self.remote("up.bin")) { sent in
                if sent >= 1 << 20 { started.signal() }
            }
        }
        await started.wait()
        let t0 = ContinuousClock.now
        task.cancel()
        let result = await task.result
        let elapsed = ContinuousClock.now - t0
        XCTAssertThrowsError(try result.get()) { XCTAssertTrue($0 is CancellationError, "\($0)") }
        XCTAssertEqual(try homeNames(), [])
        let after = try await sftp.list(sshd.home.path)
        XCTAssertEqual(after.map(\.name), [])
        await session.close()
        return elapsed
    }

    private func cancelledDownload() async throws -> Duration {
        let (session, sftp) = try await open()
        let source = try makeLocalFile("source.bin", bytes: 64 << 20)
        try FileManager.default.copyItem(at: source, to: sshd.home.appendingPathComponent("down.bin"))
        let started = Latch()
        let dest = local.appendingPathComponent("down.bin")
        let task = Task {
            try await sftp.download(self.remote("down.bin"), to: dest) { got in
                if got >= 1 << 20 { started.signal() }
            }
        }
        await started.wait()
        let t0 = ContinuousClock.now
        task.cancel()
        let result = await task.result
        let elapsed = ContinuousClock.now - t0
        XCTAssertThrowsError(try result.get()) { XCTAssertTrue($0 is CancellationError, "\($0)") }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: local.path), ["source.bin"])
        let still = try await sftp.attributes(remote("down.bin"))
        XCTAssertEqual(still.size, 64 << 20)
        await session.close()
        return elapsed
    }

    func testCancelledUploadRemovesItsTemporaryFileAndKeepsTheSession() async throws {
        _ = try await cancelledUpload()
    }

    func testCancelledDownloadRemovesItsTemporaryFileAndKeepsTheSession() async throws {
        _ = try await cancelledDownload()
    }

    func testCancelledUploadReturnsWithinOneSecond() async throws {
        try perfBudgetGate()
        let elapsed = try await cancelledUpload()
        print("PERF_BUDGET shinssh-sftp-cancel-upload elapsed=\(elapsed) budget=1s")
        XCTAssertLessThanOrEqual(elapsed, .seconds(1))
    }

    func testCancelledDownloadReturnsWithinOneSecond() async throws {
        try perfBudgetGate()
        let elapsed = try await cancelledDownload()
        print("PERF_BUDGET shinssh-sftp-cancel-download elapsed=\(elapsed) budget=1s")
        XCTAssertLessThanOrEqual(elapsed, .seconds(1))
    }

    func testRealSFTPPreservesOldDataOnFailureAndSafelyReplacesOnSuccess() async throws {
        let (session, sftp) = try await open()
        let directory = sshd.home.appendingPathComponent("directory ")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let original = directory.appendingPathComponent("important ")
        let neighbor = directory.appendingPathComponent("important")
        try Data("original".utf8).write(to: original)
        try Data("different file".utf8).write(to: neighbor)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: original.path)
        let text = { (url: URL) in try String(contentsOf: url, encoding: .utf8) }
        let count = { try FileManager.default.contentsOfDirectory(atPath: directory.path).count }

        do {
            try await sftp.createExclusively(original.path, contents: AsyncThrowingStream<Data, Error> { $0.finish() })
            XCTFail("exclusive create opened an existing file")
        } catch let e as SFTPError {
            guard case .status = e else { return XCTFail("\(e)") }
        }
        XCTAssertEqual(try text(original), "original")

        let steps = Steps()
        let interrupted = AsyncThrowingStream<Data, Error> {
            switch steps.next() {
            case 1: return Data("partial".utf8)
            default:
                XCTAssertEqual(try text(original), "original")
                throw SourceLost()
            }
        }
        do {
            try await sftp.write(original.path, contents: interrupted, replaceExisting: true)
            XCTFail("interrupted write succeeded")
        } catch {
            XCTAssertTrue(error is SourceLost, "\(error)")
        }
        XCTAssertEqual(try text(original), "original")
        XCTAssertEqual(try count(), 2)

        try await sftp.write(Data("complete replacement".utf8), to: original.path, replaceExisting: true)
        XCTAssertEqual(try text(original), "complete replacement")
        XCTAssertEqual(try text(neighbor), "different file")
        let mode = try await sftp.attributes(original.path).permissions
        XCTAssertEqual((mode ?? 0) & 0o777, 0o600)
        XCTAssertEqual(try count(), 2)

        let link = directory.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: original)
        do {
            try await sftp.write(Data([42]), to: link.path, replaceExisting: true)
            XCTFail("symlink replaced")
        } catch let e as SFTPError {
            XCTAssertEqual(e, .notRegularFile(path: link.path))
        }
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link.path), original.path)
        XCTAssertEqual(try text(original), "complete replacement")

        let server = sshd!
        let disconnectSteps = Steps()
        let disconnected = AsyncThrowingStream<Data, Error> {
            switch disconnectSteps.next() {
            case 1: return Data("partial-before-disconnect".utf8)
            case 2:
                server.killServer()
                try await Task.sleep(nanoseconds: 200_000_000)
                return Data("must-not-publish".utf8)
            default: return nil
            }
        }
        do {
            try await sftp.write(original.path, contents: disconnected, replaceExisting: true)
            XCTFail("write survived a dead server")
        } catch {
            XCTAssertTrue(error is SSHError, "\(error)")
        }
        XCTAssertEqual(try text(original), "complete replacement")
        XCTAssertEqual(try text(neighbor), "different file")
        await session.close()
    }

    func testServerWithoutPosixRenameRefusesReplacementBeforeWriting() async throws {
        let limited = try TestSSHD(options: .init(sftpDenied: ["posix-rename"]))
        defer { limited.stop() }
        let (session, sftp) = try await open(limited)
        let target = limited.home.appendingPathComponent("file")
        try Data("original".utf8).write(to: target)
        do {
            try await sftp.write(Data("new".utf8), to: target.path, replaceExisting: true)
            XCTFail("replaced without atomic rename")
        } catch let e as SFTPError {
            XCTAssertEqual(e, .atomicReplaceUnsupported(path: target.path))
        }
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "original")
        try await sftp.write(Data("fresh".utf8), to: limited.home.appendingPathComponent("new").path)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: limited.home.path).sorted(), ["file", "new"])
        await session.close()
    }

    func testUploadIntoADirectoryKeepsAnExistingNameUnlessReplaceIsConfirmed() async throws {
        let (session, sftp) = try await open()
        try Data("theirs".utf8).write(to: sshd.home.appendingPathComponent("photo.png"))
        let source = try makeLocalFile("photo.png", bytes: 4096)
        do {
            try await sftp.upload(from: source, to: remote("photo.png"))
            XCTFail("upload replaced an existing file")
        } catch let e as SFTPError {
            XCTAssertEqual(e, .fileExists(path: remote("photo.png")))
        }
        XCTAssertEqual(try String(contentsOfFile: remote("photo.png"), encoding: .utf8), "theirs")
        try await sftp.upload(from: source, to: remote("photo.png"), replaceExisting: true)
        XCTAssertEqual(try sha256(URL(fileURLWithPath: remote("photo.png"))), try sha256(source))
        XCTAssertEqual(try homeNames(), ["photo.png"])
        await session.close()
    }

    func testDownloadReplacesTheLocalDestinationOnlyWhenComplete() async throws {
        let (session, sftp) = try await open()
        try Data("remote".utf8).write(to: sshd.home.appendingPathComponent("r.txt"))
        let dest = local.appendingPathComponent("r.txt")
        try Data("old local".utf8).write(to: dest)
        try await sftp.download(remote("r.txt"), to: dest)
        XCTAssertEqual(try String(contentsOf: dest, encoding: .utf8), "remote")
        do {
            try await sftp.download(remote("missing.txt"), to: dest)
            XCTFail("missing file downloaded")
        } catch let e as SFTPError {
            XCTAssertEqual(e, .status(.noSuchFile, path: remote("missing.txt")))
        }
        XCTAssertEqual(try String(contentsOf: dest, encoding: .utf8), "remote")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: local.path), ["r.txt"])
        await session.close()
    }
}

#endif
