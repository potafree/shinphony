import AppCore
import AppWiring
import Foundation
import Sessions
import ShinConnect
import ShinModels
import ShinMosh
import XCTest

final class MoshAppWiringTests: XCTestCase {
    private let queue = DispatchQueue(label: "test.mosh.wiring")

    func testMoshConfiguredServerSelectsMoshTerminalSourceOverBootstrap() async throws {
        let key = "4NeCCgvZFe2RnPgrcU1PQw"
        let connection = MoshFakeChainConnection { command in
            XCTAssertTrue(command.contains("mosh-server new -s -c 256 -p 60000:60010"), command)
            return ("MOSH CONNECT 60001 \(key)\n", "", 0)
        }
        let server = ServerProfile(
            id: "srv-mosh",
            name: "Studio",
            host: "studio.example",
            port: 22,
            username: "me",
            moshSettings: MoshSettings()
        )
        let board = MoshFailureBoard()
        let factory = ChainSessionSources(
            delivery: queue,
            serverLookup: { id in id == server.id ? server : nil },
            moshFailures: board
        )
        let session = OpenSession(id: "tab-mosh-1", serverID: server.id, title: "Studio")
        let made = try await factory.makeSource(
            on: EnsuredConnection(connection: connection, attach: nil, reused: false),
            for: session,
            size: TerminalSize(columns: 100, rows: 32)
        )

        let moshSource = try XCTUnwrap(made.source as? MoshTerminalSource)
        XCTAssertEqual(moshSource.endpoint, MoshEndpoint(host: "studio.example", port: 60001, keyBase64: key))
        XCTAssertTrue(connection.shells.isEmpty, "Mosh-configured server must never open a plain SSH PTY shell")
        XCTAssertNil(board.failure(for: session.id))
    }

    func testMoshConfiguredServerNeverSilentlyFallsBackToPlainSSHOnMissingServer() async {
        let connection = MoshFakeChainConnection { _ in
            ("\(shinphonyMoshServerMissingMarker)\n", "", 127)
        }
        let server = ServerProfile(
            id: "srv-mosh-missing",
            name: "NoMosh",
            host: "nomosh.example",
            port: 22,
            username: "me",
            moshSettings: MoshSettings()
        )
        let board = MoshFailureBoard()
        let factory = ChainSessionSources(
            delivery: queue,
            serverLookup: { id in id == server.id ? server : nil },
            moshFailures: board
        )
        let session = OpenSession(id: "tab-missing", serverID: server.id, title: "NoMosh")

        do {
            _ = try await factory.makeSource(
                on: EnsuredConnection(connection: connection, attach: nil, reused: false),
                for: session,
                size: TerminalSize(columns: 80, rows: 24)
            )
            XCTFail("Expected MoshBootstrapError(.missingServer), never a silent plain SSH fallback")
        } catch let error as MoshBootstrapError {
            XCTAssertEqual(error.kind, .missingServer)
            let failure = MoshFailureMapper.providerFailure(for: error)
            XCTAssertEqual(failure?.kind, .unavailable)
            XCTAssertTrue(failure?.message.contains("mosh-server was not found") == true)
            XCTAssertEqual(board.failure(for: session.id), failure)
        } catch {
            XCTFail("Unexpected error type: \(error)")
        }
        XCTAssertTrue(connection.shells.isEmpty, "Must never fall back to plain SSH shell when mosh-server is missing")
    }

