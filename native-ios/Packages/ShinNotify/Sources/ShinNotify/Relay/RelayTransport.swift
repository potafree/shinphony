import Foundation
import ShinModels

/// One relay call. The owner credential travels only as the `Authorization` header; this value never prints it.
public struct RelayRequest: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public let method: String
    public let path: String
    public let body: [String: JSONValue]?
    public let owner: String?

    public init(method: String, path: String, body: [String: JSONValue]? = nil, owner: String? = nil) {
        self.method = method
        self.path = path
        self.body = body
        self.owner = owner
    }

    public var description: String { "\(method) \(path)" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: ["method": method, "path": path]) }
}

/// Sends a relay call and returns its JSON object. Throws `RelayError` for a non-200 status (`http_<status>`),
/// an oversized or non-object response.
public protocol RelayTransport: Sendable {
    func send(_ request: RelayRequest) async throws -> [String: JSONValue]
}

/// Where the relay is. The base URL comes from configuration (Info.plist `ShinNotifyRelayURL`); tests pass a
/// stubbed `URLSession`, never the real relay.
public struct RelayConfiguration: Sendable, Equatable {
    public static let infoKey = "ShinNotifyRelayURL"
    public static let defaultBaseURL = URL(string: "https://notify.potafree.net")!

    public let baseURL: URL
    public let lane: NotificationLane

    /// `baseURL` must be an `https` URL with a host and no query; a trailing slash is ignored.
    public init(baseURL: URL, lane: NotificationLane) throws {
        guard baseURL.scheme?.lowercased() == "https", let host = baseURL.host, !host.isEmpty,
              baseURL.query == nil, baseURL.fragment == nil
        else { throw RelayConfigurationError.invalidBaseURL }
        self.baseURL = baseURL
        self.lane = lane
    }

    /// From the Info.plist value: absent or empty is the production relay; anything else must be a valid base URL.
    public static func fromInfo(_ value: Any?, lane: NotificationLane) throws -> RelayConfiguration {
        switch value {
        case nil:
            return try RelayConfiguration(baseURL: defaultBaseURL, lane: lane)
        case let text as String where text.isEmpty:
            return try RelayConfiguration(baseURL: defaultBaseURL, lane: lane)
        case let text as String:
            guard let url = URL(string: text) else { throw RelayConfigurationError.invalidBaseURL }
            return try RelayConfiguration(baseURL: url, lane: lane)
        default:
            throw RelayConfigurationError.invalidBaseURL
        }
    }

    /// The relay host on its own, for a caller that already carries its own path (the Live Activity's lane prefix).
    /// A value that is not an `https` base URL is the production relay, never a different host.
    public static func relayBaseURL(infoValue: Any?) -> URL {
        guard let text = infoValue as? String, !text.isEmpty, let url = URL(string: text),
              let configuration = try? RelayConfiguration(baseURL: url, lane: .production)
        else { return defaultBaseURL }
        return configuration.baseURL
    }

    /// The URL of `path` in this lane: base + lane prefix + path.
    public func url(for path: String) -> URL {
        var base = baseURL.absoluteString
        while base.hasSuffix("/") { base.removeLast() }
        return URL(string: base + lane.pathPrefix + path)!
    }
}

/// The relay over HTTPS: JSON bodies with a known length, `Bearer` owner, no redirects, 8 KiB response cap,
/// 10 s idle and 90 s overall deadline, no retry.
public struct URLSessionRelayTransport: RelayTransport {
    public static let responseLimit = 8192

    public let configuration: RelayConfiguration
    private let session: URLSession

    public init(configuration: RelayConfiguration, session: URLSession? = nil) {
        self.configuration = configuration
        self.session = session ?? URLSession(configuration: .ephemeral)
    }

    public func send(_ request: RelayRequest) async throws -> [String: JSONValue] {
        var urlRequest = URLRequest(url: configuration.url(for: request.path))
        urlRequest.httpMethod = request.method
        urlRequest.timeoutInterval = 10
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let owner = request.owner {
            urlRequest.setValue("Bearer \(owner)", forHTTPHeaderField: "Authorization")
        }
        if let body = request.body {
            let data = try Self.encoder.encode(JSONValue.object(body))
            urlRequest.httpBody = data
            urlRequest.setValue("\(data.count)", forHTTPHeaderField: "Content-Length")
        }
        let prepared = urlRequest
        return try await withThrowingTaskGroup(of: [String: JSONValue].self) { group in
            group.addTask { try await self.load(prepared) }
            group.addTask {
                try await Task.sleep(nanoseconds: 90_000_000_000)
                throw RelayError("timeout")
            }
            defer { group.cancelAll() }
            return try await group.next()!
        }
    }

    private func load(_ request: URLRequest) async throws -> [String: JSONValue] {
        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (bytes, response) = try await session.bytes(for: request, delegate: NoRedirects())
        } catch {
            throw RelayError("network")
        }
        guard let http = response as? HTTPURLResponse else { throw RelayError("invalid_response") }
        guard http.statusCode == 200 else { throw RelayError("http_\(http.statusCode)") }
        var data = Data()
        do {
            for try await byte in bytes {
                data.append(byte)
                if data.count > Self.responseLimit { throw RelayError("oversized_response") }
            }
        } catch let error as RelayError {
            throw error
        } catch {
            throw RelayError("network")
        }
        guard let value = try? JSONDecoder().decode(JSONValue.self, from: data), let object = value.objectValue else {
            throw RelayError("invalid_response")
        }
        return object
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }
}

public enum RelayConfigurationError: Error, Equatable, Sendable {
    case invalidBaseURL
}

/// The relay never redirects; a redirect is answered as its own status (`http_3xx`).
private final class NoRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        nil
    }
}
