import Foundation
import ShinModels
import ShinMosh
import XCTest
@testable import Sessions

final class MoshSmokeToolTests: XCTestCase {
    // Port of test/mosh_smoke_tool_test.dart: "parses repeated identity files in order"
    func testParsesRepeatedIdentityFilesInOrder() throws {
        let options = try MoshSmokeOptions.parse(
            [
                "--ssh-host",
                "example.com",
                "--ssh-user",
                "alice",
                "--identity-file",
                "/tmp/id_rsa",
                "--identity-file=/tmp/id_ed25519",
                "--mosh-port-start",
                "60000",
                "--mosh-port-end",
                "60010",
            ],
            environment: [:]
        )

        XCTAssertEqual(options.sshHost, "example.com")
        XCTAssertEqual(options.sshUser, "alice")
        XCTAssertEqual(options.identityFiles, ["/tmp/id_rsa", "/tmp/id_ed25519"])
        XCTAssertEqual(options.moshPortStart, 60000)
        XCTAssertEqual(options.moshPortEnd, 60010)
        XCTAssertNil(options.directEndpoint)
    }

    // Port of test/mosh_smoke_tool_test.dart: "parses identity files from environment list"
    func testParsesIdentityFilesFromEnvironmentList() throws {
        let posixOptions = try MoshSmokeOptions.parse(
            [],
            environment: [
                "SHINPHONY_MOSH_SSH_IDENTITY_FILE": "/tmp/id_rsa:/tmp/id_ed25519"
            ],
            isWindows: false
        )
        XCTAssertEqual(posixOptions.identityFiles, ["/tmp/id_rsa", "/tmp/id_ed25519"])

        let windowsOptions = try MoshSmokeOptions.parse(
            [],
            environment: [
                "SHINPHONY_MOSH_SSH_IDENTITY_FILE": #"C:\keys\id_rsa;C:\keys\id_ed25519"#
            ],
            isWindows: true
        )
        XCTAssertEqual(windowsOptions.identityFiles, [#"C:\keys\id_rsa"#, #"C:\keys\id_ed25519"#])
    }

    // Port of test/mosh_smoke_tool_test.dart: "resolves mosh identity file paths like app profiles"
    func testResolvesMoshIdentityFilePathsLikeAppProfiles() {
        XCTAssertEqual(
            MoshSmokeTool.resolveIdentityFilePaths(
                ["~/.ssh/id_ed25519", "$HOME/.ssh/id_rsa"],
                environment: ["HOME": "/Users/alice"],
                isWindows: false
            ),
            ["/Users/alice/.ssh/id_ed25519", "/Users/alice/.ssh/id_rsa"]
        )
        XCTAssertEqual(
            MoshSmokeTool.resolveIdentityFilePaths(
                [#"~\.ssh\id_ed25519"#, #"%USERPROFILE%\.ssh\id_rsa"#],
                environment: ["USERPROFILE": #"C:\Users\Alice"#],
                isWindows: true
            ),
            [#"C:\Users\Alice\.ssh\id_ed25519"#, #"C:\Users\Alice\.ssh\id_rsa"#]
        )
        XCTAssertEqual(
            MoshSmokeTool.resolveIdentityFilePaths(
                ["~/.ssh/%r@%h:%p-%n"],
                environment: ["HOME": "/Users/alice"],
                isWindows: false,
                host: "mosh.example.invalid",
                port: 2222,
                username: "deploy",
                hostAlias: "mosh-prod"
            ),
            ["/Users/alice/.ssh/deploy@mosh.example.invalid:2222-mosh-prod"]
        )
    }

    // Port of test/mosh_smoke_tool_test.dart: "builds default identity paths from platform home"
    func testBuildsDefaultIdentityPathsFromPlatformHome() {
        XCTAssertEqual(
            MoshSmokeTool.defaultIdentityFiles(
                environment: ["HOME": "/Users/alice"],
                isWindows: false
            ),
            [
                "/Users/alice/.ssh/id_rsa",
                "/Users/alice/.ssh/id_ecdsa",
                "/Users/alice/.ssh/id_ecdsa_sk",
                "/Users/alice/.ssh/id_ed25519",
                "/Users/alice/.ssh/id_ed25519_sk",
            ]
        )
        XCTAssertEqual(
            MoshSmokeTool.defaultIdentityFiles(
                environment: ["USERPROFILE": #"C:\Users\Alice"#],
                isWindows: true
            ),
            [
                #"C:\Users\Alice\.ssh\id_rsa"#,
                #"C:\Users\Alice\.ssh\id_ecdsa"#,
                #"C:\Users\Alice\.ssh\id_ecdsa_sk"#,
                #"C:\Users\Alice\.ssh\id_ed25519"#,
                #"C:\Users\Alice\.ssh\id_ed25519_sk"#,
            ]
        )
    }

    // Port of test/mosh_smoke_test.dart + CLI direct endpoint & option validation
    func testSmokeResultJSONAndDirectEndpointParsing() throws {
        let options = try MoshSmokeOptions.parse(
            [
                "--host", "203.0.113.10",
                "--port", "60001",
                "--key", "AAAAAAAAAAAAAAAAAAAAAA",
                "--marker", "marker",
                "--timeout-seconds", "15",
            ],
            environment: [:]
        )
        XCTAssertEqual(
            options.directEndpoint,
            MoshEndpoint(host: "203.0.113.10", port: 60001, keyBase64: "AAAAAAAAAAAAAAAAAAAAAA")
        )
        XCTAssertEqual(options.marker, "marker")
        XCTAssertEqual(options.timeoutSeconds, 15)

        XCTAssertThrowsError(try MoshSmokeOptions.parse(["positional"])) { error in
            XCTAssertEqual(error as? MoshSmokeOptionError, .unexpectedPositional("positional"))
        }
        XCTAssertThrowsError(try MoshSmokeOptions.parse(["--ssh-host"])) { error in
            XCTAssertEqual(error as? MoshSmokeOptionError, .missingValue("ssh-host"))
        }
        XCTAssertThrowsError(try MoshSmokeOptions.parse(["--ssh-port", "notanint"])) { error in
            XCTAssertEqual(error as? MoshSmokeOptionError, .invalidInteger("notanint"))
        }

        let result = MoshSmokeResult(
            endpoint: MoshEndpoint(
                host: "203.0.113.10",
                port: 60001,
                keyBase64: "AAAAAAAAAAAAAAAAAAAAAA"
            ),
            marker: "marker",
            output: String(repeating: "x", count: 520) + "marker",
            elapsedMs: 1234,
            attempts: 3
        )
        XCTAssertEqual(result.outputTail.count, 512)
        XCTAssertTrue(result.outputTail.hasSuffix("marker"))
        XCTAssertEqual(
            result.toJSONObject(),
            [
                "ok": .bool(true),
                "host": .string("203.0.113.10"),
                "port": .int(60001),
                "marker": .string("marker"),
                "elapsedMs": .int(1234),
                "attempts": .int(3),
                "outputBytes": .int(526),
                "outputTail": .string(result.outputTail),
            ]
        )
    }
}
