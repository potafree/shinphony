import Foundation
import XCTest
@testable import Sessions

/// A scripted Rex control server on an in-memory pipe. `handle` answers
/// each request with a payload or a Rex error code.
final class RexFakeControl: @unchecked Sendable {
    enum Reply {
        case payload([String: Any])
        case error(String)
    }

    private let lock = NSLock()
    private var calls: [(method: String, payload: [String: Any])] = []
    private var task: Task<Void, Never>?
    private let handle: @Sendable (RexFakeControl, String, [String: Any]) -> Reply

    init(handle: @escaping @Sendable (RexFakeControl, String, [String: Any]) -> Reply) {
        self.handle = handle
    }

    func methods() -> [String] { lock.withLock { calls.map(\.method) } }
    func payloads(_ method: String) -> [[String: Any]] {
        lock.withLock { calls.filter { $0.method == method }.map(\.payload) }
    }

    func connect() async throws -> RexControl {
        let (client, server) = PipeEnd.pair()
        let peer = FakeWebSocketPeer(server)
        task = Task { [self] in try? await serve(peer) }
        return try await RexControl.connect(over: client)
    }

    private func serve(_ peer: FakeWebSocketPeer) async throws {
        try await peer.acceptHandshake(protocol: RexControl.subprotocol)
        _ = try await peer.nextText()
        try await peer.sendJSON(["type": "welcome", "protocol": "rex.control.v1", "api_revision": 24])
        while let event = try await peer.nextEvent() {
            if case .close(let code, _) = event {
                try await peer.sendClose(code ?? 1000)
                return
            }
            guard case .message(.text(let text)) = event,
                  let row = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
                  let id = row["id"] as? String, let method = row["method"] as? String else { continue }
            let payload = row["payload"] as? [String: Any] ?? [:]
            lock.withLock { calls.append((method, payload)) }
            var response: [String: Any] = ["type": "response", "id": id]
            switch handle(self, method, payload) {
            case .payload(let body): response["payload"] = body
            case .error(let code): response["error"] = ["code": code, "message": "example", "status": 409]
            }
            try await peer.sendJSON(response)
        }
    }
}

enum RexExample {
    static let host = "7c5dedc7-6bcd-4526-acf9-b4ab6d036cc7"
    static let instance = "11111111-1111-4111-8111-111111111111"
    static let socket = "/tmp/example/rex.sock"
    static let session = "session:01a21798-2270-7290-9f15-0b946b419732"
    static let block = "block:01a21798-2271-7b4a-b43e-54c8ae618a09"
    static let server = RexServerStatus(socket: socket, instance: instance, host: host)

    static func view(_ session: String = session, label: String? = "shy-cedar", windowLabel: String = "r3-work",
                     blocks: [String] = [block]) -> [String: Any] {
        var view: [String: Any] = [
            "revision": 1,
            "session_id": session,
            "windows": [[
                "label": windowLabel,
                "layers": [[
                    "kind": "tiled",
                    "blocks": blocks.map { [
                        "block_id": $0,
                        "label": "shell",
                        "creator_name": "com.superlogical.terminal",
                        "flavor": "com.superlogical.terminal.shell",
                        "host_id": host,
                    ] },
                ]],
            ]],
        ]
        if let label { view["label"] = label }
        return view
    }
}
