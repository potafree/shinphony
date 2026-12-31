import CryptoKit
import Foundation
import ShinModels

/// The relay client (the Flutter build's `TaskNotificationClient`): registration, pairing, Live Activity tickets
/// and cleanup. No network on construction; the owner credential goes only to the relay, never into errors, logs or
/// host setup. Requests from one client run one at a time in arrival order (M86): an overlapping request waits.
public final class TaskNotificationClient: Sendable {
    public let lane: NotificationLane
    /// Free devices register without a purchase proof (the relay rate-limits them); Pro always sends one.
    public let freeTier: Bool
    public var requiresInvitation: Bool { lane != .production }
    /// The running app's bundle identifier, sent at registration: the relay pushes on that APNs topic and keeps it
    /// across token refreshes. Nil omits it (the relay then uses the original app's topic).
    public let bundleIdentifier: String?

    private let hasPro: @Sendable () -> Bool
    private let purchaseProof: @Sendable () async throws -> String
    private let store: any NotificationCredentialStore
    private let transport: any RelayTransport
    private let log: (@Sendable (String) -> Void)?
    private let gate = SerialGate()

    public init(
        lane: NotificationLane,
        freeTier: Bool = true,
        hasPro: @escaping @Sendable () -> Bool,
        purchaseProof: @escaping @Sendable () async throws -> String,
        store: any NotificationCredentialStore,
        transport: any RelayTransport,
        log: (@Sendable (String) -> Void)? = nil,
        bundleIdentifier: String? = Bundle.main.bundleIdentifier
    ) {
        self.lane = lane
        self.freeTier = freeTier
        self.hasPro = hasPro
        self.purchaseProof = purchaseProof
        self.store = store
        self.transport = transport
        self.log = log
        self.bundleIdentifier = bundleIdentifier
    }

    /// A confirmed owner credential is stored.
    public var configured: Bool {
        get async throws {
            guard let value = try await store.read() else { return false }
            return Self.isSecret(value)
        }
    }

    /// Anything is stored, a pending registration included: cleanup is still offered.
    public var hasCredentials: Bool {
        get async throws { try await store.read() != nil }
    }

    public func enable(deviceToken: String, invite: String = "") async throws {
        try await exclusive { [self] in
            try requirePro()
            guard Self.matches(deviceToken, "[a-fA-F0-9]{64,512}"), deviceToken.count % 2 == 0 else {
                throw RelayError("registration_pending")
            }
            let saved = try await store.read()
            try requirePro()
            let proof: String? = hasPro() || !freeTier ? try await purchaseProof() : nil
            try requirePro()
            if let proof, proof.utf8.count > 24000 || !Self.matches(proof, "[A-Za-z0-9_-]+\\.[A-Za-z0-9_-]+\\.[A-Za-z0-9_-]+") {
                throw RelayError("proof_unavailable")
            }
            var pendingOwner: String?
            if let saved {
                let owner = try Self.owner(from: saved)
                try requirePro()
                do {
                    var body: [String: JSONValue] = ["deviceToken": .string(deviceToken)]
                    if let proof { body["purchaseProof"] = .string(proof) }
                    _ = try await send("PUT", "/v1/device", body, owner)
                    try requirePro()
                    try await store.write(owner)
                    return
                } catch let error as RelayError where error.code == "http_401" && saved.hasPrefix("pending:") {
                    pendingOwner = owner
                }
            }
            if requiresInvitation && !Self.isSecret(invite) { throw RelayError("invalid_invite") }
            let owner = pendingOwner ?? Self.newOwner()
            try await store.write("pending:" + owner)
            try requirePro()
            var body: [String: JSONValue] = ["deviceToken": .string(deviceToken), "ownerToken": .string(owner)]
            if requiresInvitation { body["invite"] = .string(invite) }
            if let bundleIdentifier { body["bundle"] = .string(bundleIdentifier) }
            if let proof { body["purchaseProof"] = .string(proof) }
            let result = try await send("POST", "/v1/register", body, nil)
            guard result["ownerToken"] == .string(owner) else { throw RelayError("invalid_response") }
            do {
                try await store.write(owner)
                if result["environment"] != .string(lane.apnsEnvironment) || (!freeTier && !hasPro()) {
                    _ = try await send("DELETE", "/v1/device", nil, owner)
                    try await store.delete()
                    try requirePro()
                    throw RelayError("environment_mismatch")
                }
            } catch {
                do {
                    _ = try await send("DELETE", "/v1/device", nil, owner)
                    try await store.delete()
                } catch {}
                throw error
            }
        }
    }

    /// A new APNs token for an existing registration: refreshes it at the relay. False when nothing is stored.
    @discardableResult
    public func refreshToken(_ deviceToken: String) async throws -> Bool {
        guard try await hasCredentials else { return false }
        try await enable(deviceToken: deviceToken)
        return true
    }

    public func pair(_ hostId: String) async throws -> String {
        try await exclusive { [self] in
            try requirePro()
            try Self.checkHost(hostId)
            let owner = try await storedOwner()
            try requirePro()
            let result = try await send("POST", "/v1/pair", ["hostId": .string(hostId)], owner)
            if !freeTier && !hasPro() {
                _ = try await send("POST", "/v1/hosts/revoke", ["hostId": .string(hostId)], owner)
                try requirePro()
            }
            guard case let .string(code)? = result["pairingCode"], Self.isSecret(code) else {
                throw RelayError("invalid_response")
            }
            return code
        }
    }

