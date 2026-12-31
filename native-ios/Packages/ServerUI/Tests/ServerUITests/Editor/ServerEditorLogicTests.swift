import Foundation
import ShinKit
import ShinKitTesting
import ShinModels
import ServerUI
import XCTest

final class ServerEditorLogicTests: XCTestCase {
    private func exampleProfile() -> ServerProfile {
        ServerProfile(
            id: "srv-example",
            name: "Example",
            host: "192.0.2.10",
            port: 22,
            username: "alex",
            authMethod: .password,
            protectedPasswordRef: "ref-example",
            protectedPasswordBinding: "bind-example",
            workspacePath: "~/work",
            colorTag: .blue
        )
    }

    func testDraftCopiesExistingProfileFields() {
        let profile = exampleProfile()
        let draft = ServerEditorDraft(original: profile, storedKeyIDs: ["key-1"], defaultUsername: "alex")
        XCTAssertEqual(draft.name, "Example")
        XCTAssertEqual(draft.host, "192.0.2.10")
        XCTAssertEqual(draft.portText, "22")
        XCTAssertEqual(draft.username, "alex")
        XCTAssertEqual(draft.workspacePath, "~/work")
        XCTAssertEqual(draft.colorTag, .blue)
        XCTAssertFalse(draft.targetChanged)
        XCTAssertTrue(draft.canSave)
    }

    func testNewDraftUsesDefaultsAndNeedsHost() {
        var draft = ServerEditorDraft(original: nil, storedKeyIDs: [], defaultUsername: "alex")
        XCTAssertEqual(draft.username, "alex")
        XCTAssertEqual(draft.portText, "22")
        XCTAssertEqual(draft.authMethod, .password)
        XCTAssertFalse(draft.canSave)
        draft.name = "New box"
        draft.host = "192.0.2.20"
        XCTAssertTrue(draft.canSave)
        draft.portText = "70000"
        XCTAssertFalse(draft.canSave)
        XCTAssertEqual(draft.portErrorText, "Use a port from 1 to 65535")
    }

    func testHostChangeInvalidatesTargetCaches() {
        var draft = ServerEditorDraft(original: exampleProfile(), storedKeyIDs: [], defaultUsername: "alex")
        draft.host = "192.0.2.99"
        let save = draft.saveOutcome()
        XCTAssertEqual(save?.profile.host, "192.0.2.99")
        XCTAssertTrue(save?.targetChanged ?? false)
        XCTAssertTrue(save?.invalidatesTargetCaches ?? false)
        XCTAssertNil(save?.profile.protectedPasswordRef)
        XCTAssertNil(save?.profile.protectedPasswordBinding)
        XCTAssertTrue(save?.profile.passwordRemoved ?? false)
    }

    func testPortOrUsernameChangeInvalidatesButNameChangeDoesNot() {
        var byPort = ServerEditorDraft(original: exampleProfile(), storedKeyIDs: [], defaultUsername: "alex")
        byPort.portText = "2222"
        XCTAssertTrue(byPort.saveOutcome()?.invalidatesTargetCaches ?? false)
        var byUser = ServerEditorDraft(original: exampleProfile(), storedKeyIDs: [], defaultUsername: "alex")
        byUser.username = "sam"
        XCTAssertTrue(byUser.saveOutcome()?.invalidatesTargetCaches ?? false)
        var byName = ServerEditorDraft(original: exampleProfile(), storedKeyIDs: [], defaultUsername: "alex")
        byName.name = "Renamed"
        XCTAssertFalse(byName.saveOutcome()?.targetChanged ?? true)
        XCTAssertFalse(byName.saveOutcome()?.invalidatesTargetCaches ?? true)
        XCTAssertEqual(byName.saveOutcome()?.profile.protectedPasswordRef, "ref-example")
    }

    func testSSHKeyAuthNeedsIdentityUnlessRemoteSSH() {
        var draft = ServerEditorDraft(original: nil, storedKeyIDs: ["key-1"], defaultUsername: "alex")
        draft.name = "Key box"
        draft.host = "192.0.2.30"
        draft.authMethod = .sshKey
        XCTAssertFalse(draft.canSave)
        XCTAssertEqual(draft.storedKeyErrorText, "Choose or import a key before saving.")
        XCTAssertNil(draft.saveOutcome())
        draft.identityKeyId = "key-1"
        XCTAssertTrue(draft.canSave)
        XCTAssertEqual(draft.saveOutcome()?.profile.identityKeyId, "key-1")
    }

