import XCTest
@testable import ShinModels

final class OpenSshConfigParserTests: XCTestCase {
    func testParsesOpenSshConfigWithProxyJumpAndRemoteCommand() {
        let profiles = OpenSshConfigParser.parse("""
        Host prod
          HostName 192.0.2.2
          User deploy
          Port 2222
          IdentityFile ~/.ssh/prod
          ProxyJump author@example.invalid:2200,jump2.example.com
          RemoteCommand cd /srv/app
        """, defaultUsername: "alice")
        XCTAssertEqual(profiles.count, 1)
        let prod = profiles[0]
        XCTAssertEqual(prod.name, "prod")
        XCTAssertEqual(prod.host, "192.0.2.2")
        XCTAssertEqual(prod.username, "deploy")
        XCTAssertEqual(prod.port, 2222)
        XCTAssertTrue(prod.usesIdentityFile)
        XCTAssertEqual(prod.identityFile, "~/.ssh/prod")
        XCTAssertEqual(prod.workspacePath, "/srv/app")
        XCTAssertEqual(prod.jumpChain.map(\.displayAddress), ["author@example.invalid:2200", "jump2.example.com"])
    }

    func testParsesQuotedOpenSshConfigValuesAndInlineComments() {
        let text = """
        # Leading comments are ignored.
        Host "prod app" # Imported display name.
          HostName "prod.internal" # Primary address.
          User deploy
          Port "2222"
          IdentityFile "~/.ssh/prod key" # Path contains a space.
          ProxyJump "author@example.invalid:2200,jump2.example.com" # One chain.
          RemoteCommand cd -- "/srv/app prod"; exec "$SHELL" -l
        """
        let profiles = OpenSshConfigParser.parse(text, defaultUsername: "alice")
        XCTAssertEqual(profiles.count, 1)
        let prod = profiles[0]
        XCTAssertEqual(prod.name, "prod app")
        XCTAssertEqual(prod.host, "prod.internal")
        XCTAssertEqual(prod.username, "deploy")
        XCTAssertEqual(prod.port, 2222)
        XCTAssertEqual(prod.identityFile, "~/.ssh/prod key")
        XCTAssertEqual(prod.workspacePath, "/srv/app prod")
        XCTAssertEqual(prod.jumpChain.map(\.displayAddress), ["author@example.invalid:2200", "jump2.example.com"])
    }

    func testImportsEachConcreteAliasFromAMultiAliasOpenSshHostBlock() {
        let text = """
        Host prod prod-short *.internal !blocked
          HostName 192.0.2.2
          User deploy
          Port 2200
          IdentityFile ~/.ssh/prod
          ProxyJump bastion.example.com
          RemoteCommand cd /srv/prod

        Host staging qa-host
          User qa
        """
        let profiles = OpenSshConfigParser.parse(text, defaultUsername: "alice")
        XCTAssertEqual(profiles.map(\.name), ["prod", "prod-short", "staging", "qa-host"])
        XCTAssertEqual(profiles[0].host, "192.0.2.2")
        XCTAssertEqual(profiles[0].username, "deploy")
        XCTAssertEqual(profiles[0].port, 2200)
        XCTAssertTrue(profiles[0].usesIdentityFile)
        XCTAssertEqual(profiles[0].identityFile, "~/.ssh/prod")
        XCTAssertEqual(profiles[0].workspacePath, "/srv/prod")
        XCTAssertEqual(profiles[0].jumpChain.map(\.displayAddress), ["bastion.example.com"])
        XCTAssertEqual(profiles[1].host, "192.0.2.2")
        XCTAssertEqual(profiles[1].username, "deploy")
        XCTAssertEqual(profiles[1].port, 2200)
        XCTAssertEqual(profiles[1].identityFile, "~/.ssh/prod")
        XCTAssertEqual(profiles[2].host, "staging")
        XCTAssertEqual(profiles[2].username, "qa")
        XCTAssertEqual(profiles[3].host, "qa-host")
        XCTAssertEqual(profiles[3].username, "qa")
    }

