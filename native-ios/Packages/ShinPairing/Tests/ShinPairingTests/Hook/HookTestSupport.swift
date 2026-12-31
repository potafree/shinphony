import Compression
import CryptoKit
import Foundation
import Network
import ShinModels
import ShinStore
import XCTest
@testable import ShinPairing

// MARK: - Signed release fixtures

/// An Ed25519 test signer from a fixed seed (the Dart tests use `SigningKey.fromSeed(List.filled(32, n))`).
struct TestReleaseKey {
    let key: Curve25519.Signing.PrivateKey

    init(seed: UInt8) {
        key = try! Curve25519.Signing.PrivateKey(rawRepresentation: Data(repeating: seed, count: 32))
    }

    var publicKey: String { key.publicKey.rawRepresentation.base64EncodedString() }

    func envelope(_ payload: Data, badSignature: Bool = false) -> Data {
        let signature = badSignature ? Data(repeating: 0, count: 64) : try! key.signature(for: payload)
        let object: JSONValue = .object(["payload": .string(payload.base64EncodedString()),
                                         "signature": .string(signature.base64EncodedString())])
        return Data(PairJSON.encode(object).utf8)
    }

    func signed(_ manifest: [String: JSONValue], badSignature: Bool = false) -> Data {
        envelope(Data(PairJSON.encode(.object(manifest)).utf8), badSignature: badSignature)
    }

    static func target(_ bytes: Data, platform: String, origin: String = HookRelease.origin) -> JSONValue {
        let hash = sha256(bytes)
        return .object(["length": .int(bytes.count), "sha256": .string(hash),
                        "url": .string("\(origin)/agent/targets/agent/\(hash).\(platform)")])
    }
}

func sha256(_ bytes: Data) -> String {
    SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
}

func iso(_ date: Date) -> String {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter.string(from: date)
}

/// A migrated in-memory UserDefaults: the store plus the receipt writes need.
func memoryDefaults(_ values: [String: DefaultsValue] = [:]) async -> (DefaultsStore, MigrationReceipt, InMemoryDefaultsBackend) {
    let backend = InMemoryDefaultsBackend(values: values)
    let store = DefaultsStore(backend: backend)
    let receipt = await store.migrationRead().receipt
    return (store, receipt, backend)
}

/// A fetcher that answers from a closure and records every URL.
final class ClosureFetcher: HookReleaseFetcher, @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [URL] = []
    private let answer: @Sendable (URL, Int) async throws -> Data

    init(_ answer: @escaping @Sendable (URL, Int) async throws -> Data) {
        self.answer = answer
    }

    var paths: [String] { lock.withLock { urls.map(\.path) } }

    func fetch(_ url: URL, limit: Int) async throws -> Data {
        lock.withLock { urls.append(url) }
        return try await answer(url, limit)
    }
}

// MARK: - gzip

/// RFC 1952 gzip of `data` (raw deflate from Compression, CRC-32, ISIZE).
func gzip(_ data: Data) -> Data {
    var out = Data([0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 0xff])
    let capacity = data.count + 1024
    var deflated = [UInt8](repeating: 0, count: capacity)
    let count = data.withUnsafeBytes { source in
        compression_encode_buffer(&deflated, capacity, source.bindMemory(to: UInt8.self).baseAddress!, data.count, nil, COMPRESSION_ZLIB)
    }
    precondition(count > 0 || data.isEmpty)
    out.append(contentsOf: deflated[0..<count])
    var crc = crc32(data)
    var size = UInt32(truncatingIfNeeded: data.count)
    withUnsafeBytes(of: &crc) { out.append(contentsOf: $0) }
    withUnsafeBytes(of: &size) { out.append(contentsOf: $0) }
    return out
}

func crc32(_ data: Data) -> UInt32 {
    var table = [UInt32](repeating: 0, count: 256)
    for i in 0..<256 {
        var c = UInt32(i)
        for _ in 0..<8 { c = c & 1 != 0 ? 0xedb8_8320 ^ (c >> 1) : c >> 1 }
        table[i] = c
    }
    var crc: UInt32 = 0xffff_ffff
    for byte in data { crc = table[Int((crc ^ UInt32(byte)) & 0xff)] ^ (crc >> 8) }
    return crc ^ 0xffff_ffff
}

