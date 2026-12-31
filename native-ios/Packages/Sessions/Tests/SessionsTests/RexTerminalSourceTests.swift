import XCTest
@testable import Sessions

/// A fake Rex server on in-memory pipes: the first stream opened is the
/// control WebSocket, every later one a data WebSocket.
final class FakeRexServer: @unchecked Sendable {
    static let nonce: UInt64 = 0x0102_0304_0506_0708
    static let ticket = RexDataStreamTests.ticket

    private let lock = NSLock()
    private var calls: [(method: String, payload: [String: Any])] = []
    private var peers: [FakeWebSocketPeer] = []
    private var tasks: [Task<Void, Never>] = []
    var views: [String: [String: Any]]
    var dataScript: (FakeWebSocketPeer) async throws -> Void
    private(set) var dataPeer: FakeWebSocketPeer?
    private(set) var controlPeer: FakeWebSocketPeer?

    init(views: [String: [String: Any]], dataScript: @escaping (FakeWebSocketPeer) async throws -> Void) {
        self.views = views
        self.dataScript = dataScript
    }

    func methods() -> [String] { lock.withLock { calls.map(\.method) } }
    func payloads(_ method: String) -> [[String: Any]] {
        lock.withLock { calls.filter { $0.method == method }.map(\.payload) }
    }

    lazy var opener: RexStreamOpener = { [unowned self] in self.open() }

    private func open() -> RexByteStream {
        let (client, server) = PipeEnd.pair()
        let peer = FakeWebSocketPeer(server)
        let isControl: Bool = lock.withLock {
            peers.append(peer)
            if controlPeer == nil {
                controlPeer = peer
                return true
            }
            dataPeer = peer
            return false
        }
        let task = Task { [self] in
            do {
                if isControl { try await serveControl(peer) } else { try await serveData(peer) }
            } catch {}
        }
        lock.withLock { tasks.append(task) }
        return client
    }

    private func serveControl(_ peer: FakeWebSocketPeer) async throws {
        try await peer.acceptHandshake(protocol: RexControl.subprotocol)
        _ = try await peer.nextText()
        try await peer.sendJSON(["type": "welcome", "protocol": "rex.control.v1", "api_revision": 24])
        while let event = try await peer.nextEvent() {
            guard case .message(.text(let text)) = event,
                  let row = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
                  let id = row["id"] as? String, let method = row["method"] as? String else { continue }
            let payload = row["payload"] as? [String: Any] ?? [:]
            lock.withLock { calls.append((method, payload)) }
            var response: [String: Any] = ["type": "response", "id": id]
            switch method {
            case "session.list":
                response["payload"] = ["sessions": views.keys.sorted().map { ["session_id": $0] }]
            case "session.attach":
                if let view = views[payload["session_id"] as? String ?? ""] {
                    response["payload"] = ["view": view]
                } else {
                    response["error"] = ["code": "session_not_found"]
                }
            case "data.connect":
                response["payload"] = ["ticket": Self.ticket]
            default:
                response["payload"] = [String: Any]()
            }
            try await peer.sendJSON(response)
        }
    }

    private func serveData(_ peer: FakeWebSocketPeer) async throws {
        try await peer.acceptHandshake(protocol: RexDataStream.subprotocol)
        _ = try await peer.nextEvent()
        try await peer.sendBinary(RexDataStreamTests.welcome(nonce: Self.nonce))
        try await dataScript(peer)
    }

    static func apc(_ json: String, nonce: UInt64 = nonce) -> Data {
        Data("\u{1b}_rex1;\(nonce);\(json)\u{1b}\\".utf8)
    }
}

final class RexTerminalSourceTests: XCTestCase {
    static let server = RexServerStatus(socket: RexReconnectTests.socket, instance: RexReconnectTests.after,
                                        host: RexReconnectTests.host)
    static let routed = RexTarget(block: RexReconnectTests.block, socket: RexReconnectTests.socket,
                                  instanceId: RexReconnectTests.before, sessionId: RexReconnectTests.session)

    static let restored = Data("RESTORED\r\n".utf8)
    static let convert: RexTerminalDecoder.Converter = { snapshot in
        guard snapshot == RexProtocolTests.envelope() else { throw RexFailure("unexpected_snapshot") }
        return restored
    }

