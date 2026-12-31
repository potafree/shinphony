import AppCore
import AppWiring
import Foundation
import Sessions
import ShinConnect
import ShinModels
import XCTest

final class ChainSessionSourcesTests: XCTestCase {
    private let queue = DispatchQueue(label: "test.delivery")

    private func waitUntil(_ condition: @escaping () -> Bool) async throws {
        for _ in 0..<200 where !condition() {
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTAssertTrue(condition())
    }

    func testTransportDeliversOutputInOrderAndWritesInOrder() async throws {
        let channel = FakeByteChannel()
        let transport = ByteChannelTransport(channel: channel, delivery: queue)
        let received = Locked<[String]>([])
        transport.onReceive = { data in received.mutate { $0.append(String(decoding: data, as: UTF8.self)) } }
        transport.start()
        channel.emit("a")
        channel.emit("b")
        for index in 0..<20 { transport.send(Data("\(index),".utf8)) }
        transport.resize(columns: 100, rows: 30)
        try await waitUntil { received.value == ["a", "b"] && channel.written.count == 20 && channel.sizes.count == 1 }
        XCTAssertEqual(channel.written.map { String(decoding: $0, as: UTF8.self) }, (0..<20).map { "\($0)," })
        XCTAssertEqual(channel.sizes, [[100, 30]])
    }

    func testTransportReportsTheEndOnceAndSendsFromTwoTasks() async throws {
        let channel = FakeByteChannel()
        let transport = ByteChannelTransport(channel: channel, delivery: queue)
        let closes = Locked<[TransportClose]>([])
        transport.onClose = { close in closes.mutate { $0.append(close) } }
        transport.start()
        await withTaskGroup(of: Void.self) { group in
            group.addTask { for _ in 0..<50 { transport.send(Data("x".utf8)) } }
            group.addTask { for _ in 0..<50 { transport.send(Data("y".utf8)) } }
        }
        try await waitUntil { channel.written.count == 100 }
        channel.end()
        transport.close()
        try await waitUntil { closes.value.count == 1 && channel.closed == 1 }
        XCTAssertEqual(closes.value, [.ended(exitCode: 0)])
    }

    func testAPlainSessionOpensALoginShellAtTheTerminalSize() async throws {
        let connection = FakeChainConnection()
        let factory = ChainSessionSources(delivery: queue)
        let session = OpenSession(id: "a", serverID: "s1", title: "shell")
        let made = try await factory.makeSource(
            on: EnsuredConnection(connection: connection, attach: nil, reused: false), for: session,
            size: TerminalSize(columns: 90, rows: 40))
        XCTAssertTrue(made.source is PTYSource)
        XCTAssertEqual(connection.shells.map(\.columns), [90])
        XCTAssertEqual(connection.shells.map(\.rows), [40])
        XCTAssertEqual(connection.shells.first?.startupCommand, RemoteShellStartupCommand.build(remoteTarget: nil))
    }

    func testAnHcSessionAttachesItsConfirmedTarget() async throws {
        let connection = FakeChainConnection()
        let factory = ChainSessionSources(delivery: queue, detachMarker: { "MARK" })
        let target = RemoteSessionTarget(manager: .hc, name: "t1a", hcCoreId: "core1", hcCreatedMs: 1, hcSession: "main")
        let session = OpenSession(id: "a", serverID: "s1", title: "agent", target: target)
        let made = try await factory.makeSource(
            on: EnsuredConnection(connection: connection, attach: target, reused: false), for: session,
            size: TerminalSize(columns: 80, rows: 24))
        XCTAssertTrue(made.source is HcAttachSource)
        made.source.start()
        made.resize(80, 24)
        try await waitUntil { connection.shells.count == 1 }
        XCTAssertEqual(
            connection.shells.first?.startupCommand,
            RemoteShellStartupCommand.build(remoteTarget: target, hcDetachMarker: "MARK"))
    }

    /// NR-98d: a tmux session (New session ▸ tmux, or a tmux row) threw `.manager(.tmux)` and the page said
    /// "Couldn't open the terminal". It attaches with the shared tmux settings in one shell, never a plain shell (M93).
    func testATmuxSessionAttachesItsSessionWithTheSharedSettings() async throws {
        let connection = FakeChainConnection()
        let factory = ChainSessionSources(delivery: queue)
        let target = RemoteSessionTarget(manager: .tmux, name: "work")
        let session = OpenSession(id: "a", serverID: "s1", title: "work", target: target)
        let made = try await factory.makeSource(
            on: EnsuredConnection(connection: connection, attach: target, reused: false), for: session,
            size: TerminalSize(columns: 100, rows: 30))
        XCTAssertTrue(made.source is PTYSource)
        XCTAssertEqual(connection.shells.map(\.columns), [100])
        let command = try XCTUnwrap(connection.shells.first?.startupCommand)
        XCTAssertEqual(command, try TmuxProvider.startupCommand(target: target, configureTmux: true))
        XCTAssertTrue(command.contains("attach-session -t 'work'"), command)
        XCTAssertTrue(command.contains("> ~/.shinphony/tmux.conf"), command)
    }

    func testARexSessionWithoutARexMakerThrows() async {
        let connection = FakeChainConnection()
        let factory = ChainSessionSources(delivery: queue)
        let target = RemoteSessionTarget(manager: .rex, name: "block")
        let session = OpenSession(id: "a", serverID: "s1", title: "block", target: target)
        do {
            _ = try await factory.makeSource(
                on: EnsuredConnection(connection: connection, attach: target, reused: false), for: session,
                size: TerminalSize())
            XCTFail("expected a throw")
        } catch {
            XCTAssertEqual(error as? SessionSourceUnavailable, .rex)
        }
    }
}

final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value { lock.withLock { stored } }
    func mutate(_ change: (inout Value) -> Void) { lock.withLock { change(&stored) } }
}