// MARK: - Loopback HTTP

struct HTTPBody: Sendable {
    var bytes: Data
    var encoding: String?
    var status = 200
}

/// A one-shot-per-request HTTP/1.1 server on 127.0.0.1 (Network framework). Responses are written in 137-byte
/// chunks so decoding and limits exercise stream reads; `Location` is set for a 302.
final class LoopbackHTTPServer: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "hook.loopback")
    private let respond: @Sendable (String) -> HTTPBody
    private let lock = NSLock()
    private var seen: [String] = []
    private(set) var port: UInt16 = 0

    var requests: [String] { lock.withLock { seen } }

    init(_ respond: @escaping @Sendable (String) -> HTTPBody) throws {
        self.respond = respond
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { state in
            if case .ready = state { ready.signal() }
        }
        listener.newConnectionHandler = { [weak self] connection in self?.serve(connection) }
        listener.start(queue: queue)
        _ = ready.wait(timeout: .now() + 10)
        port = listener.port?.rawValue ?? 0
    }

    func stop() {
        listener.cancel()
    }

    /// Routes the production URL to this server, as the Dart test's `LoopbackClient` does.
    func route(recording: URLRecorder) -> @Sendable (URL) -> URL {
        let port = self.port
        return { url in
            recording.add(url)
            var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)!
            parts.scheme = "http"
            parts.host = "127.0.0.1"
            parts.port = Int(port)
            return parts.url!
        }
    }

    private func serve(_ connection: NWConnection) {
        connection.start(queue: queue)
        @Sendable func read(_ buffer: Data) {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, done, error in
                guard let self else { return }
                var next = buffer
                if let data { next.append(data) }
                if let end = next.range(of: Data("\r\n\r\n".utf8)) {
                    let head = String(decoding: next[..<end.lowerBound], as: UTF8.self)
                    let path = head.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
                    self.lock.withLock { self.seen.append(path) }
                    self.reply(self.respond(path), on: connection)
                } else if done || error != nil {
                    connection.cancel()
                } else {
                    read(next)
                }
            }
        }
        read(Data())
    }

    private func reply(_ body: HTTPBody, on connection: NWConnection) {
        var head = "HTTP/1.1 \(body.status) \(body.status == 200 ? "OK" : "Other")\r\n"
        if body.status == 302 { head += "Location: /agent/redirect\r\n" }
        if let encoding = body.encoding { head += "Content-Encoding: \(encoding)\r\n" }
        head += "Content-Length: \(body.bytes.count)\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(head.utf8), completion: .idempotent)
        var offset = 0
        while offset < body.bytes.count {
            let end = min(offset + 137, body.bytes.count)
            connection.send(content: body.bytes.subdata(in: offset..<end), completion: .idempotent)
            offset = end
        }
        connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}

final class URLRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [URL] = []
    func add(_ url: URL) { lock.withLock { urls.append(url) } }
    var all: [URL] { lock.withLock { urls } }
}

// MARK: - Fakes for checks and installs

/// A recording `HookRegistry`.
actor MemoryHookRegistry: HookRegistry {
    var rows: [String: HookRegistryRow] = [:]
    private(set) var saves: [String] = []
    var failSaves = false

    init(_ rows: [String: HookRegistryRow] = [:]) {
        self.rows = rows
    }

    func read(_ host: String) -> HookRegistryRow? { rows[host] }

    func save(_ host: String, _ row: HookRegistryRow) throws {
        if failSaves { throw HookInstallError("registry_failed") }
        saves.append(row.binary)
        rows[host] = row
    }

    func set(_ host: String, _ row: HookRegistryRow?) { rows[host] = row }
}

