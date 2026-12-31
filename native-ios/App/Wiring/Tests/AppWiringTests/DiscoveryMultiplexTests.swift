import AppCore
@testable import AppWiring
import Foundation
import Inventory
import Sessions
import ShinConnect
import ShinKit
import ShinModels
import ShinNotify
import ShinStore
import XCTest

private final class PersistentPosixByteChannel: ByteChannel, @unchecked Sendable {
    private let lock = NSLock()
    private var outputCont: AsyncThrowingStream<Data, any Error>.Continuation!
    private var errorsCont: AsyncThrowingStream<Data, any Error>.Continuation!
    let output: AsyncThrowingStream<Data, any Error>
    let errors: AsyncThrowingStream<Data, any Error>
    private var _commandsRun = 0
    private var _closed = false
    private var exitWaiters: [CheckedContinuation<Int32?, Never>] = []
    private let tmuxOutput: String

    var commandsRun: Int { lock.withLock { _commandsRun } }

    init(tmuxOutput: String) {
        self.tmuxOutput = tmuxOutput
        var out: AsyncThrowingStream<Data, any Error>.Continuation!
        var err: AsyncThrowingStream<Data, any Error>.Continuation!
        output = AsyncThrowingStream { out = $0 }
        errors = AsyncThrowingStream { err = $0 }
        outputCont = out
        errorsCont = err
    }

    func write(_ data: Data) async throws {
        let text = String(decoding: data, as: UTF8.self)
        guard let tokenRange = text.range(of: "printf '\\n\\036") else { return }
        let after = text[tokenRange.upperBound...]
        guard let colon = after.firstIndex(of: ":") else { return }
        let token = String(after[..<colon])
        lock.withLock { _commandsRun += 1 }
        outputCont.yield(Data("\(tmuxOutput)\n\u{1e}\(token):0\u{1f}\n".utf8))
    }

    func resize(columns: Int, rows: Int) async throws {}
    func closeInput() async {}
    func exitStatus() async -> Int32? {
        await withCheckedContinuation { cont in
            let done = lock.withLock { () -> Bool in
                if _closed { return true }
                exitWaiters.append(cont)
                return false
            }
            if done { cont.resume(returning: 0) }
        }
    }
    func close() async {
        let waiters = lock.withLock { () -> [CheckedContinuation<Int32?, Never>] in
            _closed = true
            let copy = exitWaiters
            exitWaiters = []
            return copy
        }
        waiters.forEach { $0.resume(returning: 0) }
        outputCont.finish()
        errorsCont.finish()
    }
}

private final class PersistentHcByteChannel: ByteChannel, @unchecked Sendable {
    private let lock = NSLock()
    private var outputCont: AsyncThrowingStream<Data, any Error>.Continuation!
    private var errorsCont: AsyncThrowingStream<Data, any Error>.Continuation!
    let output: AsyncThrowingStream<Data, any Error>
    let errors: AsyncThrowingStream<Data, any Error>
    private var buffer = Data()
    private var _hellos = 0
    private var _lists = 0
    private let coreId: String
    private let machinesJSON: String
    private let terminalsJSON: String

    var hellos: Int { lock.withLock { _hellos } }
    var lists: Int { lock.withLock { _lists } }

    init(coreId: String, machinesJSON: String = "[]", terminalsJSON: String) {
        self.coreId = coreId
        self.machinesJSON = machinesJSON
        self.terminalsJSON = terminalsJSON
        var out: AsyncThrowingStream<Data, any Error>.Continuation!
        var err: AsyncThrowingStream<Data, any Error>.Continuation!
        output = AsyncThrowingStream { out = $0 }
        errors = AsyncThrowingStream { err = $0 }
        outputCont = out
        errorsCont = err
    }

    func write(_ data: Data) async throws {
        let lines: [Data] = lock.withLock {
            buffer.append(data)
            var out: [Data] = []
            while let nl = buffer.firstIndex(of: 0x0a) {
                out.append(Data(buffer[..<nl]))
                buffer = Data(buffer[buffer.index(after: nl)...])
            }
            return out
        }
        for line in lines {
            guard let json = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let id = json["id"] as? Int,
                  let method = json["method"] as? String else { continue }
            if method == "hello" {
                lock.withLock { _hellos += 1 }
                let reply = "{\"jsonrpc\":\"2.0\",\"id\":\(id),\"result\":{\"generation\":1,\"core\":{\"id\":\"\(coreId)\"},\"methods\":[\"terminal.list\",\"terminal.attach\"]}}\n"
                outputCont.yield(Data(reply.utf8))
            } else if method == "terminal.list" {
                lock.withLock { _lists += 1 }
                let reply = "{\"jsonrpc\":\"2.0\",\"id\":\(id),\"result\":{\"machines\":\(machinesJSON),\"terminals\":\(terminalsJSON)}}\n"
                outputCont.yield(Data(reply.utf8))
            }
        }
    }

    func resize(columns: Int, rows: Int) async throws {}
    func closeInput() async {}
    func exitStatus() async -> Int32? { nil }
    func close() async {
        outputCont.finish()
        errorsCont.finish()
    }
}

