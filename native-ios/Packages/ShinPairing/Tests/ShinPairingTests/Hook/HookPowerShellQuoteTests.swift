import Foundation
import ShinModels
import XCTest
@testable import ShinPairing

/// PS-1 (#608, audit #604 F-P0-4): every Hook script for Windows keeps a smart-quote path one PowerShell literal.
final class HookPowerShellQuoteTests: XCTestCase {
    /// Answers the probe as Windows with `home`; the hash check passes only for the staged `.part` file, so the
    /// installer uploads, verifies, publishes and then stops.
    final class RecordingShell: HookShell, @unchecked Sendable {
        let home: String
        let lock = NSLock()
        var commands: [String] = []
        init(home: String) { self.home = home }

        func run(_ command: String, input: String?) async throws -> HookShellResult {
            lock.withLock { commands.append(command) }
            guard command.contains("-EncodedCommand") else { return HookShellResult(code: 1, output: "", error: "") }
            let script = PowerShellLexer.decode(command)
            if script.contains("OSArchitecture") { return HookShellResult(code: 0, output: "Windows\r\nX64\r\n\(home)\r\n", error: "") }
            if script.contains("Get-FileHash") {
                return HookShellResult(code: script.contains(".part") ? 0 : 1, output: "", error: "")
            }
            return HookShellResult(code: 0, output: "", error: "")
        }

        func upload(_ path: String, _ bytes: Data) async throws {}

        var scripts: [String] {
            lock.withLock { commands.filter { $0.contains("-EncodedCommand") }.map(PowerShellLexer.decode) }
        }
    }

    func testPsQuoteDoublesTheSmartQuotes() {
        for value in PowerShellLexer.payloads {
            assertOneLiteral(HookShellSyntax.psQuote(value), value)
        }
    }

    func testPrivateACLScriptsKeepASmartQuotePathOneLiteral() {
        for path in PowerShellLexer.payloads {
            assertOneLiteral(WindowsPrivateACL.directory(path), path)
            assertOneLiteral(WindowsPrivateACL.sealFile(path), path)
            assertOneLiteral(WindowsPrivateACL.createFile(path), path)
        }
    }

    func testHookCommandLineKeepsASmartQuoteHomeOneLiteral() throws {
        for name in PowerShellLexer.payloads {
            let platform = try HookPlatform.parse("Windows\nX64\nC:\\Users\\\(name)")
            let runner = try HookShellCommandRunner(shell: RecordingShell(home: ""), binary: String(repeating: "b", count: 64),
                                                    platform: platform)
            assertOneLiteral(PowerShellLexer.decode(try runner.commandLine(["status"])), platform.directory)
        }
    }

    func testInstallJournalKeepsASmartQuoteHomeOneLiteral() async throws {
        for name in PowerShellLexer.payloads {
            let shell = RecordingShell(home: "")
            let platform = try HookPlatform.parse("Windows\nX64\nC:\\Users\\\(name)")
            try await HookInstallProgress(shell: shell, platform: platform, key: "host").start()
            let scripts = shell.scripts
            XCTAssertFalse(scripts.isEmpty)
            for script in scripts {
                let lexed = PowerShellLexer.lex(script)
                XCTAssertFalse(lexed.bare.contains("calc.exe"), script)
                XCTAssertTrue(lexed.literals.contains { $0.hasPrefix(platform.directory) }, script)
            }
        }
    }

    func testInstallerKeepsASmartQuoteHomeOneLiteral() async throws {
        for name in PowerShellLexer.payloads {
            let shell = RecordingShell(home: "C:\\Users\\\(name)")
            let bytes = Data([1, 2, 3])
            let installer = HookInstaller(shell: shell, client: FakeNotificationClient(), registry: MemoryHookRegistry(),
                                          privacy: MemoryPrivacyStore(), source: .package({ _ in bytes }))
            _ = try? await installer.install(HookInstallRequest(hostId: "host"))
            let scripts = shell.scripts
            XCTAssertTrue(scripts.contains { $0.contains("[IO.File]::Move(") }, "the publish step ran")
            for script in scripts {
                XCTAssertFalse(PowerShellLexer.lex(script).bare.contains("calc.exe"), script)
            }
        }
    }
}