    func testNewProfileWithJumpAndNoCredentialDefaultsToJumpSSH() {
        var draft = ServerEditorDraft(original: nil, storedKeyIDs: [], defaultUsername: "alex")
        draft.name = "Behind jump"
        draft.host = "192.0.2.40"
        draft.addJumpDraft(JumpHostDraft(jump: SshJumpHost(name: "Gate", host: "192.0.2.1", username: "alex")))
        XCTAssertEqual(draft.lastHopMode, .remoteSsh)
        XCTAssertEqual(draft.saveOutcome()?.password, "")
        draft.password = "target-secret"
        draft.applyDefaultLastHopMode()
        XCTAssertEqual(draft.lastHopMode, .proxyJump)
    }

    func testJumpPasswordIsSeparateAndNeverFallsBackToTargetSecret() {
        var draft = ServerEditorDraft(original: nil, storedKeyIDs: [], defaultUsername: "alex")
        draft.name = "Via gate"
        draft.host = "192.0.2.50"
        draft.password = "target-secret"
        let jump = SshJumpHost(id: "jump-1", name: "Gate", host: "192.0.2.1", port: 22, username: "alex", allowSecretFallback: true)
        draft.addJumpDraft(JumpHostDraft(jump: jump, password: "jump-secret"))
        let save = draft.saveOutcome()
        XCTAssertEqual(save?.jumpPasswords["jump-1"], "jump-secret")
        XCTAssertEqual(save?.password, "target-secret")
        XCTAssertEqual(save?.profile.jumpChain.first?.allowSecretFallback, false)
        XCTAssertEqual(save?.profile.jumpChain.first?.id, "jump-1")
    }

    func testSavedJumpServerCandidatesExcludeSelfAndLinked() {
        let other = ServerProfile(id: "srv-other", name: "Other", host: "192.0.2.60", port: 22, username: "alex")
        let linked = ServerProfile(id: "srv-linked", name: "Linked", host: "192.0.2.61", port: 22, username: "alex")
        var draft = ServerEditorDraft(original: exampleProfile(), storedKeyIDs: [], defaultUsername: "alex")
        draft.addJumpDraft(JumpHostDraft(jump: SshJumpHost(host: "192.0.2.61", linkedServerId: "srv-linked")))
        let candidates = draft.jumpServerCandidates(from: [exampleProfile(), other, linked])
        XCTAssertEqual(candidates.map(\.id), ["srv-other"])
        draft.appendJumpHosts(from: other)
        XCTAssertEqual(draft.jumpDrafts.count, 2)
        XCTAssertEqual(draft.jumpDrafts.last?.jump.linkedServerId, "srv-other")
        XCTAssertEqual(draft.jumpDrafts.last?.jump.allowSecretFallback, false)
    }

    func testUntouchedPasswordKeepsSavedSecretAndEditedPasswordReplacesIt() {
        var draft = ServerEditorDraft(original: exampleProfile(), storedKeyIDs: [], defaultUsername: "alex")
        draft.savedPassword = "saved-secret"
        XCTAssertEqual(draft.saveOutcome()?.password, "saved-secret")
        draft.password = "new-secret"
        XCTAssertEqual(draft.saveOutcome()?.password, "new-secret")
        let fresh = ServerEditorDraft(original: nil, storedKeyIDs: [], defaultUsername: "alex")
        XCTAssertEqual(fresh.savedPassword, "")
    }

    func testSaveNormalizesBlankOptionalFields() {
        var draft = ServerEditorDraft(original: exampleProfile(), storedKeyIDs: [], defaultUsername: "alex")
        draft.workspacePath = "  "
        draft.tmuxPrefix = " ctrl+a "
        let profile = draft.saveOutcome()?.profile
        XCTAssertNil(profile?.workspacePath)
        XCTAssertEqual(profile?.tmuxPrefix, "ctrl+a")
        XCTAssertEqual(profile?.id, "srv-example")
    }
}

