import Foundation

/// `PutResult` of `terminal.put`: where the file landed, as the terminal's own machine sees it.
public struct HcPutResult: Equatable, Sendable {
    public let path: String
    public let bytes: Int

    public init(path: String, bytes: Int) {
        self.path = path
        self.bytes = bytes
    }
}

/// `terminal.put` (#940, herdr-core 0.1.23): writes bytes to a file beside a live terminal on ITS machine, in a
/// folder removed with the terminal, and returns the path. Also right for a federated `machine/tN` terminal, where
/// the app's own SSH connection (SFTP) would land the file on the wrong computer.
public enum HcPut {
    public static let method = "terminal.put"
    /// `data`: "at most 8 MB raw".
    public static let maxBytes = 8 * 1024 * 1024

    public enum Failure: Error, Equatable, Sendable {
        /// More than `maxBytes`; nothing was sent.
        case tooLarge
        /// This core (or the peer machine) cannot do `terminal.put`: older `hc`, `method not found`, `unavailable`.
        case unsupported
        case invalidResult
        /// herdr-core refused for another reason (`finished`, `not_found`, `machine_unknown`, ...).
        case remote(kind: String?, message: String)
    }

    /// `PutParams` by name; nil when `data` is over the cap.
    public static func params(terminal: String, name: String, data: Data) -> [String: Any]? {
        guard data.count <= maxBytes else { return nil }
        return ["terminal": terminal, "name": name, "data": data.base64EncodedString()]
    }

    public static func parseResult(_ result: [String: Any]) -> HcPutResult? {
        guard let path = JSONAny.string(result["path"]), !path.isEmpty, path.utf8.count <= 4096,
              !path.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7f }),
              let bytes = JSONAny.int(result["bytes"]), bytes >= 0
        else { return nil }
        return HcPutResult(path: path, bytes: bytes)
    }

    /// Maps what a `terminal.put` call failed with: the cases that mean "this core cannot" become `.unsupported`;
    /// anything else (a dropped stream, a timeout) passes through unchanged.
    public static func classify(_ error: Error) -> Error {
        guard let failure = error as? HcMultiplexClient.Failure else { return error }
        switch failure {
        case let .unsupportedMethod(method) where method == Self.method:
            return Failure.unsupported
        case let .remote(message, kind):
            if kind == "unavailable" || kind == "method_not_found"
                || message.lowercased().contains("method not found") {
                return Failure.unsupported
            }
            return Failure.remote(kind: kind, message: message)
        default:
            return error
        }
    }
}

extension HcMultiplexClient {
    /// `terminal.put` on this stream. The reply is `PutResult`; an over-cap `data` fails `.tooLarge` before anything
    /// is sent.
    public func put(
        terminal: String, name: String, data: Data, completion: @escaping (Result<HcPutResult, Error>) -> Void
    ) {
        guard let params = HcPut.params(terminal: terminal, name: name, data: data) else {
            completion(.failure(HcPut.Failure.tooLarge))
            return
        }
        call(HcPut.method, params: params) { result in
            switch result {
            case let .failure(error):
                completion(.failure(HcPut.classify(error)))
            case let .success(value):
                if let parsed = HcPut.parseResult(value) {
                    completion(.success(parsed))
                } else {
                    completion(.failure(HcPut.Failure.invalidResult))
                }
            }
        }
    }
}
