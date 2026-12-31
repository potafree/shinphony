import AppWiring
import ShinConnect
import ShinKit
import ShinModels
import ShinStore
import XCTest

actor ScriptedSecretPrompt: SecretPrompting {
    private var answers: [String?]
    private(set) var asked: [SecretKind] = []

    private let save: Bool

    /// `save`: what the page's "Save on this device" switch says for every answer.
    init(_ answers: [String?], save: Bool = true) {
        self.answers = answers
        self.save = save
    }

    func ask(_ kind: SecretKind, for hop: Hop) async -> TypedSecret? {
        asked.append(kind)
        guard let value = answers.isEmpty ? nil : answers.removeFirst() else { return nil }
        return TypedSecret(value, save: save)
    }
}

final class StoredHopSecretsTests: XCTestCase {
    private let passwordServer = ServerProfile(id: "s1", name: "Studio", host: "studio.example", port: 22, username: "me", authMethod: .password)
    private let keyServer = ServerProfile(
        id: "s2", name: "Lab", host: "lab.example", port: 22, username: "me", authMethod: .sshKey, identityKeyId: "k1")
    private let pem = "-----BEGIN OPENSSH PRIVATE KEY-----\nAAAA\n-----END OPENSSH PRIVATE KEY-----"

    private func hop(_ server: ServerProfile) throws -> Hop {
        try ConnectionPlan(profile: server).target
    }

    private func secrets(
        keychain: KeychainStore, prompt: ScriptedSecretPrompt, intent: ConnectIntent,
        keys: [StoredSshKey] = [], servers: [ServerProfile]? = nil
    ) -> StoredHopSecrets {
        StoredHopSecrets(
            keychain: keychain, servers: servers ?? [passwordServer, keyServer], keys: keys, prompt: prompt, intent: intent)
    }

    func testASavedPasswordIsUsedWithoutAsking() async throws {
        let keychain = KeychainStore(backend: InMemoryKeychainBackend())
        try await keychain.write("pw", to: KeychainKeys.serverPassword("s1"))
        let prompt = ScriptedSecretPrompt([])
        let lookup = await secrets(keychain: keychain, prompt: prompt, intent: .interactive).secret(for: try hop(passwordServer))
        guard case .ready(.password("pw")) = lookup else { return XCTFail("\(lookup)") }
        let asked = await prompt.asked
        XCTAssertEqual(asked, [])
    }

    func testTerminalConnectPromptsForMissingPasswordAndSavesIt() async throws {
        let keychain = KeychainStore(backend: InMemoryKeychainBackend())
        let prompt = ScriptedSecretPrompt(["typed"])
        let lookup = await secrets(keychain: keychain, prompt: prompt, intent: .interactive).secret(for: try hop(passwordServer))
        guard case .ready(.password("typed")) = lookup else { return XCTFail("\(lookup)") }
        let saved = try await keychain.password(forServer: "s1").value
        XCTAssertEqual(saved, "typed")
    }

    // F5 (#755, C11①): the page's "Save on this device" switch decides; it was dropped and everything was saved.
    func testATypedPasswordIsNotSavedWhenSaveOnThisDeviceIsOff() async throws {
        let keychain = KeychainStore(backend: InMemoryKeychainBackend())
        let prompt = ScriptedSecretPrompt(["typed"], save: false)
        let secrets = secrets(keychain: keychain, prompt: prompt, intent: .interactive)
        let lookup = await secrets.secret(for: try hop(passwordServer))
        guard case .ready(.password("typed")) = lookup else { return XCTFail("\(lookup)") }
        let saved = try await keychain.password(forServer: "s1").value
        XCTAssertNil(saved, "switch off: nothing is written to the keychain")
        // The same connect still uses what was typed (retry rounds), without asking again.
        let again = await secrets.secret(for: try hop(passwordServer))
        guard case .ready(.password("typed")) = again else { return XCTFail("\(again)") }
        let asked = await prompt.asked
        XCTAssertEqual(asked, [.password])
    }

