import Foundation
import XCTest
@testable import Sessions

/// #913 PR 3 criterion 1 (spec §3.1, §5): one `hc connect` stream carries `hello` + every later request.
final class HcMultiplexClientTests: XCTestCase {
    private let allMethods = [
        "terminal.list", "terminal.read", "terminal.send", "terminal.interrupt", "terminal.kill", "terminal.rm",
        "terminal.label"
    ]

    private final class Harness {
        var transports: [FakeTransport] = []
        var openFails = false
        lazy var client = HcMultiplexClient { [unowned self] completion in
            if openFails {
                completion(.failure(HcMultiplexClient.Failure.closed))
                return
            }
            let transport = FakeTransport()
            transports.append(transport)
            completion(.success(transport))
        }

        var last: FakeTransport { transports[transports.count - 1] }

        func sent(_ transport: FakeTransport) -> [[String: Any]] {
            transport.sent.compactMap { data in
                try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            }
        }

        func reply(_ transport: FakeTransport, id: Int, result: [String: Any]) {
            let line: [String: Any] = ["jsonrpc": "2.0", "id": id, "result": result]
            let data = try! JSONSerialization.data(withJSONObject: line)
            transport.feed(String(decoding: data, as: UTF8.self) + "\n")
        }

        func hello(_ transport: FakeTransport, methods: [String]) {
            reply(transport, id: 1, result: ["generation": 1, "methods": methods, "core": ["id": "core1"]])
        }
    }

    private func call(_ client: HcMultiplexClient, _ method: String, _ params: [String: Any] = [:])
        -> ResultBox {
        let box = ResultBox()
        client.call(method, params: params) { box.result = $0 }
        return box
    }

    final class ResultBox {
        var result: Result<[String: Any], Error>?
        var value: [String: Any]? { try? result?.get() }
        var error: HcMultiplexClient.Failure? {
            if case let .failure(error)? = result { return error as? HcMultiplexClient.Failure }
            return nil
        }
    }

