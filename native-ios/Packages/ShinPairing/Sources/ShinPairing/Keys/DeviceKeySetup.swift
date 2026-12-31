import Foundation
import ShinAuth
import ShinModels
import os

/// The network side of device key setup. Implemented over `ShinConnect`: hop secrets come from the ordinary store by
/// `credentialOwner` (or `secret` when the hop still allows the fallback), and the final target's sign-in runs inside
/// `TargetSigning.targetAuthentication` with an `ObservedDeviceKeyStore` as the signer source.
public protocol DeviceKeyRouteNetwork: Sendable {
    func connect(_ route: ServerProfile, secret: String?, oneTimeJumpPasswords: [String: String]) async throws
        -> any DeviceKeyRouteConnection
    /// The pinned host keys of the route's target, for a protected password's binding.
    func trustedHostKeys(for route: ServerProfile) async throws -> [String]
}

/// A connection to the selected node; the Hook is run through it.
public protocol DeviceKeyRouteConnection: Sendable {
    var hook: any HookCommandRunner { get }
    func close() async
}

/// The device key list shown in Settings (`StoredSshKey`, public metadata only).
public protocol DeviceKeyMetadataStore: Sendable {
    func load() async throws -> [StoredSshKey]
    func save(_ keys: [StoredSshKey]) async throws
}

/// Secrets typed into a prompt for one hop. Kept in memory only, bound to the hop's address, user and login, and never
/// served to another hop or written to storage.
public actor PromptedSecrets {
    private var values: [String: String] = [:]

    public init() {}

    static func binding(_ route: ServerProfile) -> String {
        PairJSON.encode(.array([
            .string(route.id), .string(route.host), .int(route.port), .string(route.username),
            .string(route.authMethod.rawValue), route.identityKeyId.map(JSONValue.string) ?? .null,
            route.identityFile.map(JSONValue.string) ?? .null,
        ]))
    }

    public func remember(_ route: ServerProfile, _ secret: String) { values[Self.binding(route)] = secret }
    public func secret(for route: ServerProfile) -> String? { values[Self.binding(route)] }
    public func removeAll() { values.removeAll() }

    func forget(owner: String) {
        values = values.filter { key, _ in
            !(PairJSON.parse(key).flatMap { if case let .array(items) = $0 { return items.first } else { return nil } } == .string(owner))
        }
    }
}

