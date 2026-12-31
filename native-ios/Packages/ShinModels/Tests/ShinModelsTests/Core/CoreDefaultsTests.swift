import Foundation
import XCTest
@testable import ShinModels

final class CoreDefaultsTests: XCTestCase {
    func testServerProfileMissingPortDefaultsTo22() throws {
        let profile = try decodeModel(ServerProfile.self, #"{"id":"s","name":"n","host":"h","username":"u"}"#)
        XCTAssertEqual(profile.port, 22)
    }

    func testServerProfileMissingAuthMethodDefaultsToPassword() throws {
        let profile = try decodeModel(ServerProfile.self, #"{"id":"s","name":"n","host":"h","port":22,"username":"u"}"#)
        XCTAssertEqual(profile.authMethod, .password)
    }

    func testServerProfileMissingLastHopModeDefaultsToProxyJump() throws {
        let profile = try decodeModel(ServerProfile.self, #"{"id":"s","name":"n","host":"h","port":22,"username":"u"}"#)
        XCTAssertEqual(profile.lastHopMode, .proxyJump)
    }

    func testServerProfileMissingColorTagDefaultsToAutomatic() throws {
        let profile = try decodeModel(ServerProfile.self, #"{"id":"s","name":"n","host":"h","port":22,"username":"u"}"#)
        XCTAssertEqual(profile.colorTag, .automatic)
    }

    func testServerProfileMissingJumpChainDefaultsToEmpty() throws {
        let profile = try decodeModel(ServerProfile.self, #"{"id":"s","name":"n","host":"h","port":22,"username":"u"}"#)
        XCTAssertTrue(profile.jumpChain.isEmpty)
    }

    func testServerProfileMissingPasswordRemovedDefaultsToFalse() throws {
        let profile = try decodeModel(ServerProfile.self, #"{"id":"s","name":"n","host":"h","port":22,"username":"u"}"#)
        XCTAssertFalse(profile.passwordRemoved)
    }

    func testServerProfileMissingIdentityFallsBackToLegacyKey() throws {
        let profile = try decodeModel(ServerProfile.self, #"{"id":"s","name":"n","host":"h","port":22,"username":"u","identityKeyID":"legacy-1"}"#)
        XCTAssertEqual(profile.identityKeyId, "legacy-1")
    }

    func testServerProfileStringPortIsParsed() throws {
        let profile = try decodeModel(ServerProfile.self, #"{"id":"s","name":"n","host":"h","port":"2200","username":"u"}"#)
        XCTAssertEqual(profile.port, 2200)
    }

    func testServerProfileInvalidPortFallsBackTo22() throws {
        let profile = try decodeModel(ServerProfile.self, #"{"id":"s","name":"n","host":"h","port":"abc","username":"u"}"#)
        XCTAssertEqual(profile.port, 22)
    }

    func testUnknownAuthMethodDefaultsToPassword() throws {
        let profile = try decodeModel(ServerProfile.self, #"{"id":"s","name":"n","host":"h","port":22,"username":"u","authMethod":"carrier-pigeon"}"#)
        XCTAssertEqual(profile.authMethod, .password)
    }

    func testUnknownColorTagDefaultsToAutomatic() throws {
        let profile = try decodeModel(ServerProfile.self, #"{"id":"s","name":"n","host":"h","port":22,"username":"u","colorTag":"plaid"}"#)
        XCTAssertEqual(profile.colorTag, .automatic)
    }

    func testJumpHostMissingPortDefaultsTo22() throws {
        let jump = try decodeModel(SshJumpHost.self, #"{"id":"j","host":"h"}"#)
        XCTAssertEqual(jump.port, 22)
    }

    func testJumpHostMissingInheritIdentityDefaultsToTrue() throws {
        let jump = try decodeModel(SshJumpHost.self, #"{"id":"j","host":"h","port":22}"#)
        XCTAssertTrue(jump.inheritIdentity)
    }

    func testJumpHostMissingAllowSecretFallbackDefaultsToTrue() throws {
        let jump = try decodeModel(SshJumpHost.self, #"{"id":"j","host":"h","port":22}"#)
        XCTAssertTrue(jump.allowSecretFallback)
    }

    func testJumpHostExplicitFalseInheritIdentityStaysFalse() throws {
        let jump = try decodeModel(SshJumpHost.self, #"{"id":"j","host":"h","port":22,"inheritIdentity":false}"#)
        XCTAssertFalse(jump.inheritIdentity)
    }

    func testJumpHostMissingIdGeneratesNonEmptyId() throws {
        let jump = try decodeModel(SshJumpHost.self, #"{"host":"h","port":22}"#)
        XCTAssertFalse(jump.id.isEmpty)
    }

    func testMoshSettingsMissingRangeDefaults() throws {
        let mosh = try decodeModel(MoshSettings.self, #"{"udpHost":null}"#)
        XCTAssertEqual(mosh.portRangeStart, 60000)
        XCTAssertEqual(mosh.portRangeEnd, 60010)
    }

    func testStoredSshKeyMissingPassphraseDefaultsToNil() throws {
        let key = try decodeModel(StoredSshKey.self, #"{"id":"k","name":"n","createdAt":"2024-01-02T03:04:05.000Z","comment":null}"#)
        XCTAssertNil(key.passphrase)
    }

    func testStoredSshKeyNumericCreatedAtSecondsSince2001() throws {
        let key = try decodeModel(StoredSshKey.self, #"{"id":"k","name":"n","createdAt":725000000.5,"comment":null}"#)
        XCTAssertEqual(key.createdAt.timeIntervalSince1970, 978307200 + 725000000.5, accuracy: 0.001)
    }

    func testRemoteTargetMissingHcSessionDefaultsToDefault() throws {
        let target = try decodeModel(RemoteSessionTarget.self, #"{"manager":"tmux","name":"main"}"#)
        XCTAssertEqual(target.hcSession, "default")
        XCTAssertFalse(target.hcWindows)
    }

    func testRemoteTargetUnknownManagerFailsToDecode() {
        XCTAssertThrowsError(try decodeModel(RemoteSessionTarget.self, #"{"manager":"emacs","name":"x"}"#))
    }

    func testWorkspaceTabMissingShowOnHomeDefaultsToTrue() throws {
        let tab = try decodeModel(TerminalWorkspaceTabState.self, #"{"id":"t","serverId":"s","title":"T"}"#)
        XCTAssertTrue(tab.showOnHome)
        XCTAssertEqual(tab.lastMode, 0)
        XCTAssertFalse(tab.isPlaceholder)
    }

    func testWorkspaceTabLastOpenedAtFallsBackToLastActiveAt() throws {
        let tab = try decodeModel(TerminalWorkspaceTabState.self, #"{"id":"t","serverId":"s","title":"T","lastActiveAt":"2026-05-28T00:00:00.000Z"}"#)
        XCTAssertEqual(tab.lastOpenedAt?.timeIntervalSince1970 ?? -1, 1779926400, accuracy: 0.001)
    }

    func testWorkspaceTabLastModeIsClamped() throws {
        let tab = try decodeModel(TerminalWorkspaceTabState.self, #"{"id":"t","serverId":"s","title":"T","lastMode":99}"#)
        XCTAssertEqual(tab.lastMode, 4)
    }

    func testWorkspaceLayoutDropsInvalidTabs() throws {
        let layout = try decodeModel(TerminalWorkspaceLayout.self, #"{"tabs":[{"id":"","serverId":"s","title":"T"},{"id":"t","serverId":"s","title":"T"},7],"activeSessionId":"t"}"#)
        XCTAssertEqual(layout.tabs.count, 1)
        XCTAssertEqual(layout.tabs.first?.id, "t")
    }

    func testAppColorModeNamesResolveWithSystemFallback() {
        XCTAssertEqual(AppColorMode.byName("dark"), .dark)
        XCTAssertEqual(AppColorMode.byName("plaid"), .system)
        XCTAssertEqual(AppColorMode.byName(nil), .system)
    }
}
