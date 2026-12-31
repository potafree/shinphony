import XCTest
@testable import Sessions

/// Port of test/rex_revision_test.dart (8 cases).
final class RexRevisionTests: XCTestCase {
    /// A fake Rex control endpoint on an in-memory pipe; returns the hello
    /// it received.
    static func fakeRex(welcomeRevision: Int) -> (client: PipeEnd, hello: Task<[String: Any], Error>, peer: FakeWebSocketPeer) {
        let (client, server) = PipeEnd.pair()
        let peer = FakeWebSocketPeer(server)
        let hello = Task { () -> [String: Any] in
            try await peer.acceptHandshake(protocol: RexControl.subprotocol)
            let row = try await peer.nextText()
            try await peer.sendJSON([
                "type": "welcome", "protocol": "rex.control.v1",
                "api_revision": welcomeRevision, "api_server_revision": welcomeRevision,
            ])
            return row
        }
        return (client, hello, peer)
    }

    static func status(revision: Int = 24, endpoint: String? = nil) -> [String: Any] {
        [
            "endpoint": endpoint ?? "unix:///tmp/example/rex.sock",
            "instance_id": "instance-example",
            "host_id": "host-example",
            "api_revision": revision,
        ]
    }

    func testHelloAsksForExactlyTheNewestTestedRevision() async throws {
        let (client, hello, peer) = Self.fakeRex(welcomeRevision: 24)
        let control = try await RexControl.connect(over: client)
        let row = try await hello.value
        XCTAssertEqual(row["type"] as? String, "hello")
        XCTAssertEqual(row["api_revision"] as? Int, 24)
        XCTAssertEqual(row["api_min_revision"] as? Int, 24)
        XCTAssertEqual((row["client"] as? [String: Any])?["name"] as? String, "Shinphony")
        await control.close()
        withExtendedLifetime(peer) {}
    }

    func testAWelcomeBelowTheNewestTestedRevisionAsksToUpdateRex() async throws {
        let (client, hello, peer) = Self.fakeRex(welcomeRevision: 8)
        do {
            _ = try await RexControl.connect(over: client)
            XCTFail("expected update_required")
        } catch {
            XCTAssertEqual((error as? RexFailure)?.code, "update_required")
        }
        XCTAssertEqual(RexFailure("update_required").message,
                       "Update Rex to \(RexControl.minimumVersion) or later on the server.")
        _ = try await hello.value
        withExtendedLifetime(peer) {}
    }

    func testServerStatusOfAnOlderRexAsksToUpdateRex() {
        XCTAssertThrowsError(try RexProvider.serverStatus(Self.status(revision: 8))) {
            XCTAssertEqual(($0 as? RexFailure)?.message, "Update Rex to 0.1.0-preview.25 or later on the server.")
        }
    }

    func testServerStatusOfANonUnixEndpointNamesTheSocket() {
        XCTAssertThrowsError(try RexProvider.serverStatus(Self.status(endpoint: "http://127.0.0.1:1"))) {
            XCTAssertEqual(($0 as? RexFailure)?.message, "Rex must listen on a local Unix socket.")
        }
    }

    func testServerStatusOfTheNewestRexYieldsItsIdentity() throws {
        let parsed = try RexProvider.serverStatus(Self.status(revision: 25))
        XCTAssertEqual(parsed.socket, "/tmp/example/rex.sock")
        XCTAssertEqual(parsed.instance, "instance-example")
        XCTAssertEqual(parsed.host, "host-example")
    }

    func testAMacOSDefaultSocketPathIsDecodedFromItsEndpointURI() throws {
        let parsed = try RexProvider.serverStatus(Self.status(
            endpoint: "unix:///Users/alice/Library/Application%20Support/rex/server.sock"))
        XCTAssertEqual(parsed.socket, "/Users/alice/Library/Application Support/rex/server.sock")
    }

    func testADecodedSocketWithAControlCharacterIsStillRefused() {
        XCTAssertThrowsError(try RexProvider.serverStatus(Self.status(endpoint: "unix:///tmp/example%0A/rex.sock")))
    }

    func testTheStatusCommandNamesASavedSocketAsRexPrintsIt() throws {
        let command = try RexProvider.statusCommand(socket: "/Users/alice/Library/Application Support/rex/server.sock")
        XCTAssertTrue(command.contains(
            "--server 'unix:///Users/alice/Library/Application%20Support/rex/server.sock'"), command)
    }
}
