import CryptoKit
import Foundation
import ShinAuth
import ShinAuthTesting
import ShinModels
import XCTest
@testable import ShinPairing

struct FakeFailure: Error, CustomStringConvertible {
    let description: String
    init(_ text: String) { description = text }
}

actor MemoryRoutes: CredentialRouteStore {
    var values: [ServerProfile] = []
    var failReadback = false
    private var readFailure = false

    init(_ values: [ServerProfile] = []) { self.values = values }

    func set(_ next: [ServerProfile]) { values = next }
    func failNextReadback() { failReadback = true }

    func load() throws -> [ServerProfile] {
        if readFailure {
            readFailure = false
            throw FakeFailure("crashed after save")
        }
        return values
    }

    func save(_ routes: [ServerProfile]) {
        values = routes
        if failReadback {
            failReadback = false
            readFailure = true
        }
    }
}

actor MemoryPasswords: OrdinaryPasswordStore {
    var values: [String: String] = [:]
    var erased: [String] = []
    var failSlotRead = false
    var failSlotDelete = false

    init(_ values: [String: String] = [:]) { self.values = values }

    func set(_ owner: String, _ value: String) { values[owner] = value }
    func setFailures(read: Bool? = nil, delete: Bool? = nil) {
        if let read { failSlotRead = read }
        if let delete { failSlotDelete = delete }
    }

    func password(owner: String) throws -> String {
        if owner.hasPrefix("ssh-device-route:"), failSlotRead {
            failSlotRead = false
            throw FakeFailure("secure read failure")
        }
        return values[owner] ?? ""
    }

    func save(_ password: String, owner: String) { values[owner] = password }

    func delete(owner: String) throws {
        if failSlotDelete, owner.hasPrefix("ssh-device-route:") { throw FakeFailure("secure delete failure") }
        erased.append(owner)
        values.removeValue(forKey: owner)
    }
}

actor MemoryPasswordJournal: PasswordJournalStore {
    var records: [String: PasswordJournalRecord] = [:]
    func load() -> [String: PasswordJournalRecord] { records }
    func save(_ id: String, _ record: PasswordJournalRecord?) { records[id] = record }
}

actor MemoryMigrationJournal: DeviceKeyMigrationJournal {
    var values: [String: [String: JSONValue]] = [:]
    var failWrites = false
    /// The next write whose `revocationPhase` is this value fails once, like an interrupted durable checkpoint.
    var failAtRevocationPhase: String?
    /// Every successful write, in order.
    private(set) var history: [(routeID: String, record: [String: JSONValue])] = []

    func setFailWrites(_ value: Bool) { failWrites = value }
    func setFailAt(_ phase: String?) { failAtRevocationPhase = phase }
    func set(_ routeID: String, _ record: [String: JSONValue]) { values[routeID] = record }
    func read(_ routeID: String) -> [String: JSONValue]? { values[routeID] }

    func write(_ routeID: String, _ record: [String: JSONValue]) throws {
        if failWrites { throw FakeFailure("disk full") }
        if let failAt = failAtRevocationPhase, record["revocationPhase"] == .string(failAt) {
            failAtRevocationPhase = nil
            throw FakeFailure("interrupted durable checkpoint")
        }
        values[routeID] = record
        history.append((routeID, record))
    }
}

/// The slot list; `fail` and `hold()` stand in for a recovery read that fails or has not finished.
actor MemorySlots: RouteSlotStore {
    var values: [String: [String]] = [:]
    var fail = false
    private var held: [CheckedContinuation<Void, Never>] = []
    private var holding = false
    private(set) var loads = 0

    func setFail(_ value: Bool) { fail = value }
    func hold() { holding = true }
    func release() {
        holding = false
        held.forEach { $0.resume() }
        held.removeAll()
    }

    func load() async throws -> [String: [String]] {
        loads += 1
        if holding { await withCheckedContinuation { held.append($0) } }
        if fail { throw FakeFailure("recovery read failed") }
        return values
    }

    func save(_ parentID: String, _ slots: [String]) { values[parentID] = slots }
}

actor MemoryMetadata: DeviceKeyMetadataStore {
    var values: [StoredSshKey] = []
    var failSave = false
    func setFailSave(_ value: Bool) { failSave = value }
    func set(_ keys: [StoredSshKey]) { values = keys }
    func load() -> [StoredSshKey] { values }
    func save(_ keys: [StoredSshKey]) throws {
        if failSave {
            failSave = false
            throw FakeFailure("metadata storage unavailable")
        }
        values = keys
    }
}

