import CryptoKit
import Foundation
import Security
import ShinAuth
import ShinKit

/// A `DeviceKeyStore` with software P-256 keys and scripted prompts. Records every prompt, so a test can assert that
/// a public key read or an open window costs zero prompts. No timers, no Keychain.
public actor FakeDeviceKeyStore: DeviceKeyStore {
    private struct Entry {
        let key: P256.Signing.PrivateKey
        let biometry: Bool
    }

    private var keys: [DeviceKeyID: Entry] = [:]
    private var promptAnswers: [UnlockOutcome]
    private var windowOpen = false
    private var window = UnlockWindow.standard
    public private(set) var prompts = 0
    public private(set) var calls: [String] = []

    /// `promptAnswers` answer the prompts in order; the last one repeats.
    public init(promptAnswers: [UnlockOutcome] = [.unlocked]) {
        self.promptAnswers = promptAnswers
    }

    public func publicKey(_ id: DeviceKeyID) -> AuthOutcome<String> {
        calls.append("publicKey")
        guard let entry = keys[id] else { return .failed(AuthFailure(.missing, reason: "public_record_missing")) }
        return .success(Self.openSSHLine(entry.key.publicKey))
    }

    public func create(_ id: DeviceKeyID, biometry: Bool) -> AuthOutcome<String> {
        calls.append("create")
        if biometry, let refused: AuthOutcome<String> = prompt() { return refused }
        let entry = keys[id] ?? Entry(key: P256.Signing.PrivateKey(), biometry: biometry)
        keys[id] = entry
        return .success(Self.openSSHLine(entry.key.publicKey))
    }

    public func sign(_ id: DeviceKeyID, data: Data) -> AuthOutcome<DeviceKeySignature> {
        calls.append("sign")
        switch authorise(id) {
        case let .success(pair):
            guard let signature = try? pair.0.key.signature(for: data) else {
                return .failed(AuthFailure(.unavailable, reason: "sign_failed"))
            }
            return .success(DeviceKeySignature(raw: signature.rawRepresentation, unlock: pair.1))
        case let .cancelled(reason, unlock): return .cancelled(reason: reason, unlock: unlock)
        case let .interrupted(reason, unlock): return .interrupted(reason: reason, unlock: unlock)
        case let .failed(failure): return .failed(failure)
        }
    }

    public func signingKey(_ id: DeviceKeyID) -> AuthOutcome<DeviceSigningKey> {
        calls.append("signingKey")
        switch authorise(id) {
        case let .success(pair):
            let attributes: [String: Any] = [kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
                                             kSecAttrKeyClass as String: kSecAttrKeyClassPrivate]
            guard let key = SecKeyCreateWithData(pair.0.key.x963Representation as CFData,
                                                 attributes as CFDictionary, nil) else {
                return .failed(AuthFailure(.unavailable, reason: "software_key"))
            }
            return .success(DeviceSigningKey(secKey: key, unlock: pair.1))
        case let .cancelled(reason, unlock): return .cancelled(reason: reason, unlock: unlock)
        case let .interrupted(reason, unlock): return .interrupted(reason: reason, unlock: unlock)
        case let .failed(failure): return .failed(failure)
        }
    }

    public func delete(_ id: DeviceKeyID) -> AuthOutcome<Bool> {
        calls.append("delete")
        return .success(keys.removeValue(forKey: id) != nil)
    }

    public func hasOpenWindow() -> Bool {
        calls.append("hasOpenWindow")
        return windowOpen && window.seconds > 0
    }

    public func configure(_ window: UnlockWindow) {
        calls.append("configure")
        self.window = window
        if window.seconds <= 0 { windowOpen = false }
    }

    public func lockNow() {
        calls.append("lockNow")
        windowOpen = false
    }

    private func authorise(_ id: DeviceKeyID) -> AuthOutcome<(Entry, UnlockFacts)> {
        guard let entry = keys[id] else { return .failed(AuthFailure(.missing, reason: "key_missing")) }
        guard entry.biometry else { return .success((entry, .withoutBiometry)) }
        if windowOpen, !window.alwaysAsk.contains(id) {
            return .success((entry, UnlockFacts(biometry: true, reused: true, why: nil, ageSeconds: 0,
                                                signMilliseconds: 0, waitMilliseconds: 0, wentInactive: false)))
        }
        if let refused: AuthOutcome<(Entry, UnlockFacts)> = prompt() { return refused }
        windowOpen = window.seconds > 0
        return .success((entry, UnlockFacts(biometry: true, reused: false, why: "cold_start", ageSeconds: nil,
                                            signMilliseconds: 0, waitMilliseconds: 0, wentInactive: false)))
    }

    private func prompt<T>() -> AuthOutcome<T>? {
        prompts += 1
        let answer = promptAnswers.count > 1 ? promptAnswers.removeFirst() : promptAnswers.first ?? .unlocked
        switch answer {
        case .unlocked: return nil
        case .cancelled: return .cancelled(reason: "user_cancelled")
        case .interrupted: return .interrupted(reason: "background")
        case .unavailable: return .failed(AuthFailure(.unavailable, reason: "unavailable"))
        }
    }

    private static func openSSHLine(_ key: P256.Signing.PublicKey) -> String {
        func field(_ data: Data) -> Data {
            var size = UInt32(data.count).bigEndian
            return withUnsafeBytes(of: &size) { Data($0) } + data
        }
        let blob = field(Data("ecdsa-sha2-nistp256".utf8)) + field(Data("nistp256".utf8)) + field(key.x963Representation)
        return "ecdsa-sha2-nistp256 " + blob.base64EncodedString()
    }
}