    func testATypedPassphraseIsNotSavedWhenSaveOnThisDeviceIsOff() async throws {
        let keychain = KeychainStore(backend: InMemoryKeychainBackend())
        try await keychain.write(pem, to: KeychainKeys.privateKey("k1"))
        let keys = [StoredSshKey(id: "k1", name: "lab", createdAt: Date(timeIntervalSince1970: 0), passphrase: true)]
        let prompt = ScriptedSecretPrompt(["phrase"], save: false)
        let lookup = await secrets(keychain: keychain, prompt: prompt, intent: .interactive, keys: keys)
            .secret(for: try hop(keyServer))
        guard case .ready(.privateKey(_, "phrase")) = lookup else { return XCTFail("\(lookup)") }
        let saved = try await keychain.password(forServer: "s2").value
        XCTAssertNil(saved)
    }

    func testAsksOnceAndConnects() async throws {
        let keychain = KeychainStore(backend: InMemoryKeychainBackend())
        let prompt = ScriptedSecretPrompt(["typed", "again"])
        let secrets = secrets(keychain: keychain, prompt: prompt, intent: .interactive)
        _ = await secrets.secret(for: try hop(passwordServer))
        _ = await secrets.secret(for: try hop(passwordServer))
        let asked = await prompt.asked
        XCTAssertEqual(asked, [.password])
    }

    func testACancelledPromptIsNotAskedAgainUntilTheNextSwitch() async throws {
        let keychain = KeychainStore(backend: InMemoryKeychainBackend())
        let prompt = ScriptedSecretPrompt([nil, "late"])
        let secrets = secrets(keychain: keychain, prompt: prompt, intent: .interactive)
        let first = await secrets.secret(for: try hop(passwordServer))
        let second = await secrets.secret(for: try hop(passwordServer))
        guard case .cancelled = first, case .cancelled = second else { return XCTFail("\(first) \(second)") }
        let asked = await prompt.asked
        XCTAssertEqual(asked, [.password])
    }

    func testASilentConnectNeverPrompts() async throws {
        let keychain = KeychainStore(backend: InMemoryKeychainBackend())
        let prompt = ScriptedSecretPrompt(["typed"])
        let lookup = await secrets(keychain: keychain, prompt: prompt, intent: .silent).secret(for: try hop(passwordServer))
        guard case .needsUser = lookup else { return XCTFail("\(lookup)") }
        let asked = await prompt.asked
        XCTAssertEqual(asked, [])
    }

    func testAStoredKeyWithoutPassphraseIsReady() async throws {
        let keychain = KeychainStore(backend: InMemoryKeychainBackend())
        try await keychain.write(pem, to: KeychainKeys.privateKey("k1"))
        let keys = [StoredSshKey(id: "k1", name: "lab", createdAt: Date(timeIntervalSince1970: 0), passphrase: false)]
        let lookup = await secrets(keychain: keychain, prompt: ScriptedSecretPrompt([]), intent: .interactive, keys: keys)
            .secret(for: try hop(keyServer))
        guard case let .ready(.privateKey(text, passphrase)) = lookup else { return XCTFail("\(lookup)") }
        XCTAssertEqual(text, pem)
        XCTAssertNil(passphrase)
    }

    func testTerminalConnectPromptsForEncryptedSSHKeyPassphrase() async throws {
        let keychain = KeychainStore(backend: InMemoryKeychainBackend())
        try await keychain.write(pem, to: KeychainKeys.privateKey("k1"))
        let keys = [StoredSshKey(id: "k1", name: "lab", createdAt: Date(timeIntervalSince1970: 0), passphrase: true)]
        let prompt = ScriptedSecretPrompt(["phrase"])
        let lookup = await secrets(keychain: keychain, prompt: prompt, intent: .interactive, keys: keys)
            .secret(for: try hop(keyServer))
        guard case .ready(.privateKey(_, "phrase")) = lookup else { return XCTFail("\(lookup)") }
        let asked = await prompt.asked
        XCTAssertEqual(asked, [.passphrase])
        let saved = try await keychain.password(forServer: "s2").value
        XCTAssertEqual(saved, "phrase")
    }

    func testNeedsProfileSecretPromptsForEncryptedSSHKeysOnly() async throws {
        let keychain = KeychainStore(backend: InMemoryKeychainBackend())
        try await keychain.write(pem, to: KeychainKeys.privateKey("k1"))
        let plain = [StoredSshKey(id: "k1", name: "lab", createdAt: Date(timeIntervalSince1970: 0), passphrase: false)]
        let prompt = ScriptedSecretPrompt(["phrase"])
        _ = await secrets(keychain: keychain, prompt: prompt, intent: .interactive, keys: plain).secret(for: try hop(keyServer))
        let asked = await prompt.asked
        XCTAssertEqual(asked, [])
    }