    func testMoshBootstrapStderrPermissionDeniedMapsToProviderFailureAndRecordsBoard() async {
        let connection = MoshFakeChainConnection { _ in
            ("", "mosh-server: Permission denied\n", 1)
        }
        let server = ServerProfile(
            id: "srv-mosh-perm",
            name: "Locked",
            host: "locked.example",
            port: 22,
            username: "me",
            moshSettings: MoshSettings()
        )
        let board = MoshFailureBoard()
        let factory = ChainSessionSources(
            delivery: queue,
            serverLookup: { id in id == server.id ? server : nil },
            moshFailures: board
        )
        let session = OpenSession(id: "tab-perm", serverID: server.id, title: "Locked")

        do {
            _ = try await factory.makeSource(
                on: EnsuredConnection(connection: connection, attach: nil, reused: false),
                for: session,
                size: TerminalSize()
            )
            XCTFail("Expected permissionDenied failure")
        } catch let error as MoshBootstrapError {
            XCTAssertEqual(error.kind, .permissionDenied)
            XCTAssertEqual(error.providerFailure.kind, .permissionDenied)
            XCTAssertEqual(board.failure(for: session.id), error.providerFailure)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
        XCTAssertTrue(connection.shells.isEmpty)
    }

    func testMoshConfiguredServerRejectsHcAndRexTargetsWithoutPlainSSHFallback() async {
        let connection = MoshFakeChainConnection { _ in ("", "", 0) }
        let server = ServerProfile(
            id: "srv-mosh-mux",
            name: "Studio",
            host: "studio.example",
            port: 22,
            username: "me",
            moshSettings: MoshSettings()
        )
        let board = MoshFailureBoard()
        let factory = ChainSessionSources(
            delivery: queue,
            serverLookup: { id in id == server.id ? server : nil },
            moshFailures: board
        )

        for target in [
            RemoteSessionTarget(manager: .hc, name: "t1a", hcCoreId: "c1", hcCreatedMs: 1, hcSession: "main"),
            RemoteSessionTarget(manager: .rex, name: "block-1"),
        ] {
            let session = OpenSession(id: "tab-\(target.manager.rawValue)", serverID: server.id, title: "Mux", target: target)
            do {
                _ = try await factory.makeSource(
                    on: EnsuredConnection(connection: connection, attach: target, reused: false),
                    for: session,
                    size: TerminalSize()
                )
                XCTFail("Expected MoshSourceError.unsupportedTarget for \(target.manager)")
            } catch let error as MoshSourceError {
                XCTAssertEqual(error, .unsupportedTarget(target.manager))
                XCTAssertEqual(board.failure(for: session.id), error.providerFailure)
            } catch {
                XCTFail("Unexpected error: \(error)")
            }
        }
        XCTAssertTrue(connection.shells.isEmpty)
        XCTAssertTrue(connection.commands.isEmpty)
    }

    func testMoshConfiguredServerUsesUdpHostOverrideAndTmuxStartup() async throws {
        let key = "4NeCCgvZFe2RnPgrcU1PQw"
        let connection = MoshFakeChainConnection { command in
            XCTAssertTrue(command.contains("-p 60005:60008"), command)
            XCTAssertTrue(command.contains("attach-session -t"), command)
            return ("MOSH CONNECT 60006 \(key)\n", "", 0)
        }
        let server = ServerProfile(
            id: "srv-mosh-tmux",
            name: "Studio",
            host: "ssh.example",
            port: 22,
            username: "me",
            moshSettings: MoshSettings(udpHost: "udp.example", portRangeStart: 60005, portRangeEnd: 60008)
        )
        let target = RemoteSessionTarget(manager: .tmux, name: "work")
        let factory = ChainSessionSources(
            delivery: queue,
            serverLookup: { id in id == server.id ? server : nil }
        )
        let session = OpenSession(id: "tab-tmux", serverID: server.id, title: "work", target: target)
        let made = try await factory.makeSource(
            on: EnsuredConnection(connection: connection, attach: target, reused: false),
            for: session,
            size: TerminalSize(columns: 120, rows: 40)
        )

        let moshSource = try XCTUnwrap(made.source as? MoshTerminalSource)
        XCTAssertEqual(moshSource.endpoint, MoshEndpoint(host: "udp.example", port: 60006, keyBase64: key))
        XCTAssertTrue(connection.shells.isEmpty)
    }
}

private final class MoshFakeByteChannel: ByteChannel, @unchecked Sendable {
    let output: AsyncThrowingStream<Data, any Error>
    let errors: AsyncThrowingStream<Data, any Error>
    private let exitCode: Int32

    init(stdout: String, stderr: String, exitCode: Int32) {
        self.exitCode = exitCode
        output = AsyncThrowingStream { continuation in
            if !stdout.isEmpty { continuation.yield(Data(stdout.utf8)) }
            continuation.finish()
        }
        errors = AsyncThrowingStream { continuation in
            if !stderr.isEmpty { continuation.yield(Data(stderr.utf8)) }
            continuation.finish()
        }
    }

    func write(_ data: Data) async throws {}
    func resize(columns: Int, rows: Int) async throws {}
    func closeInput() async {}
    func exitStatus() async -> Int32? { exitCode }
    func close() async {}
}

private final class MoshFakeChainConnection: ChainConnection, @unchecked Sendable {
    let plan = ConnectionPlan(
        jumps: [],
        target: Hop(scope: .target, host: "studio.example", port: 22, username: "me", credential: .password(credentialID: "s1")),
        route: .directTCPIP
    )
    private let lock = NSLock()
    private var _shells: [ShellRequest] = []
    private var _commands: [String] = []
    private let handler: @Sendable (String) -> (stdout: String, stderr: String, status: Int32)

    init(handler: @escaping @Sendable (String) -> (stdout: String, stderr: String, status: Int32)) {
        self.handler = handler
    }

    var shells: [ShellRequest] { lock.withLock { _shells } }
    var commands: [String] { lock.withLock { _commands } }

    func openShell(_ request: ShellRequest) async throws -> any ByteChannel {
        lock.withLock { _shells.append(request) }
        return MoshFakeByteChannel(stdout: "", stderr: "", exitCode: 0)
    }

    func exec(_ command: String) async throws -> any ByteChannel {
        lock.withLock { _commands.append(command) }
        let response = handler(command)
        return MoshFakeByteChannel(stdout: response.stdout, stderr: response.stderr, exitCode: response.status)
    }

    func openTCPStream(host: String, port: Int) async throws -> any ByteChannel {
        MoshFakeByteChannel(stdout: "", stderr: "", exitCode: 0)
    }

    func openSFTPStream() async throws -> any ByteChannel {
        MoshFakeByteChannel(stdout: "", stderr: "", exitCode: 0)
    }

    func close() async {}
}
