import Foundation
import XCTest
@testable import ShinModels

final class CoreBehaviourTests: XCTestCase {
    func testSerializesSSHKeyMetadataWithCreationTime() throws {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let created = formatter.date(from: "2024-01-02T03:04:05.000Z")!
        let key = StoredSshKey(id: "key-1", name: "Deploy", createdAt: created, comment: "prod", passphrase: nil)
        let object = try XCTUnwrap(encodedValue(key).objectValue)
        XCTAssertEqual(object["id"], .string("key-1"))
        XCTAssertEqual(object["name"], .string("Deploy"))
        XCTAssertEqual(object["createdAt"], .string("2024-01-02T03:04:05.000Z"))
        XCTAssertEqual(object["comment"], .string("prod"))
        XCTAssertEqual(try decodeModel(StoredSshKey.self, #"{"id":"key-1","name":"Deploy","createdAt":"2024-01-02T03:04:05.000Z","comment":"prod"}"#), key)
    }

    func testStoredSshKeyHardwareBackedPrefix() {
        XCTAssertTrue(StoredSshKey(id: "se-p256:abc", name: "k").hardwareBacked)
        XCTAssertFalse(StoredSshKey(id: "key-1", name: "k").hardwareBacked)
    }

    func testNormalizesMoshSettingsAndJumpHosts() {
        let profile = ServerProfile(
            id: "s1", name: " box ", host: " 192.0.2.2 ", port: 22, username: " deploy ",
            jumpChain: [
                SshJumpHost(host: " jump ", port: 70000, username: " ops "),
                SshJumpHost(host: "   "),
            ],
            moshSettings: MoshSettings(udpHost: " 192.0.2.10 ", portRangeStart: 70000, portRangeEnd: 60000),
            tmuxControlCommand: " ssh -T demo-host "
        ).normalized()
        XCTAssertEqual(profile.name, "box")
        XCTAssertEqual(profile.host, "192.0.2.2")
        XCTAssertEqual(profile.username, "deploy")
        XCTAssertEqual(profile.tmuxControlCommand, "ssh -T demo-host")
        XCTAssertEqual(profile.jumpChain.count, 1)
        XCTAssertEqual(profile.jumpChain[0].displayAddress, "ops@jump:65535")
        XCTAssertEqual(profile.moshSettings?.udpHost, "192.0.2.10")
        XCTAssertEqual(profile.moshSettings?.displayPortRange, "60000-65535")
    }

    func testSerializesNestedTmuxControlCommandOnServerProfiles() throws {
        let profile = ServerProfile(id: "server-1", name: "Home", host: "devbox.local", port: 22, username: "u", tmuxPrefix: "ctrl+a", tmuxControlCommand: "ssh -T demo-host")
        let decoded = try decodeModel(ServerProfile.self, dataString(try encodedValue(profile)))
        XCTAssertEqual(decoded.tmuxControlCommand, "ssh -T demo-host")
        XCTAssertEqual(decoded.tmuxPrefix, "ctrl+a")
    }

    func testSerializesServerColorTagsAndDefaultsOldProfilesToAutomatic() throws {
        let profile = ServerProfile(id: "server-color", name: "Production", host: "prod.example", port: 22, username: "deploy", colorTag: .purple)
        XCTAssertEqual(try decodeModel(ServerProfile.self, dataString(try encodedValue(profile))).colorTag, .purple)
        XCTAssertEqual(try decodeModel(ServerProfile.self, #"{"id":"legacy","name":"Legacy","host":"legacy.example","port":22,"username":"deploy"}"#).colorTag, .automatic)
        XCTAssertEqual(profile.copying(colorTag: .green).colorTag, .green)
    }

    func testSerializesTerminalWorkspaceOrderActiveTabAndPinState() throws {
        let layout = TerminalWorkspaceLayout(
            tabs: [
                TerminalWorkspaceTabState(id: "tab-1", serverId: "server-1", title: "Logs"),
                TerminalWorkspaceTabState(id: "tab-2", serverId: "server-2", title: "Deploy", isPinnedForBackground: true),
            ],
            activeSessionId: "tab-2"
        )
        let decoded = try decodeModel(TerminalWorkspaceLayout.self, dataString(try encodedValue(layout)))
        XCTAssertEqual(decoded.activeSessionId, "tab-2")
        XCTAssertEqual(decoded.tabs.map(\.id), ["tab-1", "tab-2"])
        XCTAssertEqual(decoded.tabs.last?.isPinnedForBackground, true)
    }

    func testFormatsIPv6ServerAddressWithoutAmbiguity() {
        let profile = ServerProfile(id: "v6", name: "v6", host: "2001:db8::10", port: 2222, username: "deploy")
        XCTAssertEqual(profile.address, "deploy@[2001:db8::10]:2222")
        let bracketed = ServerProfile(id: "v6b", name: "v6", host: "[2001:db8::10]", port: 22, username: "")
        XCTAssertEqual(bracketed.address, "[2001:db8::10]")
    }

    func testServerProfileNormalizedDropsLastHopModeWithoutJumps() {
        let profile = ServerProfile(id: "s", name: " n ", host: " h ", port: 22, username: " u ", lastHopMode: .remoteSsh).normalized()
        XCTAssertEqual(profile.lastHopMode, .proxyJump)
        XCTAssertFalse(profile.usesJumpHostSsh)
    }

    func testJumpHostTargetFromLastHop() {
        let profile = ServerProfile(
            id: "s", name: "n", host: "2001:db8::10", port: 2222, username: "deploy",
            jumpChain: [SshJumpHost(id: "j", name: " Bastion ", host: "bastion.local")],
            lastHopMode: .remoteSsh
        )
        let target = profile.jumpHostTarget
        XCTAssertEqual(target?.jumpName, "Bastion")
        XCTAssertEqual(target?.displayAddress, "deploy@[2001:db8::10]:2222")
        let plain = ServerProfile(id: "s2", name: "n", host: "h", port: 22, username: "u", jumpChain: [SshJumpHost(id: "j2", host: "b")])
        XCTAssertNil(plain.jumpHostTarget)
    }

    func testJumpHostEffectiveIdentityPairing() {
        let destination = ServerProfile(id: "s", name: "n", host: "h", port: 22, username: "u", identityFile: "/dest/id", identityKeyId: "dest-key")
        let inheriting = SshJumpHost(id: "j1", host: "jump")
        XCTAssertEqual(inheriting.effectiveIdentityKeyId(destination: destination), "dest-key")
        XCTAssertEqual(inheriting.effectiveIdentityFile(destination: destination), "/dest/id")
        let own = SshJumpHost(id: "j2", host: "jump", identityFile: "/hop/id")
        XCTAssertEqual(own.effectiveIdentityFile(destination: destination), "/hop/id")
        XCTAssertNil(own.effectiveIdentityKeyId(destination: destination))
        let frozen = SshJumpHost(id: "j3", host: "jump", inheritIdentity: false)
        XCTAssertNil(frozen.effectiveIdentityKeyId(destination: destination))
        XCTAssertEqual(inheriting.credentialOwner, "j1")
    }

    func testJumpHostFromServerProfileLinksDestination() {
        let profile = ServerProfile(id: "srv-9", name: "n", host: "h", port: 2200, username: "u", identityKeyId: "k1")
        let jump = SshJumpHost.from(serverProfile: profile)
        XCTAssertEqual(jump.linkedServerId, "srv-9")
        XCTAssertEqual(jump.port, 2200)
        XCTAssertEqual(jump.credentialOwner, "srv-9")
    }

    func testRemoteTargetIdentityStrings() {
        let tmux = RemoteSessionTarget(manager: .tmux, name: "main", sessionId: "$1", serverPid: 42, sessionCreated: 7)
        XCTAssertEqual(tmux.identity, #"tmux:[42,"$1",7]"#)
        let plain = RemoteSessionTarget(manager: .zellij, name: "work")
        XCTAssertEqual(plain.identity, "zellij:work")
        XCTAssertEqual(plain.title, "work")
        XCTAssertEqual(RemoteSessionTarget(manager: .hc, name: "t1", displayName: "Pretty").title, "Pretty")
    }

    func testRemoteTargetValidityRules() {
        XCTAssertTrue(RemoteSessionTarget(manager: .tmux, name: "main").isValid)
        XCTAssertFalse(RemoteSessionTarget(manager: .tmux, name: "-leading-dash").isValid)
        XCTAssertFalse(RemoteSessionTarget(manager: .tmux, name: "main", windowCount: -1).isValid)
        XCTAssertFalse(RemoteSessionTarget(manager: .rex, name: "plain").isValid)
        XCTAssertTrue(RemoteSessionTarget(manager: .rex, name: "block:01234567-89ab-cdef-0123-456789abcdef").isValid)
    }

    func testRemoteTargetHcIdentityMatchingIgnoresPidAndCore() {
        let first = RemoteSessionTarget(manager: .hc, name: "t1n0", hcCoreId: "core-a", hcCreatedMs: 100, hcPid: 10, hcSocket: "/tmp/hc.sock")
        let restarted = RemoteSessionTarget(manager: .hc, name: "t1n0", hcCoreId: "core-b", hcCreatedMs: 100, hcPid: 99, hcSocket: "/tmp/hc.sock")
        XCTAssertTrue(first.sameIdentity(restarted))
        let recreated = RemoteSessionTarget(manager: .hc, name: "t1n0", hcCoreId: "core-a", hcCreatedMs: 200, hcPid: 10, hcSocket: "/tmp/hc.sock")
        XCTAssertFalse(first.sameIdentity(recreated))
    }

    func testRemoteTargetWithoutNotificationClearsRoute() throws {
        let binary = String(repeating: "a", count: 64)
        let target = RemoteSessionTarget(manager: .tmux, name: "main", notificationEvent: "evt-1", notificationBinary: binary)
        let cleared = target.withoutNotification()
        XCTAssertNil(cleared.notificationEvent)
        XCTAssertNil(cleared.notificationBinary)
        XCTAssertEqual(cleared.name, "main")
    }

    func testRemoteTargetStatusLabelParts() {
        let target = RemoteSessionTarget(manager: .tmux, name: "main", isAttached: true, windowCount: 1)
        XCTAssertEqual(target.statusLabel, "tmux · 1 window · Attached")
    }

    func testMoshSettingsDisplayRangeSinglePort() {
        XCTAssertEqual(MoshSettings(portRangeStart: 60000, portRangeEnd: 60000).displayPortRange, "60000")
    }

    func testServerProfileCopyingClearsOptionalWithExplicitNil() {
        let profile = ServerProfile(id: "s", name: "n", host: "h", port: 22, username: "u", identityFile: "/id", workspacePath: "/srv")
        let changed = profile.copying(identityFile: .some(nil))
        XCTAssertNil(changed.identityFile)
        XCTAssertEqual(changed.workspacePath, "/srv")
        XCTAssertEqual(profile.copying(identityFile: .some("/new")).identityFile, "/new")
    }
}

func dataString(_ value: JSONValue) throws -> String {
    String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
}
