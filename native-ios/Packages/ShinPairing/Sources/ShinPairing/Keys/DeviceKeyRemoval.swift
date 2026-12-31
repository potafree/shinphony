import Foundation
import ShinAuth
import ShinModels

/// Removing a device key from one node of a saved connection (the target or a jump host): confirm the password over a
/// fresh connection, have the verified Hook remove the public key, put every connection that used the key back on
/// password login, then delete the phone's key and its list entry. `DeviceKeyRevocation` journals each stage.
extension DeviceKeySetup {
    /// The computer confirmed the removal and only local cleanup is left (no password or SSH needed).
    public func hasPendingCleanup(_ server: ServerProfile, jumpID: String? = nil) async throws -> Bool {
        let selected = try DeviceKeyRoute.target(server, jumpID: jumpID)
        let record = try await migration.journalRead(selected.id)
        return record?["target"] == .string(DeviceKeyRoute.targetText(selected))
            && DeviceKeyRevocation.needsLocalCleanup(record)
    }

    /// Removes the device key of `server` (or of its hop `jumpID`). `password` signs in to the selected node for the
    /// remote step; it is not used when only local cleanup is left. `passwordJumpIDs` hops use the password in
    /// `jumpSecrets` for this connection instead of their own device key.
    public func revoke(
        _ server: ServerProfile,
        password: String,
        jumpID: String? = nil,
        jumpSecrets: [String: String] = [:],
        passwordJumpIDs: Set<String> = []
    ) async throws {
        guard !running, recovery != .running else { throw DeviceKeySetupError.busy }
        try checkCredentialUse()
        let selected = try DeviceKeyRoute.target(server, jumpID: jumpID)
        let original = DeviceKeyRoute.canonical(server)
        try checkCurrent(server.id, original)
        running = true
        defer { running = false }
        var connection: (any DeviceKeyRouteConnection)?
        do {
            try await remove(server, selected: selected, original: original, password: password, jumpID: jumpID,
                             jumpSecrets: jumpSecrets, passwordJumpIDs: passwordJumpIDs, connection: &connection)
        } catch {
            await connection?.close()
            try? await recoverAll()
            throw error
        }
        await connection?.close()
        try? await recoverAll()
    }

    /// App start (U10): finishes every removal whose computer already confirmed, without SSH. A removal still
    /// waiting for the computer is reported as `needsPassword` and left for the person to retry.
    public func resumePendingRevocations() async throws -> RevocationResumeReport {
        var report = RevocationResumeReport()
        for id in servers.map(\.id) {
            guard let first = servers.first(where: { $0.id == id }) else { continue }
            for jumpID in [nil] + first.jumpChain.map { Optional($0.id) } {
                guard let server = servers.first(where: { $0.id == id }),
                      let selected = try? DeviceKeyRoute.target(server, jumpID: jumpID) else { continue }
                let record: [String: JSONValue]?
                do {
                    record = try await migration.journalRead(selected.id)
                } catch {
                    report.failed.append(selected.id)
                    continue
                }
                guard record?["target"] == .string(DeviceKeyRoute.targetText(selected)) else { continue }
                if DeviceKeyRevocation.needsLocalCleanup(record) {
                    do {
                        try await revoke(server, password: "", jumpID: jumpID)
                        report.completed.append(selected.id)
                    } catch {
                        report.failed.append(selected.id)
                    }
                } else if DeviceKeyRevocation.inProgress(record) {
                    report.needsPassword.append(selected.id)
                }
            }
        }
        return report
    }

