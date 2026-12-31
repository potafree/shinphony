import Foundation

/// Errors from `HcLineClient`. `.responseTooLarge` bounds a whole reply
/// stream at the Dart cap of 2 MiB (`HcProvider.maxResponseBytes`);
/// `.diagnosticsTooLarge` bounds stderr at 8 KiB, as in ssh_service.dart.
public enum HcRPCError: Error, Equatable, Sendable {
    case responseTooLarge
    case diagnosticsTooLarge
    case invalidJSON
    case invalidResponse
    case unexpectedID(Int)
    case unsupportedMethod(String)
    case truncated
    case unavailableExit(code: Int32)
    case remote(RemoteProviderFailure)
}

/// Line JSON-RPC client for herdr-core over a `TerminalTransport`
/// (port of the Dart `_requestHc` flow in ssh_service.dart):
/// send `hello` (id 1), on its reply validate generation/methods and
/// send the real request (id 2), collect both replies. Fail-closed:
/// over-cap bytes, invalid JSON, a JSON-RPC `error` object (surfaced via
/// `hcErrorFailure`, M16), an unexpected/duplicate id, or EOF before both
/// replies all fail the request. Unlike Dart, an id-2 reply arriving
/// before hello is an error, not a silent re-request (deviation noted in
/// STATE-SP-07).
public final class HcLineClient {
    public typealias Snapshot = (hello: [String: Any], result: [String: Any])
    public typealias Completion = (Result<Snapshot, HcRPCError>) -> Void

    private let transport: TerminalTransport
    private var completion: Completion?
    private var method = ""
    private var replies: [Int: [String: Any]] = [:]
    private var sentRequest = false
    private var finished = false
    private var totalBytes = 0
    private var stderrBytes = 0
    private var buffer = Data()

    public init(transport: TerminalTransport) {
        self.transport = transport
    }

    public func fetchSnapshot(
        method: String,
        params: [String: Any] = [:],
        completion: @escaping Completion
    ) {
        precondition(self.completion == nil && !finished, "one request per client")
        self.method = method
        self.completion = completion
        transport.onReceive = { [weak self] data in self?.feed(data) }
        transport.onStderrReceive = { [weak self] data in self?.feedStderr(data) }
        transport.onClose = { [weak self] close in
            guard let self else { return }
            switch close {
            case let .ended(exitCode):
                self.finishEOF(exitCode: exitCode)
            case .failed:
                self.fail(.truncated)
            }
        }
        sendRequest(id: 1, method: "hello", params: ["generation": 1])
        self.params = params
    }

    private var params: [String: Any] = [:]

    private func sendRequest(id: Int, method: String, params: [String: Any]) {
        let request: [String: Any] = [
            "jsonrpc": "2.0", "id": id, "method": method, "params": params,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: request) else { return }
        transport.send(data + Data("\n".utf8))
    }

    private func feedStderr(_ data: Data) {
        guard !finished else { return }
        stderrBytes += data.count
        if stderrBytes > 8192 { fail(.diagnosticsTooLarge) }
    }

    /// Feeds stdout bytes; splits on `\n` (a trailing `\r` is trimmed).
    func feed(_ data: Data) {
        guard !finished else { return }
        totalBytes += data.count
        if totalBytes > HcProvider.maxResponseBytes {
            fail(.responseTooLarge)
            return
        }
        buffer.append(data)
        while let newline = buffer.firstIndex(of: 0x0a) {
            let line = buffer[..<newline]
            buffer = Data(buffer[buffer.index(after: newline)...])
            handleLine(Data(line))
            if finished { return }
        }
    }

    private func handleLine(_ lineData: Data) {
        let trimmed = lineData.last == 0x0d ? Data(lineData.dropLast()) : lineData
        guard let parsed = try? JSONSerialization.jsonObject(with: trimmed),
              let reply = JSONAny.dict(parsed)
        else {
            fail(.invalidJSON)
            return
        }
        if let error = JSONAny.dict(reply["error"]) {
            fail(.remote(hcErrorFailure(error)))
            return
        }
        guard JSONAny.string(reply["jsonrpc"]) == "2.0",
              let result = JSONAny.dict(reply["result"]),
              let id = JSONAny.int(reply["id"])
        else {
            fail(.invalidResponse)
            return
        }
        // Replies must arrive hello (1) first, then the request (2).
        let expected = sentRequest ? 2 : 1
        guard id == expected, replies[id] == nil else {
            fail(.unexpectedID(id))
            return
        }
        replies[id] = result
        if id == 1 {
            guard JSONAny.int(result["generation"]) == 1,
                  let methods = JSONAny.array(result["methods"]),
                  methods.contains(where: { JSONAny.string($0) == method })
            else {
                fail(.unsupportedMethod(method))
                return
            }
            sentRequest = true
            sendRequest(id: 2, method: method, params: params)
        } else if replies.count == 2 {
            finish(.success((hello: replies[1]!, result: replies[2]!)))
        }
    }

    private func finishEOF(exitCode: Int32?) {
        guard !finished else { return }
        if exitCode == 69 || exitCode == 127 {
            fail(.unavailableExit(code: exitCode!))
        } else {
            fail(.truncated)
        }
    }

    private func fail(_ error: HcRPCError) {
        finish(.failure(error))
    }

    private func finish(_ value: Result<Snapshot, HcRPCError>) {
        guard !finished else { return }
        finished = true
        let completion = self.completion
        self.completion = nil
        transport.onReceive = nil
        transport.onStderrReceive = nil
        transport.onClose = nil
        completion?(value)
    }
}
