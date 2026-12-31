import Foundation
import ShinConnect
import ShinConnectTesting
import ShinKit
import ShinKitTesting
import ShinModels
import XCTest

final class JumpHostStreamTests: XCTestCase {
    private let target = JumpHostTarget(host: "workstation.example", port: 22, username: "alex", jumpName: "Gateway")
    private let control = "ssh -o BatchMode=yes -o ControlMaster=auto -o ControlPath=~/.ssh/shinphony-cm-%C -o ControlPersist=120"

    private actor Opener {
        let channel = FakeByteChannel()
        private(set) var commands: [String] = []

        func open(_ command: String) -> any ByteChannel {
            commands.append(command)
            return channel
        }
    }

    private func collect(_ stream: AsyncThrowingStream<Data, any Error>) async throws -> Data {
        var bytes = Data()
        for try await chunk in stream { bytes.append(chunk) }
        return bytes
    }

    func testHandshakeListWriteReadBackAndRemove() async throws {
        let opener = Opener()
        let clock = ManualClock()
        let stream = try await JumpHostStream.open(
            command: try target.sftpCommand(), jumpIndex: 0, clock: clock, settle: nil, exec: { await opener.open($0) })
        let commands = await opener.commands
        XCTAssertEqual(commands, ["\(control) -s -- alex@workstation.example sftp"])

        let payload = Data((0..<(96 * 1024)).map { UInt8($0 & 0xff) })
        try await stream.write(payload)
        let written = await opener.channel.written.reduce(Data(), +)
        XCTAssertEqual(written.count, 96 * 1024)
        XCTAssertEqual(written[95 * 1024 + 255], 0xff)

        await opener.channel.send(Data("hello".utf8))
        await opener.channel.finish(exitStatus: 0)
        let text = String(decoding: try await collect(stream.output), as: UTF8.self)
        XCTAssertEqual(text, "hello")
        let failure = await stream.failure(settle: .seconds(3))
        XCTAssertNil(failure)
        await stream.close()
        let closed = await opener.channel.closed
        XCTAssertTrue(closed)
        let after = await opener.commands
        XCTAssertEqual(after.count, 1)
    }

    func testADeniedKeyIsClassifiedNotReportedAsAChannelError() async throws {
        let opener = Opener()
        let stream = try await JumpHostStream.open(
            command: try target.sftpCommand(), jumpIndex: 0, clock: ManualClock(), settle: nil, exec: { await opener.open($0) })
        await opener.channel.finish(exitStatus: 255, endErrors: false)
        let pending = Task { await stream.failure(settle: .seconds(3)) }
        await opener.channel.sendError(Data("alex@workstation.example: Permission denied (publickey).\r\n".utf8))
        await opener.channel.finishErrors()
        let pendingFailure = await pending.value
        let failure = try XCTUnwrap(pendingFailure)
        XCTAssertEqual(failure.kind, JumpTargetFailureKind.authenticationRefused)
        XCTAssertEqual(failure.connectFailure(jumpIndex: 0).code, "jump_auth_rejected")
        do {
            _ = try await collect(stream.output)
            XCTFail("the stream ends with the classified failure")
        } catch let error as ConnectFailure {
            XCTAssertEqual(error, ConnectFailure(hop: .jump(index: 0), stage: .session, cause: .authRejected))
        }
    }

    func testAMissingSshOnTheJumpHostIsClassifiedToo() async throws {
        let opener = Opener()
        await opener.channel.sendError(Data("sh: line 1: ssh: command not found\n".utf8))
        await opener.channel.finish(exitStatus: 127)
        let stream = try await JumpHostStream.open(
            command: try target.sftpCommand(), jumpIndex: 1, clock: ManualClock(), settle: nil, exec: { await opener.open($0) })
        let failure = await stream.failure(settle: .seconds(3))
        XCTAssertEqual(failure?.kind, JumpTargetFailureKind.sshMissing)
        XCTAssertEqual(failure?.connectFailure(jumpIndex: 1).code, "jump_ssh_missing")
    }

