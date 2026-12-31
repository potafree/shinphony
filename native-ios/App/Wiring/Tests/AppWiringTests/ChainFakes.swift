import Foundation
import ShinConnect
import ShinKit

final class FakeByteChannel: ByteChannel, @unchecked Sendable {
    private let lock = NSLock()
    private var outputContinuation: AsyncThrowingStream<Data, any Error>.Continuation!
    private var errorsContinuation: AsyncThrowingStream<Data, any Error>.Continuation!
    let output: AsyncThrowingStream<Data, any Error>
    let errors: AsyncThrowingStream<Data, any Error>
    private var _written: [Data] = []
    private var _sizes: [[Int]] = []
    private var _closed = 0
    var exitCode: Int32 = 0

    init() {
        var out: AsyncThrowingStream<Data, any Error>.Continuation!
        var err: AsyncThrowingStream<Data, any Error>.Continuation!
        output = AsyncThrowingStream { out = $0 }
        errors = AsyncThrowingStream { err = $0 }
        outputContinuation = out
        errorsContinuation = err
    }

    var written: [Data] { lock.withLock { _written } }
    var sizes: [[Int]] { lock.withLock { _sizes } }
    var closed: Int { lock.withLock { _closed } }

    func emit(_ text: String) { outputContinuation.yield(Data(text.utf8)) }
    func end() {
        outputContinuation.finish()
        errorsContinuation.finish()
    }

    func write(_ data: Data) async throws { lock.withLock { _written.append(data) } }
    func resize(columns: Int, rows: Int) async throws { lock.withLock { _sizes.append([columns, rows]) } }
    func closeInput() async {}
    func exitStatus() async -> Int32? { exitCode }
    func close() async {
        lock.withLock { _closed += 1 }
        end()
    }
}

final class FakeChainConnection: ChainConnection, @unchecked Sendable {
    let plan = ConnectionPlan(
        jumps: [], target: Hop(scope: .target, host: "studio.example", port: 22, username: "me", credential: .password(credentialID: "s1")),
        route: .directTCPIP)
    private let lock = NSLock()
    private var _shells: [ShellRequest] = []
    let channel = FakeByteChannel()

    var shells: [ShellRequest] { lock.withLock { _shells } }

    func openShell(_ request: ShellRequest) async throws -> any ByteChannel {
        lock.withLock { _shells.append(request) }
        return channel
    }
    var execScript: @Sendable (String) -> (output: String, status: Int32) = { _ in ("", 0) }
    private var _commands: [String] = []
    var commands: [String] { lock.withLock { _commands } }

    func exec(_ command: String) async throws -> any ByteChannel {
        lock.withLock { _commands.append(command) }
        let (output, status) = execScript(command)
        let channel = FakeByteChannel()
        channel.exitCode = status
        channel.emit(output)
        channel.end()
        return channel
    }
    func openTCPStream(host: String, port: Int) async throws -> any ByteChannel { FakeByteChannel() }
    func openSFTPStream() async throws -> any ByteChannel { FakeByteChannel() }
    func close() async {}
}
