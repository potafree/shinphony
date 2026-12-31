import Foundation
import ShinModels
import XCTest
@testable import ShinNotify

/// Answers every request of a session it is installed in; nothing leaves the process.
final class StubRelayProtocol: URLProtocol, @unchecked Sendable {
    struct Reply: Sendable {
        var status = 200
        var body = Data("{}".utf8)
        var headers: [String: String] = ["Content-Type": "application/json"]
    }

    struct Seen: Sendable {
        var request: URLRequest
        var body: Data?
    }

    static let reply = Locked(Reply())
    static let seen = Locked<[Seen]>([])

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubRelayProtocol.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var body = request.httpBody
        if body == nil, let stream = request.httpBodyStream {
            stream.open()
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                data.append(buffer, count: count)
            }
            stream.close()
            body = data
        }
        Self.seen.mutate { $0.append(Seen(request: request, body: body)) }
        let reply = Self.reply.value
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: "HTTP/1.1",
                                       headerFields: reply.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: reply.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

final class RelayTransportTests: XCTestCase {
    let base = URL(string: "https://relay.test.invalid")!

    override func setUp() {
        StubRelayProtocol.reply.value = .init()
        StubRelayProtocol.seen.value = []
    }

    func transport(_ lane: NotificationLane) throws -> URLSessionRelayTransport {
        URLSessionRelayTransport(configuration: try RelayConfiguration(baseURL: base, lane: lane),
                                 session: StubRelayProtocol.session())
    }

    func testBaseURLComesFromConfigurationAndLanePrefixesThePath() throws {
        XCTAssertEqual(try RelayConfiguration(baseURL: base, lane: .production).url(for: "/v1/pair").absoluteString,
                       "https://relay.test.invalid/production/v1/pair")
        XCTAssertEqual(try RelayConfiguration(baseURL: base, lane: .testflight).url(for: "/v1/pair").absoluteString,
                       "https://relay.test.invalid/testflight/v1/pair")
        XCTAssertEqual(try RelayConfiguration(baseURL: base, lane: .sandbox).url(for: "/v1/pair").absoluteString,
                       "https://relay.test.invalid/v1/pair")
        let configured = try RelayConfiguration.fromInfo("https://relay.example.invalid", lane: .sandbox)
        XCTAssertEqual(configured.baseURL.host, "relay.example.invalid")
        XCTAssertEqual(try RelayConfiguration.fromInfo(nil, lane: .sandbox).baseURL, RelayConfiguration.defaultBaseURL)
        for bad in ["http://relay.example.invalid", "relay", "https://", "ftp://x"] {
            XCTAssertThrowsError(try RelayConfiguration.fromInfo(bad, lane: .sandbox), bad)
        }
    }

    func testTheActivityBridgeBaseURLHonoursTheInfoPlistOverride() {
        XCTAssertEqual(RelayConfiguration.relayBaseURL(infoValue: nil), RelayConfiguration.defaultBaseURL)
        XCTAssertEqual(RelayConfiguration.relayBaseURL(infoValue: ""), RelayConfiguration.defaultBaseURL)
        XCTAssertEqual(RelayConfiguration.relayBaseURL(infoValue: "https://relay.example.invalid").host,
                       "relay.example.invalid")
        for bad in ["http://relay.example.invalid", "relay", "https://", 3] as [Any] {
            XCTAssertEqual(RelayConfiguration.relayBaseURL(infoValue: bad), RelayConfiguration.defaultBaseURL)
        }
    }

    func testSendsJSONWithKnownLengthAndBearerOwner() async throws {
        StubRelayProtocol.reply.mutate { $0.body = Data(#"{"pairingCode":"x","n":1}"#.utf8) }
        let result = try await transport(.production).send(
            RelayRequest(method: "POST", path: "/v1/pair", body: ["hostId": "host"], owner: "owner-secret")
        )
        XCTAssertEqual(result["pairingCode"], "x")
        let seen = try XCTUnwrap(StubRelayProtocol.seen.value.first)
        XCTAssertEqual(seen.request.httpMethod, "POST")
        XCTAssertEqual(seen.request.url?.absoluteString, "https://relay.test.invalid/production/v1/pair")
        XCTAssertEqual(seen.request.value(forHTTPHeaderField: "Authorization"), "Bearer owner-secret")
        XCTAssertEqual(seen.request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        let body = try XCTUnwrap(seen.body)
        XCTAssertEqual(seen.request.value(forHTTPHeaderField: "Content-Length"), "\(body.count)")
        XCTAssertEqual(try JSONDecoder().decode(JSONValue.self, from: body), .object(["hostId": "host"]))
    }

    func testNoOwnerNoAuthorizationAndNoBodyForDelete() async throws {
        _ = try await transport(.sandbox).send(RelayRequest(method: "DELETE", path: "/v1/device"))
        let seen = try XCTUnwrap(StubRelayProtocol.seen.value.first)
        XCTAssertNil(seen.request.value(forHTTPHeaderField: "Authorization"))
        XCTAssertTrue(seen.body?.isEmpty ?? true)
    }

    func testNon200StatusIsHttpCode() async throws {
        StubRelayProtocol.reply.mutate { $0.status = 401 }
        let transport = try transport(.sandbox)
        await assertThrows({ _ = try await transport.send(RelayRequest(method: "PUT", path: "/v1/device")) },
                           where: isRelay("http_401"))
        StubRelayProtocol.reply.mutate { $0.status = 302; $0.headers["Location"] = "https://elsewhere.invalid/" }
        await assertThrows({ _ = try await transport.send(RelayRequest(method: "PUT", path: "/v1/device")) },
                           where: isRelay("http_302"))
        XCTAssertTrue(StubRelayProtocol.seen.value.allSatisfy { $0.request.url?.host == "relay.test.invalid" })
    }

    func testOversizedOrNonObjectResponseIsRejected() async throws {
        let transport = try transport(.sandbox)
        StubRelayProtocol.reply.mutate { $0.body = Data(("{\"x\":\"" + String.times("a", 8200) + "\"}").utf8) }
        await assertThrows({ _ = try await transport.send(RelayRequest(method: "GET", path: "/v1/x")) },
                           where: isRelay("oversized_response"))
        StubRelayProtocol.reply.mutate { $0.body = Data("[1]".utf8) }
        await assertThrows({ _ = try await transport.send(RelayRequest(method: "GET", path: "/v1/x")) },
                           where: isRelay("invalid_response"))
        StubRelayProtocol.reply.mutate { $0.body = Data("not json".utf8) }
        await assertThrows({ _ = try await transport.send(RelayRequest(method: "GET", path: "/v1/x")) },
                           where: isRelay("invalid_response"))
    }

    func testTestsNeverReachTheRealRelay() throws {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }
        XCTAssertFalse(files.isEmpty)
        let realHost = ["notify", "potafree", "net"].joined(separator: ".")
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            XCTAssertFalse(text.contains(realHost), file.lastPathComponent)
        }
        XCTAssertEqual(RelayConfiguration.defaultBaseURL.host, realHost)
    }
}