private final class PersistentHostConnection: ChainConnection, @unchecked Sendable {
    let plan = ConnectionPlan(
        jumps: [],
        target: Hop(scope: .target, host: "host.invalid", port: 22, username: "dev", credential: .password(credentialID: "s1")),
        route: .directTCPIP
    )
    private let lock = NSLock()
    private let windows: Bool
    private let coreId: String
    private let machinesJSON: String
    private let terminalsJSON: String
    private var _commands: [String] = []
    private var _shChannels: [PersistentPosixByteChannel] = []
    private var _hcChannels: [PersistentHcByteChannel] = []

    var commands: [String] { lock.withLock { _commands } }
    var shChannels: [PersistentPosixByteChannel] { lock.withLock { _shChannels } }
    var hcChannels: [PersistentHcByteChannel] { lock.withLock { _hcChannels } }

    init(windows: Bool = false, coreId: String = "core-1", machinesJSON: String = "[]", terminalsJSON: String = "[{\"address\":\"t1\",\"name\":\"t1\",\"created_ms\":100,\"state\":\"live\",\"pid\":10}]") {
        self.windows = windows
        self.coreId = coreId
        self.machinesJSON = machinesJSON
        self.terminalsJSON = terminalsJSON
    }

    func openShell(_ request: ShellRequest) async throws -> any ByteChannel { FakeByteChannel() }

    func exec(_ command: String) async throws -> any ByteChannel {
        lock.withLock { _commands.append(command) }
        if command == "/bin/sh" {
            let field = "__SHINPHONY_FIELD__"
            let ch = PersistentPosixByteChannel(
                tmuxOutput: "__SHINPHONY_REMOTE_TMUX__\n__SHINPHONY_AVAILABLE__\nwork\(field)0\(field)1\(field)$1\(field)100\(field)1700000000\(field)/srv\n__SHINPHONY_REMOTE_ZELLIJ__\n__SHINPHONY_REMOTE_SCREEN__\n__SHINPHONY_REMOTE_BYOBU__"
            )
            lock.withLock { _shChannels.append(ch) }
            return ch
        }
        if command == RemoteShellCapabilities.windowsProbeCommand {
            let ch = FakeByteChannel()
            if windows {
                ch.emit("\(RemoteShellCapabilities.windowsMarker)\n")
            } else {
                ch.exitCode = 1
            }
            ch.end()
            return ch
        }
        if command.contains("connect --session") || (windows && command.contains("EncodedCommand")) {
            let ch = PersistentHcByteChannel(coreId: coreId, machinesJSON: machinesJSON, terminalsJSON: terminalsJSON)
            lock.withLock { _hcChannels.append(ch) }
            return ch
        }
        let ch = FakeByteChannel()
        if command == "uname -s" {
            if windows {
                ch.exitCode = 127
            } else {
                ch.emit("Linux\n")
            }
        } else if command == RemoteShellCapabilities.posixProbeCommand {
            if windows {
                ch.exitCode = 1
            } else {
                ch.emit("\(RemoteShellCapabilities.posixMarker)\n")
            }
        } else {
            ch.exitCode = 1
        }
        ch.end()
        return ch
    }

    func openTCPStream(host: String, port: Int) async throws -> any ByteChannel { FakeByteChannel() }
    func openSFTPStream() async throws -> any ByteChannel { FakeByteChannel() }
    func close() async {}
}

final class DiscoveryMultiplexTests: XCTestCase {
    private let server = ServerProfile(id: "s1", name: "Host", host: "host.invalid", port: 22, username: "dev")

    func testWindowsHostNeverOpensPosixPersistentCommandRunner() async throws {
        let connection = PersistentHostConnection(windows: true)
        let ensurer = FakeEnsurer { .connected(EnsuredConnection(connection: connection, attach: nil, reused: true)) }
        let reads = HomeDiscoveryRead(ensurer: ensurer, pins: { _ in nil })

        for _ in 0..<3 {
            let outcome = await reads.read(server)
            XCTAssertEqual(outcome, .read)
        }

        XCTAssertTrue(connection.commands.filter { $0 == "/bin/sh" }.isEmpty)
        XCTAssertTrue(connection.commands.filter { $0 == RemoteSessionDiscovery.posixCommand }.isEmpty)
        XCTAssertEqual(connection.commands.filter { $0 == RemoteShellCapabilities.windowsProbeCommand }.count, 1)
        XCTAssertEqual(connection.hcChannels.count, 1)
        XCTAssertEqual(connection.hcChannels.first?.hellos, 1)
        XCTAssertEqual(connection.hcChannels.first?.lists, 3)
        await reads.releaseChannels(for: ["s1"])
    }