    func testReusesSingleHcConnectStreamAcrossSequentialPollsAndFailsClosedOnCapOrMalformedLine() throws {
        let h = Harness()
        // 1. First call opens the stream and sends `hello` (id 1) only; the request waits for the reply.
        let first = call(h.client, "terminal.list", HcProvider.listParams())
        XCTAssertEqual(h.transports.count, 1)
        XCTAssertEqual(h.sent(h.last).map { $0["method"] as? String }, ["hello"])
        XCTAssertEqual(h.sent(h.last).first?["id"] as? Int, 1)
        h.hello(h.last, methods: allMethods)
        XCTAssertEqual(h.client.methods, Set(allMethods))
        XCTAssertEqual(h.sent(h.last).map { $0["method"] as? String }, ["hello", "terminal.list"])
        h.reply(h.last, id: 2, result: ["terminals": []])
        XCTAssertNotNil(first.value)

        // 2. Six more methods, each answered in order: still 1 transport, 1 hello, ids 3...8 monotonic.
        let params: [(String, [String: Any])] = [
            ("terminal.read", try HcProvider.readParams(address: "t36k")),
            ("terminal.send", try HcProvider.sendParams(address: "t36k", text: "go", force: false)),
            ("terminal.interrupt", try HcProvider.interruptParams(address: "t36k")),
            ("terminal.kill", try HcProvider.killParams(address: "t36k")),
            ("terminal.rm", try HcProvider.rmParams(address: "t3aa")),
            ("terminal.list", HcProvider.listParams())
        ]
        for (index, entry) in params.enumerated() {
            let box = call(h.client, entry.0, entry.1)
            h.reply(h.last, id: 3 + index, result: ["ok": true])
            XCTAssertNotNil(box.value, entry.0)
        }
        XCTAssertEqual(h.transports.count, 1, "hc connect opened exactly once")
        let sent = h.sent(h.last)
        XCTAssertEqual(sent.filter { $0["method"] as? String == "hello" }.count, 1)
        XCTAssertEqual(sent.compactMap { $0["id"] as? Int }, Array(1...8), "monotonic request ids")
        XCTAssertEqual(sent.compactMap { $0["method"] as? String },
                       ["hello", "terminal.list", "terminal.read", "terminal.send", "terminal.interrupt",
                        "terminal.kill", "terminal.rm", "terminal.list"])
        let send = try XCTUnwrap(sent.first { $0["method"] as? String == "terminal.send" }?["params"] as? [String: Any])
        XCTAssertEqual(send["wait"] as? Bool, false)
        XCTAssertEqual(send["force"] as? Bool, false)
        let interrupt = try XCTUnwrap(
            sent.first { $0["method"] as? String == "terminal.interrupt" }?["params"] as? [String: Any])
        XCTAssertEqual(interrupt["timeout"] as? Double, 3.0)
        let read = try XCTUnwrap(sent.first { $0["method"] as? String == "terminal.read" }?["params"] as? [String: Any])
        XCTAssertNil(read["caller"], "M-HC-CALLER")

        // 3. A remote error fails only that call, keeps the stream, and carries `error.data.kind`.
        let blocked = call(h.client, "terminal.send", try HcProvider.sendParams(address: "t36k", text: "x"))
        let errorLine: [String: Any] = [
            "jsonrpc": "2.0", "id": 9, "error": ["code": -32000, "message": "blocked on a prompt",
                                                 "data": ["kind": "blocked"]]
        ]
        h.last.feed(String(decoding: try JSONSerialization.data(withJSONObject: errorLine), as: UTF8.self) + "\n")
        XCTAssertEqual(blocked.error, .remote(message: "blocked on a prompt", kind: "blocked"))
        XCTAssertEqual(h.transports.count, 1)
        XCTAssertFalse(h.last.closed)

        // 4. A method the core did not list fails without touching the wire.
        h.client.close()
        let narrow = Harness()
        _ = call(narrow.client, "terminal.list")
        narrow.hello(narrow.last, methods: ["terminal.list", "terminal.read"])
        let unsupported = call(narrow.client, "terminal.kill", try HcProvider.killParams(address: "t36k"))
        XCTAssertEqual(unsupported.error, .unsupportedMethod("terminal.kill"))
        XCTAssertEqual(narrow.sent(narrow.last).count, 2, "hello + list only")

        // 5. Fail closed: a malformed line tears the stream down, fails the pending call, no retry on its own.
        let bad = Harness()
        let pendingBad = call(bad.client, "terminal.list")
        bad.hello(bad.last, methods: ["terminal.list"])
        bad.last.feed("not json\n")
        XCTAssertEqual(pendingBad.error, .invalidJSON)
        XCTAssertTrue(bad.transports[0].closed)
        XCTAssertEqual(bad.transports.count, 1)
        // …and the next poll opens a fresh stream (one hello again).
        let afterBad = call(bad.client, "terminal.list")
        XCTAssertEqual(bad.transports.count, 2)
        bad.hello(bad.transports[1], methods: ["terminal.list"])
        bad.reply(bad.transports[1], id: 2, result: [:])
        XCTAssertNotNil(afterBad.value)

        // 6. Fail closed on the 2 MiB cap: a reply line over the cap (even without a newline) tears down.
        let big = Harness()
        let pendingBig = call(big.client, "terminal.read", try HcProvider.readParams(address: "t36k"))
        big.hello(big.last, methods: ["terminal.read"])
        big.last.onReceive?(Data(repeating: 0x61, count: HcProvider.maxResponseBytes + 1))
        XCTAssertEqual(pendingBig.error, .responseTooLarge)
        XCTAssertTrue(big.transports[0].closed)

        // 7. A stream that ends under an idempotent poll reconnects once; a send is never replayed.
        let eof = Harness()
        let poll = call(eof.client, "terminal.list")
        eof.hello(eof.last, methods: allMethods)
        eof.transports[0].end()
        XCTAssertEqual(eof.transports.count, 2, "1-retry reconnect")
        eof.hello(eof.transports[1], methods: allMethods)
        eof.reply(eof.transports[1], id: 2, result: ["terminals": []])
        XCTAssertNotNil(poll.value)
        let sendLost = call(eof.client, "terminal.send", try HcProvider.sendParams(address: "t36k", text: "x"))
        eof.transports[1].end()
        XCTAssertEqual(sendLost.error, .truncated)
        XCTAssertEqual(eof.transports.count, 2, "terminal.send is not replayed")

        // 8. Clean teardown: close() closes the transport, fails pending calls, refuses new ones.
        let closing = Harness()
        let inFlight = call(closing.client, "terminal.list")
        closing.hello(closing.last, methods: allMethods)
        closing.client.close()
        XCTAssertTrue(closing.transports[0].closed)
        XCTAssertEqual(inFlight.error, .closed)
        XCTAssertEqual(call(closing.client, "terminal.list").error, .closed)
        XCTAssertEqual(closing.transports.count, 1)
    }

