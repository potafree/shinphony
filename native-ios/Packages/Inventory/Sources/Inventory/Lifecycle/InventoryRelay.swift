import Foundation

public enum InventoryRelayLane: String, Sendable, Equatable, CaseIterable {
    case sandbox, testflight, production

    public var pathPrefix: String { self == .sandbox ? "" : "/\(rawValue)" }
}

public let inventoryRelayHost = "notify.potafree.net"

public struct RelaySealedEnvelope: Equatable, Sendable {
    public var v: Int
    public var epk: String
    public var n: String
    public var ct: String

    public init(v: Int, epk: String, n: String, ct: String) {
        self.v = v
        self.epk = epk
        self.n = n
        self.ct = ct
    }
}

public struct RelayInventoryEntry: Equatable, Sendable {
    public var hostRef: String
    public var receivedAt: Date
    public var envelope: RelaySealedEnvelope

    public init(hostRef: String, receivedAt: Date, envelope: RelaySealedEnvelope) {
        self.hostRef = hostRef
        self.receivedAt = receivedAt
        self.envelope = envelope
    }
}

public struct InventoryRelayError: Error, Equatable, Sendable {
    public var code: String
    public init(_ code: String) { self.code = code }
}

public struct InventoryRelayResponse: Sendable {
    public var statusCode: Int
    public var body: String

    public init(statusCode: Int, body: String) {
        self.statusCode = statusCode
        self.body = body
    }
}

public protocol InventoryRelayCredentialStore: Sendable {
    func read() async -> String?
}

public typealias InventoryRelayTransport = @Sendable (_ url: URL, _ owner: String?) async throws -> InventoryRelayResponse

public final class InventoryRelayClient: @unchecked Sendable {
    public static let maxEntries = 32
    public static let maxBlobBytes = 24 * 1024
    public static let maxResponseBytes = 1024 * 1024

    public let lane: InventoryRelayLane
    private let store: any InventoryRelayCredentialStore
    public let transport: InventoryRelayTransport

    public init(lane: InventoryRelayLane, store: any InventoryRelayCredentialStore, transport: InventoryRelayTransport? = nil) {
        self.lane = lane
        self.store = store
        self.transport = transport ?? Self.defaultTransport
    }

    public var url: URL {
        URL(string: "https://\(inventoryRelayHost)\(lane.pathPrefix)/v1/inventory")!
    }

    public func fetch() async throws -> [RelayInventoryEntry] {
        guard let owner = await store.read(),
              InventoryPattern.matches(owner, "[A-Za-z0-9_-]{43}") else {
            throw InventoryRelayError("not_configured")
        }
        let response: InventoryRelayResponse
        do {
            response = try await transport(url, owner)
        } catch let error as InventoryRelayError {
            throw error
        } catch {
            throw InventoryRelayError("network_unavailable")
        }
        guard response.statusCode == 200 else {
            throw InventoryRelayError("http_\(response.statusCode)")
        }
        guard response.body.utf8.count <= Self.maxResponseBytes else {
            throw InventoryRelayError("oversized_response")
        }
        let decoded: Any
        do {
            decoded = try JSONSerialization.jsonObject(with: Data(response.body.utf8))
        } catch {
            throw InventoryRelayError("invalid_response")
        }
        guard let array = decoded as? [Any] else {
            throw InventoryRelayError("invalid_response")
        }
        return Self.parse(array)
    }

    public static func parse(_ value: [Any]) -> [RelayInventoryEntry] {
        var entries: [RelayInventoryEntry] = []
        for raw in value.prefix(maxEntries) {
            guard let dict = raw as? [String: Any],
                  let hostRef = dict["hostRef"] as? String,
                  InventoryPattern.matches(hostRef, "[A-Za-z0-9_-]{22}"),
                  let receivedNumber = dict["receivedAt"] as? NSNumber,
                  receivedNumber.doubleValue > 0,
                  let envelope = envelopeValue(dict["envelope"]) else {
                continue
            }
            let milliseconds = receivedNumber.doubleValue.rounded()
            entries.append(RelayInventoryEntry(
                hostRef: hostRef,
                receivedAt: Date(timeIntervalSince1970: milliseconds / 1000),
                envelope: envelope
            ))
        }
        return entries
    }

    private static func envelopeValue(_ value: Any?) -> RelaySealedEnvelope? {
        guard let dict = value as? [String: Any],
              let version = dict["v"] as? NSNumber, version.doubleValue == 1,
              let epk = dict["epk"] as? String, InventoryPattern.matches(epk, "[A-Za-z0-9_-]{43}"),
              let nonce = dict["n"] as? String, InventoryPattern.matches(nonce, "[A-Za-z0-9_-]{16}"),
              let ct = dict["ct"] as? String, !ct.isEmpty, ct.utf8.count <= maxBlobBytes else {
            return nil
        }
        return RelaySealedEnvelope(v: 1, epk: epk, n: nonce, ct: ct)
    }

    public static func defaultTransport(url: URL, owner: String?) async throws -> InventoryRelayResponse {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 20
        let session = URLSession(configuration: configuration, delegate: NoRedirectDelegate(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = "GET"
        if let owner {
            request.setValue("Bearer \(owner)", forHTTPHeaderField: "Authorization")
        }
        do {
            let (bytes, response) = try await session.bytes(for: request)
            var data = Data()
            for try await byte in bytes {
                data.append(byte)
                if data.count > maxResponseBytes {
                    throw InventoryRelayError("oversized_response")
                }
            }
            guard let http = response as? HTTPURLResponse else {
                throw InventoryRelayError("network_unavailable")
            }
            return InventoryRelayResponse(statusCode: http.statusCode, body: String(decoding: data, as: UTF8.self))
        } catch let error as InventoryRelayError {
            throw error
        } catch {
            throw InventoryRelayError("network_unavailable")
        }
    }
}

private final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