    private final class Sink: @unchecked Sendable {
        private let lock = NSLock()
        private var bytes = Data()
        private var states: [SourceState] = []
        func add(_ data: Data) { lock.withLock { bytes.append(data) } }
        func state(_ state: SourceState) { lock.withLock { states.append(state) } }
        var output: Data { lock.withLock { bytes } }
        var seen: [SourceState] { lock.withLock { states } }
    }

    private let queue = DispatchQueue(label: "rex-source-tests")

    private func source(_ fake: FakeRexServer, target: RexTarget = routed, columns: Int = 80, rows: Int = 24)
        -> (RexTerminalSource, Sink) {
        let source = RexTerminalSource(target: target, server: Self.server, columns: columns, rows: rows,
                                       openStream: fake.opener, convert: Self.convert, delivery: queue)
        let sink = Sink()
        source.onOutput = sink.add
        source.onStateChange = sink.state
        return (source, sink)
    }

    private func views() -> [String: [String: Any]] {
        [RexReconnectTests.session: RexReconnectTests.view([RexReconnectTests.block])]
    }

    func testSnapshotRestoreThenLiveStreamInOrder() async throws {
        let snapshot = RexProtocolTests.envelope()
        let live = Data("\u{1b}[32mLIVE\u{1b}[0m\r\n".utf8)
        let fake = FakeRexServer(views: views()) { peer in
            var rest = snapshot + live
            while !rest.isEmpty {
                try await peer.sendBinary(rest.prefix(100))
                rest = rest.dropFirst(100)
            }
        }
        let (source, sink) = source(fake)
        source.start()
        let expected = Self.restored + live
        let restored = await eventually(timeout: 5) { sink.output == expected }
        XCTAssertTrue(restored, "\(sink.output.count) bytes")
        XCTAssertEqual(source.state, .running)
        XCTAssertEqual(source.resolvedTarget?.instanceId, RexReconnectTests.after)
        XCTAssertTrue(source.answersTerminalQueries)
        XCTAssertTrue(source.ownsScreen)
        let methods = fake.methods()
        XCTAssertEqual(Array(methods.prefix(4)), ["session.attach", "session.own_block",
                                                  RexTerminalSource.terminalResize, "data.connect"])
        let own = try XCTUnwrap(fake.payloads("session.own_block").first)
        XCTAssertEqual(own["mode"] as? String, "take")
        XCTAssertEqual(own["block_ids"] as? [String], [RexReconnectTests.block])
        let resized = await eventually { fake.payloads(RexTerminalSource.terminalResize).count == 2 }
        XCTAssertTrue(resized)
        let args = fake.payloads(RexTerminalSource.terminalResize).map { $0["args"] as? [String: Int] }
        XCTAssertEqual(args, [["columns": 80, "rows": 24], ["columns": 80, "rows": 24]])
        source.stop()
        XCTAssertEqual(source.state, .stopped)
        XCTAssertNil(source.failure)
    }

    func testTypedInputIsWrittenInOrderWithTheBlockScope() async throws {
        let fake = FakeRexServer(views: views()) { peer in
            try await peer.sendBinary(RexProtocolTests.envelope())
        }
        let (source, _) = source(fake)
        source.send(Data("ls".utf8))
        source.start()
        source.send(Data("echo 中".utf8))
        source.send(Data("\r".utf8))
        let written = await eventually(timeout: 5) { fake.payloads(RexTerminalSource.terminalWrite).count == 2 }
        XCTAssertTrue(written)
        let writes = fake.payloads(RexTerminalSource.terminalWrite)
        XCTAssertEqual(writes.map { ($0["args"] as? [String: String])?["data"] }, ["echo 中", "\r"])
        XCTAssertEqual(writes.first?["session_id"] as? String, RexReconnectTests.session)
        XCTAssertEqual(writes.first?["block_id"] as? String, RexReconnectTests.block)
        source.stop()
    }