    func testPosixHostReusesPersistentShellAndHcStreamAndCachesCapabilities() async throws {
        let connection = PersistentHostConnection(windows: false, coreId: "core-mini")
        let ensurer = FakeEnsurer { .connected(EnsuredConnection(connection: connection, attach: nil, reused: true)) }
        let reads = HomeDiscoveryRead(ensurer: ensurer, pins: { _ in nil })

        for _ in 0..<5 {
            let outcome = await reads.read(server)
            XCTAssertEqual(outcome, .read)
        }

        XCTAssertEqual(connection.commands.filter { $0 == "uname -s" }.count, 1)
        XCTAssertEqual(connection.commands.filter { $0 == RemoteShellCapabilities.posixProbeCommand }.count, 1)
        XCTAssertEqual(connection.shChannels.count, 1)
        XCTAssertEqual(connection.shChannels.first?.commandsRun, 5)
        XCTAssertEqual(connection.hcChannels.count, 1)
        XCTAssertEqual(connection.hcChannels.first?.hellos, 1)
        XCTAssertEqual(connection.hcChannels.first?.lists, 5)
        let discovered = await reads.discovered["s1"]
        let found = try XCTUnwrap(discovered)
        XCTAssertEqual(Set(found.targets.map(\.manager)), [.tmux, .hc])
        await reads.releaseChannels(for: ["s1"])
    }

    func testTabSidebandLendingBorrowsLiveTabChannelUnderBudgetAndFallsBackToServiceLease() async throws {
        let tabConnection = PersistentHostConnection(windows: false, coreId: "core-tab")
        let serviceConnection = PersistentHostConnection(windows: false, coreId: "core-service")
        let ensurer = FakeEnsurer { .connected(EnsuredConnection(connection: serviceConnection, attach: nil, reused: false)) }
        let sideband = TabSidebandBook(channelBudget: 1)
        await sideband.register(sessionID: "tab-1", serverID: "s1", connection: tabConnection)

        let reads = HomeDiscoveryRead(ensurer: ensurer, pins: { _ in nil }, sideband: sideband)
        let first = await reads.read(server)
        XCTAssertEqual(first, .read)
        XCTAssertEqual(ensurer.asked.count, 0)
        XCTAssertEqual(tabConnection.shChannels.count, 1)

        let borrowed = await sideband.borrow(serverID: "s1")
        let held = try XCTUnwrap(borrowed)
        let second = await reads.read(server)
        XCTAssertEqual(second, .read)
        XCTAssertEqual(ensurer.asked.count, 1)
        XCTAssertEqual(ensurer.asked.first?.2, .poll)
        await held.release()
        await reads.releaseChannels(for: ["s1"])
    }

    func testLivePushReadinessRequiresRegistrationAuthorizationAndActiveHookRelayPairing() async throws {
        let defaults = DefaultsStore(backend: InMemoryDefaultsBackend())
        let receipt = await defaults.migrationRead().receipt
        let pairedHook = ServerProfile(id: "hook-ok", name: "Hook", host: "h1.invalid", port: 22, username: "dev")
        let revokedHook = ServerProfile(id: "hook-revoked", name: "Revoked", host: "h2.invalid", port: 22, username: "dev")
        let sshOnly = ServerProfile(id: "ssh-only", name: "SSH", host: "h3.invalid", port: 22, username: "dev")

        try await defaults.write(
            JSONValue.object(["binary": .string("a"), "profile": .string("p1"), "platform": .string("posix")]),
            to: DefaultsKeys.notificationDaemon.key("hook-ok"),
            receipt: receipt
        )
        try await defaults.write(
            JSONValue.object(["binary": .string("a"), "profile": .string("p2"), "platform": .string("posix"), "revoked": .string("true")]),
            to: DefaultsKeys.notificationDaemon.key("hook-revoked"),
            receipt: receipt
        )

        let servers = [pairedHook, revokedHook, sshOnly]
        let live = await DiscoveryPushReadiness.state(
            status: PushStatus(authorization: .authorized, deviceToken: "deadbeef"),
            deviceConfigured: true,
            servers: servers,
            defaults: defaults
        )
        XCTAssertTrue(live.isLivePushActive(for: "hook-ok"))
        XCTAssertFalse(live.isLivePushActive(for: "hook-revoked"))
        XCTAssertFalse(live.isLivePushActive(for: "ssh-only"))

        let denied = await DiscoveryPushReadiness.state(
            status: PushStatus(authorization: .denied, deviceToken: "deadbeef"),
            deviceConfigured: true,
            servers: servers,
            defaults: defaults
        )
        XCTAssertFalse(denied.isLivePushActive(for: "hook-ok"))

        let unregistered = await DiscoveryPushReadiness.state(
            status: PushStatus(authorization: .authorized, deviceToken: nil),
            deviceConfigured: true,
            servers: servers,
            defaults: defaults
        )
        XCTAssertFalse(unregistered.isLivePushActive(for: "hook-ok"))

        let notConfigured = await DiscoveryPushReadiness.state(
            status: PushStatus(authorization: .provisional, deviceToken: "deadbeef"),
            deviceConfigured: false,
            servers: servers,
            defaults: defaults
        )
        XCTAssertFalse(notConfigured.isLivePushActive(for: "hook-ok"))
    }
}
