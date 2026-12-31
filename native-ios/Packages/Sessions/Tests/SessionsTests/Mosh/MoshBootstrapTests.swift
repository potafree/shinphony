import Foundation
import ShinModels
import ShinMosh
import XCTest
@testable import Sessions

final class MoshBootstrapTests: XCTestCase {
    func testParsesMoshServerConnectOutputWithPidAndCRLF() throws {
        let key = "abcDEF0123456789+/-_xy"
        let raw = "mosh-server (mosh 1.4.0)\r\nMOSH CONNECT 60001 \(key)\r\n[mosh-server detached, pid = 12345]\r\n"

        let info = try MoshServerOutputParser.parse(raw)
        XCTAssertEqual(info.port, 60001)
        XCTAssertEqual(info.key, key)
        XCTAssertEqual(info.serverPid, 12345)
        XCTAssertTrue(info.rawOutput.contains("MOSH CONNECT 60001"))
        XCTAssertFalse(info.rawOutput.contains("\r\n"))
    }

    func testClassifiesMissingServerAndPermissionDeniedErrors() {
        XCTAssertEqual(
            MoshServerOutputParser.classifyFailure("sh: 1: mosh-server: command not found"),
            .missingServer
        )
        XCTAssertEqual(
            MoshServerOutputParser.classifyFailure(shinphonyMoshServerMissingMarker),
            .missingServer
        )
        XCTAssertEqual(
            MoshServerOutputParser.classifyFailure("/usr/bin/mosh-server: No such file or directory"),
            .missingServer
        )
        XCTAssertEqual(
            MoshServerOutputParser.classifyFailure("Permission denied (publickey)."),
            .permissionDenied
        )
        XCTAssertNil(MoshServerOutputParser.classifyFailure("MOSH CONNECT 60001 abcDEF0123456789+/-_xy"))

        XCTAssertThrowsError(try MoshServerOutputParser.parse("mosh-server: command not found")) { error in
            XCTAssertEqual((error as? MoshBootstrapError)?.kind, .missingServer)
        }
        XCTAssertThrowsError(try MoshServerOutputParser.parse("Permission denied")) { error in
            XCTAssertEqual((error as? MoshBootstrapError)?.kind, .permissionDenied)
        }
    }

    func testRejectsInvalidConnectLinePortAndKey() throws {
        XCTAssertThrowsError(try MoshServerOutputParser.parse("MOSH CONNECT notaport abcDEF0123456789+/-_xy")) { error in
            XCTAssertEqual((error as? MoshBootstrapError)?.kind, .invalidPort)
        }
        XCTAssertThrowsError(try MoshServerOutputParser.parse("MOSH CONNECT 0 abcDEF0123456789+/-_xy")) { error in
            XCTAssertEqual((error as? MoshBootstrapError)?.kind, .invalidPort)
        }
        XCTAssertThrowsError(try MoshServerOutputParser.parse("MOSH CONNECT 70000 abcDEF0123456789+/-_xy")) { error in
            XCTAssertEqual((error as? MoshBootstrapError)?.kind, .invalidPort)
        }
        XCTAssertThrowsError(try MoshServerOutputParser.parse("MOSH CONNECT 60001 short")) { error in
            XCTAssertEqual((error as? MoshBootstrapError)?.kind, .invalidKey)
        }
        XCTAssertThrowsError(try MoshServerOutputParser.parse("MOSH CONNECT 60001 abcDEF0123456789+/-_x!")) { error in
            XCTAssertEqual((error as? MoshBootstrapError)?.kind, .invalidKey)
        }
        XCTAssertThrowsError(try MoshServerOutputParser.parse("MOSH CONNECT 60001")) { error in
            XCTAssertEqual((error as? MoshBootstrapError)?.kind, .invalidConnectLine)
        }
        XCTAssertThrowsError(try MoshServerOutputParser.parse("banner only")) { error in
            XCTAssertEqual((error as? MoshBootstrapError)?.kind, .invalidConnectLine)
        }

        // Valid connect line after a bogus banner line still succeeds.
        let validKey = "0123456789abcdefABCDEF"
        let info = try MoshServerOutputParser.parse(
            "Warning: MOSH CONNECT malformed\nMOSH CONNECT 60005 \(validKey)\n"
        )
        XCTAssertEqual(info.port, 60005)
        XCTAssertEqual(info.key, validKey)
    }