/// A configurable `HookReleaseCatalog` (the Dart `Catalog`, `FakeDistribution` and `PolicyDistribution`).
actor FakeCatalog: HookReleaseCatalog {
    var sequence = 200
    var failure: (any Error)?
    var gate: (@Sendable () async -> Void)?
    var policy: JSONValue?
    private(set) var prepares = 0
    private(set) var binaryDownloads = 0
    private var prepared = false

    init(sequence: Int = 200, failure: (any Error)? = nil, policy: JSONValue? = nil) {
        self.sequence = sequence
        self.failure = failure
        self.policy = policy
    }

    func set(failure: (any Error)?) { self.failure = failure }
    func set(gate: (@Sendable () async -> Void)?) { self.gate = gate }

    var releaseSequence: Int? { sequence }
    var updatePolicy: JSONValue? { prepared ? policy : nil }

    func prepare(_ platform: String, manifestBytes: Data?) async throws -> HookReleaseTarget {
        if let failure { throw failure }
        if let gate { await gate() }
        prepares += 1
        prepared = true
        let bytes = Data([1, 2, 3])
        return HookReleaseTarget(platform: platform, sha256: sha256(bytes), length: 3,
                                 url: URL(string: "\(HookRelease.origin)/agent/targets/agent/test.\(platform)")!)
    }

    func loadPrepared(_ target: HookReleaseTarget) async throws -> Data {
        binaryDownloads += 1
        return Data([1, 2, 3])
    }
}

/// A recording notification client (`TaskNotificationClient` with a fake relay).
final class FakeNotificationClient: HookNotificationClient, @unchecked Sendable {
    struct ProRequired: Error {}
    private let lock = NSLock()
    var pro = true
    private(set) var relayCalls: [String] = []
    var pairs: Int { lock.withLock { relayCalls.filter { $0 == "/v1/pair" }.count } }
    let lane: PairingLane = .production

    func requirePro() throws {
        if !lock.withLock({ pro }) { throw ProRequired() }
    }

    func installationProfile(_ hostId: String) async throws -> String { "profile-\(hostId.count)" }

    func pair(_ hostId: String) async throws -> String {
        lock.withLock { relayCalls.append("/v1/pair") }
        return String(repeating: "b", count: 43)
    }

    func revoke(_ hostId: String) async throws {
        lock.withLock { relayCalls.append("/v1/hosts/revoke") }
    }

    func setPro(_ value: Bool) { lock.withLock { pro = value } }
}

actor MemoryPrivacyStore: HookPrivacyStore {
    private(set) var e2e: [String: Bool] = [:]
    private(set) var linesApplied: [String: Bool] = [:]

    func rememberSupport(_ hostId: String, e2e value: Bool) { e2e[hostId] = value }
    func markLiveActivityLinesApplied(_ hostId: String, _ value: Bool) { linesApplied[hostId] = value }
}

/// A shell that runs every command in the local `/bin/sh` (a real shell for journals and file checks).
struct LocalShell: HookShell {
    var intercept: (@Sendable (String) -> HookShellResult?)?

    func run(_ command: String, input: String?) async throws -> HookShellResult {
        if let answer = intercept?(command) { return answer }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]
        let out = Pipe(), err = Pipe(), stdin = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = stdin
        try process.run()
        if let input { stdin.fileHandleForWriting.write(Data(input.utf8)) }
        try stdin.fileHandleForWriting.close()
        let output = out.fileHandleForReading.readDataToEndOfFile()
        let error = err.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return HookShellResult(code: process.terminationStatus, output: String(decoding: output, as: UTF8.self),
                               error: String(decoding: error, as: UTF8.self))
    }

    func upload(_ path: String, _ bytes: Data) async throws { throw HookShellError.uploadUnavailable }
}

/// A shell answering from a closure and recording every (decoded) command.
final class ScriptShell: HookShell, @unchecked Sendable {
    private let lock = NSLock()
    private var log: [String] = []
    private let answer: @Sendable (String, String?) async throws -> HookShellResult

    init(_ answer: @escaping @Sendable (String, String?) async throws -> HookShellResult) {
        self.answer = answer
    }

    var commands: [String] { lock.withLock { log } }

    func run(_ command: String, input: String?) async throws -> HookShellResult {
        lock.withLock { log.append(command) }
        return try await answer(command, input)
    }

    func upload(_ path: String, _ bytes: Data) async throws { throw HookShellError.readOnly }
}

func ok(_ output: String = "") -> HookShellResult { HookShellResult(code: 0, output: output, error: "") }
func fail(_ code: Int32 = 1, _ error: String = "") -> HookShellResult { HookShellResult(code: code, output: "", error: error) }

/// Polls `condition` up to 10 s.
func eventually(_ condition: @Sendable () async -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(10)
    while Date() < deadline {
        for _ in 0..<50 {
            if await condition() { return true }
            await Task.yield()
        }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return false
}
