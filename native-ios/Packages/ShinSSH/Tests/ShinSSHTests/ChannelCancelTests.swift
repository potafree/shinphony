import Foundation
@testable import ShinSSH
import XCTest

#if os(macOS)

/// SH-1 (#611): cancelling one channel's call ends that call only; the shared session and its other channels stay open.
final class ChannelCancelTests: ShinSSHTestCase {
    private var sshd: TestSSHD!

    override func setUpWithError() throws {
        sshd = try TestSSHD()
    }

    override func tearDown() {
        sshd?.stop()
        sshd = nil
    }

    private func loggedIn() async throws -> SSHSession {
        let session = SSHSession(configuration: SSHConfiguration(host: "127.0.0.1", port: sshd.port,
                                                                 connectTimeout: .seconds(10)))
        let expected = sshd.hostFingerprint
        try await session.connect { $0.sha256Fingerprint == expected }
        try await session.authenticate(username: TestSSHD.user, password: TestSSHD.password)
        return session
    }

    private func assertEchoes(_ channel: SSHChannel, file: StaticString = #filePath, line: UInt = #line) async throws {
        try await channel.write("ping\n")
        var got = Data()
        for try await chunk in channel.stdout {
            got.append(chunk)
            if got.contains(UInt8(ascii: "\n")) { break }
        }
        XCTAssertEqual(String(decoding: got, as: UTF8.self), "ping\n", file: file, line: line)
    }

    func testCancellingAWriteLeavesTheSessionAndOtherChannelsOpen() async throws {
        let session = try await loggedIn()
        let other = try await session.exec("cat")
        let stalled = try await session.exec("sleep 30")
        let started = Date()
        let writer = Task { try await stalled.write(Data(count: 8 << 20)) }
        try await Task.sleep(for: .milliseconds(500))
        writer.cancel()
        do {
            try await writer.value
            XCTFail("an 8 MiB write to a channel nobody reads finished")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 2.0)
        try await assertEchoes(other)
        let fresh = try await session.exec("echo fresh")
        let out = try await collect(fresh.stdout)
        XCTAssertEqual(String(decoding: out, as: UTF8.self), "fresh\n")
        await stalled.close()
        await other.close()
        await session.close()
    }

    func testCancellingExitStatusReturnsAndLeavesTheSessionOpen() async throws {
        let session = try await loggedIn()
        let other = try await session.exec("cat")
        let slow = try await session.exec("sleep 30")
        let waiter = Task { try await slow.exitStatus() }
        try await Task.sleep(for: .milliseconds(200))
        let cancelledAt = Date()
        waiter.cancel()
        do {
            _ = try await waiter.value
            XCTFail("exitStatus of a running command returned")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
        XCTAssertLessThan(Date().timeIntervalSince(cancelledAt), 0.5)
        try await assertEchoes(other)
        await slow.close()
        await other.close()
        await session.close()
    }

    func testCancellingResizeAndEOFNeverTearsTheSessionDown() async throws {
        let session = try await loggedIn()
        let other = try await session.exec("cat")
        let shell = try await session.openShell()
        for _ in 0..<20 {
            let resize = Task { try await shell.resize(columns: 100, rows: 30) }
            resize.cancel()
            _ = try? await resize.value
        }
        let eof = Task { try await other.sendEOF() }
        eof.cancel()
        _ = try? await eof.value
        let fresh = try await session.exec("echo fresh")
        let out = try await collect(fresh.stdout)
        XCTAssertEqual(String(decoding: out, as: UTF8.self), "fresh\n")
        await shell.close()
        await other.close()
        await session.close()
    }

    private func collect(_ stream: AsyncThrowingStream<Data, Error>) async throws -> Data {
        var all = Data()
        for try await chunk in stream { all.append(chunk) }
        return all
    }
}

#endif