    func testBuildsBootstrapCommandWithNormalizedPortRangeLocaleAndQuoting() {
        let defaultCommand = MoshBootstrapCommand.build(
            settings: MoshSettings(portRangeStart: 70000, portRangeEnd: 60000)
        )
        XCTAssertTrue(defaultCommand.hasPrefix("sh -lc '"), defaultCommand)
        XCTAssertTrue(defaultCommand.contains(shinphonyMoshServerMissingMarker), defaultCommand)
        XCTAssertTrue(defaultCommand.contains(#"export LANG="${LANG:-C.UTF-8}";"#), defaultCommand)
        XCTAssertTrue(defaultCommand.contains(#"export LC_ALL="${LC_ALL:-C.UTF-8}";"#), defaultCommand)
        XCTAssertTrue(defaultCommand.contains("mosh-server new -s -c 256 -p 60000:65535"), defaultCommand)
        XCTAssertTrue(defaultCommand.contains(#"exec ${SHELL:-/bin/sh} -l"#), defaultCommand)

        let customCommand = MoshBootstrapCommand.build(
            settings: MoshSettings(portRangeStart: 61010, portRangeEnd: 61000),
            startup: "cd '/srv/app'\"'\"'s' && exec /bin/zsh -l",
            locale: "en_US.UTF-8"
        )
        XCTAssertTrue(customCommand.contains(#"export LANG="${LANG:-en_US.UTF-8}";"#), customCommand)
        XCTAssertTrue(customCommand.contains(#"export LC_ALL="${LC_ALL:-en_US.UTF-8}";"#), customCommand)
        XCTAssertTrue(customCommand.contains("mosh-server new -s -c 256 -p 61000:61010"), customCommand)
        XCTAssertTrue(customCommand.contains("/srv/app"), customCommand)

        // Unsafe locale characters fall back to C.UTF-8 to prevent shell injection.
        let sanitizedCommand = MoshBootstrapCommand.build(
            settings: MoshSettings(),
            locale: "en_US.UTF-8; rm -rf /"
        )
        XCTAssertTrue(sanitizedCommand.contains(#"export LANG="${LANG:-C.UTF-8}";"#), sanitizedCommand)
        XCTAssertFalse(sanitizedCommand.contains("rm -rf"), sanitizedCommand)
    }

    func testMapsBootstrapErrorsToProviderFailuresAndDisplayStrings() {
        let expectedMapping: [(MoshBootstrapErrorKind, RemoteProviderFailureKind)] = [
            (.missingServer, .unavailable),
            (.invalidConnectLine, .unavailable),
            (.invalidPort, .unavailable),
            (.invalidKey, .unavailable),
            (.permissionDenied, .permissionDenied),
            (.processExited, .unavailable),
            (.timedOut, .timeout),
        ]
        XCTAssertEqual(expectedMapping.count, MoshBootstrapErrorKind.allCases.count)

        for (kind, expectedFailureKind) in expectedMapping {
            let error = MoshBootstrapError(kind, output: "detail line")
            XCTAssertEqual(error.providerFailure.kind, expectedFailureKind)
            XCTAssertFalse(error.providerFailure.message.isEmpty)
            XCTAssertEqual(error.description, "Mosh bootstrap failed (\(kind.rawValue)): detail line")
        }

        let noOutput = MoshBootstrapError(.timedOut, output: "   ")
        XCTAssertEqual(noOutput.description, "Mosh bootstrap failed (timedOut)")
    }

    func testBootstrapRunnerSucceedsAndUsesUdpHostOverrideOrProfileHost() async throws {
        let key = "abcDEF0123456789+/-_xy"
        let profileWithOverride = ServerProfile(
            name: "prod",
            host: "ssh.example.com",
            port: 22,
            username: "alice",
            moshSettings: MoshSettings(udpHost: "203.0.113.20", portRangeStart: 60000, portRangeEnd: 60010)
        )
        let captured = CommandCapture()
        let result = try await MoshBootstrap.bootstrap(profile: profileWithOverride) { command in
            captured.set(command)
            return MoshBootstrapCommandOutput(
                exitCode: 0,
                stdout: Data("MOSH CONNECT 60003 \(key)\n".utf8),
                stderr: Data("[mosh-server detached, pid = 4321]\n".utf8)
            )
        }

        XCTAssertTrue(captured.value.contains("mosh-server new -s -c 256 -p 60000:60010"))
        XCTAssertEqual(result.host, "203.0.113.20")
        XCTAssertEqual(result.port, 60003)
        XCTAssertEqual(result.key, key)
        XCTAssertEqual(result.serverPid, 4321)
        XCTAssertEqual(result.displayEndpoint, "203.0.113.20:60003")
        XCTAssertEqual(result.endpoint, MoshEndpoint(host: "203.0.113.20", port: 60003, keyBase64: key))

        let profileDefaultHost = ServerProfile(
            name: "dev",
            host: "198.51.100.7",
            port: 22,
            username: "alice",
            moshSettings: MoshSettings(udpHost: "   ", portRangeStart: 60000, portRangeEnd: 60005)
        )
        let fallbackResult = try await MoshBootstrap.bootstrap(profile: profileDefaultHost) { _ in
            MoshBootstrapCommandOutput(
                exitCode: 0,
                stdout: Data("MOSH CONNECT 60002 \(key)\n".utf8)
            )
        }
        XCTAssertEqual(fallbackResult.host, "198.51.100.7")
        XCTAssertEqual(fallbackResult.displayEndpoint, "198.51.100.7:60002")
    }

    func testBootstrapRunnerClassifiesExitCodeTimeoutAndDisabledProfile() async {
        let disabledProfile = ServerProfile(
            name: "no-mosh",
            host: "example.com",
            port: 22,
            username: "alice",
            moshSettings: nil
        )
        do {
            _ = try await MoshBootstrap.bootstrap(profile: disabledProfile) { _ in
                XCTFail("should not run command when moshSettings is nil")
                return MoshBootstrapCommandOutput(exitCode: 0)
            }
            XCTFail("expected MoshBootstrapError")
        } catch let error as MoshBootstrapError {
            XCTAssertEqual(error.kind, .invalidConnectLine)
        } catch {
            XCTFail("unexpected error: \(error)")
        }

        let enabledProfile = ServerProfile(
            name: "mosh",
            host: "example.com",
            port: 22,
            username: "alice",
            moshSettings: MoshSettings()
        )

        // Missing server marker takes precedence over generic non-zero exit code.
        do {
            _ = try await MoshBootstrap.bootstrap(profile: enabledProfile) { _ in
                MoshBootstrapCommandOutput(
                    exitCode: 127,
                    stdout: Data("\(shinphonyMoshServerMissingMarker)\n".utf8)
                )
            }
            XCTFail("expected missingServer")
        } catch let error as MoshBootstrapError {
            XCTAssertEqual(error.kind, .missingServer)
        } catch {
            XCTFail("unexpected error: \(error)")
        }

        // Generic non-zero exit without recognized marker maps to processExited.
        do {
            _ = try await MoshBootstrap.bootstrap(profile: enabledProfile) { _ in
                MoshBootstrapCommandOutput(exitCode: 2, stderr: Data("bind failed".utf8))
            }
            XCTFail("expected processExited")
        } catch let error as MoshBootstrapError {
            XCTAssertEqual(error.kind, .processExited)
            XCTAssertEqual(error.output, "bind failed")
        } catch {
            XCTFail("unexpected error: \(error)")
        }

        // RemoteProbeTimeout maps to timedOut.
        do {
            _ = try await MoshBootstrap.bootstrap(profile: enabledProfile) { _ in
                throw RemoteProbeTimeout()
            }
            XCTFail("expected timedOut")
        } catch let error as MoshBootstrapError {
            XCTAssertEqual(error.kind, .timedOut)
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }
}

private final class CommandCapture: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = ""

    func set(_ command: String) {
        lock.withLock { stored = command }
    }

    var value: String {
        lock.withLock { stored }
    }
}