    func testParsesOpenSshKeywordEqualsSyntax() {
        let text = """
        Host=eq-prod
          HostName = "eq.example.com"
          User=deploy
          Port=2201
          IdentityFile=~/.ssh/eq-prod
          ProxyJump=ops@[2001:db8::10]:2200,jump.example.com
          RemoteCommand=cd -- "/srv/eq prod"; exec "$SHELL" -l
        """
        let profiles = OpenSshConfigParser.parse(text, defaultUsername: "alice")
        XCTAssertEqual(profiles.count, 1)
        let profile = profiles[0]
        XCTAssertEqual(profile.name, "eq-prod")
        XCTAssertEqual(profile.host, "eq.example.com")
        XCTAssertEqual(profile.username, "deploy")
        XCTAssertEqual(profile.port, 2201)
        XCTAssertEqual(profile.identityFile, "~/.ssh/eq-prod")
        XCTAssertEqual(profile.workspacePath, "/srv/eq prod")
        XCTAssertEqual(profile.jumpChain.map(\.displayAddress), ["ops@[2001:db8::10]:2200", "jump.example.com"])
    }

    func testParsesWindowsOpenSshRemoteCommandWorkspacePaths() {
        let inner = "Set-Location -LiteralPath 'C:\\Encoded Repo'"
        var utf16le: [UInt8] = []
        for unit in inner.utf16 { utf16le.append(UInt8(unit & 0xff)); utf16le.append(UInt8(unit >> 8)) }
        let encoded = Data(utf16le).base64EncodedString()
        let text = """
        Host win-cmd
          HostName win-cmd.example.com
          RemoteCommand cd /d "C:\\Users\\tester\\Repo Cmd"

        Host win-ps
          HostName win-ps.example.com
          RemoteCommand powershell -NoExit -Command "Set-Location -LiteralPath 'C:\\Users\\tester\\Repo PS'"

        Host win-direct
          HostName win-direct.example.com
          RemoteCommand Set-Location -LiteralPath "C:\\Users\\tester\\Repo Direct"

        Host win-encoded
          HostName win-encoded.example.com
          RemoteCommand powershell -NoExit -EncodedCommand \(encoded)
        """
        let profiles = OpenSshConfigParser.parse(text, defaultUsername: "alice")
        XCTAssertEqual(profiles.map(\.workspacePath), ["C:\\Users\\tester\\Repo Cmd", "C:\\Users\\tester\\Repo PS", "C:\\Users\\tester\\Repo Direct", "C:\\Encoded Repo"])
    }

    func testOpenSshConfigImportSkipsInvalidProfilesAndUsesLocalUser() {
        let text = """
        Host bad-port
          HostName 192.0.2.3
          User deploy
          Port 70000

        Host empty-user
          HostName 192.0.2.4
          User
          Port 22

        Host local-default-user
          HostName 192.0.2.5
          Port 2200
        """
        let profiles = OpenSshConfigParser.parse(text, defaultUsername: "localuser")
        XCTAssertEqual(profiles.count, 1)
        XCTAssertEqual(profiles[0].name, "local-default-user")
        XCTAssertEqual(profiles[0].username, "localuser")
        XCTAssertEqual(profiles[0].port, 2200)
        XCTAssertTrue(OpenSshConfigParser.parse(text, defaultUsername: "").isEmpty)
    }

    func testOpenSshConfigImportSkipsWildcardOnlyHostPatterns() {
        let text = """
        Host * prod
          HostName wildcard.example.com
          User deploy

        Host ?-only *
          HostName ignored.example.com
          User deploy

        Host staging
          HostName staging.example.com
          User deploy
        """
        let profiles = OpenSshConfigParser.parse(text, defaultUsername: "alice")
        XCTAssertEqual(profiles.map(\.name), ["prod", "staging"])
        XCTAssertEqual(profiles[0].host, "wildcard.example.com")
        XCTAssertEqual(profiles[1].host, "staging.example.com")
    }

    func testParsesAndFormatsProxyJumpLists() {
        let jumps = OpenSshConfigParser.parseProxyJump(" reviewer@example.invalid:2200, jump2.example.com, none@ ")
        XCTAssertEqual(jumps.map(\.displayAddress), ["reviewer@example.invalid:2200", "jump2.example.com"])
        XCTAssertEqual(OpenSshConfigParser.formatProxyJump(jumps), "reviewer@example.invalid:2200, jump2.example.com")
        XCTAssertTrue(OpenSshConfigParser.parseProxyJump("none").isEmpty)
    }