    private func remove(
        _ server: ServerProfile, selected: ServerProfile, original: String, password: String, jumpID: String?,
        jumpSecrets: [String: String], passwordJumpIDs: Set<String>,
        connection: inout (any DeviceKeyRouteConnection)?
    ) async throws {
        try await recoverAll()
        let record = try await migration.journalRead(selected.id)
        let target = DeviceKeyRoute.targetText(selected)
        let matches = record?["target"] == .string(target)
        let cleanupOnly = matches && DeviceKeyRevocation.needsLocalCleanup(record)
        var installedKey = false
        if case .string? = record?["publicKey"], record?["phase"] != .string("revoked") { installedKey = true }
        let pending = matches && (installedKey || cleanupOnly)
        var keyText = selected.identityKeyId.flatMap { DeviceKeyID($0) == nil ? nil : $0 }
        if keyText == nil, pending, case let .string(recorded)? = record?["keyId"] { keyText = recorded }
        guard let keyText, let keyID = DeviceKeyID(keyText) else { throw DeviceKeySetupError.noMatchingSetupRecord }
        if let record, record["target"] != .string(target) || record["keyId"] != .string(keyID.rawValue) {
            throw DeviceKeySetupError.changedDuringRemoval
        }

        let hook: VerifiedHook?
        if !cleanupOnly {
            guard let hooks else { throw DeviceKeySetupError.hookNotVerified }
            let fallback = server.jumpChain.isEmpty || server.hasProtectedPassword || server.passwordRemoved
                ? "" : try await ordinary.password(owner: server.id)
            let (frozen, oneTime) = try await freeze(server, fallback: fallback, jumpSecrets: jumpSecrets,
                                                     passwordJumpIDs: passwordJumpIDs)
            var passwordRoute = try DeviceKeyRoute.target(frozen, jumpID: jumpID)
            passwordRoute.authMethod = .password
            passwordRoute.identityKeyId = nil
            passwordRoute.identityFile = nil
            try checkCurrent(server.id, original)
            let opened = try await network.connect(passwordRoute, secret: password, oneTimeJumpPasswords: oneTime)
            connection = opened
            var receipt: String?
            if case let .string(verified)? = record?["verifiedHelperHash"] { receipt = verified }
            if receipt == nil, case let .string(legacy)? = record?["helperHash"],
               await hooks.knowsVerifiedHelperHash(legacy) {
                receipt = legacy
            }
            hook = try await hooks.prepare(opened, previouslyVerifiedHash: receipt)
            try checkCurrent(server.id, original)
        } else {
            hook = nil
        }

        try await revocation.run(
            routeID: selected.id,
            target: target,
            keyID: keyID,
            verifiedHelperHash: hook?.helperHash,
            revokeRemote: {
                try checkCurrent(server.id, original)
                guard let hook else { throw DeviceKeySetupError.hookNotVerified }
                try await DeviceKeyInstaller(runner: hook.runner).revoke(keyID)
            },
            savePasswordProfiles: {
                try checkCurrent(server.id, original)
                try await self.restorePasswordLogins(selected, keyID)
            },
            stillReferenced: { self.references(keyID) },
            deleteLocalKey: { try await self.deleteDeviceKey(keyID) },
            removeMetadata: { try await self.forgetKey(keyID) }
        )
    }

    /// Every connection that signs in to the selected node with `keyID` goes back to password login; other nodes and
    /// other keys are left as they are.
    private func restorePasswordLogins(_ selected: ServerProfile, _ keyID: DeviceKeyID) async throws {
        let snapshot = servers
        func matches(_ host: String, _ port: Int, _ user: String, _ key: String?) -> Bool {
            host == selected.host && port == selected.port && user == selected.username && key == keyID.rawValue
        }
        var next: [ServerProfile] = []
        for profile in snapshot {
            let root = matches(profile.host, profile.port, profile.username, profile.identityKeyId)
            let hop = profile.jumpChain.contains {
                matches($0.host, $0.port, $0.username ?? profile.username, $0.effectiveIdentityKeyId(destination: profile))
            }
            guard root || hop else {
                next.append(profile)
                continue
            }
            let fallback = profile.jumpChain.isEmpty || profile.hasProtectedPassword || profile.passwordRemoved
                ? "" : try await ordinary.password(owner: profile.id)
            var (restored, _) = try await freeze(profile, fallback: fallback, jumpSecrets: [:])
            restored.jumpChain = restored.jumpChain.map { hop in
                guard matches(hop.host, hop.port, hop.username ?? restored.username, hop.identityKeyId) else { return hop }
                return hop.copying(identityFile: .some(nil), identityKeyId: .some(nil), authMethod: .some(.password),
                                   inheritIdentity: false, allowSecretFallback: false)
            }
            if root {
                restored.authMethod = .password
                restored.identityKeyId = nil
                restored.identityFile = nil
            }
            next.append(restored)
        }
        guard servers == snapshot else { throw DeviceKeySetupError.routeChanged }
        try await routes.save(next)
        guard try await routes.load() == next else { throw DeviceKeySetupError.saveNotConfirmed }
        servers = next
    }

    private func references(_ keyID: DeviceKeyID) -> Bool {
        servers.contains { server in
            server.identityKeyId == keyID.rawValue
                || server.jumpChain.contains { $0.effectiveIdentityKeyId(destination: server) == keyID.rawValue }
        }
    }

    /// Deleting a key that is already gone counts as done, so a retry after a lost checkpoint is safe.
    private func deleteDeviceKey(_ keyID: DeviceKeyID) async throws {
        switch await deviceKeys.delete(keyID) {
        case .success: return
        case let .cancelled(reason, _):
            throw DeviceKeySetupError.deviceKey(stage: "delete", outcome: .cancelled, reason: reason)
        case let .interrupted(reason, _):
            throw DeviceKeySetupError.deviceKey(stage: "delete", outcome: .interrupted, reason: reason)
        case let .failed(failure):
            throw DeviceKeySetupError.deviceKey(stage: "delete", outcome: .failed, reason: failure.reason)
        }
    }

    private func forgetKey(_ keyID: DeviceKeyID) async throws {
        let remaining = try await metadata.load().filter { $0.id != keyID.rawValue }
        try await metadata.save(remaining)
        guard !(try await metadata.load()).contains(where: { $0.id == keyID.rawValue }) else {
            throw DeviceKeySetupError.cleanupPending
        }
    }
}
