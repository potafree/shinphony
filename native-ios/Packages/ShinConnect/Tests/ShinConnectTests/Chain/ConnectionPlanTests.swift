import Foundation
import ShinConnect
import ShinKit
import ShinModels
import XCTest

final class ConnectionPlanTests: XCTestCase {
    private let destination = ServerProfile(
        id: "target", name: "Target", host: "target.example", port: 22, username: "example",
        authMethod: .sshKey, identityFile: "/target/key", identityKeyId: "target-key"
    )

    private func decode(_ json: String) throws -> ServerProfile {
        try JSONDecoder().decode(ServerProfile.self, from: Data(json.utf8))
    }

    private func remoteSshProfile(port: Int = 22, username: String = "alex", jumps: [SshJumpHost]? = nil) -> ServerProfile {
        ServerProfile(
            id: "target", name: "Workstation", host: "workstation.example", port: port, username: username,
            jumpChain: jumps ?? [SshJumpHost(id: "hop", name: "Gateway", host: "gateway.example", identityKeyId: "k")],
            lastHopMode: .remoteSsh
        )
    }

    func testProxyJumpCannotSupplyAMissingTargetKeyFromTheRemoteHost() throws {
        let profile = ServerProfile(
            id: "target", name: "Windows", host: "192.0.2.12", port: 22, username: "alex", authMethod: .sshKey,
            jumpChain: [SshJumpHost(id: "hop", host: "gateway.example", identityKeyId: "hop-key")]
        )
        XCTAssertThrowsError(try ConnectionPlan(profile: profile)) { error in
            XCTAssertEqual(error as? IdentityProblem, .targetKeyMissing(viaJump: true))
        }
        var withKey = profile
        withKey.identityKeyId = "windows-key"
        let plan = try ConnectionPlan(profile: withKey)
        XCTAssertEqual(plan.target.credential, .storedKey(keyID: "windows-key"))
        XCTAssertEqual(plan.jumps.map(\.credential), [.storedKey(keyID: "hop-key")])
    }

    func testJumpFileDoesNotInheritDestinationStoredKey() throws {
        let jump = SshJumpHost(host: "jump.example", identityFile: "/jump/key")
        XCTAssertNil(jump.effectiveIdentityKeyId(destination: destination))
        XCTAssertEqual(jump.effectiveIdentityFile(destination: destination), "/jump/key")
        var profile = destination
        profile.jumpChain = [jump]
        let plan = try ConnectionPlan(profile: profile)
        XCTAssertEqual(plan.jumps.map(\.credential), [.identityFile(path: "/jump/key")])
        XCTAssertEqual(plan.target.credential, .storedKey(keyID: "target-key"))
    }

    func testJumpStoredKeyDoesNotFallBackToDestinationFile() throws {
        let jump = SshJumpHost(host: "jump.example", identityKeyId: "jump-key")
        XCTAssertEqual(jump.effectiveIdentityKeyId(destination: destination), "jump-key")
        XCTAssertNil(jump.effectiveIdentityFile(destination: destination))
        var profile = destination
        profile.jumpChain = [jump]
        XCTAssertEqual(try ConnectionPlan(profile: profile).jumps.map(\.credential), [.storedKey(keyID: "jump-key")])
    }

    func testUnspecifiedJumpIdentityInheritsBothFields() throws {
        let jump = SshJumpHost(host: "jump.example")
        XCTAssertEqual(jump.effectiveIdentityKeyId(destination: destination), "target-key")
        XCTAssertEqual(jump.effectiveIdentityFile(destination: destination), "/target/key")
        var profile = destination
        profile.jumpChain = [jump]
        let plan = try ConnectionPlan(profile: profile)
        XCTAssertEqual(plan.jumps.map(\.credential), [.storedKey(keyID: "target-key")])
        XCTAssertEqual(plan.jumps.map(\.scope), [.jump(index: 0)])
        XCTAssertEqual(plan.jumps.map(\.username), ["example"])
    }

    func testMissingWindowsKeyExplainsProxyJumpNoPassphrase() throws {
        let jump = SshJumpHost(
            name: "Gateway", host: "192.0.2.13", username: "sam", authMethod: .password, linkedServerId: "gateway"
        )
        let missing = ServerProfile(
            id: "target", name: "Windows", host: "192.0.2.12", port: 22, username: "alex", authMethod: .sshKey,
            jumpChain: [jump]
        )
        XCTAssertThrowsError(try ConnectionPlan(profile: missing)) { error in
            XCTAssertEqual(error as? IdentityProblem, .targetKeyMissing(viaJump: true))
        }
        var selected = missing
        selected.identityKeyId = "test-key-selection"
        let plan = try ConnectionPlan(profile: selected)
        XCTAssertEqual(plan.jumps, [
            Hop(scope: .jump(index: 0), host: "192.0.2.13", port: 22, username: "sam",
                credential: .password(credentialID: "gateway"))
        ])
        XCTAssertEqual(plan.target.credential, .storedKey(keyID: "test-key-selection"))
    }

