import CryptoKit
import Foundation
import ShinAuth
import ShinKit
import ShinModels
import ShinStore

/// The relay mailbox (`POST …/v1/ssh-pair<path>`). `auth` is a relay capability, never the invitation secret.
public protocol PairingTransport: Sendable {
    func post(_ path: String, auth: String?, body: [String: JSONValue]) async throws -> [String: JSONValue]
}

/// What `restore()` found in the in-progress pairing journal (K6).
public enum PairingRestore: Equatable, Sendable {
    case resumed
    case rescanRequired(RescanReason)
}

public enum RescanReason: Equatable, Sendable {
    case missing
    /// Corrupt, not UTF-8 JSON, or a key reference of another shape.
    case unreadable
    /// Written by an invitation version this build does not speak.
    case otherVersion
    /// The invitation ran out; only recovery metadata is kept. With `keySent` the computer may hold the key.
    case expired(keySent: Bool)
}

/// The K6 journal as the Flutter build writes it: the live form, or the recovery form left after expiry.
struct PairingJournal: KeychainJSONModel, Equatable {
    var invitation: [String: JSONValue]?
    var keyId: String
    var keySent: Bool
    var keyMessage: PairMessage?
    var expired: Bool

    init(invitation: [String: JSONValue]?, keyId: String, keySent: Bool, keyMessage: PairMessage?, expired: Bool) {
        self.invitation = invitation
        self.keyId = keyId
        self.keySent = keySent
        self.keyMessage = keyMessage
        self.expired = expired
    }

    init?(jsonObject object: [String: JSONValue]) {
        guard case let .string(keyId)? = object["keyId"], DeviceKeyID(keyId) != nil,
              keyId.range(of: "^se-p256:[a-f0-9-]{36}$", options: .regularExpression) != nil
        else { return nil }
        self.keyId = keyId
        keySent = object["keySent"] == .bool(true)
        expired = object["expired"] == .bool(true)
        invitation = object["invitation"]?.objectValue
        switch object["keyMessage"] {
        case nil, .null?: keyMessage = nil
        case let .object(message)?:
            guard let parsed = PairMessage(json: message) else { return nil }
            keyMessage = parsed
        default: return nil
        }
        if !expired, invitation == nil { return nil }
    }

    var jsonObject: [String: JSONValue] {
        if expired {
            return ["keyId": .string(keyId), "keySent": .bool(keySent), "expired": .bool(true)]
        }
        return ["invitation": .object(invitation ?? [:]), "keyId": .string(keyId), "keySent": .bool(keySent),
                "keyMessage": keyMessage.map { .object($0.json) } ?? .null]
    }
}