/// A `ProtectedPasswordStore` in memory with scripted prompts. Every save and read is one prompt.
public actor FakeProtectedPasswordStore: ProtectedPasswordStore {
    private var items: [ProtectedPasswordKey: String] = [:]
    private var promptAnswers: [UnlockOutcome]
    public private(set) var prompts = 0

    public init(promptAnswers: [UnlockOutcome] = [.unlocked]) {
        self.promptAnswers = promptAnswers
    }

    public func save(_ password: String, for key: ProtectedPasswordKey) -> AuthOutcome<Bool> {
        items[key] = password
        if let refused: AuthOutcome<Bool> = prompt() { return refused }
        return .success(true)
    }

    public func read(_ key: ProtectedPasswordKey) -> AuthOutcome<String> {
        if let refused: AuthOutcome<String> = prompt() { return refused }
        guard let value = items[key] else { return .failed(AuthFailure(.missing, reason: "item_read")) }
        return .success(value)
    }

    public func delete(_ key: ProtectedPasswordKey) -> AuthOutcome<Bool> {
        .success(items.removeValue(forKey: key) != nil)
    }

    private func prompt<T>() -> AuthOutcome<T>? {
        prompts += 1
        let answer = promptAnswers.count > 1 ? promptAnswers.removeFirst() : promptAnswers.first ?? .unlocked
        switch answer {
        case .unlocked: return nil
        case .cancelled: return .cancelled(reason: "user_cancelled")
        case .interrupted: return .interrupted(reason: "interrupted")
        case .unavailable: return .failed(AuthFailure(.unavailable, reason: "unavailable"))
        }
    }
}

/// A `DeviceAuthenticator` with a fixed kind and scripted answers; counts prompts.
public actor FakeDeviceAuthenticator: DeviceAuthenticator {
    private let kind: BiometryKind
    private var answers: [UnlockOutcome]
    public private(set) var prompts = 0

    public init(kind: BiometryKind = .faceID, answers: [UnlockOutcome] = [.unlocked]) {
        self.kind = kind
        self.answers = answers
    }

    public func biometryKind() -> BiometryKind { kind }

    public func authenticate(reason: String) -> UnlockOutcome {
        prompts += 1
        return answers.count > 1 ? answers.removeFirst() : answers.first ?? .unlocked
    }
}