/// Device keys with a stable public key per id, scripted create outcomes and a sign switch. Records the Face ID
/// choice of every create.
actor ScriptedDeviceKeys: DeviceKeyStore {
    private var keys: [DeviceKeyID: (line: String, biometry: Bool)] = [:]
    var createOutcome: AuthOutcome<String>?
    var failSigning = false
    var failDelete = false
    private(set) var deleted: [DeviceKeyID] = []
    private(set) var created: [(id: DeviceKeyID, biometry: Bool)] = []
    private(set) var signs: [DeviceKeyID] = []

    func setCreateOutcome(_ outcome: AuthOutcome<String>?) { createOutcome = outcome }
    func setFailSigning(_ value: Bool) { failSigning = value }
    func setFailDelete(_ value: Bool) { failDelete = value }
    func exists(_ id: DeviceKeyID) -> Bool { keys[id] != nil }
    func opensWithoutBiometry(_ id: DeviceKeyID) -> Bool { keys[id].map { !$0.biometry } ?? false }

    static func line(_ id: DeviceKeyID) -> String {
        "ecdsa-sha2-nistp256 " + Data(SHA256.hash(data: Data(id.rawValue.utf8))).base64EncodedString()
    }

    func publicKey(_ id: DeviceKeyID) -> AuthOutcome<String> {
        keys[id].map { .success($0.line) } ?? .failed(AuthFailure(.missing, reason: "public_record_missing"))
    }

    func create(_ id: DeviceKeyID, biometry: Bool) -> AuthOutcome<String> {
        created.append((id, biometry))
        if let createOutcome { return createOutcome }
        let entry = keys[id] ?? (Self.line(id), biometry)
        keys[id] = entry
        return .success(entry.line)
    }

    func sign(_ id: DeviceKeyID, data: Data) -> AuthOutcome<DeviceKeySignature> {
        if failSigning { return .cancelled(reason: "user_cancelled") }
        guard keys[id] != nil else { return .failed(AuthFailure(.missing, reason: "key_missing")) }
        signs.append(id)
        return .success(DeviceKeySignature(raw: Data(repeating: 1, count: 64), unlock: .withoutBiometry))
    }

    func signingKey(_ id: DeviceKeyID) -> AuthOutcome<DeviceSigningKey> {
        .failed(AuthFailure(.unavailable, reason: "not_used_here"))
    }

    func delete(_ id: DeviceKeyID) -> AuthOutcome<Bool> {
        if failDelete {
            failDelete = false
            return .failed(AuthFailure(.unavailable, reason: "hardware_key_delete_failed"))
        }
        deleted.append(id)
        return .success(keys.removeValue(forKey: id) != nil)
    }
    func hasOpenWindow() -> Bool { false }
    func configure(_ window: UnlockWindow) {}
    func lockNow() {}
}