    public func beginLiveActivity(hostId: String, activityId: String) async throws -> String {
        try await exclusive { [self] in
            try requirePro()
            let response = try await send("POST", "/v1/live-activity",
                                          ["hostId": .string(hostId), "activityId": .string(activityId)],
                                          try await storedOwner())
            guard case let .string(ticket)? = response["registrationToken"], Self.isSecret(ticket) else {
                throw RelayError("invalid_response")
            }
            return ticket
        }
    }

    /// Push-to-start: the relay starts the Live Activity for `hostId` when a task starts there. Turning it off
    /// stays available without Pro.
    public func setAutoLiveActivity(hostId: String, enabled: Bool, hostName: String? = nil, startToken: String? = nil) async throws {
        try await exclusive { [self] in
            if enabled { try requirePro() }
            try Self.checkHost(hostId)
            var body: [String: JSONValue] = ["hostId": .string(hostId), "enabled": .bool(enabled)]
            if enabled, let hostName {
                let name = hostName.replacingOccurrences(of: "[\\x00-\\x1f\\x7f]", with: " ", options: .regularExpression)
                    .trimmingCharacters(in: .whitespaces)
                if !name.isEmpty { body["hostName"] = .string(String(name.utf16.prefix(64)) ?? String(name.prefix(64))) }
            }
            if let startToken {
                body["startToken"] = .string(startToken)
                body["prefix"] = .string(lane.pathPrefix)
            }
            _ = try await send("PUT", "/v1/live-activity/auto", body, try await storedOwner())
        }
    }

    /// The phone shows no Live Activity: the relay forgets the one it still believes is shown. Cleanup, no Pro.
    public func reportNoActivityShown() async throws {
        try await exclusive { [self] in
            _ = try await send("PUT", "/v1/live-activity/auto", ["activityShown": .bool(false)], try await storedOwner())
        }
    }

    /// Cleanup stays available after Pro expires or is revoked.
    public func endLiveActivity(_ activityId: String) async throws {
        try await exclusive { [self] in
            _ = try await send("DELETE", "/v1/live-activity", ["activityId": .string(activityId)], try await storedOwner())
        }
    }

    /// An opaque destination name for a host's setup, not a credential; the owner never goes to SSH.
    public func installationProfile(_ hostId: String) async throws -> String {
        try requirePro()
        let owner = try await storedOwner()
        let digest = SHA256.hash(data: Data("\(owner):\(hostId):\(lane.rawValue)".utf8))
        return "d" + digest.map { String(format: "%02x", $0) }.joined().prefix(40)
    }

    /// Cleanup stays available after a refund, an expired entitlement or a lost permission.
    public func revoke(_ hostId: String) async throws {
        try await exclusive { [self] in
            _ = try await send("POST", "/v1/hosts/revoke", ["hostId": .string(hostId)], try await storedOwner())
        }
    }

    public func disable() async throws {
        try await exclusive { [self] in
            let owner = try await storedOwner()
            do {
                _ = try await send("DELETE", "/v1/device", nil, owner)
            } catch let error as RelayError where error.code == "http_401" {
            }
            try await store.delete()
        }
    }


    private func exclusive<T: Sendable>(_ work: @Sendable () async throws -> T) async throws -> T {
        try await gate.run(work)
    }

    private func requirePro() throws {
        if !freeTier && !hasPro() { throw ProRequiredError() }
    }

    private func storedOwner() async throws -> String {
        guard let saved = try await store.read() else { throw RelayError("not_configured") }
        return try Self.owner(from: saved)
    }

    private func send(_ method: String, _ path: String, _ body: [String: JSONValue]?, _ owner: String?) async throws -> [String: JSONValue] {
        do {
            let result = try await transport.send(RelayRequest(method: method, path: path, body: body, owner: owner))
            log?("relay \(method) \(path) ok")
            return result
        } catch let error as RelayError {
            log?("relay \(method) \(path) \(error.code)")
            throw error
        } catch {
            log?("relay \(method) \(path) failed")
            throw error
        }
    }

    static func owner(from saved: String) throws -> String {
        let value = saved.hasPrefix("pending:") ? String(saved.dropFirst("pending:".count)) : saved
        guard isSecret(value) else { throw RelayError("not_configured") }
        return value
    }

    static func checkHost(_ hostId: String) throws {
        guard matches(hostId, "[A-Za-z0-9_-]{1,64}") else { throw RelayError("invalid_host") }
    }

    static func isSecret(_ value: String) -> Bool { matches(value, "[A-Za-z0-9_-]{43}") }

    static func matches(_ value: String, _ pattern: String) -> Bool {
        value.range(of: "\\A(?:\(pattern))\\z", options: .regularExpression) != nil
    }

    /// 32 random bytes, base64url without padding (43 characters).
    static func newOwner() -> String {
        var generator = SystemRandomNumberGenerator()
        let bytes = (0..<32).map { _ in UInt8.random(in: 0...255, using: &generator) }
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
