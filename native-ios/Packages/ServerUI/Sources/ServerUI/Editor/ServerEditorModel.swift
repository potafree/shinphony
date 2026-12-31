import Foundation
import ShinKit
import ShinL10n
import ShinModels

public struct JumpHostDraft: Equatable, Sendable {
    public var jump: SshJumpHost
    public var password: String

    public init(jump: SshJumpHost, password: String = "") {
        self.jump = jump
        self.password = password
    }

    public var builtJump: SshJumpHost {
        jump.copying(allowSecretFallback: .some(false)).normalized()
    }
}

public struct ServerEditorSave: Equatable, Sendable {
    public var profile: ServerProfile
    public var password: String?
    public var jumpPasswords: [String: String]
    public var targetChanged: Bool
    public var invalidatesTargetCaches: Bool

    public init(profile: ServerProfile, password: String?, jumpPasswords: [String: String], targetChanged: Bool, invalidatesTargetCaches: Bool) {
        self.profile = profile
        self.password = password
        self.jumpPasswords = jumpPasswords
        self.targetChanged = targetChanged
        self.invalidatesTargetCaches = invalidatesTargetCaches
    }
}

public struct ServerEditorDraft: Equatable, Sendable {
    public var original: ServerProfile?
    public var storedKeyIDs: [String]
    public var name: String
    public var host: String
    public var portText: String
    public var username: String
    public var authMethod: AuthMethod
    public var identityFile: String
    public var identityKeyId: String?
    public var workspacePath: String
    public var tmuxPrefix: String
    public var tmuxControlCommand: String
    public var colorTag: ServerColorTag
    public var jumpDrafts: [JumpHostDraft]
    public var lastHopMode: LastHopMode
    public var lastHopTouched: Bool
    public var password: String
    public var savedPassword: String

    public init(original: ServerProfile?, storedKeyIDs: [String], defaultUsername: String) {
        self.original = original
        self.storedKeyIDs = storedKeyIDs
        name = original?.name ?? ""
        host = original?.host ?? ""
        portText = "\(original?.port ?? 22)"
        username = original?.username ?? defaultUsername
        authMethod = original?.authMethod ?? .password
        identityFile = original?.identityFile ?? ""
        identityKeyId = original.flatMap { storedKeyIDs.contains($0.identityKeyId ?? "") ? $0.identityKeyId : nil }
        workspacePath = original?.workspacePath ?? ""
        tmuxPrefix = original?.tmuxPrefix ?? ""
        tmuxControlCommand = original?.tmuxControlCommand ?? ""
        colorTag = original?.colorTag ?? .automatic
        jumpDrafts = (original?.jumpChain ?? []).map { JumpHostDraft(jump: $0.copying(allowSecretFallback: .some(false))) }
        lastHopMode = original?.lastHopMode ?? .proxyJump
        lastHopTouched = original != nil
        password = ""
        savedPassword = ""
    }

    public var isNew: Bool { original == nil }