    func testParsesAndFormatsProxyJumpIPv6JumpHosts() {
        let jumps = OpenSshConfigParser.parseProxyJump("ops@[2001:db8::10]:2200, [fe80::1], 2001:db8::20, jump.example:2022")
        XCTAssertEqual(jumps.map(\.host), ["2001:db8::10", "fe80::1", "2001:db8::20", "jump.example"])
        XCTAssertEqual(jumps.map(\.port), [2200, 22, 22, 2022])
        XCTAssertEqual(jumps.first?.username, "ops")
        XCTAssertEqual(jumps.map(\.displayAddress), ["ops@[2001:db8::10]:2200", "[fe80::1]", "[2001:db8::20]", "jump.example:2022"])
        XCTAssertEqual(OpenSshConfigParser.formatProxyJump(jumps), "ops@[2001:db8::10]:2200, [fe80::1], [2001:db8::20], jump.example:2022")
    }

    func testResolvesLocalIdentityFilePathsAcrossDesktopPlatforms() {
        XCTAssertEqual(
            OpenSshConfigParser.resolveLocalIdentityFilePath(" ~/.ssh/id_ed25519 ", environment: ["HOME": "/Users/alice"], isWindows: false),
            "/Users/alice/.ssh/id_ed25519")
        XCTAssertEqual(
            OpenSshConfigParser.resolveLocalIdentityFilePath("${HOME}/.ssh/id_ed25519", environment: ["HOME": "/Users/alice"], isWindows: false),
            "/Users/alice/.ssh/id_ed25519")
        XCTAssertEqual(
            OpenSshConfigParser.resolveLocalIdentityFilePath("$HOME/.ssh/id_ed25519", environment: ["HOME": "/Users/alice"], isWindows: false),
            "/Users/alice/.ssh/id_ed25519")
        XCTAssertEqual(
            OpenSshConfigParser.resolveLocalIdentityFilePath("~\\.ssh\\id_ed25519", environment: ["USERPROFILE": "C:\\Users\\Alice"], isWindows: true),
            "C:\\Users\\Alice\\.ssh\\id_ed25519")
        XCTAssertEqual(
            OpenSshConfigParser.resolveLocalIdentityFilePath("%USERPROFILE%\\.ssh\\id_ed25519", environment: ["USERPROFILE": "C:\\Users\\Alice"], isWindows: true),
            "C:\\Users\\Alice\\.ssh\\id_ed25519")
        XCTAssertEqual(
            OpenSshConfigParser.resolveLocalIdentityFilePath("~\\.ssh\\id_ed25519", environment: ["HOMEDRIVE": "D:", "HOMEPATH": "\\Users\\Alice"], isWindows: true),
            "D:\\Users\\Alice\\.ssh\\id_ed25519")
        XCTAssertEqual(
            OpenSshConfigParser.resolveLocalIdentityFilePath("\"/Users/alice/.ssh/id_ed25519\"", environment: ["HOME": "/Users/alice"], isWindows: false),
            "/Users/alice/.ssh/id_ed25519")
        XCTAssertEqual(
            OpenSshConfigParser.resolveLocalIdentityFilePath(
                "~/.ssh/%r@%h:%p-%n-%%-%u-%d",
                environment: ["HOME": "/Users/alice", "USER": "alice"],
                isWindows: false,
                host: "prod.example.invalid", port: 2200, username: "deploy", hostAlias: "prod"),
            "/Users/alice/.ssh/deploy@prod.example.invalid:2200-prod-%-alice-/Users/alice")
        XCTAssertEqual(
            OpenSshConfigParser.resolveLocalIdentityFilePath(
                "~\\.ssh\\%r@%h-%p-%n",
                environment: ["USERPROFILE": "C:\\Users\\Alice"],
                isWindows: true,
                host: "win.example.invalid", port: 22, username: "Administrator", hostAlias: "win-prod"),
            "C:\\Users\\Alice\\.ssh\\Administrator@win.example.invalid-22-win-prod")
    }
}
