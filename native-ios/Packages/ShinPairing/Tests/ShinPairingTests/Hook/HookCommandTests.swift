import Foundation
import ShinConnect
import ShinConnectTesting
import ShinKit
import ShinModels
import XCTest
@testable import ShinPairing

/// notification_hook_test.dart, notification_install_progress_test.dart, the pinned helper validation moved from
/// NR-58 (ssh_key_installer_safety_test.dart), and the Hook command runner on the exec channel.
final class HookCommandTests: XCTestCase {
    let digest = hash64("a")

    func testWindowsPowerShellPinsLegacyModulePathBeforeStrictErrors() {
        let script = HookShellSyntax.decodePowerShell(HookShellSyntax.powerShell("exit 0"))
        XCTAssertTrue(script.hasPrefix(#"$env:PSModulePath="$PSHOME\Modules"; $ErrorActionPreference='Stop'; "#))
    }

    func testRecognizesOldAndNewImmutableBinariesRefusesUnsafeIdentities() {
        for prefix in ["agent-", "shinphony-hook-"] {
            XCTAssertEqual(HookBinary.binary(fromPath: "/home/u/.shinphony-agent/\(prefix)\(digest)"), digest)
            XCTAssertEqual(HookBinary.binary(fromPath: "C:\\Users\\u\\.shinphony-agent\\\(prefix)\(digest).exe"), digest)
        }
        XCTAssertNil(HookBinary.binary(fromPath: ".shinphony-agent/agent-\(digest)"))
        XCTAssertNil(HookBinary.binary(fromPath: "/tmp/agent-\(digest)"))
        XCTAssertNil(HookBinary.binary(fromPath: JSONValue.int(1)))
        XCTAssertThrowsError(try HookBinary.command("x;bad", "status"))
    }

    func testSelectBeforeInvocationNoSecondMutationAfterAFailingCommand() throws {
        for windows in [true, false] {
            let command = try HookBinary.command(digest, "pair-stdin", windows: windows)
            XCTAssertTrue(command.contains("shinphony-hook-\(digest)"))
            XCTAssertTrue(command.contains("agent-\(digest)"))
            XCTAssertEqual(command.components(separatedBy: "pair-stdin").count - 1, 1)
            XCTAssertFalse(command.contains("||"))
        }
    }

    func testRealShellJournalSurvivesReopeningOldJobsCannotOverwriteLatest() async throws {
        let root = try temporaryDirectory("notification progress ")
        try FileManager.default.createDirectory(atPath: root + "/.shinphony-notify", withIntermediateDirectories: true)
        let platform = HookPlatform(os: "darwin", arch: "arm64", home: root)
        let first = HookInstallProgress(shell: LocalShell(), platform: platform, key: "host")
        try await first.start()
        try await first.update("downloading")
        let second = HookInstallProgress(shell: LocalShell(), platform: platform, key: "host")
        let read = await second.read()
        XCTAssertTrue(read?.contains("Downloading on the server") == true, "\(String(describing: read))")
        try await second.start()
        try await second.update("installing")
        try await first.update("verifying", state: "failed")
        let latest = await first.read()
        XCTAssertTrue(latest?.contains("Installing and starting") == true, "\(String(describing: latest))")
        try await second.update("accepted", state: "accepted")
        let accepted = await first.read()
        XCTAssertNil(accepted)
    }

    func testStaleProgressIsUnknownNotAFalseFailureOrPermanentSpinner() {
        let record: [String: JSONValue] = ["schema": .int(1), "phase": .string("downloading"), "state": .string("running"), "updated": .int(1)]
        XCTAssertTrue(HookInstallProgress.describe(.object(record))?.contains("needs confirmation") == true)
        XCTAssertNil(HookInstallProgress.describe(.object(record.merging(["phase": .string("remote untrusted text")]) { $1 })))
        XCTAssertTrue(HookInstallProgress.describe(.object(record.merging(["state": .string("failed")]) { $1 }))?.hasPrefix("Installation failed") == true)
    }

    // MARK: Moved from NR-58

    /// The pinned helper runs from disk only after the host proves it: anything else falls back to the release.
    func testOfflinePinnedHelperValidationRejectsConditionBeforeExecution() async throws {
        guard getuid() != 0 else { throw XCTSkip("needs an ordinary user") }
        for condition in ["safe", "tampered", "directoryMode", "fileMode", "directorySymlink", "fileSymlink", "hardlink"] {
            let root = try temporaryDirectory("sp-key-safety-")
            let home = root + "/home with spaces"
            let directory = home + "/.shinphony-agent"
            try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
            let marker = root + "/executed"
            let script = "#!/bin/sh\nprintf ran >> \(HookShellSyntax.quote(marker))\nprintf '{\"schema\":1,\"keys\":[]}\\n'\n"
            let hash = sha256(Data(script.utf8))
            let binary = directory + "/shinphony-hook-\(hash)"
            try script.write(toFile: binary, atomically: false, encoding: .utf8)
            let shell = LocalShell()
            _ = try await shell.run("chmod 700 \(HookShellSyntax.quote(directory)) \(HookShellSyntax.quote(binary))", input: nil)
            switch condition {
            case "tampered": try (script + "# modified\n").write(toFile: binary, atomically: false, encoding: .utf8)
            case "directoryMode": _ = try await shell.run("chmod 755 \(HookShellSyntax.quote(directory))", input: nil)
            case "fileMode": _ = try await shell.run("chmod 755 \(HookShellSyntax.quote(binary))", input: nil)
            case "directorySymlink":
                try FileManager.default.moveItem(atPath: directory, toPath: home + "/other")
                try FileManager.default.createSymbolicLink(atPath: directory, withDestinationPath: home + "/other")
            case "fileSymlink":
                try FileManager.default.moveItem(atPath: binary, toPath: root + "/other")
                try FileManager.default.createSymbolicLink(atPath: binary, withDestinationPath: root + "/other")
            case "hardlink": try FileManager.default.linkItem(atPath: binary, toPath: root + "/link")
            default: break
            }
            let platform = HookPlatform(os: "darwin", arch: "arm64", home: home)
            let verified = try await HookPinnedHelper.verify(shell, platform: platform, hash: hash)
            if let verified {
                _ = try await shell.run(HookShellSyntax.quote(verified) + " keys", input: nil)
            }
            if condition == "safe" {
                XCTAssertEqual(verified, binary)
                XCTAssertEqual(try String(contentsOfFile: marker, encoding: .utf8), "ran")
            } else {
                XCTAssertNil(verified, condition)
                XCTAssertFalse(FileManager.default.fileExists(atPath: marker), condition)
            }
        }
    }

    // MARK: HookCommandRunner on the exec channel

    func testTheRunnerMapsPairingAndInstallCommandsToTheInstalledHookPosixAndWindows() throws {
        let posix = try HookShellCommandRunner(shell: LocalShell(), binary: digest,
                                               platform: HookPlatform(os: "linux", arch: "amd64", home: "/home/me"))
        XCTAssertEqual(try posix.commandLine(["pairings", "--stdin"]),
                       try HookBinary.command(digest, "'--state-dir' '/home/me/.shinphony-agent' '--credentials-dir' '/home/me/.shinphony-notify' 'pairings' '--stdin'"))
        let windows = try HookShellCommandRunner(shell: LocalShell(), binary: digest,
                                                 platform: HookPlatform(os: "windows", arch: "amd64", home: "C:\\Users\\me"))
        for args in [["pairing-status"], ["pair"], ["ensure-service"], ["setup-latest", "p"]] {
            let line = try windows.commandLine(args)
            XCTAssertTrue(line.hasPrefix("powershell.exe -NoLogo -NoProfile -NonInteractive -EncodedCommand "))
            let script = HookShellSyntax.decodePowerShell(line)
            XCTAssertTrue(script.contains("shinphony-hook-\(digest).exe"))
            XCTAssertTrue(script.contains("'--credentials-dir' 'C:/Users/me/.shinphony-notify'"))
            XCTAssertTrue(script.hasSuffix(args.map { "'\($0)'" }.joined(separator: " ") + "; exit $LASTEXITCODE"))
        }
        XCTAssertThrowsError(try HookShellCommandRunner(shell: LocalShell(), binary: "../x",
                                                        platform: HookPlatform(os: "linux", arch: "amd64", home: "/h")))
    }

    func testTheExecChannelShellSendsStdinAndKeepsStreamsApart() async throws {
        let plan = ConnectionPlan(jumps: [], target: Hop(scope: .target, host: "h", port: 22, username: "u", credential: .password(credentialID: "c")),
                                  route: .directTCPIP)
        let connection = FakeChainConnection(plan: plan)
        let shell = ChainHookShell(connection: connection)
        let runner = try HookShellCommandRunner(shell: shell, binary: digest,
                                                platform: HookPlatform(os: "linux", arch: "amd64", home: "/home/me"))
        let flow = HookPairingFlow(runner: runner)
        let target = HookPairingTarget(profile: "profile-1", lane: .production, hostId: "host")
        async let status = flow.status(target)
        let channel = try await waitForChannel(connection)
        await channel.send(Data(#"{"paired":true,"phoneTagged":false}"#.utf8))
        await channel.sendError(Data("note\n".utf8))
        await channel.finish(exitStatus: 0)
        let result = try await status
        XCTAssertTrue(result.paired)
        let written = await channel.written
        XCTAssertEqual(String(decoding: written.reduce(Data(), +), as: UTF8.self),
                       #"{"hostId":"host","lane":"production","profile":"profile-1"}"#)
        let commands = await connection.commands
        guard case let .exec(command)? = commands.first else { return XCTFail("no exec") }
        XCTAssertTrue(command.contains("'pairing-status'"))
        XCTAssertFalse(command.contains("profile-1"), "the pairing input travels on stdin")
    }

    func testTheExecChannelShellCapsOutputAndMapsDropsToConnection() async throws {
        let plan = ConnectionPlan(jumps: [], target: Hop(scope: .target, host: "h", port: 22, username: "u", credential: .password(credentialID: "c")),
                                  route: .directTCPIP)
        let connection = FakeChainConnection(plan: plan)
        let shell = ChainHookShell(connection: connection)
        async let big = shell.run("status", input: nil)
        let channel = try await waitForChannel(connection)
        await channel.send(Data(repeating: 65, count: 65_537))
        await channel.finish(exitStatus: 0)
        do {
            _ = try await big
            XCTFail("over the limit")
        } catch {
            XCTAssertEqual(error as? HookShellError, .outputLimit)
        }
        await connection.fail(with: ConnectFailure(hop: .target, stage: .channel, cause: .closed))
        do {
            _ = try await shell.run("status", input: nil)
            XCTFail("dropped connection answered")
        } catch {
            XCTAssertEqual(error as? HookShellError, .connection)
        }
        do {
            try await shell.upload("/x", Data())
            XCTFail("upload without SFTP")
        } catch {
            XCTAssertEqual(error as? HookShellError, .uploadUnavailable)
        }
    }

    func waitForChannel(_ connection: FakeChainConnection) async throws -> FakeByteChannel {
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            if let channel = await connection.channels.last { return channel }
            try await Task.sleep(for: .milliseconds(2))
        }
        throw HookShellError.connection
    }
}

func temporaryDirectory(_ prefix: String) throws -> String {
    let base = ProcessInfo.processInfo.environment["TMPDIR"] ?? NSTemporaryDirectory()
    let path = (base as NSString).appendingPathComponent(prefix + UUID().uuidString.prefix(8))
    try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
    return (path as NSString).resolvingSymlinksInPath
}