final class ComputerDeletionLogicTests: XCTestCase {
    private func servers() -> [ServerProfile] {
        [
            ServerProfile(id: "srv-a", name: "Alpha", host: "192.0.2.10", port: 22, username: "alex"),
            ServerProfile(
                id: "srv-b", name: "Beta", host: "192.0.2.11", port: 22, username: "alex",
                jumpChain: [SshJumpHost(host: "192.0.2.10", linkedServerId: "srv-a", allowSecretFallback: false)]
            ),
        ]
    }

    func testDeleteClearsServerSelectionAndJumpReferences() {
        let workspace = TerminalWorkspaceLayout(tabs: [
            TerminalWorkspaceTabState(id: "tab-a", serverId: "srv-a", title: "Alpha"),
            TerminalWorkspaceTabState(id: "tab-b", serverId: "srv-b", title: "Beta"),
        ], activeSessionId: "tab-b")
        let result = ComputerDeletion.cleaned(
            removing: "srv-a", servers: servers(), selectedServerId: "srv-a", workspace: workspace)
        XCTAssertEqual(result.servers.map(\.id), ["srv-b"])
        XCTAssertEqual(result.servers.first?.jumpChain.count, 0)
        XCTAssertEqual(result.selectedServerId, "srv-b")
        XCTAssertEqual(result.removedServerID, "srv-a")
    }

    func testDeleteClearsWorkspaceTabsAndActiveSession() {
        let workspace = TerminalWorkspaceLayout(tabs: [
            TerminalWorkspaceTabState(id: "tab-a", serverId: "srv-a", title: "Alpha"),
            TerminalWorkspaceTabState(id: "tab-b", serverId: "srv-b", title: "Beta"),
        ], activeSessionId: "tab-a")
        let result = ComputerDeletion.cleaned(
            removing: "srv-a", servers: servers(), selectedServerId: "srv-b", workspace: workspace)
        XCTAssertEqual(result.workspace.tabs.map(\.id), ["tab-b"])
        XCTAssertEqual(result.workspace.activeSessionId, "tab-b")
        XCTAssertEqual(result.selectedServerId, "srv-b")
        let only = ComputerDeletion.cleaned(
            removing: "srv-a", servers: [servers()[0]], selectedServerId: "srv-a",
            workspace: TerminalWorkspaceLayout(
                tabs: [TerminalWorkspaceTabState(id: "tab-a", serverId: "srv-a", title: "Alpha")],
                activeSessionId: "tab-a"))
        XCTAssertNil(only.selectedServerId)
        XCTAssertNil(only.workspace.activeSessionId)
        XCTAssertTrue(only.workspace.tabs.isEmpty)
    }

    func testDeleteConfirmationSaysWhatIsDeletedAndShowsRevokeEntry() {
        let server = servers()[0]
        let withKey = DeleteComputerConfirmation(server: server, hasDeviceKey: .yes, notificationsConfigured: true)
        XCTAssertEqual(withKey.title, "Delete Alpha?")
        XCTAssertTrue(withKey.message.contains("Alpha"))
        XCTAssertTrue(withKey.message.contains("stops its notifications"))
        XCTAssertTrue(withKey.showsRevokeEntryPoint)
        let unknown = DeleteComputerConfirmation(server: server, hasDeviceKey: .unknown, notificationsConfigured: false)
        XCTAssertTrue(unknown.showsRevokeEntryPoint)
        XCTAssertFalse(unknown.message.contains("notifications"))
        let none = DeleteComputerConfirmation(server: server, hasDeviceKey: .no, notificationsConfigured: false)
        XCTAssertFalse(none.showsRevokeEntryPoint)
        XCTAssertTrue(none.message.contains("Removes Alpha from this iPhone"))
        let ipad = DeleteComputerConfirmation(server: server, hasDeviceKey: .no, notificationsConfigured: false, deviceName: "iPad")
        XCTAssertTrue(ipad.message.contains("Removes Alpha from this iPad"))
    }

    func testRevocationEntryFakeRecordsRevoke() async {
        let entry = CountingRevocationEntry(hasDeviceKey: ["srv-a": .yes], outcome: .revoked)
        let outcome = await entry.revoke(serverID: "srv-a")
        let recorded = await entry.revokedServerIDs
        XCTAssertEqual(outcome, .revoked)
        XCTAssertEqual(recorded, ["srv-a"])
    }
}