    func testPR3ParamsAreValidatedAndWaitFalse() throws {
        XCTAssertThrowsError(try HcProvider.sendParams(address: "t36k; rm -rf /", text: "x"))
        XCTAssertThrowsError(try HcProvider.interruptParams(address: "bad addr"))
        XCTAssertThrowsError(try HcProvider.killParams(address: ""))
        XCTAssertThrowsError(try HcProvider.rmParams(address: "../x"))
        XCTAssertThrowsError(try HcProvider.sendParams(address: "t36k", text: "  \n"))
        let federated = try HcProvider.sendParams(address: "devbox/t6x", text: "hi", force: true)
        XCTAssertEqual(federated["terminal"] as? String, "devbox/t6x")
        XCTAssertEqual(federated["force"] as? Bool, true)
        XCTAssertEqual(federated["wait"] as? Bool, false)
        XCTAssertEqual(try HcProvider.killParams(address: "t36k").keys.sorted(), ["terminal"])
        XCTAssertEqual(try HcProvider.rmParams(address: "t3aa").keys.sorted(), ["terminal"])
    }

    func testHcMultiplexPreservesHelloPayloadForRefederate() throws {
        let h = Harness()
        let box = call(h.client, "terminal.list", HcProvider.listParams())
        let rawHello: [String: Any] = [
            "generation": 1,
            "methods": ["terminal.list", "terminal.attach"],
            "core": ["id": "core-mini", "version": "1.2.3"],
        ]
        h.reply(h.last, id: 1, result: rawHello)
        let listResult: [String: Any] = [
            "machines": [
                ["name": "devbox", "id": "core-devbox"],
                ["name": "peer", "id": "core-peer"],
            ],
            "terminals": [
                ["address": "t1", "name": "t1", "created_ms": 100, "state": "live", "pid": 10],
                ["address": "devbox/t2", "name": "t2", "created_ms": 101, "state": "live", "pid": 11],
                ["address": "peer/t3", "name": "t3", "created_ms": 102, "state": "live", "pid": 12],
            ],
        ]
        h.reply(h.last, id: 2, result: listResult)

        let preserved = try XCTUnwrap(h.client.helloPayload)
        XCTAssertEqual(JSONAny.int(preserved["generation"]), 1)
        XCTAssertEqual(JSONAny.dict(preserved["core"]).flatMap { JSONAny.string($0["id"]) }, "core-mini")
        let reply = try XCTUnwrap(box.value)
        let filtered = try HcProvider.parseSnapshot(
            preserved, reply, windows: false, duplicateMachineCoreIds: ["core-devbox"])
        XCTAssertEqual(Set(filtered.map(\.name)), ["t1", "peer/t3"])
    }
}