    public var serverPort: Int? {
        Int(portText.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    public var portErrorText: String? {
        let value = portText.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { return nil }
        guard let parsed = serverPort, parsed >= 1, parsed <= 65535 else {
            return L10n.Server.portRange
        }
        return nil
    }

    public var hasIdentity: Bool {
        !identityFile.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || storedKeyIDs.contains(identityKeyId ?? "")
    }

    public var remoteSshLastHop: Bool {
        !jumpDrafts.isEmpty && lastHopMode == .remoteSsh
    }

    public var canSave: Bool {
        guard let port = serverPort, port >= 1, port <= 65535 else { return false }
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        guard !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        if !remoteSshLastHop && username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return false }
        if remoteSshLastHop { return true }
        return authMethod != .sshKey || hasIdentity
    }

    public var storedKeyErrorText: String? {
        if remoteSshLastHop || authMethod != .sshKey || hasIdentity { return nil }
        return L10n.Server.chooseOrImportKey
    }

    public var targetChanged: Bool {
        guard let original else { return true }
        let before = original.normalized()
        return before.host != host.trimmingCharacters(in: .whitespacesAndNewlines)
            || before.port != serverPort
            || before.username != username.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public mutating func applyDefaultLastHopMode() {
        if lastHopTouched { return }
        let targetHasOwnCredential = (authMethod == .password && !password.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) || hasIdentity
        lastHopMode = !jumpDrafts.isEmpty && !targetHasOwnCredential ? .remoteSsh : .proxyJump
    }

    public mutating func addJumpDraft(_ draft: JumpHostDraft) {
        jumpDrafts.append(draft)
        applyDefaultLastHopMode()
    }

    /// An edited jump host takes the place of the one it was opened from (#755).
    public mutating func replaceJumpDraft(at index: Int, with draft: JumpHostDraft) {
        guard jumpDrafts.indices.contains(index) else { return }
        jumpDrafts[index] = draft
        applyDefaultLastHopMode()
    }

    public mutating func removeJumpDraft(at index: Int) {
        jumpDrafts.remove(at: index)
        applyDefaultLastHopMode()
    }

    public func jumpServerCandidates(from servers: [ServerProfile]) -> [ServerProfile] {
        let currentID = original?.id
        let linkedIDs = Set(jumpDrafts.compactMap(\.jump.linkedServerId))
        return servers.filter { $0.id != currentID && !linkedIDs.contains($0.id) }
    }

    public mutating func appendJumpHosts(from server: ServerProfile) {
        for jump in server.jumpChain {
            jumpDrafts.append(JumpHostDraft(jump: jump.copying(allowSecretFallback: .some(false)).normalized()))
        }
        jumpDrafts.append(JumpHostDraft(jump: SshJumpHost.from(serverProfile: server).copying(allowSecretFallback: .some(false)).normalized()))
        applyDefaultLastHopMode()
    }

    public func saveOutcome() -> ServerEditorSave? {
        guard canSave, let port = serverPort else { return nil }
        let hadProtected = original?.protectedPasswordRef != nil || original?.passwordRemoved == true
        let changed = targetChanged
        var profile = ServerProfile(
            id: original?.id,
            name: name,
            host: host,
            port: port,
            username: username,
            authMethod: authMethod,
            identityFile: identityFile,
            identityKeyId: identityKeyId,
            protectedPasswordRef: original?.protectedPasswordRef,
            protectedPasswordBinding: original?.protectedPasswordBinding,
            passwordRemoved: original?.passwordRemoved ?? false,
            workspacePath: workspacePath,
            jumpChain: jumpDrafts.map(\.builtJump),
            lastHopMode: jumpDrafts.isEmpty ? .proxyJump : lastHopMode,
            tmuxPrefix: tmuxPrefix,
            tmuxControlCommand: tmuxControlCommand,
            colorTag: colorTag
        )
        profile.unknownFields = original?.unknownFields ?? [:]
        if hadProtected, changed {
            profile.protectedPasswordRef = nil
            profile.protectedPasswordBinding = nil
            profile.passwordRemoved = true
        }
        let normalized = profile.normalized()
        var jumpPasswords: [String: String] = [:]
        for draft in jumpDrafts where !draft.password.isEmpty {
            jumpPasswords[draft.builtJump.id] = draft.password
        }
        return ServerEditorSave(
            profile: normalized,
            password: remoteSshLastHop ? "" : (password.isEmpty ? savedPassword : password),
            jumpPasswords: jumpPasswords,
            targetChanged: changed,
            invalidatesTargetCaches: original != nil && changed
        )
    }
}

public struct ComputerDeletionResult: Equatable, Sendable {
    public var servers: [ServerProfile]
    public var selectedServerId: String?
    public var workspace: TerminalWorkspaceLayout
    public var removedServerID: String

    public init(servers: [ServerProfile], selectedServerId: String?, workspace: TerminalWorkspaceLayout, removedServerID: String) {
        self.servers = servers
        self.selectedServerId = selectedServerId
        self.workspace = workspace
        self.removedServerID = removedServerID
    }
}

public enum ComputerDeletion {
    public static func cleaned(removing id: String, servers: [ServerProfile], selectedServerId: String?, workspace: TerminalWorkspaceLayout) -> ComputerDeletionResult {
        let remaining = servers.filter { $0.id != id }.map { server -> ServerProfile in
            let chain = server.jumpChain.filter { $0.linkedServerId != id && $0.credentialSourceId != id }
            if chain.count == server.jumpChain.count { return server }
            return server.copying(jumpChain: chain).normalized()
        }
        let selected: String?
        if let selectedServerId, selectedServerId != id, remaining.contains(where: { $0.id == selectedServerId }) {
            selected = selectedServerId
        } else {
            selected = remaining.first?.id
        }
        let tabs = workspace.tabs.filter { $0.serverId != id }
        let active: String?
        if let activeID = workspace.activeSessionId, tabs.contains(where: { $0.id == activeID }) {
            active = activeID
        } else {
            active = tabs.first?.id
        }
        return ComputerDeletionResult(
            servers: remaining,
            selectedServerId: selected,
            workspace: TerminalWorkspaceLayout(tabs: tabs, activeSessionId: active, unknownFields: workspace.unknownFields),
            removedServerID: id
        )
    }
}

public struct DeleteComputerConfirmation: Equatable, Sendable {
    public var title: String
    public var message: String
    public var showsRevokeEntryPoint: Bool
    public var revokeButtonTitle: String

    /// `revokesOnDelete`: deleting asks the computer to remove the device key itself, so no separate revoke step
    /// is offered (#755).
    public init(
        server: ServerProfile,
        hasDeviceKey: Tri,
        notificationsConfigured: Bool,
        revokesOnDelete: Bool = false,
        deviceName: String? = nil
    ) {
        let device = deviceName ?? ServerDeviceCopy.currentDeviceName
        title = L10n.Server.deleteComputerQuestion(server.name)
        var text = notificationsConfigured
            ? L10n.Server.deleteComputerBodyNotify(server.name, device)
            : L10n.Server.deleteComputerBody(server.name, device)
        if hasDeviceKey != .no {
            text += revokesOnDelete
                ? L10n.Server.deleteComputerDeviceKeyAsk
                : L10n.Server.deleteComputerDeviceKeyRevoke
        }
        message = text
        showsRevokeEntryPoint = hasDeviceKey != .no
        revokeButtonTitle = L10n.Server.revokeDeviceKey
    }
}
