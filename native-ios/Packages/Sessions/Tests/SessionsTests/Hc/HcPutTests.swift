import Foundation
import XCTest
@testable import Sessions

/// #940: `terminal.put` over the multiplexed `hc connect` stream (schema: herdr-core 0.1.23 `hc schema`).
final class HcPutTests: XCTestCase {
    private func reply(_ transport: FakeTransport, id: Int, result: [String: Any]) {
        let data = try! JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": id, "result": result])
        transport.feed(String(decoding: data, as: UTF8.self) + "\n")
    }

    private func replyError(_ transport: FakeTransport, id: Int, code: Int, message: String, kind: String?) {
        var error: [String: Any] = ["code": code, "message": message]
        if let kind { error["data"] = ["kind": kind] }
        let data = try! JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": id, "error": error])
        transport.feed(String(decoding: data, as: UTF8.self) + "\n")
    }

    private func sent(_ transport: FakeTransport) -> [[String: Any]] {
        transport.sent.compactMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }

    private func make(methods: [String] = ["terminal.list", "terminal.put"]) -> (HcMultiplexClient, FakeTransport) {
        let transport = FakeTransport()
        let client = HcMultiplexClient { $0(.success(transport)) }
        return (client, transport)
    }

    final class Box {
        var result: Result<HcPutResult, Error>?
        var failure: HcPut.Failure? {
            if case let .failure(error)? = result { return error as? HcPut.Failure }
            return nil
        }
    }

    func testPutEncodesSchemaParamsAndParsesPutResultPath() throws {
        let (client, transport) = make()
        let box = Box()
        let data = Data([0x89, 0x50, 0x4e, 0x47, 0x00, 0xff])
        client.put(terminal: "devbox/t7", name: "shot.png", data: data) { box.result = $0 }
        reply(transport, id: 1, result: ["generation": 1, "methods": ["terminal.put"], "core": ["id": "c1"]])
        let request = try XCTUnwrap(sent(transport).last)
        XCTAssertEqual(request["method"] as? String, "terminal.put")
        XCTAssertEqual(request["jsonrpc"] as? String, "2.0")
        let params = try XCTUnwrap(request["params"] as? [String: Any])
        XCTAssertEqual(Set(params.keys), ["terminal", "name", "data"])
        XCTAssertEqual(params["terminal"] as? String, "devbox/t7")
        XCTAssertEqual(params["name"] as? String, "shot.png")
        XCTAssertEqual(params["data"] as? String, data.base64EncodedString())
        reply(transport, id: try XCTUnwrap(request["id"] as? Int),
              result: ["path": "/tmp/herdr/put-t7/shot.png", "bytes": 6])
        XCTAssertEqual(try box.result?.get(), HcPutResult(path: "/tmp/herdr/put-t7/shot.png", bytes: 6))
    }

    func testPutRejectsOverCapBeforeAnyRequestAndAcceptsExactlyCap() {
        XCTAssertEqual(HcPut.maxBytes, 8 * 1024 * 1024)
        let (client, transport) = make()
        let box = Box()
        client.put(terminal: "t1", name: "big.bin", data: Data(count: HcPut.maxBytes + 1)) { box.result = $0 }
        XCTAssertEqual(box.failure, .tooLarge)
        XCTAssertTrue(transport.sent.isEmpty, "an over-cap put must not even open the stream")
        XCTAssertNotNil(HcPut.params(terminal: "t1", name: "ok.bin", data: Data(count: HcPut.maxBytes)))
    }

    func testPutMapsMissingMethodAndUnavailableToUnsupportedOthersStayRemote() throws {
        // Older core: hello lacks terminal.put.
        let (old, oldTransport) = make()
        let oldBox = Box()
        old.put(terminal: "t1", name: "a.png", data: Data([1])) { oldBox.result = $0 }
        reply(oldTransport, id: 1, result: ["generation": 1, "methods": ["terminal.list"], "core": ["id": "c1"]])
        XCTAssertEqual(oldBox.failure, .unsupported)
        // JSON-RPC -32601 and kind `unavailable`.
        for (code, kind) in [(-32601, nil), (-32000, "unavailable")] as [(Int, String?)] {
            let (client, transport) = make()
            let box = Box()
            client.put(terminal: "t1", name: "a.png", data: Data([1])) { box.result = $0 }
            reply(transport, id: 1, result: ["generation": 1, "methods": ["terminal.put"], "core": ["id": "c1"]])
            replyError(transport, id: 2, code: code, message: "nope", kind: kind)
            XCTAssertEqual(box.failure, .unsupported, "code \(code) kind \(kind ?? "nil")")
        }
        // `finished` is a real error, not a reason to fall back.
        let (client, transport) = make()
        let box = Box()
        client.put(terminal: "t1", name: "a.png", data: Data([1])) { box.result = $0 }
        reply(transport, id: 1, result: ["generation": 1, "methods": ["terminal.put"], "core": ["id": "c1"]])
        replyError(transport, id: 2, code: -32000, message: "finished", kind: "finished")
        XCTAssertEqual(box.failure, .remote(kind: "finished", message: "finished"))
    }
}