    func testAMissingKeyIsALocalFailure() async throws {
        let keychain = KeychainStore(backend: InMemoryKeychainBackend())
        let lookup = await secrets(keychain: keychain, prompt: ScriptedSecretPrompt([]), intent: .interactive)
            .secret(for: try hop(keyServer))
        // #735: still a local key_unavailable, now naming the producer and the reason.
        guard case let .unusable(.keyUnavailable, detail) = lookup else { return XCTFail("\(lookup)") }
        XCTAssertEqual(detail, CredentialFailureDetail(source: "imported_key", reason: "absent", prompted: false))
    }
}

final class StoredHopSecretsFromStoreTests: XCTestCase {
    func testKeysAndOwnersAreReadFromTheStoreOnFirstUse() async throws {
        let server = ServerProfile(id: "s2", name: "Lab", host: "lab.example", port: 22, username: "me", authMethod: .sshKey, identityKeyId: "k1")
        let defaults = DefaultsStore(backend: InMemoryDefaultsBackend())
        let receipt = await defaults.migrationRead().receipt
        try await defaults.write([server], to: DefaultsKeys.serverProfiles, receipt: receipt)
        try await defaults.write([StoredSshKey(id: "k1", name: "lab", passphrase: true)], to: DefaultsKeys.sshKeys, receipt: receipt)
        let keychain = KeychainStore(backend: InMemoryKeychainBackend())
        try await keychain.write("pem", to: KeychainKeys.privateKey("k1"))
        try await keychain.write("phrase", to: KeychainKeys.serverPassword("s2"))
        let secrets = StoredHopSecrets(keychain: keychain, defaults: defaults, prompt: ScriptedSecretPrompt([]), intent: .silent)
        let lookup = await secrets.secret(for: try ConnectionPlan(profile: server).target)
        guard case .ready(.privateKey("pem", "phrase")) = lookup else { return XCTFail("\(lookup)") }
    }

    func testConnectTerminalSessionPreservesSavedSecretAfterAuthenticationFailure() async throws {
        let server = ServerProfile(id: "s3", name: "Box", host: "box.example", port: 22, username: "me")
        let defaults = DefaultsStore(backend: InMemoryDefaultsBackend())
        let keychain = KeychainStore(backend: InMemoryKeychainBackend())
        try await keychain.write("saved", to: KeychainKeys.serverPassword("s3"))
        let hop = try ConnectionPlan(profile: server).target
        for _ in 0..<2 {
            let secrets = StoredHopSecrets(keychain: keychain, defaults: defaults, prompt: ScriptedSecretPrompt([]), intent: .interactive)
            guard case .ready(.password("saved")) = await secrets.secret(for: hop) else { return XCTFail("saved password lost") }
        }
        let kept = try await keychain.password(forServer: "s3").value
        XCTAssertEqual(kept, "saved")
    }

    func testJumpAuthenticationFailurePreservesDestinationCredentials() async throws {
        var server = ServerProfile(id: "s4", name: "Inner", host: "inner.example", port: 22, username: "me")
        server.jumpChain = [SshJumpHost(id: "j1", name: "Bastion", host: "bastion.example", port: 22, username: "me")]
        let defaults = DefaultsStore(backend: InMemoryDefaultsBackend())
        let receipt = await defaults.migrationRead().receipt
        try await defaults.write([server], to: DefaultsKeys.serverProfiles, receipt: receipt)
        let keychain = KeychainStore(backend: InMemoryKeychainBackend())
        try await keychain.write("target-pw", to: KeychainKeys.serverPassword("s4"))
        let plan = try ConnectionPlan(profile: server)
        let first = StoredHopSecrets(keychain: keychain, defaults: defaults, prompt: ScriptedSecretPrompt([nil]), intent: .interactive)
        _ = await first.secret(for: plan.jumps[0])
        let second = StoredHopSecrets(keychain: keychain, defaults: defaults, prompt: ScriptedSecretPrompt([]), intent: .silent)
        guard case .ready(.password("target-pw")) = await second.secret(for: plan.target) else {
            return XCTFail("the destination's password must survive a jump failure")
        }
    }
}
