import CryptoKit
import Foundation
import ShinStore

/// Where the phone secret lives. Production is the Keychain (K5): kept across a reinstall, never synced, never
/// restored to another device.
public protocol PhoneSecretStore: Sendable {
    func read() async throws -> String?
    func write(_ value: String) async throws
}

/// K5 through ShinStore: `shinphony.phoneTag.secret.v1`, `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`.
public struct KeychainPhoneSecretStore: PhoneSecretStore {
    private let keychain: KeychainStore

    public init(keychain: KeychainStore) {
        self.keychain = keychain
    }

    public func read() async throws -> String? {
        try await keychain.read(KeychainKeys.phoneTagSecret).value
    }

    public func write(_ value: String) async throws {
        try await keychain.write(value, to: KeychainKeys.phoneTagSecret)
    }
}

/// The per-computer phone tag: `HMAC-SHA256(secret, host key fingerprint)`, first 32 hex. Two computers get
/// unrelated tags, so they cannot link the same phone. Used only to say "this phone" in a computer's pairing list.
public actor PhoneTags: CustomStringConvertible, CustomDebugStringConvertible {
    private let store: any PhoneSecretStore
    private var loading: Task<String, any Error>?

    public init(store: any PhoneSecretStore) {
        self.store = store
    }

    public nonisolated var description: String { "PhoneTags(<redacted>)" }
    public nonisolated var debugDescription: String { description }

    public func forHostKey(_ fingerprint: String) async throws -> String {
        Self.derive(secretHex: try await secret(), fingerprint: fingerprint)
    }

    private func secret() async throws -> String {
        if let loading { return try await loading.value }
        let store = store
        let task = Task { try await Self.loadOrCreate(store) }
        loading = task
        do {
            return try await task.value
        } catch {
            loading = nil
            throw error
        }
    }

    private static func loadOrCreate(_ store: any PhoneSecretStore) async throws -> String {
        if let saved = try await store.read(), isSecret(saved) { return saved }
        var generator = SystemRandomNumberGenerator()
        let created = (0..<32).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max, using: &generator)) }.joined()
        try await store.write(created)
        guard try await store.read() == created else { throw PairingError.secretNotSaved }
        return created
    }

    static func isSecret(_ value: String) -> Bool {
        value.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil
    }

    public static func derive(secretHex: String, fingerprint: String) -> String {
        var key: [UInt8] = []
        var index = secretHex.startIndex
        while index < secretHex.endIndex, let next = secretHex.index(index, offsetBy: 2, limitedBy: secretHex.endIndex) {
            key.append(UInt8(secretHex[index..<next], radix: 16) ?? 0)
            index = next
        }
        let code = HMAC<SHA256>.authenticationCode(for: Data(fingerprint.utf8), using: SymmetricKey(data: key))
        return String(code.map { String(format: "%02x", $0) }.joined().prefix(32))
    }
}

/// The tag for a computer reached directly, from the host key this app trusted for `host`:`port`. `nil` behind
/// `ssh` on a jump host (that key was not verified here), without a trusted key, or on any failure: the pairing then
/// has no tag and reads as "unknown device".
public func phoneTagForHost(host: String, port: Int, viaJumpHostSsh: Bool, tags: PhoneTags,
                            knownHosts: [KnownHostEntry]) async -> String? {
    guard !viaJumpHostSsh,
          let entry = knownHosts.first(where: { $0.host == host && $0.port == port }), !entry.fingerprint.isEmpty
    else { return nil }
    return try? await tags.forHostKey(entry.fingerprint)
}