/// The phone side of SSH pairing: begin, poll, authorise a device key after the user's review, verify the receipt.
/// Every step is journaled in the Keychain before it reaches the network, so a lost reply resumes with the same key
/// and proof instead of creating another.
public actor SshPairingClient: CustomStringConvertible {
    static let journalKey = KeychainKey(
        "K6", KeychainKeys.pairingPending.id, KeychainKeys.pairingPending.accessibility, .json(PairingJournal.self)
    )

    private let transport: any PairingTransport
    private let keychain: KeychainStore
    private let deviceKeys: any DeviceKeyStore
    private let clock: any AppClock

    public private(set) var invitation: SshPairInvitation?
    public private(set) var keyId: DeviceKeyID?
    public private(set) var keySent = false
    public private(set) var keyMessage: PairMessage?
    private var startedAt: Duration = .zero
    private var remainingMs: Int64 = 0

    public init(transport: any PairingTransport, keychain: KeychainStore, deviceKeys: any DeviceKeyStore, clock: any AppClock) {
        self.transport = transport
        self.keychain = keychain
        self.deviceKeys = deviceKeys
        self.clock = clock
    }

    public nonisolated var description: String { "SshPairingClient(<redacted>)" }

    private var nowMs: Int64 { Int64((clock.wallTime.timeIntervalSince1970 * 1000).rounded(.down)) }

    public var isExpired: Bool {
        guard let invitation else { return true }
        let elapsed = clock.uptime - startedAt
        return elapsed >= .milliseconds(remainingMs) || nowMs >= invitation.expires
    }

    private func start(_ value: SshPairInvitation) {
        invitation = value
        remainingMs = value.expires - nowMs
        startedAt = clock.uptime
    }

    private func save() async throws {
        guard let invitation, let keyId else { return }
        try await keychain.write(PairingJournal(invitation: invitation.jsonObject, keyId: keyId.rawValue, keySent: keySent,
                                                keyMessage: keyMessage, expired: false), to: Self.journalKey)
    }

    private func scrubExpired() async throws {
        guard let expiredInvitation = invitation, let keyId else { return }
        if case let .ok(stored) = try await keychain.read(Self.journalKey),
           stored.invitation?["id"] == .string(expiredInvitation.id) {
            try await keychain.write(PairingJournal(invitation: nil, keyId: keyId.rawValue, keySent: keySent, keyMessage: nil, expired: true),
                                     to: Self.journalKey)
        }
        invitation = nil
        keyMessage = nil
    }

    private func check() async throws {
        if isExpired {
            try? await scrubExpired()
            throw PairingError.expired
        }
    }

    /// Reads the journal (K6). Anything that cannot be resumed asks for a new scan.
    public func restore() async throws -> PairingRestore {
        invitation = nil
        keyMessage = nil
        keyId = nil
        keySent = false
        let journal: PairingJournal
        switch try await keychain.read(Self.journalKey) {
        case .absent: return .rescanRequired(.missing)
        case .unreadable: return .rescanRequired(.unreadable)
        case let .ok(value): journal = value
        }
        keyId = DeviceKeyID(journal.keyId)
        keySent = journal.keySent
        if journal.expired { return .rescanRequired(.expired(keySent: journal.keySent)) }
        guard let saved = journal.invitation else { return .rescanRequired(.unreadable) }
        guard saved["v"] == .int(SshPairInvitation.version) else { return .rescanRequired(.otherVersion) }
        do {
            let parsed = try SshPairInvitation.parse(PairJSON.encode(.object(saved)), nowMilliseconds: nowMs)
            start(parsed)
            keyMessage = journal.keyMessage
            return .resumed
        } catch PairingError.invalidInvitation(.expired) {
            if case let .string(id)? = saved["id"], case let .string(secret)? = saved["secret"], case let .int(expires)? = saved["expires"] {
                invitation = SshPairInvitation(id: id, secret: secret, expires: Int64(expires), mode: .command)
                try await scrubExpired()
            }
            return .rescanRequired(.expired(keySent: journal.keySent))
        } catch {
            return .rescanRequired(.unreadable)
        }
    }

    /// Starts a pairing from a scanned or pasted invitation; the key reference is journaled before any key exists.
    public func begin(_ value: SshPairInvitation) async throws {
        start(value)
        keyId = DeviceKeyID.generate()
        keySent = false
        keyMessage = nil
        try await save()
    }

    /// Creates a command-mode invitation and registers it with the relay. Relay time never extends the local expiry.
    public func createCommand() async throws -> SshPairInvitation {
        let value = SshPairInvitation.command(nowMilliseconds: nowMs)
        try await begin(value)
        let reply = try await transport.post("/create", auth: nil, body: [
            "id": .string(value.id),
            "mode": .string(value.mode.rawValue),
            "hostHash": .string(Self.hexSHA256(value.auth(.host))),
            "phoneHash": .string(Self.hexSHA256(value.auth(.phone))),
        ])
        try await validate(reply, initial: true)
        guard case let .int(expires)? = reply["expires"], Int64(expires) <= value.expires + 10_000 else {
            throw PairingError.invalidResponse
        }
        let accepted = SshPairInvitation(id: value.id, secret: value.secret, expires: Int64(expires), mode: value.mode)
        start(accepted)
        try await save()
        return accepted
    }

    private static func hexSHA256(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func validate(_ reply: [String: JSONValue], initial: Bool = false) async throws {
        try await check()
        guard let invitation, reply["schema"] == .int(1), reply["id"] == .string(invitation.id),
              case let .int(expires)? = reply["expires"], Int64(expires) > nowMs,
              initial || (Int64(expires) == invitation.expires && reply["mode"] == .string(invitation.mode.rawValue))
        else { throw PairingError.invalidResponse }
    }

    /// Asks the relay for the host's next message.
    public func poll() async throws -> [String: JSONValue] {
        try await check()
        guard let invitation else { throw PairingError.expired }
        let reply = try await transport.post("/phone", auth: invitation.auth(.phone), body: ["id": .string(invitation.id)])
        try await validate(reply)
        return reply
    }

    /// Creates the device key, lets the user review its exact public key, signs the proof and sends the grant. After a
    /// lost reply the journaled grant is sent again unchanged: no second key, review or signature.
    public func authorize(host: SshPairHost, biometry: Bool,
                          review: @Sendable (String) async -> Bool) async throws -> PairMessage {
        try await check()
        guard let invitation, let keyId else { throw PairingError.expired }
        if let keyMessage {
            let values = try invitation.open(keyMessage, kind: "key")
            guard values.count == 6, values[0] == .string(PairEncoding.hash(host.message.payload)),
                  values[1] == .string(keyId.rawValue), values[3] == .string(host.address),
                  values[4] == .int(host.port), values[5] == .string(host.username)
            else { throw PairingError.hostChanged }
            return try await sendKey(keyMessage)
        }
        let publicKey: String
        switch await deviceKeys.create(keyId, biometry: biometry) {
        case let .success(value): publicKey = value
        case let .cancelled(reason, _), let .interrupted(reason, _): throw PairingError.deviceKey(stage: "create", reason: reason)
        case let .failed(failure): throw PairingError.deviceKey(stage: "create", reason: failure.reason)
        }
        try await check()
        guard await review(publicKey) else { throw PairingError.reviewCancelled }
        try await check()
        var message = try invitation.seal("key", [
            .string(PairEncoding.hash(host.message.payload)), .string(keyId.rawValue), .string(publicKey),
            .string(host.address), .int(host.port), .string(host.username),
        ])
        let proof: Data
        switch await deviceKeys.sign(keyId, data: Data("Shinphony-SSH-Key-Proof-v1\u{0}\(message.payload)".utf8)) {
        case let .success(signature): proof = signature.raw
        case let .cancelled(reason, _), let .interrupted(reason, _): throw PairingError.deviceKey(stage: "sign", reason: reason)
        case let .failed(failure): throw PairingError.deviceKey(stage: "sign", reason: failure.reason)
        }
        try await check()
        message.proof = PairEncoding.base64(proof)
        keyMessage = message
        return try await sendKey(message)
    }

    private func sendKey(_ message: PairMessage) async throws -> PairMessage {
        try await check()
        guard let invitation else { throw PairingError.expired }
        keySent = true
        try await save()
        let reply = try await transport.post("/phone", auth: invitation.auth(.phone), body: [
            "id": .string(invitation.id), "kind": .string("key"), "message": .object(message.json),
        ])
        try await validate(reply)
        return message
    }

    /// Tells the host the phone verified its key message.
    public func acknowledge(key: PairMessage) async throws {
        try await check()
        guard let invitation, let keyId else { throw PairingError.expired }
        let message = try invitation.seal("acknowledgement", [.string(keyId.rawValue), .string(PairEncoding.hash(key.payload)), .string("verified")])
        let reply = try await transport.post("/phone", auth: invitation.auth(.phone), body: [
            "id": .string(invitation.id), "kind": .string("acknowledgement"), "message": .object(message.json),
        ])
        try await validate(reply)
    }

    public func verifyReceipt(_ receipt: PairMessage, key: PairMessage) async throws {
        try await check()
        guard let invitation, let keyId else { throw PairingError.expired }
        let values = try invitation.open(receipt, kind: "receipt")
        guard values.count == 3, values[0] == .string(keyId.rawValue), values[1] == .string(PairEncoding.hash(key.payload)),
              values[2] == .string("installed")
        else { throw PairingError.receiptMismatch }
    }

    /// Ends the pairing: the journal and the secret in it are removed.
    public func finish() async throws {
        try await keychain.deleteOnUserRequest(Self.journalKey)
        invitation = nil
        keyMessage = nil
    }
}
