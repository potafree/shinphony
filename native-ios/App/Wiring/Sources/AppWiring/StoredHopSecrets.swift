import Foundation
import ShinAuth
import ShinConnect
import ShinKit
import ShinModels
import ShinStore

public enum SecretKind: Sendable, Hashable {
    case password
    case passphrase
}

/// What the person typed on the secret page, and whether its "Save on this device" switch was on.
public struct TypedSecret: Sendable, Equatable {
    public var value: String
    public var save: Bool

    public init(_ value: String, save: Bool) {
        self.value = value
        self.save = save
    }
}

/// Asks the person for a hop's password or key passphrase. Nil: the person cancelled. A UI type implements it.
public protocol SecretPrompting: Sendable {
    func ask(_ kind: SecretKind, for hop: Hop) async -> TypedSecret?
}

/// The secrets of one ensure, read from the keychain. Only an interactive intent asks, at most once per hop; a typed
/// secret is used for this ensure and saved as the server's profile secret only when the person chose to save it
/// (#755), and a cancelled one stays cancelled for this ensure. A stored key
/// goes through `keyAccess` with the same intent (#735): a device key (`se-p256:…`) comes back as an authorised
/// signer, an imported key is read only after the gate allowed it. One authorisation per key covers this ensure (one
/// Face ID per connect, also across its retry rounds and a jump and target that share a key).
public actor StoredHopSecrets: HopSecrets {
    private let keychain: KeychainStore
    private let defaults: DefaultsStore?
    private var servers: [ServerProfile]
    private var keys: [StoredSshKey]
    private var loaded: Bool
    private let prompt: any SecretPrompting
    private let intent: ConnectIntent
    private let keyAccess: HopKeyAccess?
    private var typed: [Hop: String] = [:]
    private var cancelled: Set<Hop> = []
    private var authorisedDeviceKeys: [String: HopSecret] = [:]
    private var authorisedImported: Set<String> = []

    public init(
        keychain: KeychainStore, servers: [ServerProfile], keys: [StoredSshKey], prompt: any SecretPrompting,
        intent: ConnectIntent, keyAccess: HopKeyAccess? = nil
    ) {
        self.keyAccess = keyAccess
        self.keychain = keychain
        defaults = nil
        self.servers = servers
        self.keys = keys
        loaded = true
        self.prompt = prompt
        self.intent = intent
    }

    /// Reads the saved servers and keys from `defaults` on first use.
    public init(keychain: KeychainStore, defaults: DefaultsStore, prompt: any SecretPrompting, intent: ConnectIntent,
                keyAccess: HopKeyAccess? = nil) {
        self.keyAccess = keyAccess
        self.keychain = keychain
        self.defaults = defaults
        servers = []
        keys = []
        loaded = false
        self.prompt = prompt
        self.intent = intent
    }

    public func secret(for hop: Hop) async -> SecretLookup {
        if !loaded, let defaults {
            loaded = true
            servers = await defaults.read(DefaultsKeys.serverProfiles).value ?? []
            keys = await defaults.read(DefaultsKeys.sshKeys).value ?? []
        }
        switch hop.credential {
        case let .password(credentialID):
            if let saved = try? await keychain.password(forServer: credentialID).value {
                return .ready(.password(saved))
            }
            switch await ask(.password, for: hop, saveAs: credentialID) {
            case let .ready(password): return .ready(.password(password))
            case let .stopped(lookup): return lookup
            }
        case let .storedKey(keyID):
            if let id = DeviceKeyID(keyID) { return await deviceKey(id, hop: hop) }
            let pem: String
            switch await StoredKeyRead.privateKey(keyID, in: keychain) {
            case let .ready(value): pem = value
            case let .failed(detail): return .unusable(.keyUnavailable, detail)
            }
            if let stop = await authoriseImported(keyID, hop: hop) { return stop }
            guard keys.first(where: { $0.id == keyID })?.passphrase == true else {
                return .ready(.privateKey(pem: pem, passphrase: nil))
            }
            let owner = owner(of: hop, keyID: keyID)
            if let owner, let saved = try? await keychain.password(forServer: owner).value {
                return .ready(.privateKey(pem: pem, passphrase: saved))
            }
            switch await ask(.passphrase, for: hop, saveAs: owner) {
            case let .ready(passphrase): return .ready(.privateKey(pem: pem, passphrase: passphrase))
            case let .stopped(lookup): return lookup
            }
        case .identityFile:
            return .failed(.keyUnavailable)
        case .jumpHostLogin:
            return .failed(.local)
        }
    }

    /// A device key, authorised once for this ensure. Without `keyAccess` nothing can authorise it.
    private func deviceKey(_ id: DeviceKeyID, hop: Hop) async -> SecretLookup {
        if let ready = authorisedDeviceKeys[id.rawValue] { return .ready(ready) }
        guard let keyAccess else {
            return .unusable(.keyUnavailable, CredentialFailureDetail(source: HopKeyAccess.deviceSource,
                                                                      reason: "no_key_access"))
        }
        let lookup = HopKeyAccess.lookup(await keyAccess.deviceKey(id, hop.scope, intent), keyID: id.rawValue)
        if case let .ready(secret) = lookup { authorisedDeviceKeys[id.rawValue] = secret }
        return lookup
    }

    /// The gate for an imported key, once per key for this ensure; nil when it may be used.
    private func authoriseImported(_ keyID: String, hop: Hop) async -> SecretLookup? {
        guard let keyAccess, !authorisedImported.contains(keyID) else { return nil }
        let authorization = await keyAccess.importedKey(keyID, hop.scope, intent)
        if let stop = HopKeyAccess.stopped(authorization, source: HopKeyAccess.importedSource) { return stop }
        authorisedImported.insert(keyID)
        return nil
    }

    private enum Asked {
        case ready(String)
        case stopped(SecretLookup)
    }

    private func ask(_ kind: SecretKind, for hop: Hop, saveAs account: String?) async -> Asked {
        if let value = typed[hop] { return .ready(value) }
        if cancelled.contains(hop) { return .stopped(.cancelled) }
        guard intent == .interactive else { return .stopped(.needsUser) }
        guard let answer = await prompt.ask(kind, for: hop) else {
            cancelled.insert(hop)
            return .stopped(.cancelled)
        }
        typed[hop] = answer.value
        if answer.save, let account {
            try? await keychain.write(answer.value, to: KeychainKeys.serverPassword(account))
        }
        return .ready(answer.value)
    }

    private func owner(of hop: Hop, keyID: String) -> String? {
        let candidates = servers.filter { $0.identityKeyId == keyID }
        return (candidates.first { $0.host == hop.host && $0.port == hop.port } ?? candidates.first)?.id
    }
}

/// An imported key's PEM read from the keychain, or why not in fixed codes (#735): `absent`, `unreadable_<problem>`,
/// `keychain_status` with the OSStatus. Never the key or its id.
enum StoredKeyRead {
    case ready(String)
    case failed(CredentialFailureDetail)

    static func privateKey(_ keyID: String, in keychain: KeychainStore) async -> StoredKeyRead {
        let read: MigrationRead<String>
        do {
            read = try await keychain.privateKey(keyID)
        } catch let KeychainError.status(status) {
            return .failed(detail("keychain_status", status: Int(status)))
        } catch {
            return .failed(detail("keychain_error"))
        }
        switch read {
        case let .ok(pem): return .ready(pem)
        case .absent: return .failed(detail("absent"))
        case let .unreadable(problem):
            switch problem {
            case .wrongType: return .failed(detail("unreadable_wrong_type"))
            case .empty: return .failed(detail("unreadable_empty"))
            case .malformed: return .failed(detail("unreadable_malformed"))
            }
        }
    }

    private static func detail(_ reason: String, status: Int? = nil) -> CredentialFailureDetail {
        CredentialFailureDetail(source: HopKeyAccess.importedSource, reason: reason, status: status, prompted: false)
    }
}