    func testTargetPasswordIsNeverTheCredentialOfAJump() throws {
        let profile = ServerProfile(
            id: "target", name: "Target", host: "target.example", port: 22, username: "example",
            authMethod: .password, protectedPasswordRef: "pw-bio:target",
            jumpChain: [
                SshJumpHost(id: "hop0", host: "jump0.example", authMethod: .password, allowSecretFallback: true),
                SshJumpHost(id: "hop1", host: "jump1.example", protectedPasswordRef: "pw-bio:hop1"),
                SshJumpHost(id: "hop2", host: "jump2.example", linkedServerId: "saved-jump")
            ]
        )
        let plan = try ConnectionPlan(profile: profile)
        XCTAssertEqual(plan.target.credential, .password(credentialID: "pw-bio:target"))
        XCTAssertEqual(plan.jumps.map(\.credential), [
            .password(credentialID: "hop0"), .password(credentialID: "pw-bio:hop1"),
            .password(credentialID: "saved-jump")
        ])
        XCTAssertFalse(plan.jumps.contains { $0.credential == plan.target.credential })
        XCTAssertEqual(plan.hops.map(\.scope), [.jump(index: 0), .jump(index: 1), .jump(index: 2), .target])
    }

    func testNewAndLegacyRecordsMigrateToProxyJump() throws {
        let legacy = try decode(#"""
        {"name":"Old","host":"old.example","port":22,"username":"u","jumpChain":[{"host":"jump.example","port":22}]}
        """#)
        XCTAssertEqual(legacy.lastHopMode, .proxyJump)
        XCTAssertFalse(legacy.usesJumpHostSsh)
        XCTAssertNil(legacy.jumpHostTarget)
        XCTAssertEqual(try ConnectionPlan(profile: legacy).route, .directTCPIP)
        let odd = try decode(#"{"name":"Odd","host":"h","port":22,"username":"u","lastHopMode":"somethingElse"}"#)
        XCTAssertEqual(odd.lastHopMode, .proxyJump)
        XCTAssertEqual(try ConnectionPlan(profile: odd).route, .directTCPIP)
    }

    func testRemoteSshRoundTripsAndOnlyAppliesWithAJump() throws {
        let profile = remoteSshProfile(port: 2222)
        let restored = try JSONDecoder().decode(ServerProfile.self, from: JSONEncoder().encode(profile))
        XCTAssertEqual(restored.lastHopMode, .remoteSsh)
        XCTAssertTrue(restored.usesJumpHostSsh)
        XCTAssertEqual(restored.jumpHostTarget?.jumpName, "Gateway")
        XCTAssertEqual(restored.jumpHostTarget?.displayAddress, "alex@workstation.example:2222")
        let plan = try ConnectionPlan(profile: restored)
        XCTAssertEqual(plan.route, .jumpHostSSH)
        XCTAssertEqual(plan.target.credential, .jumpHostLogin)
        XCTAssertEqual(plan.target.port, 2222)

        let noJump = remoteSshProfile(jumps: []).normalized()
        XCTAssertEqual(noJump.lastHopMode, .proxyJump)
        XCTAssertFalse(noJump.usesJumpHostSsh)
        XCTAssertEqual(try ConnectionPlan(profile: remoteSshProfile(jumps: [])).route, .directTCPIP)
    }

    func testAnEmptyUsernameDisplaysTheHostAlone() throws {
        let profile = remoteSshProfile(username: "")
        XCTAssertEqual(profile.address, "workstation.example")
        XCTAssertEqual(profile.jumpHostTarget?.destination, "workstation.example")
        let plan = try ConnectionPlan(profile: profile)
        XCTAssertEqual(plan.target.username, "")
        XCTAssertEqual(plan.jumps.map(\.username), [""])
    }

    func testJumpsNeverInheritTheDestinationCredentialInRemoteSsh() throws {
        var profile = remoteSshProfile(jumps: [SshJumpHost(host: "gateway.example", inheritIdentity: true)])
        profile.authMethod = .sshKey
        profile.identityKeyId = "target-key"
        profile.identityFile = "/target/key"
        XCTAssertTrue(profile.usesJumpHostSsh)
        XCTAssertThrowsError(try ConnectionPlan(profile: profile)) { error in
            XCTAssertEqual(error as? IdentityProblem, .jumpKeyMissing(index: 0))
        }
        var proxy = profile
        proxy.lastHopMode = .proxyJump
        XCTAssertEqual(try ConnectionPlan(profile: proxy).jumps.map(\.credential), [.storedKey(keyID: "target-key")])
    }
}