    func testChildExitedThenEndOfStreamFinishes() async throws {
        let fake = FakeRexServer(views: views()) { peer in
            try await peer.sendBinary(RexProtocolTests.envelope())
            try await peer.sendBinary(Data("bye\r\n".utf8) + FakeRexServer.apc("{\"type\":\"child_exited\"}"))
            try await peer.sendClose(1000)
        }
        let (source, sink) = source(fake)
        source.start()
        let finished = await eventually(timeout: 5) { source.state == .finished }
        XCTAssertTrue(finished, "\(source.state) \(String(describing: source.failure))")
        XCTAssertNil(source.failure)
        let delivered = await eventually { sink.seen.last == .finished }
        XCTAssertTrue(delivered)
        XCTAssertEqual(sink.seen.first, .running)
        XCTAssertFalse(String(decoding: sink.output, as: UTF8.self).contains("rex1;"))
    }

    func testEndOfStreamWithoutAnExitIsServerGone() async throws {
        let fake = FakeRexServer(views: views()) { peer in
            try await peer.sendBinary(RexProtocolTests.envelope())
            try await peer.sendBinary(FakeRexServer.apc("{\"type\":\"child_exited\"}", nonce: 99))
            try await peer.sendClose(1000)
        }
        let (source, _) = source(fake)
        source.start()
        let stopped = await eventually(timeout: 5) { source.state == .stopped }
        XCTAssertTrue(stopped)
        XCTAssertEqual(source.failure as? RexFailure, RexFailure("server_gone"))
    }

    func testABlockOnlyRouteIsLocatedThroughTheSessionList() async throws {
        let other = RexReconnectTests.otherSession
        var views = views()
        views[other] = RexReconnectTests.view([RexReconnectTests.otherBlock], session: other)
        let fake = FakeRexServer(views: views) { peer in
            try await peer.sendBinary(RexProtocolTests.envelope())
        }
        let (source, _) = source(fake, target: RexTarget(block: RexReconnectTests.block))
        source.start()
        let resolved = await eventually(timeout: 5) { source.resolvedTarget != nil }
        XCTAssertTrue(resolved)
        XCTAssertEqual(source.resolvedTarget?.sessionId, RexReconnectTests.session)
        XCTAssertEqual(fake.methods().first, "session.list")
        source.stop()
    }

    func testAGoneBlockStopsWithTargetGone() async throws {
        let fake = FakeRexServer(views: [
            RexReconnectTests.session: RexReconnectTests.view([RexReconnectTests.otherBlock]),
        ]) { _ in }
        let (source, _) = source(fake)
        source.start()
        let stopped = await eventually(timeout: 5) { source.state == .stopped }
        XCTAssertTrue(stopped)
        XCTAssertEqual(source.failure as? RexFailure, RexFailure("target_gone"))
        XCTAssertFalse(fake.methods().contains("data.connect"))
    }

    func testRapidResizesCoalesceToTheLatestSize() async throws {
        let fake = FakeRexServer(views: views()) { peer in
            try await peer.sendBinary(RexProtocolTests.envelope())
        }
        let (source, _) = source(fake)
        source.start()
        let attached = await eventually(timeout: 5) { fake.payloads(RexTerminalSource.terminalResize).count == 2 }
        XCTAssertTrue(attached)
        for columns in 81...90 { source.resize(columns: columns, rows: 30) }
        let settled = await eventually(timeout: 5) {
            (fake.payloads(RexTerminalSource.terminalResize).last?["args"] as? [String: Int]) == ["columns": 90, "rows": 30]
        }
        XCTAssertTrue(settled)
        XCTAssertLessThan(fake.payloads(RexTerminalSource.terminalResize).count, 2 + 10)
        source.stop()
    }

    func testOnlyRexAnswersQueriesAndOwnsTheScreen() {
        let rex = RexTerminalSource(target: Self.routed, server: Self.server, columns: 80, rows: 24,
                                    openStream: { throw RexFailure("unused") }, convert: Self.convert)
        let sources: [RemoteTerminalSource] = [
            rex, EchoSource(), PTYSource(transport: FakeTransport()),
            HcAttachSource(transport: FakeTransport(), detachMarker: "detached"),
        ]
        XCTAssertEqual(sources.map(\.answersTerminalQueries), [true, false, false, false])
        XCTAssertEqual(sources.map(\.ownsScreen), [true, false, false, false])
    }
}