/// Moves one node of a saved connection (the target or a jump host) from its password to a device key: freeze the
/// route, connect with the password, preview, consent, install through the Hook, prove the new key signed the target's
/// login, save and read back, and only then remove or protect the saved password (M22, M26, M41, M85).
public actor DeviceKeySetup {
    public enum Recovery: Equatable, Sendable {
        case idle
        case running
        case failed
        case ready
    }

    let routes: any CredentialRouteStore
    let ordinary: any OrdinaryPasswordStore
    private let protected: any ProtectedPasswordStore
    private let transactions: ProtectedPasswordTransactions
    let migration: DeviceKeyMigration
    let revocation: DeviceKeyRevocation
    private let slots: any RouteSlotStore
    let deviceKeys: ObservedDeviceKeyStore
    let network: any DeviceKeyRouteNetwork
    let metadata: any DeviceKeyMetadataStore
    let hooks: (any VerifiedHookPreparer)?
    private let supported: @Sendable () async -> Bool
    public nonisolated let prompted = PromptedSecrets()

    public internal(set) var servers: [ServerProfile] = []
    public private(set) var recovery: Recovery = .idle
    public private(set) var lastError: String?
    var running = false

    public init(routes: any CredentialRouteStore, ordinary: any OrdinaryPasswordStore,
                protected: any ProtectedPasswordStore, passwordJournal: any PasswordJournalStore,
                migrationJournal: any DeviceKeyMigrationJournal, slots: any RouteSlotStore,
                deviceKeys: ObservedDeviceKeyStore, network: any DeviceKeyRouteNetwork,
                metadata: any DeviceKeyMetadataStore, supported: @escaping @Sendable () async -> Bool,
                hooks: (any VerifiedHookPreparer)? = nil) {
        self.routes = routes
        self.ordinary = ordinary
        self.protected = protected
        transactions = ProtectedPasswordTransactions(journal: passwordJournal, passwords: protected)
        migration = DeviceKeyMigration(journal: migrationJournal)
        revocation = DeviceKeyRevocation(journal: migrationJournal)
        self.slots = slots
        self.deviceKeys = deviceKeys
        self.network = network
        self.metadata = metadata
        self.hooks = hooks
        self.supported = supported
    }

    /// Startup: loads the saved connections and finishes interrupted jump credential work. A failure is kept in
    /// `lastError` and locks credentials until `recoverRouteCredentials()` succeeds.
    public func load() async {
        recovery = .running
        do {
            servers = try await routes.load()
            try await recoverAll()
            lastError = nil
        } catch {
            lastError = String(describing: error)
        }
    }

    public func replaceServers(_ next: [ServerProfile]) {
        servers = next
    }

    public func recoverRouteCredentials() async throws {
        guard recovery != .running, !running else { throw DeviceKeySetupError.busy }
        try await recoverAll()
        lastError = nil
    }

    /// The gate every use of a saved credential passes (the SSH layer calls it before reading a hop secret).
    public func checkCredentialUse() throws {
        guard recovery != .running, recovery != .failed else { throw DeviceKeySetupError.recoveryPending }
    }

    public func savedPassword(_ owner: String) async throws -> String {
        try checkCredentialUse()
        return try await ordinary.password(owner: owner)
    }

    public func saveProfileSecret(_ owner: String, _ value: String) async throws {
        try checkCredentialUse()
        try await ordinary.save(value, owner: owner)
    }

    /// The secret the target may use without asking.
    public func profileSecret(_ route: ServerProfile) async throws -> String {
        try checkCredentialUse()
        if route.hasProtectedPassword || route.passwordRemoved { return "" }
        if let typed = await prompted.secret(for: route) { return typed }
        return try await ordinary.password(owner: route.id)
    }

    /// The next node of `parent` that needs a typed secret, hops first; nil when every node has one.
    public func secretPrompt(_ parent: ServerProfile) async throws -> ServerProfile? {
        try checkCredentialUse()
        let parentSecret = try await profileSecret(parent)
        for hop in parent.jumpChain {
            let explicit = DeviceKeyRoute.explicitHop(hop, parent: parent)
            let route = ServerProfile(id: hop.id, name: hop.name ?? hop.host, host: hop.host, port: hop.port,
                                      username: explicit.username ?? parent.username,
                                      authMethod: explicit.authMethod ?? parent.authMethod,
                                      identityFile: explicit.identityFile, identityKeyId: explicit.identityKeyId,
                                      protectedPasswordRef: hop.protectedPasswordRef,
                                      protectedPasswordBinding: hop.protectedPasswordBinding,
                                      passwordRemoved: hop.passwordRemoved)
            guard route.authMethod == .password, !route.hasProtectedPassword, !route.passwordRemoved else { continue }
            if !(try await ordinary.password(owner: hop.credentialOwner)).isEmpty { continue }
            if hop.allowSecretFallback, !parentSecret.isEmpty { continue }
            if await prompted.secret(for: route) != nil { continue }
            return route
        }
        if parent.authMethod == .password, !parent.hasProtectedPassword, !parent.passwordRemoved, parentSecret.isEmpty {
            return parent
        }
        return nil
    }

    public func needsSecret(_ parent: ServerProfile) async throws -> Bool {
        try await secretPrompt(parent) != nil
    }

    /// Sets up a device key for the target (`jumpID == nil`) or one jump host of `server`. `secret` is the selected
    /// node's password. `biometry` is the caller's Face ID choice for the new key; there is no default.
    public func setUp(
        _ server: ServerProfile,
        secret: String,
        jumpID: String? = nil,
        jumpSecrets: [String: String] = [:],
        biometry: Bool,
        consent: @escaping @Sendable (PublicDeviceKey, DeviceKeyInstallPreview) async -> DeviceKeyInstallConsent,
        progress: (@Sendable (DeviceKeyMigrationPhase) -> Void)? = nil
    ) async throws {
        guard !running, recovery != .running else { throw DeviceKeySetupError.busy }
        let selected = try DeviceKeyRoute.target(server, jumpID: jumpID)
        guard DeviceKeyRoute.canSetUp(selected) else { throw DeviceKeySetupError.notPasswordRoute }
        let original = DeviceKeyRoute.canonical(server)
        try checkCurrent(server.id, original)
        running = true
        var connection: (any DeviceKeyRouteConnection)?
        defer { running = false }
        do {
            try await run(server, selected: selected, original: original, secret: secret, jumpID: jumpID,
                          jumpSecrets: jumpSecrets, biometry: biometry, consent: consent, progress: progress,
                          connection: &connection)
        } catch {
            await connection?.close()
            try? await recoverAll()
            throw error
        }
        await connection?.close()
        try? await recoverAll()
    }

    private func run(
        _ server: ServerProfile, selected: ServerProfile, original: String, secret: String, jumpID: String?,
        jumpSecrets: [String: String], biometry: Bool,
        consent: @escaping @Sendable (PublicDeviceKey, DeviceKeyInstallPreview) async -> DeviceKeyInstallConsent,
        progress: (@Sendable (DeviceKeyMigrationPhase) -> Void)?, connection: inout (any DeviceKeyRouteConnection)?
    ) async throws {
        let previous = try await migration.journalRead(selected.id)
        try DeviceKeyMigration.validate(previous, target: DeviceKeyRoute.targetText(selected))
        try await recoverAll()
        if selected.authMethod == .sshKey, let keyID = selected.identityKeyId, DeviceKeyID(keyID) != nil,
           previous?["keyId"] != .string(keyID) {
            throw DeviceKeySetupError.noMatchingSetupRecord
        }
        guard await supported() else { throw DeviceKeySetupError.deviceUnsupported }
        let fallback: String = if jumpID == nil {
            secret
        } else if server.hasProtectedPassword || server.passwordRemoved {
            ""
        } else {
            try await ordinary.password(owner: server.id)
        }
        let (frozen, oneTime) = try await freeze(server, fallback: fallback, jumpSecrets: jumpSecrets)
        let target = try DeviceKeyRoute.target(frozen, jumpID: jumpID)
        try checkCurrent(server.id, original)
        let opened = try await network.connect(target, secret: secret, oneTimeJumpPasswords: oneTime)
        connection = opened
        let installer = DeviceKeyInstaller(runner: opened.hook)
        _ = try await installer.precheck()
        try checkCurrent(server.id, original)

        let owner = DeviceKeyRoute.credentialOwner(server, jumpID: jumpID)
        let checkpoint = OSAllocatedUnfairLock(initialState: (
            retained: selected.protectedPassword, transaction: Optional<String>.none, committed: false))
        _ = try await migration.run(
            routeID: target.id,
            target: DeviceKeyRoute.targetText(target),
            route: DeviceKeyRoute.routeText(target),
            create: { id in
                try self.checkCurrent(server.id, original)
                return try await self.create(id, biometry: biometry)
            },
            install: { key in
                try self.checkCurrent(server.id, original)
                var preview = try await installer.preview(key, on: target)
                let old = !selected.hasProtectedPassword && !selected.passwordRemoved
                    ? try await self.ordinary.password(owner: owner) : ""
                let hasSaved = selected.hasProtectedPassword || !old.isEmpty
                preview.savedPasswordChoiceRequired = hasSaved
                guard case let .install(choice) = await consent(key, preview) else {
                    throw DeviceKeySetupError.consentCancelled
                }
                try self.checkCurrent(server.id, original)
                guard let resolved = choice ?? (hasSaved ? nil : .remove) else { throw DeviceKeySetupError.choiceRequired }
                let previousSlot = selected.protectedPassword
                let retained: ProtectedPasswordKey?
                if resolved == .keepProtected {
                    if let previousSlot {
                        guard await self.protected.read(previousSlot).value != nil else {
                            throw PasswordTransactionError.protection(.faceIDCancelled)
                        }
                        try self.checkCurrent(server.id, original)
                        retained = previousSlot
                    } else {
                        retained = try await self.newSlot(target)
                    }
                } else {
                    retained = nil
                }
                let transaction = try await self.transactions.begin(
                    added: previousSlot == nil ? retained : nil, removed: resolved == .remove ? previousSlot : nil,
                    legacyOwner: owner, route: DeviceKeyRoute.journalID(server, jumpID: jumpID))
                checkpoint.withLock {
                    $0.retained = retained
                    $0.transaction = transaction
                }
                if let slot = retained, previousSlot == nil {
                    guard case .success = await self.protected.save(old, for: slot) else {
                        throw PasswordTransactionError.protection(.unlockUnavailable)
                    }
                    try self.checkCurrent(server.id, original)
                }
                try await installer.install(key)
            },
            verify: { key in
                try self.checkCurrent(server.id, original)
                var keyRoute = target
                keyRoute.authMethod = .sshKey
                keyRoute.identityKeyId = key.id.rawValue
                keyRoute.identityFile = nil
                let network = self.network
                let proof = try await self.deviceKeys.prove(key.id) {
                    try await network.connect(keyRoute, secret: nil, oneTimeJumpPasswords: oneTime)
                }
                await proof.value.close()
                try self.checkCurrent(server.id, original)
                guard proof.signed else { throw DeviceKeySetupError.targetNotProven }
            },
            commit: { key in
                try self.checkCurrent(server.id, original)
                var updated = DeviceKeyRoute.replacingTarget(frozen, jumpID: jumpID, method: .sshKey,
                                                             keyID: key.id.rawValue)
                Self.setPasswordSlot(&updated, jumpID: jumpID, checkpoint.withLock { $0.retained })
                try await self.rememberKey(key, name: target.name)
                try self.checkCurrent(server.id, original)
                let next = self.servers.map { $0.id == server.id ? updated : $0 }
                try await self.routes.save(next)
                guard try await self.routes.load() == next else { throw DeviceKeySetupError.saveNotConfirmed }
                try self.checkCurrent(server.id, original)
                self.servers = next
                checkpoint.withLock { $0.committed = true }
            },
            deleteSavedPassword: {
                guard checkpoint.withLock({ $0.committed }) else { throw DeviceKeySetupError.loginNotSaved }
                let durable = try await self.routes.load()
                guard durable == self.servers else { throw DeviceKeySetupError.routeChanged }
                guard let transaction = checkpoint.withLock({ $0.transaction }) else { throw DeviceKeySetupError.choiceRequired }
                try await self.transactions.committed(transaction)
                try await self.recoverPasswords(durable, durable: nil)
                await self.prompted.forget(owner: owner)
            },
            progress: progress
        )
    }

    private func create(_ id: DeviceKeyID, biometry: Bool) async throws -> PublicDeviceKey {
        switch await deviceKeys.create(id, biometry: biometry) {
        case let .success(line): return PublicDeviceKey(id: id, publicKey: line)
        case let .cancelled(reason, _): throw DeviceKeySetupError.deviceKey(stage: "create", outcome: .cancelled, reason: reason)
        case let .interrupted(reason, _):
            throw DeviceKeySetupError.deviceKey(stage: "create", outcome: .interrupted, reason: reason)
        case let .failed(failure):
            throw DeviceKeySetupError.deviceKey(stage: "create", outcome: .failed, reason: failure.reason)
        }
    }

    private func rememberKey(_ key: PublicDeviceKey, name: String) async throws {
        let known = try await metadata.load()
        guard !known.contains(where: { $0.id == key.id.rawValue }) else { return }
        try await metadata.save(known + [StoredSshKey(id: key.id.rawValue, name: "\(name) · This device",
                                                      comment: "Secure Enclave · Device key")])
    }

    private func newSlot(_ target: ServerProfile) async throws -> ProtectedPasswordKey {
        let id = "pw-bio:" + UUID().uuidString.lowercased()
        let binding = try ProtectedPasswordBinding.make(target, owner: id, pins: try await network.trustedHostKeys(for: target))
        guard let key = ProtectedPasswordKey(id: id, binding: binding) else { throw PasswordTransactionError.invalidRecord }
        return key
    }

    private static func setPasswordSlot(_ profile: inout ServerProfile, jumpID: String?, _ slot: ProtectedPasswordKey?) {
        guard let jumpID else {
            profile.protectedPassword = slot
            profile.passwordRemoved = slot == nil
            return
        }
        profile.jumpChain = profile.jumpChain.map { hop in
            guard hop.id == jumpID else { return hop }
            var updated = hop
            updated.protectedPassword = slot
            updated.passwordRemoved = slot == nil
            return updated
        }
    }

    func checkCurrent(_ id: String, _ original: String) throws {
        guard let current = servers.first(where: { $0.id == id }), DeviceKeyRoute.canonical(current) == original else {
            throw DeviceKeySetupError.routeChanged
        }
    }

    /// Every hop gets its inherited settings written out and its own credential owner; an inherited or supplied
    /// password goes to an isolated slot, never into a linked server's slot (M41).
    /// `passwordJumpIDs` (a removal only): these hops sign in with the typed password in `jumpSecrets` for this one
    /// connection instead of their device key; nothing about them is saved.
    func freeze(_ parent: ServerProfile, fallback: String, jumpSecrets: [String: String],
                passwordJumpIDs: Set<String> = []) async throws -> (ServerProfile, [String: String]) {
        try DeviceKeyRoute.validate(parent)
        let vault = RouteSecretVault(parentID: parent.id, passwords: ordinary, store: slots)
        var hops: [SshJumpHost] = []
        var oneTime: [String: String] = [:]
        for original in parent.jumpChain {
            var hop = DeviceKeyRoute.explicitHop(original, parent: parent)
            let supplied = jumpSecrets[hop.id]
            if passwordJumpIDs.contains(hop.id) {
                hop = hop.copying(identityFile: .some(nil), identityKeyId: .some(nil), authMethod: .some(.password))
                if let supplied {
                    oneTime[hop.id] = supplied
                    hops.append(hop.copying(allowSecretFallback: false))
                    continue
                }
            }
            if hop.passwordRemoved || hop.protectedPasswordRef != nil {
                if let supplied { oneTime[hop.id] = supplied }
                hops.append(hop.copying(allowSecretFallback: false))
                continue
            }
            var owner = original.credentialOwner
            let stored = try await ordinary.password(owner: owner)
            let value = supplied ?? (stored.isEmpty ? (original.allowSecretFallback ? fallback : "") : stored)
            let deviceKey = hop.identityKeyId.map { DeviceKeyID($0) != nil } ?? false
            if (hop.authMethod == .password || !deviceKey), !value.isEmpty, supplied != nil || stored.isEmpty {
                owner = try await vault.copy(hop, value)
            }
            hop = hop.copying(credentialSourceId: .some(owner), allowSecretFallback: false)
            hops.append(hop)
        }
        var frozen = parent
        frozen.jumpChain = hops
        return (frozen, oneTime)
    }

    func recoverAll() async throws {
        recovery = .running
        do {
            let durable = try await routes.load()
            try await RouteSecretVault.recover(passwords: ordinary, profiles: servers + durable, store: slots)
            try await recoverPasswords(servers + durable, durable: durable)
            recovery = .ready
        } catch {
            recovery = .failed
            throw error
        }
    }

    private func recoverPasswords(_ profiles: [ServerProfile], durable: [ServerProfile]?) async throws {
        let ordinary = ordinary
        try await transactions.recover(profiles, durable: durable) { owner in
            if !ServerProfile.needsOrdinaryCredential(profiles, owner: owner) {
                try await ordinary.delete(owner: owner)
            }
        }
    }
}

extension DeviceKeyMigration {
    func journalRead(_ routeID: String) async throws -> [String: JSONValue]? {
        try await journal.read(routeID)
    }
}