    func testATCPStreamCarriesTheTargetsBytes() async throws {
        let opener = Opener()
        await opener.channel.send(Data("SSH-2.0-OpenSSH_9.8\r\n".utf8))
        let stream = try await JumpHostStream.open(
            command: try target.forwardCommand(host: "127.0.0.1", port: 22), jumpIndex: 0, clock: ManualClock(),
            settle: .milliseconds(300), exec: { await opener.open($0) })
        let commands = await opener.commands
        XCTAssertEqual(commands, ["\(control) -W 127.0.0.1:22 -- alex@workstation.example"])
        var iterator = stream.output.makeAsyncIterator()
        let banner = try await iterator.next()
        XCTAssertEqual(banner.map { String(decoding: $0, as: UTF8.self) }, "SSH-2.0-OpenSSH_9.8\r\n")
        try await stream.write(Data("hi".utf8))
        let written = await opener.channel.written
        XCTAssertEqual(written, [Data("hi".utf8)])
        await stream.close()
    }

    func testARefusedPortIsClassifiedBeforeTheSocketIsUsed() async throws {
        let opener = Opener()
        await opener.channel.sendError(Data("channel 0: open failed: connect failed: Connection refused\n".utf8))
        await opener.channel.finish(exitStatus: 255)
        do {
            _ = try await JumpHostStream.open(
                command: try target.forwardCommand(host: "127.0.0.1", port: 3000), jumpIndex: 0, clock: ManualClock(),
                settle: .milliseconds(300), exec: { await opener.open($0) })
            XCTFail("a refused port fails the open")
        } catch let failure as ConnectFailure {
            XCTAssertEqual(failure, ConnectFailure(hop: .jump(index: 0), stage: .session, cause: .refused))
            XCTAssertEqual(failure.code, "jump_refused")
        }
        let closed = await opener.channel.closed
        XCTAssertTrue(closed)
    }

    func testAStreamThatClosesMidWayEndsWithoutAFailure() async throws {
        let opener = Opener()
        await opener.channel.send(Data("SSH-2.0-banner\r\n".utf8))
        await opener.channel.finish(exitStatus: 0)
        let stream = try await JumpHostStream.open(
            command: try target.forwardCommand(host: "127.0.0.1", port: 22), jumpIndex: 0, clock: ManualClock(),
            settle: .milliseconds(300), exec: { await opener.open($0) })
        let text = String(decoding: try await collect(stream.output), as: UTF8.self)
        XCTAssertEqual(text, "SSH-2.0-banner\r\n")
        let failure = await stream.failure(settle: .seconds(3))
        XCTAssertNil(failure)
    }

    func testASilentForwardIsUsableOnceTheSettleBoundPasses() async throws {
        let opener = Opener()
        let clock = ManualClock()
        let command = try target.forwardCommand(host: "127.0.0.1", port: 8080)
        let opening = Task {
            try await JumpHostStream.open(
                command: command, jumpIndex: 0, clock: clock,
                settle: .milliseconds(300), exec: { await opener.open($0) })
        }
        await clock.waitForSleepers(1)
        clock.advance(by: .milliseconds(300))
        let stream = try await opening.value
        await opener.channel.send(Data("late".utf8))
        await opener.channel.finish(exitStatus: 0)
        let text = String(decoding: try await collect(stream.output), as: UTF8.self)
        XCTAssertEqual(text, "late")
    }

    func testStderrThatNeverEndsIsBoundedBeforeClassifying() async throws {
        let opener = Opener()
        let clock = ManualClock()
        await opener.channel.sendError(Data("Host key verification failed.\n".utf8))
        await opener.channel.finish(exitStatus: 255, endErrors: false)
        let stream = try await JumpHostStream.open(
            command: try target.sftpCommand(), jumpIndex: 0, clock: clock, settle: nil, exec: { await opener.open($0) })
        let pending = Task { await stream.failure(settle: .seconds(3)) }
        await clock.waitForSleepers(2)
        clock.advance(by: .milliseconds(200))
        let failure = await pending.value
        XCTAssertEqual(failure?.kind, JumpTargetFailureKind.hostKey)
    }
}