/// A computer's Hook behind `HookCommandRunner`, with an in-memory SSH directory that counts every write. `keys list`
/// and `keys preview` read; `keys install` writes the journal and the keys file (M26).
actor FakeHookHost: HookCommandRunner {
    enum Platform {
        case posix
        case windowsAdministrator
    }

    let platform: Platform
    private(set) var files: [String: String] = [:]
    private(set) var writes: [String] = []
    private(set) var reads: [String] = []
    private(set) var commands: [(argv: [String], input: String?)] = []
    var failInstall = false
    var failRevoke = false
    var revokeState = "revoked"
    var listUnsupported = false
    private(set) var revoked: [String] = []

    init(_ platform: Platform = .posix) {
        self.platform = platform
        let path = platform == .posix ? "/home/alice/.ssh/authorized_keys" : #"C:\ProgramData\ssh\administrators_authorized_keys"#
        files = [path: "ssh-ed25519 AAAAexisting alice@example\n"]
    }

    nonisolated var keysFile: String {
        switch platform {
        case .posix: "/home/alice/.ssh/authorized_keys"
        case .windowsAdministrator: #"C:\ProgramData\ssh\administrators_authorized_keys"#
        }
    }

    nonisolated var journalFile: String {
        switch platform {
        case .posix: "/home/alice/.ssh/.shinphony-keys.json"
        case .windowsAdministrator: #"C:\ProgramData\ssh\.shinphony-keys.json"#
        }
    }

    func setFailInstall(_ value: Bool) { failInstall = value }
    func setListUnsupported(_ value: Bool) { listUnsupported = value }
    func setFailRevoke(_ value: Bool) { failRevoke = value }
    func setRevokeState(_ value: String) { revokeState = value }
    private(set) var installed: [String] = []

    private func read(_ path: String) -> String? {
        reads.append(path)
        return files[path]
    }

    private func write(_ path: String, _ text: String) {
        writes.append(path)
        files[path] = text
    }


    func run(_ command: [String], input: String?) throws -> HookCommandResult {
        commands.append((command, input))
        switch command {
        case ["keys", "list"]:
            if listUnsupported { return HookCommandResult(exitCode: 2, stdout: "", stderr: "usage") }
            _ = read(journalFile)
            return HookCommandResult(exitCode: 0, stdout: #"{"keys":[],"schema":1}"# + "\n", stderr: "")
        case ["keys", "preview"]:
            guard let object = input.flatMap(PairJSON.parse)?.objectValue, case let .string(id)? = object["id"],
                  case let .string(key)? = object["publicKey"]
            else { return HookCommandResult(exitCode: 1, stdout: "", stderr: "keys_invalid_input") }
            _ = read(keysFile)
            _ = read(journalFile)
            let reply: JSONValue = .object(["schema": .int(1), "id": .string(id), "fingerprint": .string("SHA256:fixture"),
                                            "addition": .string(key + " shinphony:" + id)])
            return HookCommandResult(exitCode: 0, stdout: PairJSON.encode(reply), stderr: "")
        case ["keys", "install"]:
            if failInstall { return HookCommandResult(exitCode: 1, stdout: "", stderr: "keys_install_interrupted") }
            guard let object = input.flatMap(PairJSON.parse)?.objectValue, case let .string(id)? = object["id"],
                  case let .string(key)? = object["publicKey"]
            else { return HookCommandResult(exitCode: 1, stdout: "", stderr: "keys_invalid_input") }
            write(journalFile, #"{"schema":1}"#)
            let existing = read(keysFile) ?? ""
            let line = key + " shinphony:" + id
            if !existing.contains(line) { write(keysFile, existing + line + "\n") }
            installed.append(id)
            let reply: JSONValue = .object(["schema": .int(1), "id": .string(id), "state": .string("installed"),
                                            "fingerprint": .string("SHA256:fixture")])
            return HookCommandResult(exitCode: 0, stdout: PairJSON.encode(reply), stderr: "")
        case ["keys", "revoke"]:
            if failRevoke {
                failRevoke = false
                return HookCommandResult(exitCode: 1, stdout: "", stderr: "keys_revoke_interrupted")
            }
            guard let object = input.flatMap(PairJSON.parse)?.objectValue, case let .string(id)? = object["id"],
                  object["publicKey"] == nil
            else { return HookCommandResult(exitCode: 1, stdout: "", stderr: "keys_invalid_input") }
            let existing = read(keysFile) ?? ""
            let kept = existing.split(separator: "\n").filter { !$0.hasSuffix(" shinphony:" + id) }
            write(keysFile, kept.map { $0 + "\n" }.joined())
            revoked.append(id)
            let reply: JSONValue = .object(["schema": .int(1), "id": .string(id), "state": .string(revokeState)])
            return HookCommandResult(exitCode: 0, stdout: PairJSON.encode(reply), stderr: "")
        default:
            return HookCommandResult(exitCode: 2, stdout: "", stderr: "usage")
        }
    }
}

struct FakeConnection: DeviceKeyRouteConnection {
    let hook: any HookCommandRunner
    func close() async {}
}

/// The SSH side as the Dart fixture models it: hop secrets come from the ordinary store by owner (or the target secret
/// when the hop still allows the fallback); a hop with a device key signs outside the target scope; the target signs
/// inside it unless `upstreamOnly`.
actor FakeKeyNetwork: DeviceKeyRouteNetwork {
    struct Attempt {
        let profile: ServerProfile
        let secret: String?
        let jumps: [String]
    }

    let passwords: MemoryPasswords
    let keys: ObservedDeviceKeyStore
    let hook: FakeHookHost
    private(set) var attempts: [Attempt] = []
    var upstreamOnly = false
    var rejectVerification = false
    var offline = false
    private(set) var connects = 0
    var duringVerify: (@Sendable () async -> Void)?
    var gate: DeviceKeySetup?

    init(passwords: MemoryPasswords, keys: ObservedDeviceKeyStore, hook: FakeHookHost) {
        self.passwords = passwords
        self.keys = keys
        self.hook = hook
    }

    func set(upstreamOnly: Bool? = nil, rejectVerification: Bool? = nil) {
        if let upstreamOnly { self.upstreamOnly = upstreamOnly }
        if let rejectVerification { self.rejectVerification = rejectVerification }
    }

    func setDuringVerify(_ body: (@Sendable () async -> Void)?) { duringVerify = body }
    func setGate(_ setup: DeviceKeySetup?) { gate = setup }
    func setOffline(_ value: Bool) { offline = value }

    func trustedHostKeys(for route: ServerProfile) -> [String] { ["SHA256:" + String(repeating: "A", count: 43)] }

    func connect(_ route: ServerProfile, secret: String?, oneTimeJumpPasswords: [String: String]) async throws
        -> any DeviceKeyRouteConnection {
        if let gate { try await gate.checkCredentialUse() }
        connects += 1
        if offline { throw URLError(.notConnectedToInternet) }
        var resolved: [String] = []
        for hop in route.jumpChain {
            let saved: String
            if let typed = oneTimeJumpPasswords[hop.id] {
                saved = typed
            } else {
                saved = try await passwords.password(owner: hop.credentialOwner)
            }
            resolved.append(saved.isEmpty ? (hop.allowSecretFallback ? secret ?? "" : "") : saved)
            let method = hop.authMethod ?? route.authMethod
            if method == .sshKey, let text = hop.effectiveIdentityKeyId(destination: route), let id = DeviceKeyID(text) {
                guard await keys.sign(id, data: Data([1])).value != nil else { throw FakeFailure("jump sign failed") }
            }
        }
        attempts.append(Attempt(profile: route, secret: secret, jumps: resolved))
        if route.authMethod == .sshKey, let text = route.identityKeyId, let id = DeviceKeyID(text) {
            await duringVerify?()
            if rejectVerification { throw FakeFailure("host identity mismatch") }
            if !upstreamOnly {
                let keys = keys
                let signed = await TargetSigning.targetAuthentication { await keys.sign(id, data: Data([2])).value != nil }
                guard signed else { throw FakeFailure("target sign failed") }
            }
        }
        return FakeConnection(hook: hook)
    }
}

let jumpKeyOld = "se-p256:12345678-1234-1234-1234-123456789abc"

let jumpParent = ServerProfile(
    id: "parent", name: "Target", host: "target.invalid", port: 22, username: "target-user",
    jumpChain: [
        SshJumpHost(id: "one", name: "Jump one", host: "one.invalid"),
        SshJumpHost(id: "two", name: "Jump two", host: "two.invalid"),
    ]
)

/// One wired `DeviceKeySetup` over the fakes above, as the Dart jump fixture sets up its controller.
struct KeySetupHarness {
    let routes: MemoryRoutes
    let passwords = MemoryPasswords(["parent": "target-secret"])
    let protected = FakeProtectedPasswordStore()
    let passwordJournal = MemoryPasswordJournal()
    let migration = MemoryMigrationJournal()
    let slots: MemorySlots
    let scripted = ScriptedDeviceKeys()
    let keys: ObservedDeviceKeyStore
    let hook: FakeHookHost
    let network: FakeKeyNetwork
    let metadata = MemoryMetadata()
    let preparer = FakeHookPreparer()
    let setup: DeviceKeySetup

    init(servers: [ServerProfile] = [jumpParent], slots: MemorySlots = MemorySlots(),
         hook: FakeHookHost = FakeHookHost(), supported: Bool = true) async {
        routes = MemoryRoutes(servers)
        self.slots = slots
        self.hook = hook
        keys = ObservedDeviceKeyStore(scripted)
        network = FakeKeyNetwork(passwords: passwords, keys: keys, hook: hook)
        setup = DeviceKeySetup(routes: routes, ordinary: passwords, protected: protected,
                               passwordJournal: passwordJournal, migrationJournal: migration, slots: slots,
                               deviceKeys: keys, network: network, metadata: metadata, supported: { supported },
                               hooks: preparer)
        await setup.replaceServers(servers)
    }

    /// A new `DeviceKeySetup` over the same stores, as after an app restart; it loads the saved connections.
    func restarted() async -> DeviceKeySetup {
        let next = DeviceKeySetup(routes: routes, ordinary: passwords, protected: protected,
                                  passwordJournal: passwordJournal, migrationJournal: migration, slots: slots,
                                  deviceKeys: keys, network: network, metadata: metadata, supported: { true },
                                  hooks: preparer)
        await next.load()
        return next
    }

    func use(_ servers: [ServerProfile]) async {
        await routes.set(servers)
        await setup.replaceServers(servers)
    }

    var server: ServerProfile {
        get async { await setup.servers.first! }
    }

    /// Enrols the target (`jumpID == nil`) or one hop, consenting and removing the saved password, as the Dart
    /// fixture's `enroll`.
    func enroll(jumpID: String? = nil, biometry: Bool = true) async throws {
        try await setup.setUp(await server, secret: jumpID == nil ? "target-secret" : "hop-secret", jumpID: jumpID,
                              biometry: biometry, consent: { _, _ in .install(.remove) })
    }
}

func XCTAssertThrowsAsync(_ body: () async throws -> Void, _ message: String = "",
                          file: StaticString = #filePath, line: UInt = #line,
                          _ check: (any Error) -> Void = { _ in }) async {
    do {
        try await body()
        XCTFail("expected an error " + message, file: file, line: line)
    } catch {
        check(error)
    }
}

